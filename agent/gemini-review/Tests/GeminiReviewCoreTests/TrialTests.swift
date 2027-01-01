import XCTest
@testable import GeminiReviewCore

final class TrialTests: ReviewTestCase {
    private var printed: [String] = []
    private var usage = usageJSON()

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.chinese = true
        app.nativeTask = true
    }

    private func run(_ command: String, _ more: String...) -> Int32 {
        Tool(
            usage: { [self] in usage }, makeDriver: { [app] in app! },
            clock: clock, output: { [self] in printed.append($0) }
        ).run([command, "--review", store.root] + more)
    }

    private func trial(_ more: String...) -> Int32 {
        Tool(
            usage: { [self] in usage }, makeDriver: { [app] in app! },
            clock: clock, output: { [self] in printed.append($0) }
        ).run(["send", "--review", store.root, "--native-neon-trial"] + more)
    }

    private var last: [String: Any] {
        (try? JSONSerialization.jsonObject(
            with: Data((printed.last ?? "").utf8))) as? [String: Any] ?? [:]
    }

    private func assertMarkedAsTrial(line: UInt = #line) {
        XCTAssertEqual(
            last["reviewType"] as? String, "native-neon-trial", line: line)
        XCTAssertEqual(last["formalReview"] as? Bool, false, line: line)
        XCTAssertFalse(
            (printed.last ?? "").lowercased().contains("high"), line: line)
    }

    private func assertTrialRefused(line: UInt = #line) {
        XCTAssertEqual(trial("--dry-run"), 4, line: line)
        XCTAssertEqual(trial(), 4, line: line)
        XCTAssertEqual(app.sends, 0, line: line)
        XCTAssertEqual(app.texts, 0, line: line)
        XCTAssertTrue(app.presses.isEmpty, line: line)
        XCTAssertEqual(
            try Store.open(store.root).current.status, .ready, line: line)
    }

    private func reload() throws { store = try Store.open(store.root) }

    func testStrictSendStillNeedsHigh() {
        XCTAssertEqual(run("send"), 4)
        XCTAssertEqual(last["code"] as? String, "thinking")
        XCTAssertNil(last["reviewType"])
        XCTAssertEqual(app.sends, 0)
    }

    func testTrialIsMarkedInEveryOutput() throws {
        XCTAssertEqual(trial("--dry-run"), 0)
        assertMarkedAsTrial()
        XCTAssertTrue(app.presses.isEmpty)
        XCTAssertEqual(run("status"), 0)
        XCTAssertEqual(last["reviewType"] as? String, "undecided")

        XCTAssertEqual(trial(), 0)
        assertMarkedAsTrial()
        XCTAssertEqual(app.sends, 1)
        // Only Send was pressed, so no model menu was opened.
        XCTAssertEqual(app.presses, [1012])

        XCTAssertEqual(run("wait", "--timeout", "10"), 7)
        assertMarkedAsTrial()
        try reload()
        try putResult()
        XCTAssertEqual(run("wait"), 0)
        assertMarkedAsTrial()
        XCTAssertEqual(
            last["selectorsAfterSend"] as? String, "no change seen")
        let result = last["result"] as? String ?? ""
        XCTAssertTrue(result.hasSuffix("round-01-native-neon-trial.md"))
        XCTAssertTrue(Files.exists(result))
        XCTAssertEqual(run("status"), 0)
        assertMarkedAsTrial()
    }

    func testFollowUpNeedsTheFlagAgain() throws {
        XCTAssertEqual(trial(), 0)
        try reload()
        try putResult()
        XCTAssertEqual(run("wait"), 0)
        XCTAssertEqual(run("followup", "--brief", base + "/brief.md"), 0)
        XCTAssertEqual(last["reviewType"] as? String, "undecided")
        XCTAssertEqual(last["trialRounds"] as? [Int], [1])

        XCTAssertEqual(run("send"), 4)
        XCTAssertEqual(app.sends, 1)
        XCTAssertEqual(trial(), 0)
        XCTAssertEqual(app.sends, 2)
        assertMarkedAsTrial()
        XCTAssertEqual(last["trialRounds"] as? [Int], [1, 2])
    }

    // MARK: Ongoing Task conversation without a mode selector

    private func startFollowUp(strictFirst: Bool = false) throws {
        app.nativeTask = !strictFirst
        XCTAssertEqual(strictFirst ? run("send") : trial(), 0)
        try reload()
        try putResult()
        XCTAssertEqual(run("wait"), 0)
        XCTAssertEqual(run("followup", "--brief", base + "/brief.md"), 0)
        try reload()
        app.nativeTask = true
        app.ongoing = true
    }

    /// Checks a dry run and a send, then restores the app.
    private func assertOngoingRefused(
        _ code: Int32 = 4, line: UInt = #line,
        change: () -> Void, undo: () -> Void
    ) {
        let (texts, presses) = (app.texts, app.presses.count)
        change()
        XCTAssertEqual(trial("--dry-run"), code, line: line)
        XCTAssertEqual(trial(), code, line: line)
        undo()
        XCTAssertEqual(app.sends, 1, line: line)
        XCTAssertEqual(app.texts, texts, line: line)
        XCTAssertEqual(app.presses.count, presses, line: line)
    }

    func testOngoingFollowUp() throws {
        try startFollowUp()
        for chinese in [true, false] {
            app.chinese = chinese
            XCTAssertEqual(trial("--dry-run"), 0)
        }
        XCTAssertEqual(trial(), 0)
        assertMarkedAsTrial()
        XCTAssertEqual(app.sends, 2)
        XCTAssertEqual(last["trialRounds"] as? [Int], [1, 2])
    }

    func testOngoingFollowUpNeedsEverySignal() throws {
        try startFollowUp()
        let app = app!
        let sent = app.messages
        let token = store.review.token(store.review.rounds[0])
        for name in ["", "指派任務", "Ask Gemini"] {
            assertOngoingRefused(
                change: { app.inputName = name },
                undo: { app.inputName = nil })
        }
        for role in ["AXStaticText", "AXButton"] {
            assertOngoingRefused(
                change: { app.headingRole = role },
                undo: { app.headingRole = "AXHeading" })
        }
        for other in ["BEGIN \(token)", "Please do something else"] {
            assertOngoingRefused(
                change: { app.messages = []; app.replyText = other },
                undo: { app.messages = sent; app.replyText = nil })
        }
        assertOngoingRefused(
            change: { app.chipInComposerArea = false },
            undo: { app.chipInComposerArea = true })
        for name in [nil, "gr-", store.review.folder + "0"] {
            let folder = app.folder
            assertOngoingRefused(
                change: { app.folder = name },
                undo: { app.folder = folder })
        }
        for name in ["對話", "任務", "Chat", "中", "思考程度"] {
            assertOngoingRefused(
                change: { app.extraButton = name },
                undo: { app.extraButton = nil })
        }
        assertOngoingRefused(
            change: { app.chatInMenu = true },
            undo: { app.chatInMenu = false })
        assertOngoingRefused(
            change: { app.mainWindow = nil },
            undo: { app.mainWindow = 1000 })
        assertOngoingRefused(
            change: { app.model = "Helium" }, undo: { app.model = "Neon" })
        assertOngoingRefused(
            change: { app.combinedLevel = "High" },
            undo: { app.combinedLevel = nil })
        assertOngoingRefused(
            change: { app.busy = true }, undo: { app.busy = false })
        assertOngoingRefused(
            3, change: { app.info.version = "1.160.0" },
            undo: { app.info.version = Flow.knownVersion })
        // Everything is restored, so the refusals had the stated causes.
        XCTAssertEqual(trial("--dry-run"), 0)
    }

    func testOngoingLayoutDoesNotLoosenOtherSends() throws {
        app.ongoing = true
        assertTrialRefused()
        app.ongoing = false
        try startFollowUp()
        app.combinedLevel = "High"
        XCTAssertEqual(run("send"), 4)
        XCTAssertEqual(last["code"] as? String, "mode")
        XCTAssertEqual(app.sends, 1)
    }

    func testOngoingFollowUpNeedsEarlierTrial() throws {
        try startFollowUp(strictFirst: true)
        assertOngoingRefused(change: {}, undo: {})
        XCTAssertEqual(last["code"] as? String, "mode")
    }

    func testRefusesAnyLevelOrHint() {
        for level in ["Low", "Medium", "High", "中", "高"] {
            app.combinedLevel = level
            assertTrialRefused()
        }
        app.combinedLevel = "Extended"
        assertTrialRefused()
        app.combinedLevel = nil
        for name in [
            "Low", "中", "思考程度", "思考程度：未知", "My thinking levels",
        ] {
            app.extraButton = name
            assertTrialRefused()
        }
        app.extraButton = nil
        app.nativeTask = false
        for level in ["High", "Low", "Extended", ""] {
            app.level = level
            assertTrialRefused()
        }
    }

    func testKeepsOtherChecks() {
        app.task = false
        assertTrialRefused()
        app.task = true
        app.model = "Helium"
        assertTrialRefused()
        app.model = "Neon"
        app.draft = "mine"
        assertTrialRefused()
        app.draft = ""
        app.folder = nil
        assertTrialRefused()
        app.folder = store.review.folder
        app.windowCount = 2
        assertTrialRefused()
        app.windowCount = 1
        app.sheet = true
        XCTAssertEqual(trial(), 6)
        app.sheet = false
        app.info.version = "1.159.6"
        XCTAssertEqual(trial(), 3)
        app.info.version = Flow.knownVersion
        usage = Data()
        XCTAssertEqual(trial(), 10)
        usage = usageJSON(weekly("0.5"))
        XCTAssertEqual(trial(), 9)
        XCTAssertEqual(app.sends, 0)
        XCTAssertTrue(app.presses.isEmpty)
    }

    func testLevelAppearingWhileTypingStopsTheTrial() {
        app.onText = { [app] in app!.combinedLevel = "Low" }
        XCTAssertEqual(trial(), 4)
        XCTAssertEqual(app.sends, 0)
        XCTAssertEqual(app.draft, "")
    }

    func testFlagIsOnlyForSendAndThisVersion() {
        for command in ["setup", "wait", "reconcile", "status"] {
            XCTAssertEqual(run(command, "--native-neon-trial"), 2)
        }
        XCTAssertEqual(trial("--app-version", "1.160.0"), 2)
        XCTAssertTrue(app.presses.isEmpty)
    }

    func testUncertainTrialStaysMarkedAndIsNotRepeated() {
        app.onSend = .nothing
        XCTAssertEqual(trial(), 5)
        assertMarkedAsTrial()
        XCTAssertEqual(run("status"), 0)
        assertMarkedAsTrial()
        XCTAssertEqual(trial(), 5)
        XCTAssertEqual(app.sends, 1)
        XCTAssertEqual(run("reconcile", "--person-confirms-not-sent"), 0)
        XCTAssertEqual(last["reviewType"] as? String, "undecided")
        XCTAssertEqual(last["trialRounds"] as? [Int], [])
    }

    func testFlagCannotRelabelStrictRound() {
        app.nativeTask = false
        XCTAssertEqual(run("send"), 0)
        XCTAssertEqual(last["reviewType"] as? String, "neon-high")
        XCTAssertEqual(trial(), 1)
        XCTAssertNil(last["reviewType"])
        XCTAssertEqual(run("status"), 0)
        XCTAssertEqual(last["formalReview"] as? Bool, true)
        XCTAssertEqual(app.sends, 1)
    }

    func testOpensStateWithoutTrialField() throws {
        let path = store.root + "/state.json"
        let data = try Files.read(path, limit: 1 << 20)!
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("trial"))
        XCTAssertEqual(run("status"), 0)
        XCTAssertEqual(last["status"] as? String, "ready")
        XCTAssertEqual(trial(), 0)
        assertMarkedAsTrial()
    }
}
