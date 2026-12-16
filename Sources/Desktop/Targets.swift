import AppKit
import Carbon.HIToolbox
import Flight

/// No paths, URLs or arguments. Only open an exact name from an Applications folder.
enum AppTarget {
    static func browser(_ browser: BrowserVisit.Browser) throws -> URL {
        let identifier: String =
            switch browser {
            case .safari: "com.apple.Safari"
            case .chrome: "com.google.Chrome"
            case .edge: "com.microsoft.edgemac"
            case .firefox: "org.mozilla.firefox"
            case .brave: "com.brave.Browser"
            }
        let url = try application(named: browser.rawValue)
        guard Bundle(url: url)?.bundleIdentifier == identifier else { throw DesktopError.unknownApp }
        return url
    }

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
        // Safari can be a hidden symlink into the system Cryptex. Enumerating
        // visible applications misses it. Resolve only Apple's exact bundle.
        if basename.caseInsensitiveCompare("Safari") == .orderedSame {
            for path in [
                "/System/Cryptexes/App/System/Applications/Safari.app",
                "/System/Applications/Safari.app", "/Applications/Safari.app",
            ] {
                let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
                guard Bundle(url: url)?.bundleIdentifier == "com.apple.Safari" else { continue }
                return url
            }
            throw DesktopError.unknownApp
        }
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

    init(application: NSRunningApplication? = nil) throws {
        guard let app = application ?? NSWorkspace.shared.frontmostApplication else { throw DesktopError.stale }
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

    /// Inspect the editor's capabilities, never the contents of the field.
    private func attribute(_ key: String) -> CFTypeRef? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    var acceptsText: Bool {
        guard let element, !secure, window != nil,
            attribute(kAXEnabledAttribute) as? Bool != false,
            attribute("AXEditable") as? Bool != false
        else { return false }
        if let role = attribute(kAXRoleAttribute) as? String,
            [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role)
        {
            return true
        }
        // Some web editors expose a writable selection instead of a text field role.
        var editable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &editable)
            == .success
            && editable.boolValue
    }

    /// Use Accessibility metadata only. Never fetch the field's value.
    func matchesFormField(_ label: String, characters: Int) -> Bool {
        guard acceptsText, attribute(kAXRoleAttribute) as? String == kAXTextFieldRole,
            attribute(kAXNumberOfCharactersAttribute) as? Int == characters
        else { return false }
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
            if let name = attribute(key) as? String, !name.isEmpty {
                return name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == label.lowercased()
            }
        }
        return false
    }

    var isFindField: Bool {
        guard acceptsText else { return false }
        let role = attribute(kAXRoleAttribute) as? String
        let subrole = attribute(kAXSubroleAttribute) as? String
        if role == "AXSearchField" || subrole == "AXSearchField" { return true }
        // Custom Find bars can use an ordinary text field. Never read its value.
        guard role == kAXTextFieldRole else { return false }
        for key in [kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute] {
            guard let label = attribute(key) as? String else { continue }
            let words = label.lowercased().split { !$0.isLetter }
            if words.contains(where: { ["find", "search", "поиск", "найти"].contains($0) }) { return true }
        }
        return false
    }

    static func frame(of target: AXUIElement?) -> CGRect? {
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

    func verifyKeyboardDisplay(_ display: DisplaySpace) throws {
        try display.verifyKeyboardFocus(element: Self.frame(of: element), window: Self.frame(of: window))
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
        if typing && !now.acceptsText { throw DesktopError.noEditor }
        if let keyboardDisplay { try now.verifyKeyboardDisplay(keyboardDisplay) }
    }

    /// A reviewed click belongs to one running application. Drags can cross apps.
    static func validateOwner<App: Equatable>(for action: Action, expected: App, hit: App) throws {
        if case .click = action, hit != expected { throw DesktopError.stale }
    }

    /// Recheck a click or drop at its actual destination. Own windows are
    /// intentionally absent from the frame and must never receive these events.
    @discardableResult
    static func validateDestination(_ point: CGPoint, on display: DisplaySpace) throws -> NSRunningApplication {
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
        return app
    }
}
