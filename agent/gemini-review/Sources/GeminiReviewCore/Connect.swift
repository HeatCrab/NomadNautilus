import Foundation

/// Connects the prepared folder in a blank Task window. It never sends.
///
/// Several picker actions report an error although they work, so a press is
/// never repeated and only the next snapshots count.
extension Flow {
    /// `renew` asks agy again right before the selection, because
    /// navigation takes time.
    func connect(
        _ store: Store, dryRun: Bool, permit: QuotaPermit,
        renew: () throws -> QuotaPermit
    ) throws {
        try permit.check(clock.date)
        let mark = try store.checkConnectable()
        let target = mark.path
        let (start, button) = try blankTask()
        try? driver.press(button)
        let command = try addFolderCommand(start)
        try? driver.pressCommand(command)
        guard let id = poll(8, { try self.picker(start).window.id }) else {
            try checkPrompts(read())
            throw Failure(.picker, "no verified folder picker opened; if "
                + "one is open, cancel it by hand")
        }

        let select: Node
        do {
            try navigate(to: target, id, start)
            let list = try picker(start, id)
            guard let item = list.item(target) else {
                throw Failure(.pathUnproven, "the folder is not listed once")
            }
            try driver.selectRow(item.row, in: list.list)
            _ = try prove(target, id, start)
            if dryRun { return try close(id, start) }

            let fresh = try renew()
            guard try store.checkConnectable() == mark else {
                throw Failure(.state, "the folder was replaced")
            }
            let last = try prove(target, id, start)
            guard last.select.enabled else {
                throw Failure(.picker, "the select button is disabled")
            }
            try fresh.check(clock.date)
            try store.markConnectTried()
            select = last.select
        } catch {
            throw abandon(id, start, after: error)
        }

        try? driver.press(select)
        let folder = store.review.folder
        try confirmSelection(start) { now in
            let chips = now.composerArea?.children.filter {
                $0.role == "AXButton" && $0.names.contains(folder)
            }
            return chips?.count == 1 && now.reviewIDs == [folder]
        }
    }

    /// After a selection nothing is ever retried. Without a visible
    /// permission request, any problem is an unknown outcome.
    func confirmSelection(
        _ start: Screen, _ isConnected: (Screen) -> Bool
    ) throws {
        let connected = poll(10) { () -> Bool? in
            let snapshot = try self.read()
            if snapshot.windows.contains(where: Screen.asksPermission) {
                return false
            }
            try self.checkPrompts(snapshot)
            guard !snapshot.windows.contains(where: {
                $0.identifier == PickerID.window
            }) else { return nil }
            let now = try self.screen(start.window.id)
            return now.composer.id == start.composer.id && now.draft.isEmpty
                && isConnected(now) ? true : nil
        }
        if connected == false {
            throw Failure(.needsUser, "Gemini asks for permission after the "
                + "selection. Only a person may answer: check that it names "
                + "exactly the connectFolder path, then decide in the app. "
                + "Do not select it again. If allowed, confirm with send "
                + "--dry-run, plus --native-neon-trial for a trial")
        }
        guard connected == true else {
            throw Failure(.connectUncertain, "the folder was selected but is "
                + "not shown next to the message field; check the app and "
                + "finish by hand")
        }
    }

    // MARK: Gemini window

    /// The only chat window, a blank Task, and its message area.
    func blankWindow() throws -> (Screen, Node) {
        let snapshot = try read()
        guard !snapshot.windows.contains(where: {
            $0.identifier == PickerID.window
        }) else {
            throw Failure(.needsUser, "a folder picker is already open; "
                + "cancel it by hand")
        }
        // Gemini also keeps a helper window without a mode or a model.
        let chats = snapshot.windows.filter {
            guard let screen = try? Screen(window: $0, in: snapshot) else {
                return false
            }
            return $0.id == snapshot.mainWindowID || screen.model != nil
                || screen.mode != .unknown
        }
        guard chats.count <= 1 else {
            throw Failure(.ambiguousTarget, "several chat windows are open; "
                + "keep only one blank Task window")
        }
        let screen = try freshMain()
        guard screen.mode == .task else {
            throw Failure(.mode, "Task mode not verified: "
                + screen.mode.rawValue)
        }
        try check(model: Self.model, in: screen)
        guard screen.popup == nil else {
            throw Failure(.uiUnreadable, "a menu is open; close it by hand")
        }
        guard let area = screen.composerArea, area.role == "AXScrollArea"
        else {
            throw Failure(.noTarget, "the message area was not recognized")
        }
        return (screen, area)
    }

    /// The blank Task window and the folder button in its message area.
    private func blankTask() throws -> (Screen, Node) {
        let (screen, area) = try blankWindow()
        func buttons(_ name: String) -> [Node] {
            area.children.filter {
                $0.role == "AXButton" && $0.detail == name
            }
        }
        guard screen.reviewIDs.isEmpty, buttons(Vocabulary.remove).isEmpty
        else {
            throw Failure(.notFresh, "the window already has an attachment "
                + "or a connected folder")
        }
        let found = buttons(Vocabulary.folder)
        guard found.count == 1 else {
            throw Failure(.noTarget, "no single \(Vocabulary.folder) button "
                + "in the message area")
        }
        return (screen, found[0])
    }

