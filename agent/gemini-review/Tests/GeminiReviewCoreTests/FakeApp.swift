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

    // Folder button, menu and picker, as a live zh-Hant run reported them.
    enum OnSelect { case connects, nothing, otherSheet, asks }
    static let somewhere = "/private/var/private-place"

    var folderButton = false
    var folderMenuOpen = false
    /// Lists recent folders with paths, as seen live with the workspace.
    var listsWorkspace = false
    var menuOpens = true
    var menuCloses = true
    var frontmost = true
    /// Name of the microphone button. If set, the message area has all the
    /// buttons of a live run, where Send replaces this one.
    var microphone: String?
    /// Puts the message field in a scroll area of its own that repeats the
    /// field's text, as in a live run. Then `editArea` changes the area
    /// around it, whose first child is that scroll area.
    var mirrorsDraft = false
    var editArea: (inout Node) -> Void = { _ in }
    /// Changes the open folder menu.
    var editMenu: (inout Node) -> Void = { _ in }
    var auxiliaryWindow = false
    var opensPicker = true
    var pickerOpen = false
    var pickerIsMain = true
    var ownPanel = true
    /// The folder whose contents the picker lists.
    var shown = Picker.base
    /// The listing holds the next folder on the way to this one.
    var target = ""
    var unlisted = false
    var locationOpen = false
    var baseIsParent = true
    var opensFolders = true
    /// Where opening a folder leads, if not into it.
    var opensInstead: String?
    /// What gets selected, if not the requested row.
    var selectsInstead: [String]?
    var selected: [String] = []
    /// Changes the finished picker.
    var editPicker: (inout Node) -> Void = { _ in }
    var onSelect = OnSelect.connects
    /// The request that a live run showed after the selection.
    var folderRequest = false
    var cancelWorks = true
    private var rowIDs: [String: Int] = [:]

    private(set) var commands: [Int] = []
    private(set) var opened: [String] = []
    private(set) var selectedFolders: [[String]] = []

    private(set) var sends = 0
    private(set) var texts = 0
    private(set) var presses: [Int] = []

    private func say(_ english: String, _ zh: String) -> String {
        chinese ? zh : english
    }

    func snapshot() throws -> Snapshot {
        var windows = (0..<windowCount).map(window)
        if auxiliaryWindow {
            windows.append(Node(
                id: 9000, role: "AXWindow", subrole: "AXStandardWindow",
                children: [
                    Node(id: 9001, role: "AXTextArea", editable: true),
                ]))
        }
        if pickerOpen { windows.append(picker) }
        return Snapshot(
            app: info, windows: windows, menuBar: menus,
            mainWindowID: pickerOpen && pickerIsMain ? 5000 : mainWindow,
            complete: complete)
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

    private func row(_ path: String) -> Node {
        let id = rowIDs[path] ?? 6000 + 20 * rowIDs.count
        rowIDs[path] = id
        return Node(
            id: id, role: "AXRow", selected: selected.contains(path),
            children: [
                Node(id: id + 1, role: "AXTextField", value: "private name",
                     path: path),
            ])
    }

    /// Everything the picker lists.
    private var listing: [String] {
        let folder = shown + "/"
        var paths = [folder + "a-private", folder + "z-private"]
        if target.hasPrefix(folder), !unlisted {
            let next = target.dropFirst(folder.count).prefix { $0 != "/" }
            paths.insert(folder + next, at: 1)
        }
        return paths
    }

    private var picker: Node {
        func command(_ id: Int, _ title: String) -> Node {
            Node(id: id, role: "AXMenuItem", title: title,
                 identifier: title.isEmpty ? "" : "retargetFromMenuItem:")
        }
        var location = Node(
            id: 5020, role: "AXPopUpButton", value: "private name",
            identifier: "where popup")
        if locationOpen {
            var items = [command(5022, "private name")]
            if baseIsParent { items.append(command(5023, "tmp")) }
            // The last one is a recent folder that has the same name.
            items += [
                command(5024, "private"), command(5025, ""),
                command(5026, "tmp"),
            ]
            location.children = [
                Node(id: 5021, role: "AXMenu", children: items),
            ]
        }
        let sidebar = Node(
            id: 5002, role: "AXOutline", identifier: "_NS:8", children: [
                Node(id: 5003, role: "AXRow", selected: true, children: [
                    Node(id: 5004, role: "AXStaticText",
                         value: "private name"),
                ]),
            ])
        var node = Node(
            id: 5000, role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", children: [
                Node(id: 5001, role: "AXStaticText",
                     value: "選擇 Gemini 要存取的資料夾"),
                sidebar,
                Node(id: 5005, role: "AXOutline", identifier: "ListView",
                     children: listing.map(row)),
                location,
                Node(id: 5060, role: "AXButton", title: "選取資料夾",
                     identifier: "OKButton"),
                Node(id: 5061, role: "AXButton", title: "取消",
                     identifier: "CancelButton"),
            ])
        editPicker(&node)
        return node
    }

    private var folderMenu: Node {
        let name = "新增資料夾…"
        var menu = Node(id: 1021, role: "AXMenu", children: [
            Node(id: 1024, role: "AXMenuItem", title: "recent-private",
                 identifier: "performAction"),
            Node(id: 1022, role: "AXMenuItem", title: name,
                 identifier: "performAction", children: [
                     Node(id: 1025, role: "AXMenuItem", title: name,
                          detail: name, enabled: false),
                 ]),
        ])
        if listsWorkspace {
            func recent(_ id: Int, _ name: String) -> Node {
                Node(id: id, role: "AXMenuItem", title: name, detail: name,
                     value: "~/" + name, enabled: false)
            }
            menu.children[0] = Node(id: 1050, role: "AXMenuItem", children: [
                Node(id: 1051, role: "AXScrollArea", children: [
                    recent(1052, "GeminiReview"), recent(1053, "Desktop"),
                ]),
            ])
        }
        editMenu(&menu)
        return menu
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
        if folderButton {
            bar.append(Node(
                id: id(20), role: "AXButton",
                detail: folder == nil ? "資料夾" : "移除"))
        }
        if folderMenuOpen { bar.append(folderMenu) }
        if let microphone {
            bar.append(Node(id: id(42), role: "AXButton", detail: "附加"))
            bar.append(Node(
                id: id(43), role: "AXButton", detail: "分享螢幕畫面"))
            if draft.isEmpty {
                bar.removeAll { $0.id == id(12) }
                bar.append(Node(
                    id: id(44), role: "AXButton", detail: microphone))
            }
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
        if mirrorsDraft {
            bar[0] = Node(
                id: id(45), role: "AXScrollArea", value: draft,
                children: [bar[0]])
        }
        var area = Node(
            id: id(7), role: folderButton ? "AXScrollArea" : "AXGroup",
            children: bar)
        if mirrorsDraft { editArea(&area) }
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
                    area,
                ]),
            ]),
        ]
        if sheet { children.append(Node(id: id(8), role: "AXSheet")) }
        if folderRequest {
            children.append(Node(
                id: id(30), role: "AXSheet", detail: "提示", children: [
                    Node(id: id(31), role: "AXButton", detail: "取消"),
                    Node(id: id(32), role: "AXButton", detail: "允許"),
                ]))
        }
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
        case 1020:
            folderMenuOpen = menuOpens
            throw Failure(.uiUnreadable, "timed out")
        case 5020: locationOpen = true
        case 5023: (shown, locationOpen) = (Picker.base, false)
        case 5060:
            selectedFolders.append(selected)
            pickerOpen = false
            if onSelect == .connects, selected.count == 1 {
                folder = (selected[0] as NSString).lastPathComponent
            }
            sheet = onSelect == .otherSheet
            folderRequest = onSelect == .asks
        case 5061: if cancelWorks { pickerOpen = false }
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

    func dismiss(_ node: Node) throws {
        switch node.id {
        case 1021: folderMenuOpen = !menuCloses
        case 5021: locationOpen = false
        default: menuOpen = false
        }
    }

    // Some real picker actions report errors although they work.

    func pressCommand(_ node: Node) throws {
        commands.append(node.id)
        if node.id == 1052 {
            folderMenuOpen = false
            if onSelect == .connects { folder = node.title }
            sheet = onSelect == .otherSheet
            folderRequest = onSelect == .asks
        } else {
            (folderMenuOpen, pickerOpen) = (false, opensPicker)
        }
        throw Failure(.uiUnreadable, "timed out")
    }

    func open(_ field: Node) throws {
        opened.append(field.path)
        if opensFolders {
            (shown, selected) = (opensInstead ?? field.path, [])
        }
        throw Failure(.uiUnreadable, "not supported")
    }

    func selectRow(_ row: Node, in list: Node) throws {
        selected = selectsInstead ?? row.children.map(\.path)
    }

    func isOwnPanel(_ window: Node) -> Bool { ownPanel }

    func isFrontmost() -> Bool { frontmost }
}
