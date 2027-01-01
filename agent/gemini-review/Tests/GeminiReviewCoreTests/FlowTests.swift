import XCTest
@testable import GeminiReviewCore

/// UI tests run with a fresh low quota; QuotaTests covers the rest.
extension Flow {
    private func permit() throws -> QuotaPermit {
        try QuotaPermit(
            usage: usageJSON(), started: clock.date, now: clock.date)
    }

    func send(_ store: Store, dryRun: Bool = false) throws {
        try send(store, dryRun: dryRun, permit: permit())
    }

    func setUp() throws { try setUp(permit: permit()) }
}

class ReviewTestCase: XCTestCase {
    /// Where the temporary directory of each test is created.
    class var parent: String { NSTemporaryDirectory() }
    var base = ""
    var store: Store!
    var app: FakeApp!
    var clock: FakeClock!
    var flow: Flow { Flow(driver: app, clock: clock) }

    override func setUpWithError() throws {
        base = try Files.realPath(Self.parent)
            + "/gemini-review-test-\(UUID().uuidString)"
        try Files.makeDirectory(base)
        try Files.makeDirectory(base + "/source")
        try put("let x = 1\n", "source/a.swift")
        try put("Find bugs.\n", "brief.md")
        store = try Store.create(
            at: base + "/review", brief: base + "/brief.md",
            source: base + "/source").0
        app = FakeApp()
        app.folder = store.review.folder
        clock = FakeClock()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    func put(_ text: String, _ path: String) throws {
        try Files.write(Data(text.utf8), to: "\(base)/\(path)")
    }

    var resultPath: String {
        "\(store.connected)/\(store.current.directory)/"
            + store.current.resultName
    }

    func putResult(_ body: String = "Looks fine.") throws {
        let token = store.review.token(store.current)
        try Files.write(
            Data("BEGIN \(token)\n\(body)\nEND \(token)\n".utf8),
            to: resultPath)
    }

    func assertFails(
        _ code: Failure.Code, line: UInt = #line, _ body: () throws -> Void
    ) {
        XCTAssertThrowsError(try body(), line: line) {
            XCTAssertEqual(($0 as? Failure)?.code, code, line: line)
        }
    }

    /// The send must be refused with no press and our text withdrawn.
    func assertRefuses(_ code: Failure.Code, line: UInt = #line) {
        assertFails(code, line: line) { try flow.send(store) }
        XCTAssertEqual(app.sends, 0, line: line)
        XCTAssertEqual(store.current.status, .ready, line: line)
    }

    func finishRound() throws {
        try flow.send(store)
        try putResult()
        try Flow.wait(store, flow: flow, clock: clock, timeout: 60)
    }
}

final class FlowTests: ReviewTestCase {
    func testSendWaitAndFollowUpInSameConversation() throws {
        try finishRound()
        XCTAssertEqual(store.current.status, .done)
        XCTAssertEqual(
            try String(contentsOfFile: store.acceptedPath, encoding: .utf8),
            "Looks fine.\n")
        let first = store.review.token(store.current)

        _ = try store.followUp(brief: base + "/brief.md", source: nil)
        app.replyText = "Done."
        try finishRound()
        XCTAssertEqual(app.sends, 2)
        XCTAssertNotEqual(store.review.token(store.current), first)
        XCTAssertEqual(try Store.open(store.root).review.rounds.count, 2)
    }

    func testTraditionalChinese() throws {
        app.chinese = true
        try flow.send(store)
        XCTAssertEqual(app.sends, 1)
    }

    func testDryRunChangesNothing() throws {
        try flow.send(store, dryRun: true)
        XCTAssertEqual(app.texts, 0)
        XCTAssertEqual(app.sends, 0)
        XCTAssertEqual(store.current.status, .ready)
    }

    func testLevelInsideModelMenu() throws {
        app.levelOnlyInMenu = true
        try flow.send(store)
        XCTAssertEqual(app.sends, 1)
        XCTAssertFalse(app.menuOpen)
    }

