import AppKit
import Carbon.HIToolbox
import Flight

/// No paths, URLs or arguments. Only open an exact name from an Applications folder.
enum AppTarget {
    static func protected(name: String?, bundleID: String?) -> Bool {
        let names = [
            "terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "alacritty", "wezterm",
            "hyper", "tabby", "script editor", "automator", "shortcuts", "spotlight", "raycast",
            "alfred", "passwords", "1password", "bitwarden", "keychain access", "bellyflop",
        ]
        let ids = [
            "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable",
            "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
            "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts", "com.apple.spotlight",
            "com.raycast.macos", "com.apple.passwords", "com.apple.keychainaccess", "com.apple.securityagent",
            "com.apple.loginwindow", "com.1password.1password", "com.bitwarden.desktop",
        ]
        return names.contains(name?.lowercased() ?? "") || ids.contains(bundleID?.lowercased() ?? "")
    }

    static func application(named name: String) throws -> URL {
        try Action.open(name).validate()
        let requested = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let basename = requested.lowercased().hasSuffix(".app") ? String(requested.dropLast(4)) : requested
        guard !protected(name: basename, bundleID: nil) else { throw DesktopError.protectedApp }

        let manager = FileManager.default
        let folders = [
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        if basename.caseInsensitiveCompare("Finder") == .orderedSame {
            return URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        }
        for folder in folders {
            let apps = try? manager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.localizedNameKey],
                options: .skipsHiddenFiles)
            for url in apps ?? [] where url.pathExtension.lowercased() == "app" {
                let filename = url.deletingPathExtension().lastPathComponent
                let names = [filename, manager.displayName(atPath: url.path)]
                guard names.contains(where: { $0.caseInsensitiveCompare(basename) == .orderedSame }) else {
                    continue
                }
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                    id != Bundle.main.bundleIdentifier,
                    !protected(name: filename, bundleID: id)
                else { throw DesktopError.protectedApp }
                return url
            }
        }
        throw DesktopError.unknownApp
    }
}

@MainActor
struct Focus {
    let app: NSRunningApplication
    let window: AXUIElement?
    let element: AXUIElement?
    let secure: Bool

    init() throws {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw DesktopError.stale }
        self.app = app
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.06)
        func child(_ key: String) -> AXUIElement? {
            var value: CFTypeRef?
            guard AXIsProcessTrusted(),
                AXUIElementCopyAttributeValue(root, key as CFString, &value) == .success,
                let value, CFGetTypeID(value) == AXUIElementGetTypeID()
            else { return nil }
            return (value as! AXUIElement)
        }
        window = child(kAXFocusedWindowAttribute)
        element = child(kAXFocusedUIElementAttribute)
        secure = IsSecureEventInputEnabled() || Self.protectedField(element)
    }

    private static func protectedField(_ element: AXUIElement?) -> Bool {
        guard let element else { return false }
        AXUIElementSetMessagingTimeout(element, 0.06)
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return (subrole as? String) == kAXSecureTextFieldSubrole
    }

    private static func frame(of target: AXUIElement?) -> CGRect? {
        guard let target else { return nil }
        AXUIElementSetMessagingTimeout(target, 0.06)
        func attribute(_ key: String) -> AXValue? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(target, key as CFString, &value) == .success,
                let value, CFGetTypeID(value) == AXValueGetTypeID()
            else { return nil }
            return (value as! AXValue)
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = attribute(kAXPositionAttribute), let dimensions = attribute(kAXSizeAttribute),
            AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(dimensions, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func validate(_ scene: Observation, typing: Bool, selectionMayChange: Bool, keyboardDisplay: DisplaySpace?)
        throws
    {
        guard app.processIdentifier == scene.pid, scene.pid != getpid(),
            !AppTarget.protected(name: app.localizedName, bundleID: app.bundleIdentifier)
        else {
            throw DesktopError.protectedApp
        }
        guard AXIsProcessTrusted() else { throw DesktopError.inaccessible }
        guard !scene.secure, !secure, !IsSecureEventInputEnabled() else { throw DesktopError.secure }
        let now = try Focus()
        guard !now.secure else { throw DesktopError.secure }
        guard NSApp?.keyWindow == nil, now.app.processIdentifier == scene.pid,
            window == now.window, selectionMayChange || element == now.element, !typing || now.element != nil
        else {
            throw DesktopError.stale
        }
        try keyboardDisplay?.verifyKeyboardFocus(
            element: Self.frame(of: now.element), window: Self.frame(of: now.window))
    }

    /// Recheck a click or drop at its actual destination. Own windows are
    /// intentionally absent from the frame and must never receive these events.
    static func validateDestination(_ point: CGPoint, on display: DisplaySpace) throws {
        let location = display.windowPoint(point)
        guard
            !(NSApp?.windows ?? []).contains(where: {
                $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(location)
            })
        else { throw DesktopError.obstruction }

        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.06)
        var target: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &target) == .success,
            let target
        else { throw DesktopError.stale }
        var pid: pid_t = 0
        guard AXUIElementGetPid(target, &pid) == .success, pid != getpid(),
            let app = NSRunningApplication(processIdentifier: pid),
            !AppTarget.protected(name: app.localizedName, bundleID: app.bundleIdentifier)
        else { throw DesktopError.protectedApp }
        if protectedField(target) { throw DesktopError.secure }
    }
}
