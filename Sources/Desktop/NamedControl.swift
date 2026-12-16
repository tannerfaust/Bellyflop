import AppKit
import Flight

/// A short-lived, local binding to a visible control. Do not retain the
/// Accessibility tree, send it to a model or read the contents of an editor.
@MainActor struct NamedControl {
    let element: AXUIElement
    let window: AXUIElement
    let document: AXUIElement?
    let step: NamedStep
    let bounds: CGRect

    static func resolve(_ step: NamedStep, focus: Focus, display: DisplaySpace) throws -> Self {
        guard let window = focus.window, !focus.secure else { throw DesktopError.stale }
        let deadline = ContinuousClock.now + .milliseconds(800)
        var queue: [(AXUIElement, AXUIElement?)] = [(window, nil)]
        var seen = Set<AXUIElement>()
        var found: Self?
        let browser = [
            "com.apple.safari", "com.google.chrome", "org.mozilla.firefox", "com.microsoft.edgemac",
            "com.brave.browser",
        ].contains(focus.app.bundleIdentifier?.lowercased() ?? "")
        while let (item, parent) = queue.popLast() {
            try Task.checkCancellation()
            guard seen.insert(item).inserted else { continue }
            guard seen.count <= 600, .now < deadline else {
                throw FlightError.message(
                    "Too many controls to identify “\(step.label)” safely. Select the field first.")
            }
            let role = item.role
            let doc = role == "AXWebArea" ? item : parent
            if !browser || doc != nil, step.accepts(role), item.matches(step.label),
                let rect = Focus.frame(of: item), !rect.isEmpty,
                display.quartz.contains(CGPoint(x: rect.midX, y: rect.midY))
            {
                guard found == nil else {
                    throw FlightError.message("More than one control is named “\(step.label)”.")
                }
                found = Self(element: item, window: window, document: doc, step: step, bounds: rect)
            }
            if [
                "AXTextField", "AXTextArea", "AXStaticText", "AXButton", "AXCheckBox", "AXMenuBar", "AXToolbar",
            ].contains(role) {
                continue
            }
            if let children = item.read(kAXChildrenAttribute) as? [AXUIElement] {
                guard children.count + queue.count <= 600 else {
                    throw FlightError.message("Too many controls in this window.")
                }
                queue.append(contentsOf: children.map { ($0, doc) })
            }
        }
        guard let found else {
            throw FlightError.message(
                "No visible control named “\(step.label)”. Check its label and scroll it into view.")
        }
        try found.verify(focus)
        return found
    }

    func verify(_ focus: Focus) throws {
        guard !focus.secure, focus.window == window, step.accepts(element.role),
            element.read(kAXEnabledAttribute) as? Bool != false,
            element.read(kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
            element.matches(step.label), Focus.frame(of: element) == bounds
        else { throw DesktopError.stale }
        if case .enter = step {
            guard element.read("AXEditable") as? Bool != false, element.count == 0 else {
                throw FlightError.message("“\(step.label)” must be an empty, editable field.")
            }
        }
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, 0.1)
        // WebKit includes the label in a checkbox's bounds, but reports it
        // as a sibling. Probe the actual box in either text direction.
        var xs = [bounds.midX]
        if case .check = step, bounds.width > 12 {
            xs += [bounds.minX + 6, bounds.maxX - 6]
        }
        for x in xs {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(root, Float(x), Float(bounds.midY), &hit) == .success
            else { continue }
            for _ in 0..<5 {
                guard let child = hit else { break }
                if child == element { return }
                hit = child.related(kAXParentAttribute)
            }
        }
        throw FlightError.message(
            "“\(step.label)” is covered or outside the visible page. Bring it into view first.")
    }

    func run(_ focus: Focus, check: () throws -> Void, type: (Focus, String) async throws -> Void) async throws
    {
        try verify(focus)
        try check()
        switch step {
        case .enter(let entry):
            if focus.element != element {
                guard
                    AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                        == .success
                else { throw DesktopError.noEditor }
            }
            for _ in 0..<12 {
                try await Task.sleep(for: .milliseconds(35))
                try check()
                let current = try Focus()
                guard current.window == window, !current.secure else { throw DesktopError.stale }
                guard current.element == element else { continue }
                try verify(current)
                try await type(current, entry.value)
                for _ in 0..<10 {
                    try await Task.sleep(for: .milliseconds(35))
                    try check()
                    let now = try Focus()
                    guard now.window == window, now.element == element, !now.secure else {
                        throw DesktopError.stale
                    }
                    if element.count == entry.value.utf16.count { return }
                }
                throw FlightError.message(
                    "Couldn’t verify the length of “\(step.label)”. Check the field before continuing.")
            }
            throw DesktopError.noEditor
        case .press, .check:
            if case .check(_, let wanted) = step {
                guard let checked = element.checked else { throw DesktopError.changed }
                if checked == wanted { return }
            }
            try check()
            guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else {
                throw DesktopError.changed
            }
            if case .check(_, let wanted) = step {
                try await Task.sleep(for: .milliseconds(150))
                try check()
                guard element.checked == wanted else { throw DesktopError.changed }
            }
        }
    }
}

extension NamedStep {
    fileprivate func accepts(_ role: String) -> Bool {
        switch self {
        case .enter: ["AXTextField", "AXTextArea", "AXSearchField"].contains(role)
        case .check: role == "AXCheckBox"
        case .press: ["AXButton", "AXLink"].contains(role)
        }
    }
}

extension AXUIElement {
    fileprivate func read(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementSetMessagingTimeout(self, 0.07)
        guard AXUIElementCopyAttributeValue(self, key as CFString, &result) == .success else { return nil }
        return result
    }
    fileprivate func related(_ key: String) -> AXUIElement? {
        guard let value = read(key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    fileprivate var role: String { read(kAXRoleAttribute) as? String ?? "" }
    fileprivate var count: Int? { read(kAXNumberOfCharactersAttribute) as? Int }
    fileprivate var checked: Bool? {
        guard role == "AXCheckBox", let n = read(kAXValueAttribute) as? Int, (0...1).contains(n) else {
            return nil
        }
        return n == 1
    }
    fileprivate func matches(_ name: String) -> Bool {
        func normalized(_ s: String) -> String {
            s.lowercased().trimmingCharacters(
                in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":*"))
            ).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let label = read(key) as? String, !label.isEmpty { return normalized(label) == normalized(name) }
        }
        if let title = related(kAXTitleUIElementAttribute), title.role == "AXStaticText",
            let label = title.read(kAXValueAttribute) as? String
        {
            return normalized(label) == normalized(name)
        }
        guard let hint = read(kAXPlaceholderValueAttribute) as? String else { return false }
        return normalized(hint) == normalized(name)
    }
}
