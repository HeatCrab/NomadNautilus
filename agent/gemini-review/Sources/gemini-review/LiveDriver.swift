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

    func pressCommand(_ node: Node) throws {
        let target = try current(node)
        var value: AnyObject?
        let enabled = AXUIElementCopyAttributeValue(
            target, kAXEnabledAttribute as CFString, &value)
        var actions: CFArray?
        AXUIElementCopyActionNames(target, &actions)
        guard [.attributeUnsupported, .noValue].contains(enabled),
              actions as? [String] == [kAXPressAction]
        else {
            throw Failure(.uiUnreadable, "the command is not as expected")
        }
        try check(AXUIElementPerformAction(
            target, kAXPressAction as CFString), "press")
    }

    func open(_ field: Node) throws {
        let target = try current(field)
        try checkPath(target, field)
        let status = AXUIElementPerformAction(target, "AXOpen" as CFString)
        // The picker reports this error although it opens the folder.
        if status != .attributeUnsupported { try check(status, "open") }
    }

    func selectRow(_ row: Node, in list: Node) throws {
        let outline = try current(list)
        let target = try current(row)
        guard let field = row.children.first else {
            throw Failure(.uiUnreadable, "the row has no name")
        }
        try checkPath(current(field), field)
        try check(AXUIElementSetAttributeValue(
            outline, kAXSelectedRowsAttribute as CFString,
            [target] as CFArray), "select the row")
    }

    /// Rows are reused while a list scrolls or reloads.
    private func checkPath(_ target: AXUIElement, _ field: Node) throws {
        guard !field.path.isEmpty,
              Self.filePath(copy(target, kAXURLAttribute)) == field.path
        else { throw Failure(.uiUnreadable, "the row changed before use") }
    }

    func isOwnPanel(_ window: Node) -> Bool {
        var pid: pid_t = 0
        guard let target = try? current(window),
              AXUIElementGetPid(target, &pid) == .success
        else { return false }
        let modal = copy(target, kAXModalAttribute) as? NSNumber
        return pid == process.processIdentifier && modal?.boolValue == false
    }

    /// Without a run loop, a kept NSRunningApplication can be out of date,
    /// so this looks it up again and also asks the app itself.
    func isFrontmost() -> Bool {
        let now = NSRunningApplication(
            processIdentifier: process.processIdentifier)
        let front = copy(root, kAXFrontmostAttribute) as? NSNumber
        return now?.isActive == true && front?.boolValue == true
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
        _ element: AXUIElement, depth: Int, skippingFirstChild: Bool = false,
        inPicker: Bool = false
    ) -> Node {
        var (node, children) = attributes(element)
        if inPicker, node.role == "AXOutline" {
            // The other outline is the sidebar, which proves nothing.
            return node.identifier == PickerID.list
                ? readList(element, node) : node
        }
        let inPicker = inPicker
            || (depth == 0 && node.identifier == PickerID.window)
        // The first menu is the system Apple menu, not part of the app.
        if skippingFirstChild { children = Array(children.dropFirst()) }
        for child in children {
            guard hasBudget, depth < Self.maxDepth else {
                complete = false
                break
            }
            node.children.append(
                read(child, depth: depth + 1, inPicker: inPicker))
        }
        return node
    }

    private var hasBudget: Bool {
        count < Self.maxNodes
            && ProcessInfo.processInfo.systemUptime < deadline
    }

    /// Reads only the name field of each row. The other columns would
    /// multiply the time for a long list.
    private func readList(_ element: AXUIElement, _ list: Node) -> Node {
        var list = list
        guard let rows = inspect(element, kAXRowsAttribute) as? [AXUIElement]
        else {
            complete = false
            return list
        }
        let chosen = inspect(element, kAXSelectedRowsAttribute)
            as? [AXUIElement] ?? []
        let selected = Set(chosen.map(id))
        for element in rows {
            guard hasBudget else {
                complete = false
                break
            }
            var (row, cells) = attributes(element)
            // Both ways to report a selection must agree.
            if row.selected != selected.contains(row.id) { complete = false }
            row.children = nameField(cells).map { [$0] } ?? []
            list.children.append(row)
        }
        if !selected.isSubset(of: list.children.map(\.id)) {
            complete = false
        }
        return list
    }

    private func nameField(_ cells: [AXUIElement]) -> Node? {
        for cell in cells {
            let fields = inspect(cell, kAXChildrenAttribute)
                as? [AXUIElement] ?? []
            for field in fields {
                let node = attributes(field, withPath: true).node
                if node.role == "AXTextField", !node.path.isEmpty {
                    return node
                }
            }
        }
        return nil
    }

    /// One call for everything except the children's own attributes.
    private func attributes(
        _ element: AXUIElement, withPath: Bool = false
    ) -> (node: Node, children: [AXUIElement]) {
        count += 1
        var names = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
            kAXDescriptionAttribute, kAXValueAttribute,
            kAXPlaceholderValueAttribute, kAXIdentifierAttribute,
            kAXEnabledAttribute, kAXSelectedAttribute,
            kAXMenuItemMarkCharAttribute, kAXChildrenAttribute,
        ]
        if withPath { names.append(kAXURLAttribute) }
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element, names as CFArray, [], &result)
        let values = result as? [AnyObject] ?? []
        guard status == .success, values.count == names.count else {
            complete = false
            return (Node(id: id(element), role: "", enabled: false), [])
        }
        for value in values where isReadError(value) { complete = false }

        let role = string(values[0])
        let field = ["AXTextArea", "AXTextField"].contains(role)
        let toggle = ["AXRadioButton", "AXCheckBox", "AXTab"].contains(role)
        var settable: DarwinBoolean = false
        if field, !withPath {
            AXUIElementIsAttributeSettable(
                element, kAXValueAttribute as CFString, &settable)
        }
        let on = toggle && (values[4] as? NSNumber)?.intValue == 1
        let node = Node(
            id: id(element), role: role, subrole: string(values[1]),
            title: string(values[2]), detail: string(values[3]),
            value: string(values[4]), placeholder: string(values[5]),
            identifier: string(values[6]),
            enabled: (values[7] as? NSNumber)?.boolValue ?? false,
            selected: on || (values[8] as? NSNumber)?.boolValue == true
                || !string(values[9]).isEmpty,
            editable: settable.boolValue,
            path: withPath ? Self.filePath(values[11]) : "")
        return (node, values[10] as? [AXUIElement] ?? [])
    }

    private static func filePath(_ value: AnyObject?) -> String {
        guard let url = value as? URL, url.isFileURL else { return "" }
        return (url as NSURL).filePathURL?.path ?? url.path
    }

    /// Like `copy`, but a failed read makes the snapshot incomplete.
    private func inspect(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(
            element, name as CFString, &value)
        if [.cannotComplete, .invalidUIElement, .apiDisabled]
            .contains(status) { complete = false }
        return status == .success ? value : nil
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
