import Foundation

/// One accessibility element, copied at a single moment.
public struct Node {
    /// Stable for the same element across snapshots of one driver.
    public var id: Int
    public var role: String
    public var subrole: String
    public var title: String
    public var detail: String
    public var value: String
    public var placeholder: String
    public var identifier: String
    public var enabled: Bool
    public var selected: Bool
    public var editable: Bool
    /// File path the element reports. Read only for rows of a folder picker.
    public var path: String
    public var children: [Node]

    public init(
        id: Int, role: String, subrole: String = "", title: String = "",
        detail: String = "", value: String = "", placeholder: String = "",
        identifier: String = "", enabled: Bool = true,
        selected: Bool = false, editable: Bool = false,
        path: String = "", children: [Node] = []
    ) {
        self.path = path
        self.id = id
        self.role = role
        self.subrole = subrole
        self.title = title
        self.detail = detail
        self.value = value
        self.placeholder = placeholder
        self.identifier = identifier
        self.enabled = enabled
        self.selected = selected
        self.editable = editable
        self.children = children
    }

    public var names: [String] { [title, detail].filter { !$0.isEmpty } }

    /// Visits descendants depth first with their ancestors, root first.
    func walk(
        skipping roles: Set<String> = [], path: [Node] = [],
        _ visit: (Node, [Node]) -> Void
    ) {
        visit(self, path)
        for child in children where !roles.contains(child.role) {
            child.walk(skipping: roles, path: path + [self], visit)
        }
    }

    func all(_ matches: (Node) -> Bool) -> [Node] {
        var found: [Node] = []
        walk { node, _ in if matches(node) { found.append(node) } }
        return found
    }
}

public struct AppInfo {
    public var bundleID: String
    public var version: String
    public var signedByGoogle: Bool

    public init(bundleID: String, version: String, signedByGoogle: Bool) {
        self.bundleID = bundleID
        self.version = version
        self.signedByGoogle = signedByGoogle
    }
}

public struct Snapshot {
    public var app: AppInfo
    public var windows: [Node]
    public var menuBar: Node?
    public var mainWindowID: Int?
    /// False if any limit or read error left part of the tree unseen.
    public var complete: Bool

    public init(
        app: AppInfo, windows: [Node], menuBar: Node?,
        mainWindowID: Int?, complete: Bool
    ) {
        self.app = app
        self.windows = windows
        self.menuBar = menuBar
        self.mainWindowID = mainWindowID
        self.complete = complete
    }
}

/// Nodes passed back must come from a snapshot. Implementations must refuse
/// to act if the live element no longer matches the node.
public protocol UIDriver {
    func snapshot() throws -> Snapshot
    func press(_ node: Node) throws
    func setText(_ node: Node, _ text: String) throws
    func dismiss(_ node: Node) throws
    /// Presses an item that does not say whether it is enabled and that
    /// offers no other action.
    func pressCommand(_ node: Node) throws
    /// Opens a listed folder, given the field that reports its path.
    func open(_ field: Node) throws
    func selectRow(_ row: Node, in list: Node) throws
    /// True if the window belongs to the app's process and is not modal.
    func isOwnPanel(_ window: Node) -> Bool
    func isFrontmost() -> Bool
}

public protocol Clock {
    /// For durations.
    var now: TimeInterval { get }
    /// For comparison with quota reset times.
    var date: Date { get }
    func sleep(_ seconds: TimeInterval)
}

public struct SystemClock: Clock {
    public init() {}
    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    public var date: Date { Date() }
    public func sleep(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}

public struct Failure: Error, CustomStringConvertible {
    public enum Code: String {
        case usage, io, locked, state
        case accessibilityDenied = "accessibility-denied"
        case appUnavailable = "app-unavailable"
        case appIdentity = "app-identity"
        case appVersion = "app-version"
        case uiUnreadable = "ui-unreadable"
        case noTarget = "no-target"
        case ambiguousTarget = "ambiguous-target"
        case needsUser = "needs-user"
        case busy
        case notFresh = "not-fresh"
        case foreignReview = "foreign-review"
        case draftPresent = "draft-present"
        case mode, model, thinking
        case textNotAccepted = "text-not-accepted"
        case sendUncertain = "send-uncertain"
        case picker
        case pathUnproven = "path-unproven"
        case connectUncertain = "connect-uncertain"
        case timeout
        case invalidResult = "invalid-result"
        case snapshotRejected = "snapshot-rejected"
        case useAgy = "use-agy"
        case quotaUnknown = "quota-unknown"
    }

    public let code: Code
    public let message: String
    /// Set for a failure in a native Neon trial.
    var trial = false

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code.rawValue): \(message)" }

    public var exitCode: Int32 {
        switch code {
        case .usage: return 2
        case .accessibilityDenied, .appUnavailable, .appIdentity,
             .appVersion: return 3
        case .sendUncertain, .connectUncertain: return 5
        case .needsUser: return 6
        case .timeout: return 7
        case .invalidResult: return 8
        case .useAgy: return 9
        case .quotaUnknown: return 10
        case .io, .locked, .state, .snapshotRejected: return 1
        default: return 4
        }
    }
}