    func testWrongLevelInsideModelMenu() {
        app.levelOnlyInMenu = true
        app.level = "Low"
        assertRefuses(.thinking)
        XCTAssertFalse(app.menuOpen)
    }

    // MARK: Combined model and level

    func testCombinedLabelAlone() throws {
        for (chinese, level) in [(false, "High"), (true, "高")] {
            app.chinese = chinese
            app.levelOnlyInMenu = true
            app.combinedLevel = level
            try flow.send(store, dryRun: true)
            XCTAssertTrue(app.presses.isEmpty)
        }
        try flow.send(store)
        XCTAssertEqual(app.sends, 1)
    }

    func testCombinedLabelWithMatchingControl() throws {
        app.combinedLevel = "High"
        try flow.send(store)
        XCTAssertEqual(app.sends, 1)
    }

    func testCombinedLabelConflictsOrIsWrong() {
        app.combinedLevel = "Low"
        assertRefuses(.thinking)
        app.levelOnlyInMenu = true
        assertRefuses(.thinking)
        app.levelOnlyInMenu = false
        app.combinedLevel = "High"
        app.level = "Low"
        assertRefuses(.thinking)
        app.level = "Extended"
        assertRefuses(.thinking)
    }

    func testCombinedLabelWithUnknownWord() {
        for word in ["Extended", "Lite High", "High Lite", "低階"] {
            app.combinedLevel = word
            assertRefuses(.model)
        }
    }

    func testSelectorTextsDisagree() {
        app.combinedLevel = "High"
        app.selectorValue = "Neon Low"
        assertRefuses(.thinking)
        app.selectorValue = "Other High"
        assertRefuses(.model)
    }

    func testUnknownMarkedLevelIsNotIgnored() throws {
        app.levelOnlyInMenu = true
        app.combinedLevel = "High"
        var snapshot = try app.snapshot()
        let choice = Node(
            id: 9001, role: "AXMenuItem", title: "Extended", selected: true)
        snapshot.menuBar?.children.append(Node(
            id: 9000, role: "AXMenuItem", title: "Thinking level",
            children: [choice]))
        let screen = try Screen(window: snapshot.windows[0], in: snapshot)
        assertFails(.thinking) { _ = try screen.thinkingLevel() }
    }

    func testSetupWithCombinedLabel() throws {
        app.folder = nil
        app.levelOnlyInMenu = true
        app.models = ["Fast", "Neon"]
        app.model = "Fast"
        app.combinedLevel = "High"
        try flow.setUp()
        XCTAssertEqual(app.model, "Neon")
        XCTAssertFalse(app.menuOpen)
    }

    // MARK: Refusals

    func testWrongMode() { app.task = false; assertRefuses(.mode) }
    func testWrongModel() { app.model = "Neon Lite"; assertRefuses(.model) }
    func testWrongLevel() { app.level = "Medium"; assertRefuses(.thinking) }

    func testReplyTextCannotProveLevel() {
        app.levelOnlyInMenu = true
        app.level = ""
        app.replyText = "Thinking level: High"
        assertRefuses(.thinking)
    }

    func testWrongBundle() {
        app.info.bundleID = "com.example.Other"
        assertRefuses(.appIdentity)
    }

    func testWrongSignature() {
        app.info.signedByGoogle = false
        assertRefuses(.appIdentity)
    }

    func testOtherVersionNeedsExplicitChoice() throws {
        XCTAssertEqual(Flow.knownVersion, "1.159.5.1849")
        for version in ["1.159.5", "1.159.5.1850", "1.160.0"] {
            app.info.version = version
            assertRefuses(.appVersion)
        }
        try Flow(driver: app, clock: clock, version: "1.160.0").send(store)
        XCTAssertEqual(app.sends, 1)
    }

    func testFolderNotConnected() {
        app.folder = nil
        app.sidebar = [store.review.folder]
        assertRefuses(.noTarget)
    }

    func testTwoMatchingWindows() {
        app.windowCount = 2
        assertRefuses(.ambiguousTarget)
    }