    /// Only the inner of two nested items opens the picker. The other items
    /// in the menu are recent folders.
    private func addFolderCommand(_ start: Screen) throws -> Node {
        func menu() throws -> Node? {
            let now = try screen(start.window.id)
            guard now.composer.id == start.composer.id, now.draft.isEmpty
            else { return nil }
            return now.folderMenu
        }
        func command() throws -> Node? {
            let name = Vocabulary.addFolder
            let outer = try menu()?.children.filter {
                $0.role == "AXMenuItem" && $0.title == name
                    && $0.identifier == "performAction"
            } ?? []
            guard outer.count == 1, outer[0].enabled else { return nil }
            let inner = outer[0].all {
                $0.role == "AXMenuItem" && $0.id != outer[0].id
            }
            return inner.count == 1 && inner[0].title == name
                && inner[0].detail == name ? inner[0] : nil
        }
        if let found = poll(5, command), let again = try command(),
           again.id == found.id { return again }
        if let menu = try? menu() { try? driver.dismiss(menu) }
        throw Failure(.noTarget, "no single \(Vocabulary.addFolder) command; "
            + "close the menu by hand if it is still open")
    }

    // MARK: Picker

    /// The only picker, in front of the unchanged chat. None was open at
    /// the start, so this is the one just opened.
    private func picker(
        _ start: Screen, _ id: Int? = nil
    ) throws -> Picker {
        let snapshot = try read()
        try checkPrompts(snapshot)
        let windows = snapshot.windows.filter {
            $0.identifier == PickerID.window
        }
        guard windows.count == 1, let picker = Picker(windows[0]),
              id == nil || picker.window.id == id,
              snapshot.mainWindowID == picker.window.id,
              driver.isOwnPanel(picker.window),
              let window = snapshot.windows.first(where: {
                  $0.id == start.window.id
              })
        else {
            throw Failure(.picker, "the folder picker was not recognized")
        }
        let chat = try Screen(window: window, in: snapshot)
        guard chat.composer.id == start.composer.id, chat.draft.isEmpty
        else { throw Failure(.picker, "the chat changed meanwhile") }
        return picker
    }

    /// Opens one folder after the other until the target's parent is shown.
    /// The paths of the listed rows prove each step.
    private func navigate(
        to target: String, _ id: Int, _ start: Screen
    ) throws {
        let steps = Picker.steps(to: target)
        // A new picker can still be empty. An empty folder stays so.
        _ = poll(3) { try self.picker(start, id).directory }
        var retargeted = false
        for _ in 0...steps.count {
            let now = try picker(start, id)
            if now.directory == Picker.parent(target) { return }
            let next: String
            if let step = steps.first(where: {
                Picker.parent($0) == now.directory
            }) {
                guard let item = now.item(step) else {
                    throw Failure(.pathUnproven, "the next folder is not "
                        + "listed once")
                }
                next = step
                try? driver.open(item.field)
            } else {
                guard !retargeted else { break }
                retargeted = true
                next = Picker.base
                try retarget(now, id, start)
            }
            guard poll(8, {
                try self.picker(start, id).directory == next ? true : nil
            }) == true else {
                throw Failure(.pathUnproven, "the picker does not show the "
                    + "contents of the next folder")
            }
        }
        throw Failure(.pathUnproven, "the picker did not reach the folder")
    }

    private func retarget(
        _ now: Picker, _ id: Int, _ start: Screen
    ) throws {
        if let popup = now.locationPopup {
            try? driver.press(popup)
            if let item = poll(5, {
                try self.picker(start, id).baseCommand
            }) {
                try? driver.press(item)
                return
            }
        }
        throw Failure(.picker, "the picker opened outside \(Picker.base); "
            + "open it once by hand, go to a folder in there, cancel it and "
            + "run connect again")
    }

    /// Waits for the proof that exactly this folder would be selected, in
    /// front of an unchanged Task window.
    private func prove(
        _ target: String, _ id: Int, _ start: Screen
    ) throws -> Picker {
        func look() throws -> Picker {
            let chat = try screen(start.window.id)
            guard chat.mode == .task else {
                throw Failure(.mode, "Task mode is no longer shown")
            }
            try check(model: Self.model, in: chat)
            let now = try picker(start, id)
            guard now.hasSelected(target) else {
                throw Failure(.pathUnproven, "the picker does not show the "
                    + "folder as its only selected row")
            }
            return now
        }
        // The last look reports why it failed.
        return try poll(5, look) ?? look()
    }

    private func close(_ id: Int, _ start: Screen) throws {
        try? driver.press(picker(start, id).cancel)
        guard poll(5, { () -> Bool? in
            try self.read().windows.contains {
                $0.identifier == PickerID.window
            } ? nil : true
        }) == true else {
            throw Failure(.picker, "the folder picker stayed open; cancel it "
                + "by hand")
        }
    }

    /// Cancels our own picker. Permission requests are left alone.
    private func abandon(
        _ id: Int, _ start: Screen, after error: Error
    ) -> Error {
        let cause = error as? Failure ?? Failure(.io, "\(error)")
        if cause.code == .needsUser { return cause }
        if let menu = try? picker(start, id).locationMenu {
            try? driver.dismiss(menu)
            clock.sleep(0.5)
        }
        do {
            try close(id, start)
            return cause
        } catch {
            return Failure(cause.code, cause.message + "; nothing was "
                + "selected, but cancel the folder picker by hand")
        }
    }
}
