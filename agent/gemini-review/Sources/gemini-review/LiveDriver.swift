import AppKit
import ApplicationServices
import GeminiReviewCore
import Security

/// Public Accessibility API only. It never synthesizes keys, touches the
/// clipboard or activates the app, so input cannot land in another window.
final class LiveDriver: UIDriver {
    private static let maxNodes = 8000
    private static let maxDepth = 80
    private static let snapshotSeconds: TimeInterval = 20
    private static let maxText = 20_000

    private struct Key: Hashable {
        let element: AXUIElement
        static func == (a: Key, b: Key) -> Bool {
            CFEqual(a.element, b.element)
        }
        func hash(into hasher: inout Hasher) {
            hasher.combine(CFHash(element))
        }
    }

    private let process: NSRunningApplication
    private let root: AXUIElement
    private let info: AppInfo
    private var ids: [Key: Int] = [:]
    private var elements: [AXUIElement] = []
    private var count = 0
    private var complete = true
    private var deadline: TimeInterval = 0

    init() throws {
        // No prompt: granting access is the user's decision.
        guard AXIsProcessTrusted() else {
            throw Failure(.accessibilityDenied, "this terminal or host app "
                + "lacks Accessibility access; a person may grant it in "
                + "System Settings > Privacy & Security > Accessibility")
        }
        let found = NSRunningApplication.runningApplications(
            withBundleIdentifier: Flow.bundleID)
        guard found.count == 1 else {
            throw Failure(.appUnavailable, "expected one running Gemini app, "
                + "found \(found.count)")
        }
        process = found[0]
        root = AXUIElementCreateApplication(process.processIdentifier)
        // On the system-wide element this is the default for all elements.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 3)
        let version = process.bundleURL.flatMap(Bundle.init(url:))?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString")
        info = AppInfo(
            bundleID: process.bundleIdentifier ?? "",
            version: version as? String ?? "unknown",
            signedByGoogle: Self.isGoogleSigned(process.processIdentifier))
    }

    func snapshot() throws -> Snapshot {
        try checkAlive()
        count = 0
        complete = true
        deadline = ProcessInfo.processInfo.systemUptime
            + Self.snapshotSeconds
        guard let list = copy(root, kAXWindowsAttribute) as? [AXUIElement]
        else {
            throw Failure(.uiUnreadable, "Gemini exposes no window list; "
                + "the screen may be locked")
        }
        let windows = list.map { read($0, depth: 0) }
        let main = element(copy(root, kAXMainWindowAttribute)).map(id)
        var menu: Node?
        if let bar = element(copy(root, kAXMenuBarAttribute)) {
            menu = read(bar, depth: 0, skippingFirstChild: true)
        }
        return Snapshot(
            app: info, windows: windows, menuBar: menu,
            mainWindowID: main, complete: complete)
    }

    func press(_ node: Node) throws {
        let target = try current(node)
        guard node.enabled else {
            throw Failure(.uiUnreadable, "the control is disabled")
        }
        try check(AXUIElementPerformAction(
            target, kAXPressAction as CFString), "press")
    }

    func setText(_ node: Node, _ text: String) throws {
        let target = try current(node)
        try check(AXUIElementSetAttributeValue(
            target, kAXValueAttribute as CFString, text as CFString),
            "set text")
    }

    func dismiss(_ node: Node) throws {
        try check(AXUIElementPerformAction(
            current(node), kAXCancelAction as CFString), "cancel")
    }

    /// Refuses if the element changed since the snapshot was taken, which
    /// also keeps text typed by the user in between from being replaced.
    private func current(_ node: Node) throws -> AXUIElement {
        try checkAlive()
        guard elements.indices.contains(node.id) else {
            throw Failure(.uiUnreadable, "unknown element")
        }
        let target = elements[node.id]
        guard string(copy(target, kAXRoleAttribute)) == node.role,
              string(copy(target, kAXTitleAttribute)) == node.title,
              string(copy(target, kAXDescriptionAttribute)) == node.detail,
              string(copy(target, kAXValueAttribute)) == node.value
        else {
            throw Failure(.uiUnreadable, "the element changed before use")
        }
        return target
    }

