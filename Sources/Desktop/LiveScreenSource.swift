import AppKit
import Flight

@MainActor
protocol LiveFrameFeed: AnyObject, Sendable {
    var streamFailed: Bool { get }
    func startLive(on screen: DisplaySpace) async throws
    func latestLive() async throws -> Data?
    func stop()
}

/// A consented live session stays on one foreground process and one physical
/// display. Switching apps or displays ends the stream rather than following.
struct LiveScope: Sendable {
    var pid: pid_t
    var display: DisplaySpace
    var name: String?
    var bundleID: String?
    var secure: Bool

    @MainActor static func current() throws -> Self {
        guard CGPreflightScreenCaptureAccess() else { throw DesktopError.recording }
        let focus = try Focus()
        return Self(
            pid: focus.app.processIdentifier, display: try DisplaySpace.underPointer(),
            name: focus.app.localizedName, bundleID: focus.app.bundleIdentifier, secure: focus.secure)
    }

    func validate(_ target: VoiceTarget, on original: DisplaySpace? = nil) throws {
        guard pid > 0, pid != getpid(), !AppTarget.protected(name: name, bundleID: bundleID)
        else { throw DesktopError.protectedApp }
        guard !secure else { throw DesktopError.secure }
        guard pid == target.pid else { throw DesktopError.stale }
        guard display.id == target.displayID, original == nil || original == display else {
            throw DesktopError.display
        }
    }
}

/// Dedicated to Live. The owner requests the next JPEG at the provider's
/// cadence. This source never constructs an Observation or controls the Mac.
@MainActor
public final class LiveScreenSource {
    /// A scope change or stream failure can end a session between provider
    /// requests. Let the owner stop companion inputs (e.g. its microphone).
    public var onInvalidated: (String) -> Void = { _ in }

    private let feed: any LiveFrameFeed
    private let current: () throws -> LiveScope
    private let watchWorkspace: Bool
    private var session: (VoiceTarget, DisplaySpace)?
    private var generation = 0
    private var reading = false
    private var ended: DesktopError?
    private var observer: LiveWorkspaceObserver?
    private var watchdog: Task<Void, Never>?

    public convenience init() {
        self.init(feed: ScreenFeed(live: true), current: LiveScope.current, watchWorkspace: true)
    }

    init(feed: any LiveFrameFeed, current: @escaping () throws -> LiveScope, watchWorkspace: Bool = false) {
        self.feed = feed
        self.current = current
        self.watchWorkspace = watchWorkspace
    }

    public func start(on target: VoiceTarget) async throws {
        stop()
        try Task.checkCancellation()
        let state = try current()
        try state.validate(target)
        let token = generation
        session = (target, state.display)
        reading = true
        watch(target, token: token)
        do {
            try await withTaskCancellationHandler {
                try await feed.startLive(on: state.display)
            } onCancel: {
                Task { @MainActor [weak self] in self?.stopIfCurrent(token) }
            }
            try validate(token)
            reading = false
        } catch {
            try finishFailedOperation(token, error: error)
        }
    }

    /// Nil means no fresh, distinct pixels are available. An invalidated
    /// scope throws, and the caller must explicitly start a new session.
    public func latest() async throws -> Data? {
        if let ended { throw ended }
        guard session != nil, !reading else { return nil }
        let token = generation
        reading = true
        do {
            try validate(token)
            let frame = try await withTaskCancellationHandler {
                try await feed.latestLive()
            } onCancel: {
                Task { @MainActor [weak self] in self?.stopIfCurrent(token) }
            }
            try validate(token)
            reading = false
            return frame
        } catch {
            try finishFailedOperation(token, error: error)
        }
    }

    public func stop() {
        generation &+= 1
        session = nil
        reading = false
        ended = nil
        watchdog?.cancel()
        watchdog = nil
        observer = nil
        feed.stop()
    }

    private func validate(_ token: Int) throws {
        try Task.checkCancellation()
        guard token == generation, let (target, display) = session else { throw CancellationError() }
        try current().validate(target, on: display)
        // A failure can arrive while a previously encoded frame is in flight.
        guard !feed.streamFailed else { throw DesktopError.noFrame }
    }

    private func finishFailedOperation(_ token: Int, error: Error) throws -> Never {
        guard token == generation else {
            if let ended { throw ended }
            throw CancellationError()
        }
        stop()
        throw error
    }

    private func stopIfCurrent(_ token: Int, reason: DesktopError? = nil) {
        guard generation == token else { return }
        stop()
        ended = reason
        if let reason { onInvalidated(reason.localizedDescription) }
    }

    private func watch(_ target: VoiceTarget, token: Int) {
        if watchWorkspace {
            observer = LiveWorkspaceObserver(pid: target.pid) { [weak self] reason in
                self?.stopIfCurrent(token, reason: reason)
            }
        }
        // Also bound capture when a provider stalls. AX and secure-event
        // queries must stay on the main actor, off the stream's delivery queue.
        watchdog = Task { [weak self, feed] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard let self else {
                    feed.stop()
                    return
                }
                do {
                    try self.validate(token)
                } catch {
                    self.stopIfCurrent(token, reason: error as? DesktopError ?? .stale)
                    return
                }
            }
        }
    }
}

/// Catch switches even if the original app regains focus between two samples.
@MainActor
private final class LiveWorkspaceObserver: NSObject {
    private let pid: pid_t
    private let end: (DesktopError) -> Void

    init(pid: pid_t, end: @escaping (DesktopError) -> Void) {
        self.pid = pid
        self.end = end
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
        ] {
            center.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(changed(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
    }

    @objc private func changed(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        switch note.name {
        case NSWorkspace.didActivateApplicationNotification:
            if app?.processIdentifier != pid { end(.stale) }
        case NSWorkspace.didLaunchApplicationNotification:
            if AppTarget.protected(name: app?.localizedName, bundleID: app?.bundleIdentifier) {
                end(.protectedApp)
            }
        default: end(.display)
        }
    }
}
