import XCTest
@testable import GeminiReviewCore

final class ConnectTests: ReviewTestCase {
    // The picker route works only below this directory.
    override class var parent: String { Picker.base }

    private var printed: [String] = []
    private var usage: () -> Data = { usageJSON() }
    private var queries = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        resetApp()
    }

    private func resetApp() {
        app = FakeApp()
        app.chinese = true
        app.nativeTask = true
        app.folderButton = true
        app.auxiliaryWindow = true
        app.target = store.connected
        usage = { usageJSON() }
        queries = 0
    }

    private func run(_ command: String, _ more: String...) -> Int32 {
        Tool(
            usage: { [self] in queries += 1; return usage() },
            makeDriver: { [app] in app! }, clock: clock,
            output: { [self] in printed.append($0) }
        ).run([command, "--review", store.root] + more)
    }

    private var last: [String: Any] {
        (try? JSONSerialization.jsonObject(
            with: Data((printed.last ?? "").utf8))) as? [String: Any] ?? [:]
    }

    /// Nothing may be selected, sent or left open, and a retry stays allowed.
    private func assertRefused(
        _ code: String, line: UInt = #line, open: Bool = false
    ) {
        XCTAssertNotEqual(run("connect"), 0, line: line)
        XCTAssertEqual(last["code"] as? String, code, line: line)
        XCTAssertEqual(app.selectedFolders, [], line: line)
        XCTAssertEqual(app.pickerOpen, open, line: line)
        XCTAssertEqual(app.texts, 0, line: line)
        XCTAssertEqual(app.sends, 0, line: line)
        XCTAssertNil(
            try? Store.open(store.root).review.connectTried, line: line)
    }

    /// Refused from disk state alone: no quota query and no UI access.
    private func assertRefusedEarly(line: UInt = #line) {
        queries = 0
        assertRefused("state", line: line)
        XCTAssertEqual(queries, 0, line: line)
        XCTAssertTrue(app.presses.isEmpty, line: line)
    }

    /// Runs `change` when the quota is asked again before the selection.
    private func late(_ change: @escaping () -> Void) {
        usage = { [self] in
            if queries == 2 { change() }
            return usageJSON()
        }
    }

    // MARK: Connecting

    func testConnectsFromTheBaseFolder() {
        XCTAssertEqual(run("connect"), 0)
        XCTAssertEqual(last["pathProven"] as? Bool, true)
        XCTAssertEqual(last["folderConnected"] as? Bool, true)
        XCTAssertEqual(last["status"] as? String, "ready")
        // The folder itself is selected but never opened.
        XCTAssertEqual(app.opened, [base, store.root])
        XCTAssertEqual(app.selectedFolders, [[store.connected]])
        XCTAssertEqual(app.folder, store.review.folder)
        // Neither the outer menu item nor a recent folder is pressed.
        XCTAssertEqual(app.presses, [1020, 5060])
        XCTAssertEqual(app.commands, [1025])
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(app.texts, 0)
        XCTAssertEqual(app.sends, 0)
    }

    func testStartsFromAnyFolderOnTheWay() {
        for (start, opened) in [(base, [store.root]), (store.root, [])] {
            resetApp()
            app.shown = start
            XCTAssertEqual(run("connect", "--dry-run"), 0)
            XCTAssertEqual(app.opened, opened)
            XCTAssertEqual(app.selected, [store.connected])
        }
    }

    func testReturnsToTheBaseFolderFromElsewhere() {
        app.shown = FakeApp.somewhere
        XCTAssertEqual(run("connect"), 0)
        XCTAssertEqual(app.presses, [1020, 5020, 5023, 5060])
        XCTAssertEqual(app.opened, [base, store.root])
    }

    func testWorksWithoutAuxiliaryWindow() {
        app.auxiliaryWindow = false
        XCTAssertEqual(run("connect"), 0)
    }

    func testSendWorksAfterConnect() {
        XCTAssertEqual(run("connect"), 0)
        XCTAssertEqual(run("send", "--native-neon-trial"), 0)
        XCTAssertEqual(app.sends, 1)
    }

    func testDryRunSelectsNothing() {
        for _ in 0..<2 {
            app.shown = Picker.base
            XCTAssertEqual(run("connect", "--dry-run"), 0)
            XCTAssertEqual(last["folderConnected"] as? Bool, false)
            XCTAssertEqual(last["dryRun"] as? Bool, true)
            XCTAssertEqual(app.selectedFolders, [])
            XCTAssertEqual(app.presses.last, 5061)
            XCTAssertFalse(app.pickerOpen)
            XCTAssertNil(app.folder)
        }
        XCTAssertEqual(run("connect"), 0)
    }

    func testConnectsOnlyOnce() {
        XCTAssertEqual(run("connect"), 0)
        app.folder = nil
        XCTAssertEqual(run("connect"), 1)
        XCTAssertEqual(run("connect", "--dry-run"), 1)
        XCTAssertEqual(app.selectedFolders.count, 1)
    }

    func testUncertainSelectionIsNotRepeated() throws {
        for outcome in [FakeApp.OnSelect.nothing, .otherSheet] {
            tearDown()
            try setUpWithError()
            app.onSelect = outcome
            XCTAssertEqual(run("connect"), 5)
            XCTAssertEqual(last["code"] as? String, "connect-uncertain")
            XCTAssertEqual(app.presses.last, 5060)
            XCTAssertEqual(run("connect"), 1)
            XCTAssertEqual(app.selectedFolders.count, 1)
        }
    }

    func testPermissionRequestAfterSelectionIsLeftToThePerson() throws {
        app.onSelect = .asks
        XCTAssertEqual(run("connect"), 6)
        XCTAssertEqual(last["code"] as? String, "needs-user")
        let message = last["message"] as? String ?? ""
        XCTAssertTrue(message.contains("Only a person"))
        XCTAssertTrue(message.contains("send --dry-run"))
        XCTAssertEqual(try Store.open(store.root).review.connectTried, true)

        // No retry, whether the request is still open or was declined.
        for pending in [true, false] {
            app.folderRequest = pending
            XCTAssertEqual(run("connect"), 1)
            XCTAssertEqual(run("connect", "--dry-run"), 1)
        }
        // Nothing was pressed after the selection, least of all an answer.
        XCTAssertEqual(app.presses, [1020, 5060])
        XCTAssertEqual(app.commands, [1025])

        app.folderRequest = true
        XCTAssertEqual(run("send", "--native-neon-trial", "--dry-run"), 6)
        // The person allowed it.
        app.folderRequest = false
        app.folder = store.review.folder
        XCTAssertEqual(run("send", "--native-neon-trial", "--dry-run"), 0)
        XCTAssertEqual(app.presses, [1020, 5060])
        XCTAssertEqual(app.texts, 0)
        XCTAssertEqual(app.sends, 0)
    }

    func testWrongChipIsUncertain() {
        app.onSelect = .nothing
        clock.onSleep = { [app] in
            if app!.selectedFolders.count == 1 {
                app!.folder = "gr-0000000000"
            }
        }
        XCTAssertEqual(run("connect"), 5)
    }

    // MARK: Folder menu

    func testRefusesOtherFolderMenus() {
        let edits: [(inout Node) -> Void] = [
            { $0.children.removeLast() },
            { $0.children.append($0.children[1]) },
            { $0.children[1].title = "新增" },
            { $0.children[1].identifier = "" },
            { $0.children[1].enabled = false },
            { $0.children[1].children = [] },
            { $0.children[1].children[0].title = "其他" },
            { $0.children[1].children[0].detail = "" },
            { $0.children[1].children.append(
                Node(id: 1026, role: "AXMenuItem", title: "private")) },
        ]
        for (index, edit) in edits.enumerated() {
            resetApp()
            app.editMenu = edit
            assertRefused("no-target")
            XCTAssertEqual(app.presses, [1020], "\(index)")
            XCTAssertEqual(app.commands, [], "\(index)")
            XCTAssertFalse(app.folderMenuOpen, "\(index)")
        }
    }

    // MARK: Picker

    func testNoPickerAppears() {
        app.opensPicker = false
        assertRefused("picker")
        XCTAssertEqual(app.commands, [1025])
    }

    func testLeavesUnknownPickersAlone() {
        func edit(_ id: Int, _ change: @escaping (inout Node) -> Void) {
            app.editPicker = { window in
                let index = window.children.firstIndex { $0.id == id }!
                change(&window.children[index])
            }
        }
        let cases: [() -> Void] = [
            { self.app.pickerIsMain = false },
            { self.app.ownPanel = false },
            { self.app.editPicker = { $0.identifier = "other" } },
            { self.app.editPicker = { $0.subrole = "" } },
            { edit(5001) { $0.value = "選擇檔案" } },
            { edit(5005) { $0.identifier = "ColumnView" } },
            { edit(5060) { $0.title = "打開" } },
            { edit(5060) { $0.identifier = "" } },
            { edit(5061) { $0.title = "關閉" } },
        ]
        for (index, change) in cases.enumerated() {
            resetApp()
            change()
            XCTAssertEqual(run("connect"), 4, "\(index)")
            XCTAssertEqual(last["code"] as? String, "picker", "\(index)")
            XCTAssertTrue(app.pickerOpen, "\(index)")
            XCTAssertEqual(app.presses, [1020], "\(index)")
            XCTAssertEqual(app.opened, [], "\(index)")
        }
    }

    func testLeavesPromptsToThePerson() {
        app.editPicker = { $0.children[4].title = "允許" }
        assertRefused("needs-user", open: true)
        XCTAssertEqual(app.presses, [1020])
        resetApp()
        app.editPicker = { $0.subrole = "AXDialog" }
        assertRefused("needs-user", open: true)
        XCTAssertEqual(app.presses, [1020])
    }

    func testRefusesPickerThatWasAlreadyOpen() {
        app.pickerOpen = true
        assertRefused("needs-user", open: true)
        XCTAssertTrue(app.presses.isEmpty)
    }

    func testReportsPickerThatCannotBeClosed() {
        app.unlisted = true
        app.cancelWorks = false
        assertRefused("path-unproven", open: true)
        let message = last["message"] as? String ?? ""
        XCTAssertTrue(message.contains("by hand"))
    }

    // MARK: Navigation

    func testNeedsTheBaseFolderAmongTheParents() {
        app.shown = FakeApp.somewhere
        app.baseIsParent = false
        assertRefused("picker")
        // The recent folder named tmp was offered, but not used.
        XCTAssertEqual(app.presses, [1020, 5020, 5061])
        XCTAssertFalse(app.locationOpen)

        let edits: [(inout Node) -> Void] = [
            { $0.children[3].identifier = "" },
            // Without a separator, recent folders cannot be told apart.
            { window in
                guard !window.children[3].children.isEmpty else { return }
                window.children[3].children[0].children.removeAll {
                    $0.id == 5025
                }
            },
        ]
        for edit in edits {
            resetApp()
            app.shown = FakeApp.somewhere
            app.editPicker = edit
            assertRefused("picker")
            XCTAssertEqual(app.opened, [])
        }
    }

    func testRefusesFailedNavigation() {
        let cases: [() -> Void] = [
            { self.app.unlisted = true },
            { self.app.opensFolders = false },
            { self.app.opensInstead = FakeApp.somewhere },
            { self.app.opensInstead = self.store.connected },
            // A row without a path, or one from elsewhere.
            { self.app.editPicker = {
                $0.children[2].children[0].children = []
            } },
            { self.app.editPicker = {
                $0.children[2].children[0].children[0].path = "/other/x"
            } },
            // The same path twice.
            { self.app.editPicker = {
                let row = $0.children[2].children[1]
                $0.children[2].children.append(row)
            } },
        ]
        for (index, change) in cases.enumerated() {
            resetApp()
            change()
            XCTAssertEqual(run("connect"), 4, "\(index)")
            XCTAssertEqual(
                last["code"] as? String, "path-unproven", "\(index)")
            XCTAssertEqual(app.selectedFolders, [], "\(index)")
            XCTAssertEqual(app.selected, [], "\(index)")
            XCTAssertFalse(app.pickerOpen, "\(index)")
            XCTAssertLessThanOrEqual(app.opened.count, 1, "\(index)")
        }
    }

    // MARK: Path proof

    func testRefusesOtherSelections() {
        let target = store.connected
        for paths in [
            [], [store.root], [store.root + "/a-private"],
            [target, store.root + "/a-private"], [target + "/round-01"],
        ] {
            resetApp()
            app.selectsInstead = paths
            assertRefused("path-unproven")
            XCTAssertFalse(printed.joined().contains("a-private"))
        }
    }

    func testAcceptsPathsThroughTheSystemLink() throws {
        func picker(_ path: String) throws -> Picker {
            app.pickerOpen = true
            app.editPicker = { window in
                window.children[2].children = [
                    Node(id: 1, role: "AXRow", selected: true, children: [
                        Node(id: 2, role: "AXTextField", path: path),
                    ]),
                ]
            }
            return try XCTUnwrap(Picker(app.snapshot().windows.last!))
        }
        let target = "/private/tmp/a/gr"
        XCTAssertTrue(try picker("/tmp/a/gr").hasSelected(target))
        XCTAssertTrue(try picker(target).hasSelected(target))
        XCTAssertFalse(try picker("/var/tmp/a/gr").hasSelected(target))
        XCTAssertFalse(try picker("/tmp/a/GR").hasSelected(target))
    }

    func testRefusesChangesBeforeTheSelection() {
        let cases: [(String, Bool, () -> Void)] = [
            ("path-unproven", false, { self.app.selected = [] }),
            ("path-unproven", false,
             { self.app.shown = FakeApp.somewhere }),
            ("mode", false, { self.app.task = false }),
            ("model", false, { self.app.model = "Helium" }),
            ("picker", false, { self.app.editPicker = {
                $0.children[4].enabled = false
            } }),
            // No longer certainly our picker, so it is not touched.
            ("picker", true, { self.app.draft = "mine" }),
            ("picker", true, { self.app.pickerIsMain = false }),
        ]
        for (code, open, change) in cases {
            resetApp()
            late(change)
            assertRefused(code, open: open)
            XCTAssertEqual(queries, 2)
        }
    }

    // MARK: Window

    func testNeedsOneBlankTaskWindow() {
        let cases: [(String, () -> Void)] = [
            ("mode", { self.app.task = false }),
            ("model", { self.app.model = "Helium" }),
            ("draft-present", { self.app.draft = "mine" }),
            ("not-fresh", { self.app.folder = "my-project" }),
            ("not-fresh", { self.app.messages = ["gr-0123456789"] }),
            ("not-fresh", { self.app.busy = true }),
            ("ambiguous-target", { self.app.windowCount = 2 }),
            ("no-target", { self.app.mainWindow = nil }),
            ("needs-user", { self.app.sheet = true }),
            ("needs-user", { self.app.permission = true }),
            ("ui-unreadable", { self.app.complete = false }),
            ("ui-unreadable", { self.app.folderMenuOpen = true }),
            ("app-identity", { self.app.info.signedByGoogle = false }),
            ("app-version", { self.app.info.version = "1.160.0" }),
            ("no-target", { self.app.folderButton = false }),
            ("no-target", { self.app.extraButton = "資料夾" }),
        ]
        for (code, change) in cases {
            resetApp()
            change()
            assertRefused(code)
            XCTAssertTrue(app.presses.isEmpty, code)
        }
    }

    // MARK: Quota and options

    func testQuotaBlocksBeforeTheUI() {
        usage = { usageJSON(weekly("0.5")) }
        assertRefused("use-agy")
        usage = { Data() }
        assertRefused("quota-unknown")
        XCTAssertTrue(app.presses.isEmpty)
        // Only a real send closes the review.
        XCTAssertEqual(try Store.open(store.root).current.status, .ready)
    }

    func testQuotaIsAskedAgainBeforeSelection() {
        usage = { [self] in
            usageJSON(queries == 2 ? weekly("0.5") : weekly())
        }
        assertRefused("use-agy")
        XCTAssertEqual(app.selected, [store.connected])
    }

    func testNoOverrides() {
        for option in ["--app-version", "--folder", "--force"] {
            XCTAssertEqual(run("connect", option, "x"), 2)
        }
        XCTAssertTrue(app.presses.isEmpty)
    }

    // MARK: Folder identity

    func testRefusesOldOrUsedReviews() throws {
        try store.setStatus(.sent)
        assertRefusedEarly()
        try store.setStatus(.done)
        _ = try store.followUp(brief: base + "/brief.md", source: nil)
        assertRefusedEarly()
    }

    private func editState(_ edit: (inout [String: Any]) -> Void) throws {
        let path = store.root + "/state.json"
        var state = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: path)))
            as! [String: Any]
        edit(&state)
        try Files.write(
            JSONSerialization.data(withJSONObject: state), to: path)
    }

    func testOldStateOpensButCannotConnect() throws {
        try editState { $0["origin"] = nil }
        XCTAssertEqual(run("status"), 0)
        assertRefusedEarly()
    }

    func testRefusesCraftedFolderName() throws {
        for id in ["../../etc", "", "0123456789a", "ABCDEF0123"] {
            try editState { $0["id"] = id }
            assertRefusedEarly()
        }
    }

    func testRefusesMovedCopiedOrReplacedFolders() throws {
        let manager = FileManager.default
        let original = store.root, aside = base + "/aside"
        try manager.moveItem(atPath: original, toPath: aside)
        try manager.copyItem(atPath: aside, toPath: original)
        assertRefusedEarly()
        store = try Store.open(aside)
        assertRefusedEarly()

        try manager.removeItem(atPath: original)
        try manager.moveItem(atPath: aside, toPath: original)
        store = try Store.open(original)
        // Same place and contents, but another folder.
        try manager.moveItem(atPath: store.connected, toPath: aside)
        try manager.copyItem(atPath: aside, toPath: store.connected)
        assertRefusedEarly()
        try manager.removeItem(atPath: store.connected)
        try manager.createSymbolicLink(
            atPath: store.connected, withDestinationPath: aside)
        assertRefusedEarly()
        try manager.removeItem(atPath: store.connected)
        try manager.moveItem(atPath: aside, toPath: store.connected)
        XCTAssertEqual(run("connect", "--dry-run"), 0)
    }

    func testRefusesOpenPermissions() {
        chmod(store.connected, 0o755)
        assertRefusedEarly()
    }

    func testRefusesDirectoriesOthersCanChange() {
        chmod(base, 0o777)
        assertRefusedEarly()
        chmod(base, 0o700)
        XCTAssertEqual(run("connect", "--dry-run"), 0)
    }

    func testRefusesReviewsOutsideTheBaseFolder() throws {
        let other = try Files.realPath(NSTemporaryDirectory())
            + "/gemini-review-test-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: other) }
        try Files.makeDirectory(other)
        store = try Store.create(
            at: other + "/review", brief: base + "/brief.md",
            source: base + "/source").0
        assertRefusedEarly()
    }

    func testAcceptsOnlySimplePaths() {
        for path in ["/private/tmp/a/gr-1", "/private/tmp/a_b.c/d/gr-1"] {
            XCTAssertTrue(Picker.isSimple(path), path)
        }
        for path in [
            "/private/tmp", "/private/tmp/gr-1", "/tmp/a/gr-1",
            "/private/tmpx/a/gr-1", "/private/tmp/a/../gr-1",
            "/private/tmp/.a/gr-1", "/private/tmp/a//gr-1",
            "/private/tmp/a b/gr-1", "/private/tmp/é/gr-1",
            "/private/tmp/a:b/gr-1",
        ] {
            XCTAssertFalse(Picker.isSimple(path), path)
        }
    }

    func testRefusesExtraOrChangedContents() throws {
        let manager = FileManager.default
        let folder = store.connected, extra = folder + "/extra"
        try put("x", "outside")
        let cases: [() throws -> Void] = [
            { try Files.write(Data(), to: extra) },
            { try Files.makeDirectory(extra) },
            { try manager.createSymbolicLink(
                atPath: extra, withDestinationPath: self.base) },
            { try manager.linkItem(
                atPath: self.base + "/outside", toPath: extra) },
        ]
        for make in cases {
            try make()
            assertRefusedEarly()
            try manager.removeItem(atPath: extra)
        }
        // A second link to a prepared file.
        let file = folder + "/round-01/snapshot/a.swift"
        try manager.linkItem(atPath: file, toPath: base + "/link")
        assertRefusedEarly()
        try manager.removeItem(atPath: base + "/link")
        XCTAssertEqual(run("connect", "--dry-run"), 0)
        app = FakeApp()
        try Files.write(Data("changed".utf8), to: file)
        assertRefusedEarly()
        try manager.removeItem(atPath: file)
        assertRefusedEarly()
    }

    func testRefusesRepositoryCreatedLater() throws {
        try Files.makeDirectory(base + "/.git")
        XCTAssertEqual(run("connect"), 2)
        XCTAssertTrue(app.presses.isEmpty)
    }

    func testRefusesFolderChangedDuringNavigation() {
        late { [self] in
            try? Files.write(
                Data(), to: store.connected + "/round-01/extra")
        }
        assertRefused("state")
        XCTAssertEqual(app.selected, [store.connected])
    }

    // MARK: Doctor

    func testDoctorShowsPickerStructureOnly() throws {
        app.pickerOpen = true
        app.locationOpen = true
        app.selected = [Picker.base + "/a-private"]
        let snapshot = try app.snapshot()
        let picker = Doctor.report(snapshot)["picker"] as? [String: Any]
        XCTAssertEqual(picker?["recognized"] as? Bool, true)
        XCTAssertEqual(picker?["main"] as? Bool, true)
        XCTAssertEqual(picker?["rows"] as? Int, 3)
        XCTAssertEqual(picker?["rowsWithPath"] as? Int, 3)
        XCTAssertEqual(picker?["selectedRows"] as? Int, 1)
        for labels in [false, true] {
            let tree = Doctor.tree(snapshot, labels: labels)
            XCTAssertTrue(tree.contains("id=\"OKButton\""))
            XCTAssertTrue(tree.contains("has-path"))
            XCTAssertFalse(tree.contains("private"))
        }
        app.pickerOpen = false
        XCTAssertNil(Doctor.report(try app.snapshot())["picker"])
    }
}