    private func checkAlive() throws {
        guard !process.isTerminated else {
            throw Failure(.appUnavailable, "Gemini quit or restarted")
        }
    }

    private func read(
        _ element: AXUIElement, depth: Int, skippingFirstChild: Bool = false
    ) -> Node {
        count += 1
        let names = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
            kAXDescriptionAttribute, kAXValueAttribute,
            kAXPlaceholderValueAttribute, kAXIdentifierAttribute,
            kAXEnabledAttribute, kAXSelectedAttribute,
            kAXMenuItemMarkCharAttribute, kAXChildrenAttribute,
        ]
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element, names as CFArray, [], &result)
        let values = result as? [AnyObject] ?? []
        guard status == .success, values.count == names.count else {
            complete = false
            return Node(id: id(element), role: "", enabled: false)
        }
        for value in values where isReadError(value) { complete = false }

        let role = string(values[0])
        let field = ["AXTextArea", "AXTextField"].contains(role)
        let toggle = ["AXRadioButton", "AXCheckBox", "AXTab"].contains(role)
        var settable: DarwinBoolean = false
        if field {
            AXUIElementIsAttributeSettable(
                element, kAXValueAttribute as CFString, &settable)
        }
        var children = values[10] as? [AXUIElement] ?? []
        // The first menu is the system Apple menu, not part of the app.
        if skippingFirstChild { children = Array(children.dropFirst()) }
        var nodes: [Node] = []
        for child in children {
            guard count < Self.maxNodes, depth < Self.maxDepth,
                  ProcessInfo.processInfo.systemUptime < deadline
            else {
                complete = false
                break
            }
            nodes.append(read(child, depth: depth + 1))
        }
        let on = toggle && (values[4] as? NSNumber)?.intValue == 1
        return Node(
            id: id(element), role: role, subrole: string(values[1]),
            title: string(values[2]), detail: string(values[3]),
            value: string(values[4]), placeholder: string(values[5]),
            identifier: string(values[6]),
            enabled: (values[7] as? NSNumber)?.boolValue ?? false,
            selected: on || (values[8] as? NSNumber)?.boolValue == true
                || !string(values[9]).isEmpty,
            editable: settable.boolValue, children: nodes)
    }

    private func id(_ element: AXUIElement) -> Int {
        let key = Key(element: element)
        if let known = ids[key] { return known }
        ids[key] = elements.count
        elements.append(element)
        return elements.count - 1
    }

    private func copy(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(
            element, name as CFString, &value)
        return status == .success ? value : nil
    }

    private func element(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private func string(_ value: AnyObject?) -> String {
        if let text = value as? String {
            return String(text.prefix(Self.maxText))
        }
        if let text = value as? NSAttributedString {
            return String(text.string.prefix(Self.maxText))
        }
        return (value as? NSNumber)?.stringValue ?? ""
    }

    /// Missing attributes are normal; timeouts and dead elements are not.
    private func isReadError(_ value: AnyObject) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let wrapped = value as! AXValue
        var error = AXError.success
        guard AXValueGetType(wrapped) == .axError,
              AXValueGetValue(wrapped, .axError, &error)
        else { return false }
        return [.cannotComplete, .invalidUIElement, .apiDisabled]
            .contains(error)
    }

    private func check(_ status: AXError, _ action: String) throws {
        guard status == .success else {
            throw Failure(.uiUnreadable, "could not \(action), "
                + "accessibility error \(status.rawValue)")
        }
    }

    private static func isGoogleSigned(_ pid: pid_t) -> Bool {
        let rule = "anchor apple generic and identifier "
            + "\"\(Flow.bundleID)\" and certificate leaf[subject.OU] = "
            + "\"EQHXZ8M8AV\""
        var code: SecCode?
        var requirement: SecRequirement?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(
            nil, attributes, [], &code) == errSecSuccess,
            SecRequirementCreateWithString(
                rule as CFString, [], &requirement) == errSecSuccess,
            let code, let requirement
        else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