    func testOldConversation() {
        app.messages = [String(repeating: "old ", count: 300)]
        assertRefuses(.notFresh)
    }

    func testOtherReviewVisible() {
        app.messages = ["gr-0123456789-r01-abc"]
        assertRefuses(.foreignReview)
    }

    func testBusy() { app.busy = true; assertRefuses(.busy) }
    func testPermission() { app.permission = true; assertRefuses(.needsUser) }
    func testSheet() { app.sheet = true; assertRefuses(.needsUser) }

    func testIncompleteTree() {
        app.complete = false
        assertRefuses(.uiUnreadable)
    }

    func testDraftIsKept() {
        app.draft = "my own text"
        assertRefuses(.draftPresent)
        XCTAssertEqual(app.draft, "my own text")
        XCTAssertEqual(app.texts, 0)
    }

    func testFieldIgnoresText() {
        app.acceptsText = false
        assertRefuses(.textNotAccepted)
    }

    func testModelChangesAfterTyping() {
        app.onText = { [app] in app!.model = "Other" }
        assertRefuses(.model)
        XCTAssertEqual(app.draft, "")
    }

    func testUserTypesIntoOurDraft() {
        app.onText = { [app] in app!.draft += " and more" }
        assertRefuses(.textNotAccepted)
        XCTAssertTrue(app.draft.hasSuffix(" and more"))
    }

    func testEditedRoundFiles() throws {
        try Files.write(
            Data("changed".utf8),
            to: store.connected + "/round-01/brief.md")
        assertRefuses(.state)
    }

    func testFollowUpNeedsPreviousRoundInView() throws {
        try finishRound()
        _ = try store.followUp(brief: base + "/brief.md", source: nil)
        // The folder is still shown and the sidebar names the old chat.
        app.sidebar = app.messages
        app.messages = []
        assertFails(.noTarget) { try flow.send(store) }
        XCTAssertEqual(app.sends, 1)
    }

    // MARK: Uncertain sends

    func testUncertainSendIsNeverRepeated() {
        app.onSend = .errors
        assertFails(.sendUncertain) { try flow.send(store) }
        XCTAssertEqual(store.current.status, .sending)
        assertFails(.sendUncertain) { try flow.send(store) }
        assertFails(.sendUncertain) {
            try Flow(driver: app, clock: clock).send(Store.open(store.root))
        }
        XCTAssertEqual(app.sends, 1)
    }

    func testSilentPressIsUncertain() {
        app.onSend = .nothing
        assertFails(.sendUncertain) { try flow.send(store) }
        XCTAssertEqual(store.current.status, .sending)
    }

    func testErrorWithVisibleMessageCountsAsSent() throws {
        app.onSend = .showsButErrors
        try flow.send(store)
        XCTAssertEqual(store.current.status, .sent)
    }

    func testReconcile() throws {
        app.onSend = .nothing
        try? flow.send(store)
        assertFails(.sendUncertain) {
            try flow.reconcile(store, personSaysNotSent: false)
        }
        app.messages = [app.draft]
        // Evidence wins over a mistaken confirmation.
        try flow.reconcile(store, personSaysNotSent: true)
        XCTAssertEqual(store.current.status, .sent)
    }

    func testReconcileByPerson() throws {
        app.onSend = .nothing
        try? flow.send(store)
        try flow.reconcile(store, personSaysNotSent: true)
        XCTAssertEqual(store.current.status, .ready)
        // The leftover draft still blocks an automatic repeat.
        assertFails(.draftPresent) { try flow.send(store) }
        XCTAssertEqual(app.sends, 1)
    }

    func testResultResolvesUncertainSend() throws {
        app.onSend = .nothing
        try? flow.send(store)
        try putResult()
        try Flow.wait(store, flow: nil, clock: clock, timeout: 60)
        XCTAssertEqual(store.current.status, .done)
    }

    // MARK: Waiting

