import Foundation

/// Connects the workspace folder from Gemini's own list of folders that a
/// person allowed before. It never opens the picker and never sends.
extension Flow {
    /// Returns true if the folder is connected at the end.
    func attach(
        _ store: Store, dryRun: Bool, permit: QuotaPermit,
        renew: () throws -> QuotaPermit
    ) throws -> Bool {
        try permit.check(clock.date)
        try store.checkAttachable()
        try checkFront()
        let (start, _) = try blankWindow()
        guard start.reviewIDs.isEmpty, !start.asksForFollowUp else {
            throw Failure(.notFresh, "the window shows an earlier review")
        }
        if start.connectsOnly(Workspace.name) { return true }
        guard let button = start.emptyFolderButton else {
            throw Failure(.noTarget, "another attachment or an unknown "
                + "button is next to the message field; open a new Task "
                + "window")
        }
        guard store.review.connectTried != true else {
            throw Failure(.state, "a selection was already tried; check the "
                + "app, then connect \(store.folderToConnect) by hand")
        }

        try? driver.press(button)
        let item: Node
        do {
            let found = try workspaceItem(start)
            if dryRun {
                try closeFolderMenu(start)
                return false
            }
            let fresh = try renew()
            try store.checkAttachable()
            item = try workspaceItem(start)
            guard item.id == found.id else {
                throw Failure(.noTarget, "the folder menu changed")
            }
            try fresh.check(clock.date)
            try store.markConnectTried()
        } catch {
            let cause = error as? Failure ?? Failure(.io, "\(error)")
            // A permission request is left alone.
            if cause.code == .needsUser { throw cause }
            do { try closeFolderMenu(start) } catch {
                throw Failure(cause.code, cause.message + "; nothing was "
                    + "selected, but close the folder menu by hand")
            }
            throw cause
        }

        try? driver.pressCommand(item)
        try confirmSelection(start) {
            $0.popup == nil && $0.reviewIDs.isEmpty
                && $0.connectsOnly(Workspace.name)
        }
        // Proven, so a later blank window may be connected again.
        try store.markConnectTried(false)
        return true
    }

    private func checkFront() throws {
        guard driver.isFrontmost() else {
            throw Failure(.noTarget, "Gemini is not the front app; bring its "
                + "blank Task window to the front by hand")
        }
    }

    /// Waits for the one menu item with the exact name and path, in an
    /// unchanged blank window.
    private func workspaceItem(_ start: Screen) throws -> Node {
        func look() throws -> Node {
            try checkFront()
            let snapshot = try read()
            try checkPrompts(snapshot)
            guard snapshot.mainWindowID == start.window.id,
                  let window = snapshot.windows.first(where: {
                      $0.id == start.window.id
                  })
            else { throw Failure(.noTarget, "the main window changed") }
            let now = try Screen(window: window, in: snapshot)
            guard now.mode == .task else {
                throw Failure(.mode, "Task mode is no longer shown")
            }
            try check(model: Self.model, in: now)
            guard now.composer.id == start.composer.id, now.draft.isEmpty,
                  now.emptyFolderButton != nil
            else { throw Failure(.noTarget, "the message area changed") }

            let name = Workspace.name, path = "~/\(name)"
            let menu = now.folderMenu
            func items(_ node: Node, _ role: String) -> [Node] {
                node.children.filter { $0.role == role }
            }
            let listed = menu.map { items($0, "AXMenuItem") } ?? []
            let leaves = listed.flatMap { items($0, "AXScrollArea") }
                .flatMap { items($0, "AXMenuItem") }
            // Any other item with this name makes the choice ambiguous.
            let similar = menu?.all {
                $0.role == "AXMenuItem" && ($0.names.contains(name)
                    || ($0.value as NSString).lastPathComponent == name)
            } ?? []
            guard similar.count == 1,
                  let leaf = leaves.first(where: { $0.id == similar[0].id }),
                  leaf.title == name, leaf.detail == name, leaf.value == path
            else {
                throw Failure(.noTarget, "the folder menu does not list "
                    + "exactly one \(path); connect only that folder by hand")
            }
            return leaf
        }
        // The last look reports why it failed.
        return try poll(5, look) ?? look()
    }

    private func closeFolderMenu(_ start: Screen) throws {
        guard let menu = try screen(start.window.id).folderMenu else {
            return
        }
        try? driver.dismiss(menu)
        guard poll(3, {
            try self.screen(start.window.id).popup == nil ? true : nil
        }) == true else {
            throw Failure(.uiUnreadable, "the folder menu stayed open; close "
                + "it by hand")
        }
    }
}
