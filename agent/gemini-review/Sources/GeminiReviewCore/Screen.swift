import Foundation

/// Reads facts from one window. Chat text is untrusted, so mode, model and
/// thinking level are read only from control roles, never from static text.
struct Screen {
    enum Mode: String { case task, chat, unknown }

    let window: Node
    let composer: Node
    /// Content area holding the composer, without the sidebar.
    let pane: Node
    /// App menus describe the main window only.
    let menuBar: Node?
    private let composerPath: [Node]
    private let skipped: Set<String>

    private static let controls: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXRadioButton",
        "AXCheckBox", "AXMenuItem", "AXMenuBarItem", "AXTab", "AXSlider",
        "AXRadioGroup", "AXComboBox",
    ]

    init(window: Node, in snapshot: Snapshot) throws {
        var fields: [(Node, [Node])] = []
        window.walk { node, path in
            if node.editable, node.subrole != "AXSearchField" {
                fields.append((node, path))
            }
        }
        let areas = fields.filter { $0.0.role == "AXTextArea" }
        let candidates = areas.isEmpty ? fields : areas
        guard candidates.count == 1, let (composer, path) = candidates.first
        else {
            throw Failure(.noTarget, "expected one message field, found "
                + "\(candidates.count)")
        }
        self.window = window
        self.composer = composer
        composerPath = path
        menuBar = snapshot.mainWindowID == window.id ? snapshot.menuBar : nil

        let ancestors = path + [composer]
        if let split = path.lastIndex(where: { $0.role == "AXSplitGroup" }) {
            pane = ancestors[split + 1]
            skipped = ["AXOutline"]
        } else {
            // Without a split view any collection could be the chat list.
            pane = window
            skipped = ["AXOutline", "AXList", "AXTable"]
        }
    }

    var draft: String {
        let text = composer.value.trimmed
        return text == composer.placeholder.trimmed ? "" : text
    }

    var mode: Mode {
        let seen = shownModes
        return seen.count == 1 ? seen.first! : .unknown
    }

    /// An ongoing Task conversation shows no mode selector. This accepts it
    /// only if nothing shows a mode, and the message field, folder, model
    /// and our earlier request are all where the app puts them in Task mode.
    func isOngoingTask(
        folder: String, requestStart: String, token: String
    ) -> Bool {
        let modes = Vocabulary.task + Vocabulary.chat
        guard menuBar != nil, shownModes.isEmpty,
              pane.all({ node in
                  Self.controls.contains(node.role)
                      && Self.texts(node).contains {
                          Vocabulary.has(modes, $0)
                      }
              }).isEmpty,
              composer.names.contains(where: {
                  Vocabulary.has(Vocabulary.ongoingTask, $0)
              }),
              composerPath.count >= 2,
              let scroll = composerPath.last, scroll.role == "AXScrollArea"
        else { return false }

        let area = composerPath[composerPath.count - 2]
        let chips = area.children.filter {
            $0.role == "AXButton" && $0.names.contains(folder)
        }
        guard area.role == "AXGroup", chips.count == 1,
              let selector = modelSelector,
              area.children.contains(where: { $0.id == selector.id })
        else { return false }

        // A reply can quote the token in a heading of its own.
        var found = false
        visitPane { node, path in
            if node.role == "AXHeading",
               path.contains(where: {
                   $0.role == "AXScrollArea" && $0.id != scroll.id
               }),
               node.names.contains(where: {
                   $0.trimmed.hasPrefix(requestStart) && $0.contains(token)
               }) { found = true }
        }
        return found
    }

    private var shownModes: Set<Mode> {
        var seen: Set<Mode> = []
        // A chat in a list can itself be titled "Task".
        window.walk(skipping: ["AXOutline", "AXList", "AXTable"]) { node, _ in
            let current = ["AXPopUpButton", "AXMenuButton"]
                .contains(node.role)
            guard Self.controls.contains(node.role),
                  node.selected || current else { return }
            let texts = current ? [node.value] : node.names
            if texts.contains(where: { Vocabulary.has(Vocabulary.task, $0) }) {
                seen.insert(.task)
            }
            if texts.contains(where: { Vocabulary.has(Vocabulary.chat, $0) }) {
                seen.insert(.chat)
            }
        }
        if menuItem(Vocabulary.switchToTask)?.selected == true {
            seen.insert(.task)
        }
        if menuItem(Vocabulary.switchToChat)?.selected == true {
            seen.insert(.chat)
        }
        return seen
    }

    var modelSelector: Node? {
        let found = pane.all { node in
            Self.controls.contains(node.role) && node.names.contains {
                Vocabulary.remainder($0, around: Vocabulary.chooseModel)
                    != nil
            }
        }
        return found.count == 1 ? found[0] : nil
    }

    /// Everything the selector says. It may combine both facts, as in
    /// "Neon High, Choose model".
    private var selection: (models: [String], levels: [String]) {
        var models: [String] = []
        var levels: [String] = []
        guard let node = modelSelector else { return (models, levels) }
        for text in node.names + [node.value] {
            let name = Vocabulary.remainder(
                text, around: Vocabulary.chooseModel) ?? text.trimmed
            if name.isEmpty || Double(name) != nil { continue }
            let (model, level) = Vocabulary.split(name)
            models.append(model)
            if let level { levels.append(level) }
        }
        return (models, levels)
    }

    /// Nil if no model is shown or the selector's texts disagree.
    var model: String? {
        let models = selection.models
        return Set(models.map { $0.lowercased() }).count == 1
            ? models[0] : nil
    }

    var thinkingControls: [(node: Node, parent: Node?)] {
        var found: [(Node, Node?)] = []
        for root in [window, menuBar].compactMap({ $0 }) {
            root.walk { node, path in
                let header = node.role == "AXStaticText" && path.contains {
                    ["AXPopover", "AXMenu"].contains($0.role)
                }
                guard header || Self.controls.contains(node.role) else {
                    return
                }
                let texts = header ? node.names + [node.value] : node.names
                if texts.contains(where: {
                    Vocabulary.remainder($0, around: Vocabulary.thinking)
                        != nil
                }) { found.append((node, path.last)) }
            }
        }
        return found
    }

    /// Nil if no level is visible; throws if any two sources disagree.
    func thinkingLevel() throws -> String? {
        var levels = selection.levels
        for (node, parent) in thinkingControls {
            let header = node.role == "AXStaticText"
            var found = (node.names + [node.value]).compactMap {
                Vocabulary.remainder($0, around: Vocabulary.thinking)
            }.filter { !$0.isEmpty }
            if !header, !node.value.isEmpty, Double(node.value) == nil,
               Vocabulary.remainder(
                   node.value, around: Vocabulary.thinking) == nil {
                found.append(node.value.trimmed)
            }
            if found.isEmpty {
                let scope = header ? parent ?? node : node
                for item in scope.all({ $0.selected && $0.id != node.id }) {
                    let known = item.names.filter(Vocabulary.isLevel)
                    // A header's siblings can include the selected model.
                    let isModel = header && item.names.contains {
                        Vocabulary.split($0).model.lowercased()
                            == model?.lowercased()
                    }
                    if !known.isEmpty {
                        found += known
                    } else if !isModel {
                        // Keep unknown choices: they must cause a refusal.
                        found += item.names
                    }
                }
            }
            levels += found
        }
        guard let first = levels.first else { return nil }
        guard levels.allSatisfy({ Vocabulary.sameLevel($0, first) }) else {
            throw Failure(.thinking, "conflicting thinking levels: "
                + levels.joined(separator: ", "))
        }
        return first
    }

    /// True only if no control hints at a level, not even an unreadable one.
    var hasNoThinkingHint: Bool {
        guard selection.levels.isEmpty, thinkingControls.isEmpty else {
            return false
        }
        return pane.all { node in
            Self.controls.contains(node.role) && Self.texts(node).contains {
                text in Vocabulary.isLevel(text)
                    || Vocabulary.thinking.contains {
                        text.localizedCaseInsensitiveContains($0)
                    }
            }
        }.isEmpty
    }

    func thinkingOption(_ level: String) -> Node? {
        for (node, parent) in thinkingControls {
            for scope in [node, parent].compactMap({ $0 }) {
                let found = scope.all { option in
                    Self.controls.contains(option.role) && option.enabled
                        && option.names.contains {
                            Vocabulary.sameLevel($0, level)
                        }
                }
                if found.count == 1 { return found[0] }
            }
        }
        return nil
    }

    /// Smallest container of both the message field and the model selector.
    var composerArea: Node? {
        guard let selector = modelSelector else { return nil }
        let area = composerPath.last {
            !$0.all { $0.id == selector.id }.isEmpty
        }
        return area?.id == window.id ? nil : area
    }

    var popup: Node? {
        window.all { ["AXPopover", "AXMenu"].contains($0.role) }.first
    }

    func button(_ labels: [String]) -> Node? {
        let found = buttons(labels)
        return found.count == 1 ? found[0] : nil
    }

    var busy: Bool { !buttons(Vocabulary.stop).isEmpty }

    /// Heuristic: no reply controls and no more text than a welcome page.
    var looksFresh: Bool {
        var length = 0
        visitPane { node, _ in
            if node.role == "AXStaticText" {
                length += max(node.value.count, node.title.count)
            }
        }
        return buttons(Vocabulary.replyActions).isEmpty && length <= 600
    }

    /// The folder chip may be a button, so any role except the composer.
    func showsFolder(_ name: String) -> Bool {
        var found = false
        visitPane { node, _ in
            if Self.texts(node).contains(where: { $0.contains(name) }) {
                found = true
            }
        }
        return found
    }

    /// Ignores buttons and links: those can be titles of other chats.
    func showsMessage(_ token: String) -> Bool {
        var found = false
        visitPane { node, path in
            let linked = (path + [node]).contains {
                ["AXButton", "AXLink", "AXMenuItem"].contains($0.role)
            }
            if !linked,
               Self.texts(node).contains(where: { $0.contains(token) }) {
                found = true
            }
        }
        return found
    }

    /// Review folder names shown in the pane, ours or from another review.
    var reviewIDs: Set<String> {
        var found: Set<String> = []
        visitPane { node, _ in
            for text in Self.texts(node) {
                var rest = text[...]
                while let range = rest.range(
                    of: "gr-[0-9a-f]{10}", options: .regularExpression
                ) {
                    found.insert(String(rest[range]))
                    rest = rest[range.upperBound...]
                }
            }
        }
        return found
    }

    func menuItem(_ labels: [String]) -> Node? {
        let found = menuBar?.all { node in
            node.role == "AXMenuItem"
                && node.names.contains { Vocabulary.has(labels, $0) }
        } ?? []
        return found.count == 1 ? found[0] : nil
    }

    static func asksPermission(_ window: Node) -> Bool {
        !window.all { node in
            node.role == "AXButton" && node.names.contains {
                Vocabulary.has(Vocabulary.permission, $0)
            }
        }.isEmpty
    }

    static func isDialog(_ window: Node) -> Bool {
        ["AXDialog", "AXSystemDialog"].contains(window.subrole)
            || !window.all { $0.role == "AXSheet" }.isEmpty
    }

    private func buttons(_ labels: [String]) -> [Node] {
        pane.all { node in
            node.role == "AXButton"
                && node.names.contains { Vocabulary.has(labels, $0) }
        }
    }

    private func visitPane(_ visit: (Node, [Node]) -> Void) {
        pane.walk(skipping: skipped) { node, path in
            // The window title can be a chat title, not proof of content.
            if node.id != composer.id, node.id != window.id,
               !path.contains(where: { $0.id == composer.id }) {
                visit(node, path)
            }
        }
    }

    private static func texts(_ node: Node) -> [String] {
        node.names + [node.value]
    }
}
