import XCTest
@testable import GeminiReviewCore

let observedFraction = "0.027316483"

func weekly(
    _ fraction: String = observedFraction, window: String = "weekly",
    reset: String = "\"2027-01-03T03:40:06Z\"", extra: String = ""
) -> String {
    """
    {"id":"gemini-weekly","name":"Weekly Limit Remaining",
     "window":"\(window)","remaining_fraction":\(fraction),
     "reset_time":\(reset)\(extra)}
    """
}

/// The sanitized shape observed from agy.
func usageJSON(
    _ bucket: String = weekly(), fiveHour: String = "1",
    other: String = "0", more: String = "", group: String = "",
    status: String = "SUCCESS", name: String = "usage"
) -> Data {
    Data("""
    {"status":"\(status)","command":{"name":"\(name)","data":{"groups":[
      {"name":"Gemini Models"\(group),"buckets":[\(bucket),
        {"id":"gemini-5h","window":"5h","remaining_fraction":\(fiveHour)}
        \(more)]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":\(other)}
      ]}]}}}
    """.utf8)
}

final class QuotaTests: ReviewTestCase {
    private var printed: [String] = []
    private var queries = 0
    private var drivers = 0
    private var usage: () throws -> Data = { usageJSON() }

    private func run(_ words: String...) -> Int32 {
        Tool(
            usage: { [self] in queries += 1; return try usage() },
            makeDriver: { [self] in drivers += 1; return app },
            clock: clock, output: { [self] in printed.append($0) }
        ).run(words)
    }

    /// Neither setup, a dry run nor a send may even create a UI driver.
    private func assertBlocked(
        _ code: Int32, _ data: Data, line: UInt = #line
    ) throws {
        usage = { data }
        let path = store.root
        XCTAssertEqual(run("route"), code, line: line)
        XCTAssertEqual(run("setup", "--review", path), code, line: line)
        XCTAssertEqual(
            run("send", "--review", path, "--dry-run"), code, line: line)
        XCTAssertEqual(
            try Store.open(path).current.status, .ready, line: line)
        XCTAssertEqual(run("send", "--review", path), code, line: line)
        XCTAssertEqual(queries, 4, line: line)
        assertUntouched(line: line)
        XCTAssertEqual(
            try Store.open(path).current.status,
            code == 9 ? .redirected : .ready, line: line)
        queries = 0
    }

    private func assertUntouched(line: UInt = #line) {
        XCTAssertEqual(drivers, 0, line: line)
        XCTAssertEqual(app.sends, 0, line: line)
        XCTAssertEqual(app.texts, 0, line: line)
        XCTAssertTrue(app.presses.isEmpty, line: line)
    }

    // MARK: Threshold

    func testAllowsAtMostThreePercent() {
        for value in ["0", "0.0299999999", observedFraction, "0.03", "3e-2"] {
            usage = { usageJSON(weekly(value)) }
            XCTAssertEqual(run("route"), 0, value)
        }
        XCTAssertEqual(run("send", "--review", store.root), 0)
        XCTAssertEqual(app.sends, 1)
    }

    func testJustAboveUsesAgy() throws {
        try assertBlocked(9, usageJSON(weekly("0.0300000001")))
    }

    func testRoundedThreePercentUsesAgy() throws {
        try assertBlocked(9, usageJSON(weekly("0.0304")))
    }

    func testFullQuotaUsesAgy() throws {
        try assertBlocked(9, usageJSON(weekly("1")))
    }

    func testOtherBucketsDoNotCount() throws {
        usage = { usageJSON(fiveHour: "1", other: "1") }
        XCTAssertEqual(run("route"), 0)
        queries = 0
        try assertBlocked(
            9, usageJSON(weekly("0.5"), fiveHour: "0", other: "0"))
    }

    // MARK: Unknown quota

    func testUnusableReports() throws {
        let reports: [String: Data] = [
            "empty": Data(),
            "not JSON": Data("quota: 2%".utf8),
            "trailing text": usageJSON() + Data("x".utf8),
            "no groups": Data("{\"status\":\"SUCCESS\"}".utf8),
            "failed": usageJSON(status: "ERROR"),
            "other command": usageJSON(name: "models"),
            "null": usageJSON(weekly("null")),
            "string": usageJSON(weekly("\"0.01\"")),
            "boolean": usageJSON(weekly("false")),
            "negative": usageJSON(weekly("-0.01")),
            "over one": usageJSON(weekly("1.01")),
            "missing bucket": usageJSON(
                "{\"id\":\"gemini-other\",\"window\":\"other\"}"),
            "missing fraction": usageJSON(
                "{\"id\":\"gemini-weekly\",\"window\":\"weekly\","
                    + "\"reset_time\":\"2027-01-03T03:40:06Z\"}"),
            "wrong window": usageJSON(weekly(window: "5h")),
            "duplicate": usageJSON(more: "," + weekly()),
            "second weekly": usageJSON(
                more: ",{\"id\":\"gemini-x\",\"window\":\"weekly\"}"),
            "disabled": usageJSON(weekly(extra: ",\"disabled\":true")),
            "not enabled": usageJSON(weekly(extra: ",\"enabled\":false")),
            "disabled group": usageJSON(group: ",\"disabled\":true"),
            "expired": usageJSON(
                weekly(reset: "\"2026-12-31T23:59:59Z\"")),
            "resets now": usageJSON(
                weekly(reset: "\"2027-01-01T00:00:00Z\"")),
            "bad reset": usageJSON(weekly(reset: "\"soon\"")),
            "no reset": usageJSON(weekly(reset: "null")),
        ]
        for (name, data) in reports {
            try XCTContext.runActivity(named: name) { _ in
                try assertBlocked(10, data)
            }
        }
    }