    func testWaitRejectsPartialThenAcceptsComplete() throws {
        try flow.send(store)
        let token = store.review.token(store.current)
        try Files.write(
            Data("BEGIN \(token)\nhalf".utf8), to: resultPath)
        assertFails(.timeout) {
            try Flow.wait(store, flow: nil, clock: clock, timeout: 30)
        }
        XCTAssertFalse(Files.exists(store.acceptedPath))
        XCTAssertEqual(store.current.status, .sent)
        var polls = 0
        clock.onSleep = { [self] in
            polls += 1
            if polls == 3 { try? putResult() }
        }
        try Flow.wait(store, flow: nil, clock: clock, timeout: 30)
        XCTAssertEqual(store.current.status, .done)
    }

    func testWaitIgnoresReplyOfEarlierRound() throws {
        try finishRound()
        let old = try String(contentsOfFile: resultPath, encoding: .utf8)
        _ = try store.followUp(brief: base + "/brief.md", source: nil)
        try flow.send(store)
        try Files.write(Data(old.utf8), to: resultPath)
        assertFails(.timeout) {
            try Flow.wait(store, flow: nil, clock: clock, timeout: 30)
        }
    }

    func testWaitReportsPermissionWithoutPressing() throws {
        try flow.send(store)
        app.permission = true
        let before = app.presses.count
        assertFails(.needsUser) {
            try Flow.wait(store, flow: flow, clock: clock, timeout: 30)
        }
        XCTAssertEqual(app.presses.count, before)
    }

    func testWaitNeedsTwoEqualReads() throws {
        try flow.send(store)
        try putResult("first")
        var polls = 0
        clock.onSleep = { [self] in
            polls += 1
            if polls == 1 { try? putResult("second") }
        }
        try Flow.wait(store, flow: nil, clock: clock, timeout: 30)
        XCTAssertEqual(
            try String(contentsOfFile: store.acceptedPath, encoding: .utf8),
            "second\n")
        XCTAssertEqual(store.current.selectors, "not observed")
    }

    func testWaitReportsModelChangeAfterSend() throws {
        try flow.send(store)
        app.model = "Lesser"
        try putResult()
        try Flow.wait(store, flow: flow, clock: clock, timeout: 30)
        XCTAssertEqual(store.current.selectors, "changed: model Lesser")
    }

    func testWaitBeforeSend() {
        assertFails(.state) {
            try Flow.wait(store, flow: nil, clock: clock, timeout: 30)
        }
    }

    // MARK: Setup

    func testSetupSelectsTaskAndModel() throws {
        app.folder = nil
        app.task = false
        app.models = ["Fast", "Other", "Neon"]
        app.model = "Fast"
        try flow.setUp()
        XCTAssertTrue(app.task)
        XCTAssertEqual(app.model, "Neon")
        XCTAssertEqual(app.sends, 0)
    }

    func testSetupStopsIfModelIsMissing() {
        app.models = ["Fast", "Other"]
        app.model = "Fast"
        assertFails(.model) {
            try flow.setUp()
        }
    }

    func testSetupReportsLevelItCannotSelect() {
        app.level = "Low"
        assertFails(.thinking) {
            try flow.setUp()
        }
    }

    func testSetupLeavesConversationAlone() {
        app.messages = [String(repeating: "old ", count: 300)]
        app.model = "Fast"
        assertFails(.notFresh) {
            try flow.setUp()
        }
        XCTAssertTrue(app.presses.isEmpty)
    }

    // MARK: Doctor

    func testDoctorIsReadOnlyAndHidesText() throws {
        app.messages = ["private chat"]
        app.sidebar = ["private title"]
        let snapshot = try app.snapshot()
        let report = Doctor.report(snapshot)
        let window = (report["windows"] as? [[String: Any]])?.first
        XCTAssertEqual(window?["model"] as? String, "Neon")
        XCTAssertEqual(window?["mode"] as? String, "task")
        for labels in [false, true] {
            let tree = Doctor.tree(snapshot, labels: labels)
            XCTAssertFalse(tree.contains("private"))
            XCTAssertTrue(tree.contains("\"Task\""))
        }
        XCTAssertTrue(app.presses.isEmpty)
        XCTAssertEqual(app.texts, 0)
    }
}
