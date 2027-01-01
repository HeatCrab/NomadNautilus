import Foundation
@testable import GeminiReviewCore

final class FakeClock: Clock {
    var now: TimeInterval = 0
    /// 2027-01-01T00:00:00Z at the start of each test.
    var date: Date { Date(timeIntervalSince1970: 1_798_761_600 + now) }
    var onSleep: () -> Void = {}
    func sleep(_ seconds: TimeInterval) {
        now += seconds
        onSleep()
    }
}

/// Invented layout: it tests the logic, not the real app's tree.
final class FakeApp: UIDriver {
    enum OnSend { case shows, showsButErrors, nothing, errors }

    var info = AppInfo(
        bundleID: Flow.bundleID, version: Flow.knownVersion,
        signedByGoogle: true)
    var chinese = false
    var task = true
    var models = ["Neon"]
    var model = "Neon"
    var level = "High"
    var levelOnlyInMenu = false
    /// Level in the model selector, as in "Neon High, Choose model".
    var combinedLevel: String?
    var selectorValue = ""
    /// Roles and labels that a live doctor run reported for zh-Hant Task
    /// mode, without any level control.
    var nativeTask = false
    /// Layout that a live run reported after the first Task message.
    var ongoing = false
    var inputName: String?
    var headingRole = "AXHeading"
    var chipInComposerArea = true
    var chatInMenu = false
    var mainWindow: Int? = 1000
    /// Name of an extra button next to the message field.
    var extraButton: String?
    var menuOpen = false
    var folder: String?
    var sidebar: [String] = []
    var messages: [String] = []
    var replyText: String?
    var draft = ""
    var busy = false
    var permission = false
    var sheet = false
    var complete = true
    var windowCount = 1
    var onSend = OnSend.shows
    var acceptsText = true
    /// Runs when the message field is filled, to model races.
    var onText: () -> Void = {}

    private(set) var sends = 0
    private(set) var texts = 0
    private(set) var presses: [Int] = []

    private func say(_ english: String, _ zh: String) -> String {
        chinese ? zh : english
    }

    func snapshot() throws -> Snapshot {
        Snapshot(
            app: info, windows: (0..<windowCount).map(window),
            menuBar: menus, mainWindowID: mainWindow, complete: complete)
    }

    private func ongoingWindow() -> Node {
        func button(_ id: Int, _ name: String, _ on: Bool = true) -> Node {
            Node(id: id, role: "AXButton", detail: name, enabled: on)
        }
        let input = Node(
            id: 1010, role: "AXTextArea",
            detail: inputName ?? say("What’s next?", "接下來要做什麼？"),
            value: draft, enabled: false, editable: true)
        var area = [
            Node(id: 1041, role: "AXScrollArea", children: [input]),
            button(1042, say("Attach", "附加")),
            button(1043, say("Remove", "移除")),
            button(1011, model + (combinedLevel.map { " " + $0 } ?? "")
                + say(", Choose model", "，選取模型")),
            button(1012, say("Send", "傳送"), !draft.isEmpty),
        ]
        if busy { area.append(button(1017, say("Stop", "停止回覆"))) }
        if let extraButton { area.append(button(1019, extraButton)) }
        var rows = messages.enumerated().map {
            Node(id: 1100 + $0.offset, role: headingRole, detail: $0.element)
        }
        if let replyText {
            rows.append(Node(id: 1090, role: "AXHeading", detail: replyText))
        }
        if let folder {
            let chip = button(1016, folder)
            if chipInComposerArea { area.append(chip) } else {
                rows.append(chip)
            }
        }
        area.append(Node(id: 1040, role: "AXScrollArea", children: rows))
        return Node(id: 1000, role: "AXWindow", children: [
            Node(id: 1005, role: "AXGroup", subrole: "AXHostingView",
                 children: area),
        ])
    }