    func testFailedQueryBlocks() {
        usage = { throw QuotaPermit.unknown("agy timed out") }
        XCTAssertEqual(run("send", "--review", store.root), 10)
        assertUntouched()
    }

    func testSlowAnswerBlocks() {
        usage = { [clock] in clock!.now += 121; return usageJSON() }
        XCTAssertEqual(run("send", "--review", store.root), 10)
        assertUntouched()
    }

    func testRawReportIsNotShown() {
        for data in [
            usageJSON(weekly("0.987654")),
            usageJSON(weekly("\"private\""), name: "private"),
        ] {
            usage = { data }
            _ = run("route")
        }
        let text = printed.joined()
        XCTAssertFalse(text.contains("987"))
        XCTAssertFalse(text.contains("private"))
    }

    // MARK: Sending

    func testQuotaResetWhileTypingWithdrawsText() {
        app.onText = { [clock] in clock!.now += 60 }
        usage = {
            usageJSON(weekly(reset: "\"2027-01-01T00:00:30Z\""))
        }
        XCTAssertEqual(run("send", "--review", store.root), 10)
        XCTAssertEqual(app.sends, 0)
        XCTAssertEqual(app.draft, "")
        XCTAssertEqual(try Store.open(store.root).current.status, .ready)
    }

    func testRedirectedRoundNeverReturnsToApp() throws {
        usage = { usageJSON(weekly("0.5")) }
        XCTAssertEqual(run("send", "--review", store.root), 9)
        usage = { usageJSON() }
        XCTAssertEqual(run("send", "--review", store.root), 1)
        XCTAssertEqual(run("setup", "--review", store.root), 1)
        XCTAssertEqual(run("wait", "--review", store.root), 1)
        XCTAssertEqual(run(
            "followup", "--review", store.root,
            "--brief", base + "/brief.md"), 1)
        assertUntouched()
    }

    func testFollowUpAsksAgainAndCanBeRedirected() throws {
        XCTAssertEqual(run("send", "--review", store.root), 0)
        XCTAssertEqual(queries, 1)
        try putResult()
        XCTAssertEqual(run("wait", "--review", store.root), 0)
        XCTAssertEqual(run(
            "followup", "--review", store.root,
            "--brief", base + "/brief.md"), 0)
        XCTAssertEqual(queries, 1)
        usage = { usageJSON(weekly("0.9")) }
        let (made, presses) = (drivers, app.presses.count)
        XCTAssertEqual(run("send", "--review", store.root), 9)
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(drivers, made)
        XCTAssertEqual(app.presses.count, presses)
        XCTAssertEqual(app.sends, 1)
    }

    /// An uncertain App send must not be answered with "use agy".
    func testUncertainSendIsNotRedirected() throws {
        app.onSend = .nothing
        XCTAssertEqual(run("send", "--review", store.root), 5)
        usage = { usageJSON(weekly("0.9")) }
        XCTAssertEqual(run("send", "--review", store.root), 5)
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(app.sends, 1)
        XCTAssertEqual(try Store.open(store.root).current.status, .sending)
    }

    func testNoOptionSkipsTheCheck() {
        for option in ["--force", "--quota", "--usage-file", "--skip-quota"] {
            XCTAssertEqual(
                run("send", "--review", store.root, option, "0"), 2)
        }
        XCTAssertEqual(run("route", "0.01"), 2)
        XCTAssertEqual(queries, 0)
        assertUntouched()
    }

    func testDoctorNeedsNoQuota() {
        XCTAssertEqual(run("doctor"), 0)
        XCTAssertEqual(queries, 0)
        XCTAssertTrue(app.presses.isEmpty)
    }

    // MARK: Process runner, with system tools in place of agy

    func testRunnerPassesArgumentsWithoutShell() throws {
        let data = try AgyUsage.run("/bin/echo", ["$HOME; `id`", "*"])
        XCTAssertEqual(
            String(decoding: data, as: UTF8.self), "$HOME; `id` *\n")
    }

    func testRunnerHidesCallerEnvironment() throws {
        let data = try AgyUsage.run(
            "/usr/bin/env", [], environment: ["ONLY": "this"])
        let names = String(decoding: data, as: UTF8.self)
            .split(separator: "\n").map { $0.prefix { $0 != "=" } }
        XCTAssertTrue(names.contains("ONLY"))
        XCTAssertFalse(names.contains("HOME"))
        XCTAssertFalse(names.contains("PATH"))
    }

    func testRunnerFailures() {
        assertFails(.quotaUnknown) {
            _ = try AgyUsage.run("/usr/bin/false", [])
        }
        assertFails(.quotaUnknown) {
            _ = try AgyUsage.run(base + "/missing", [])
        }
        assertFails(.quotaUnknown) {
            _ = try AgyUsage.run("/usr/bin/yes", [], limit: 1000)
        }
        let start = Date()
        assertFails(.quotaUnknown) {
            _ = try AgyUsage.run("/bin/sleep", ["20"], timeout: 0.3)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
