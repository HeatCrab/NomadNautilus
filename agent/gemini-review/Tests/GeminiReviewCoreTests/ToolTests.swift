import XCTest
@testable import GeminiReviewCore

/// Runs whole commands in process against the fake app.
final class ToolTests: ReviewTestCase {
    private var printed: [String] = []

    private func run(_ words: String...) -> Int32 {
        Tool(
            usage: { usageJSON() }, makeDriver: { [app] in app! },
            clock: clock,
            output: { [self] in printed.append($0) }
        ).run(words)
    }

    private var last: [String: Any] {
        let data = Data((printed.last ?? "").utf8)
        return (try? JSONSerialization.jsonObject(with: data))
            as? [String: Any] ?? [:]
    }

    func testWholeReview() throws {
        let path = base + "/cli"
        XCTAssertEqual(run(
            "prepare", "--review", path, "--brief", base + "/brief.md",
            "--source", base + "/source"), 0)
        XCTAssertEqual(last["model"] as? String, "Neon")
        XCTAssertEqual(last["reviewType"] as? String, "undecided")
        XCTAssertEqual(last["thinking"] as? String, "not verified")
        store = try Store.open(path)

        app.folder = nil
        XCTAssertEqual(run("setup", "--review", path), 0)
        app.folder = store.review.folder
        XCTAssertEqual(run("send", "--review", path, "--dry-run"), 0)
        XCTAssertEqual(app.sends, 0)
        XCTAssertEqual(run("wait", "--review", path), 1)
        XCTAssertEqual(run("send", "--review", path), 0)
        XCTAssertEqual(run("send", "--review", path), 1)
        XCTAssertEqual(run("wait", "--review", path, "--timeout", "10"), 7)
        try putResult()
        XCTAssertEqual(run("wait", "--review", path), 0)
        XCTAssertEqual(last["status"] as? String, "done")
        XCTAssertEqual(last["reviewType"] as? String, "neon-high")
        XCTAssertEqual(last["thinking"] as? String, "High")
        XCTAssertEqual(last["formalReview"] as? Bool, true)
        XCTAssertEqual(last["resultIsUntrusted"] as? Bool, true)
        XCTAssertEqual(
            last["selectorsAfterSend"] as? String, "no change seen")
        XCTAssertEqual(last["changedByReviewer"] as? [String], [])

        XCTAssertEqual(run(
            "followup", "--review", path, "--brief", base + "/brief.md"), 0)
        XCTAssertEqual(run("send", "--review", path), 0)
        XCTAssertEqual(last["round"] as? Int, 2)
        XCTAssertEqual(app.sends, 2)
    }

    func testExitCodes() {
        XCTAssertEqual(run(), 2)
        XCTAssertEqual(run("status", "--bogus"), 2)
        XCTAssertEqual(run("status", "--review"), 2)
        XCTAssertEqual(run("status", "--review", base), 1)
        XCTAssertEqual(
            run("wait", "--review", store.root, "--timeout", "1"), 2)
        app.model = "Other"
        XCTAssertEqual(run("send", "--review", store.root), 4)
        XCTAssertEqual(last["code"] as? String, "model")
        app.model = "Neon"
        app.sheet = true
        XCTAssertEqual(run("send", "--review", store.root), 6)
        app.sheet = false
        app.onSend = .nothing
        XCTAssertEqual(run("send", "--review", store.root), 5)
        XCTAssertEqual(run("reconcile", "--review", store.root), 5)
        XCTAssertEqual(run("doctor"), 0)
        XCTAssertEqual(run("--help"), 0)
    }

    func testModelAndLevelCannotBeLowered() throws {
        XCTAssertEqual(run(
            "prepare", "--review", base + "/low", "--brief",
            base + "/brief.md", "--source", base + "/source",
            "--thinking", "Low"), 2)
        XCTAssertFalse(Files.exists(base + "/low"))

        let path = store.root + "/state.json"
        var state = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: path)))
            as! [String: Any]
        state["model"] = "Lesser"
        state["thinking"] = "Low"
        try Files.write(
            JSONSerialization.data(withJSONObject: state), to: path)
        app.level = "Low"
        XCTAssertEqual(run("send", "--review", store.root), 4)
        app.level = "High"
        app.model = "Lesser"
        XCTAssertEqual(run("send", "--review", store.root), 4)
        XCTAssertEqual(app.sends, 0)
    }

    func testNoAccessibilityAccess() {
        let tool = Tool(
            usage: { usageJSON() },
            makeDriver: { throw Failure(.accessibilityDenied, "denied") },
            clock: clock, output: { [self] in printed.append($0) })
        XCTAssertEqual(tool.run(["doctor"]), 3)
        XCTAssertEqual(tool.run(["send", "--review", store.root]), 3)
        XCTAssertEqual(last["code"] as? String, "accessibility-denied")
    }
}