    private func window(_ index: Int) -> Node {
        if ongoing { return ongoingWindow() }
        let base = 1000 * (index + 1)
        func id(_ offset: Int) -> Int { base + offset }

        var bar: [Node] = [
            Node(id: id(10), role: "AXTextArea",
                 detail: nativeTask ? "指派任務" : "", value: draft,
                 enabled: !nativeTask, editable: true),
            Node(id: id(11), role: "AXButton",
                 detail: model + (combinedLevel.map { " " + $0 } ?? "")
                     + say(", Choose model", "，選取模型"),
                 value: selectorValue),
            Node(id: id(12), role: "AXButton", detail: say("Send", "傳送"),
                 enabled: !draft.isEmpty),
        ]
        let levelName = level == "High" ? say("High", "高") : level
        let levelNode = Node(
            id: id(13), role: "AXPopUpButton",
            title: say("Thinking level", "思考程度"), value: levelName)
        if !levelOnlyInMenu, !nativeTask { bar.append(levelNode) }
        if let extraButton {
            bar.append(Node(
                id: id(19), role: "AXButton", detail: extraButton))
        }
        if menuOpen, !nativeTask {
            bar.append(Node(
                id: id(14), role: "AXMenu", children: [
                    Node(id: id(15), role: "AXMenuItem", title: model,
                         selected: true),
                    levelNode,
                ]))
        }
        if let folder {
            bar.append(Node(
                id: id(16), role: "AXButton",
                title: nativeTask ? "" : folder,
                detail: nativeTask ? folder : ""))
        }
        if busy {
            bar.append(Node(
                id: id(17), role: "AXButton", title: say("Stop", "停止")))
        }
        if permission {
            bar.append(Node(
                id: id(18), role: "AXButton", title: say("Allow", "允許")))
        }
        var chat = messages.enumerated().map {
            Node(id: id(100 + $0.offset), role: "AXStaticText",
                 value: $0.element)
        }
        if let replyText {
            chat.append(Node(
                id: id(90), role: "AXStaticText", value: replyText))
        }
        let list = sidebar.enumerated().map {
            Node(id: id(200 + $0.offset), role: "AXRow", children: [
                Node(id: id(300 + $0.offset), role: "AXStaticText",
                     value: $0.element),
            ])
        }
        var children = [
            Node(id: id(1), role: "AXRadioButton", title: say("Chat", "對話"),
                 selected: !task),
            Node(id: id(2), role: nativeTask ? "AXButton" : "AXRadioButton",
                 title: nativeTask ? "" : say("Task", "任務"),
                 detail: nativeTask ? "任務" : "", selected: task),
            Node(id: id(3), role: "AXSplitGroup", children: [
                Node(id: id(4), role: "AXOutline", children: list),
                Node(id: id(5), role: "AXGroup", children: [
                    Node(id: id(6), role: "AXList", children: chat),
                    Node(id: id(7), role: "AXGroup", children: bar),
                ]),
            ]),
        ]
        if sheet { children.append(Node(id: id(8), role: "AXSheet")) }
        return Node(id: base, role: "AXWindow", children: children)
    }

    private var menus: Node {
        Node(id: 1, role: "AXMenuBar", children: [
            Node(id: 2, role: "AXMenuItem",
                 title: say("Switch to Task", "切換至任務"),
                 selected: task && !ongoing),
            Node(id: 4, role: "AXMenuItem",
                 title: say("Switch to Chat", "切換至對話"),
                 selected: chatInMenu),
            Node(id: 3, role: "AXMenuItem",
                 title: say("Next Model", "下一個模型")),
        ])
    }

    func press(_ node: Node) throws {
        presses.append(node.id)
        switch node.id {
        case 2: task = true
        case 3:
            let next = (models.firstIndex(of: model) ?? -1) + 1
            model = models[next % models.count]
        case _ where node.id % 1000 == 11: menuOpen.toggle()
        case _ where node.id % 1000 == 12: try sendPressed()
        default: break
        }
    }

    private func sendPressed() throws {
        sends += 1
        if onSend == .shows || onSend == .showsButErrors {
            messages.append(draft)
            draft = ""
        }
        if onSend == .errors || onSend == .showsButErrors {
            throw Failure(.uiUnreadable, "timed out")
        }
    }

    func setText(_ node: Node, _ text: String) throws {
        texts += 1
        if acceptsText { draft = text }
        if !text.isEmpty { onText() }
    }

    func dismiss(_ node: Node) throws { menuOpen = false }
}
