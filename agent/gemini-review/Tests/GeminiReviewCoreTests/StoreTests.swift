import XCTest
@testable import GeminiReviewCore

final class StoreTests: ReviewTestCase {
    private func create(_ name: String) throws -> (Store, [String]) {
        try Store.create(
            at: "\(base)/\(name)", brief: base + "/brief.md",
            source: base + "/source")
    }

    func testSnapshotSkipsSecretsAndLinks() throws {
        try put("secret", "source/.env.local")
        try put("secret", "source/server.pem")
        try put("outside", "outside.txt")
        try FileManager.default.createSymbolicLink(
            atPath: base + "/source/link",
            withDestinationPath: base + "/outside.txt")
        let (made, skipped) = try create("second")
        XCTAssertEqual(skipped, [".env.local", "link", "server.pem"])
        XCTAssertEqual(
            made.current.manifest.keys.sorted(),
            ["brief.md", "snapshot/a.swift"])
    }

    func testStateIsOutsideConnectedFolder() throws {
        let inside = try FileManager.default.subpathsOfDirectory(
            atPath: store.connected)
        XCTAssertEqual(inside.sorted(), [
            "round-01", "round-01/brief.md", "round-01/snapshot",
            "round-01/snapshot/a.swift",
        ])
    }

    func testRefusesUnsafeLocations() throws {
        assertFails(.usage) { _ = try create("source/review") }
        assertFails(.io) { _ = try create("review") }
        try Files.makeDirectory(base + "/.git")
        assertFails(.usage) { _ = try create("third") }
    }

    func testRefusesOversizedSource() throws {
        try Files.write(
            Data(count: Store.maxFileBytes + 1), to: base + "/source/big")
        assertFails(.io) { _ = try create("second") }
        XCTAssertFalse(Files.exists(base + "/second"))
    }

    func testFollowUpNeedsFinishedRound() {
        assertFails(.state) {
            _ = try store.followUp(brief: base + "/brief.md", source: nil)
        }
    }

    func testReportsReviewerEdits() throws {
        let round = store.connected + "/round-01"
        try Files.write(Data("x".utf8), to: round + "/snapshot/a.swift")
        try Files.write(Data("x".utf8), to: round + "/extra")
        XCTAssertEqual(
            store.changedFiles(),
            ["round-01/extra", "round-01/snapshot/a.swift"])
    }

    func testBriefOnlyFollowUpUsesLatestEarlierFiles() throws {
        let brief = base + "/brief.md"
        func prompt() -> String { store.review.prompt(store.current) }
        XCTAssertTrue(prompt().contains("files in round-01/snapshot."))
        try store.setStatus(.done)
        _ = try store.followUp(brief: brief, source: nil)
        try store.setStatus(.done)
        _ = try store.followUp(brief: brief, source: nil)
        XCTAssertTrue(prompt().contains("round-03/brief.md"))
        XCTAssertTrue(prompt().contains("This round adds no files."))
        XCTAssertTrue(prompt().contains("in round-01/snapshot."))
        XCTAssertFalse(prompt().contains("round-03/snapshot"))
        XCTAssertFalse(
            Files.exists(store.connected + "/round-03/snapshot"))

        try store.setStatus(.done)
        _ = try store.followUp(brief: brief, source: base + "/source")
        XCTAssertTrue(prompt().contains("files in round-04/snapshot."))
        XCTAssertFalse(prompt().contains("adds no files"))
    }

    func testBriefOnlyFollowUpNeedsUnchangedEarlierFiles() throws {
        let brief = base + "/brief.md"
        let file = store.connected + "/round-01/snapshot/a.swift"
        let original = try Files.read(file, limit: 1000)!
        try store.setStatus(.done)
        try Files.write(Data("x".utf8), to: file)
        assertFails(.state) {
            _ = try store.followUp(brief: brief, source: nil)
        }
        XCTAssertEqual(store.review.rounds.count, 1)
        try Files.write(original, to: file)
        _ = try store.followUp(brief: brief, source: nil)
        XCTAssertEqual(store.changedFiles(), [])
        try Files.write(Data("x".utf8), to: file)
        XCTAssertEqual(
            store.changedFiles(), ["round-01/snapshot/a.swift"])
    }

    func testRejectsLinkedResults() throws {
        try putResult()
        let moved = base + "/moved"
        try FileManager.default.moveItem(atPath: resultPath, toPath: moved)
        try FileManager.default.createSymbolicLink(
            atPath: resultPath, withDestinationPath: moved)
        assertFails(.invalidResult) { _ = try store.readReply() }
        try FileManager.default.removeItem(atPath: resultPath)
        try FileManager.default.linkItem(atPath: moved, toPath: resultPath)
        assertFails(.invalidResult) { _ = try store.readReply() }
    }

    func testRejectsEmptyAndHugeResults() throws {
        try putResult(" ")
        assertFails(.invalidResult) { _ = try store.readReply() }
        try putResult(String(repeating: "x", count: Store.maxResultBytes))
        assertFails(.invalidResult) { _ = try store.readReply() }
    }

    func testRemovesTerminalControls() throws {
        try putResult("a\u{1b}[31mb\u{202e}c\n\td")
        XCTAssertEqual(try store.readReply(), .complete("a[31mbc\n\td"))
    }

    func testPromptIsOneLineWithTokenLast() {
        let prompt = store.review.prompt(store.current)
        XCTAssertFalse(prompt.contains("\n"))
        XCTAssertTrue(
            prompt.hasSuffix(store.review.token(store.current)))
    }

    func testLockIsExclusive() throws {
        let lock = try store.lock()
        withExtendedLifetime(lock) {
            assertFails(.locked) { _ = try store.lock() }
        }
    }

    func testLabelParsing() {
        let labels = Vocabulary.chooseModel
        func name(_ text: String) -> String? {
            Vocabulary.remainder(text, around: labels)
        }
        XCTAssertEqual(name("Neon，選取模型"), "Neon")
        XCTAssertEqual(name("Neon, Choose model"), "Neon")
        XCTAssertEqual(name("Choose model: Neon"), "Neon")
        XCTAssertEqual(name("Choose model"), "")
        XCTAssertNil(name("Choose modelling"))
        XCTAssertNil(name("Neon"))
    }
}
