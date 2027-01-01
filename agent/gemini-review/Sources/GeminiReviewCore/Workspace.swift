import Foundation

/// Saved with a review that is shown in the workspace folder.
struct SharedFolder: Codable {
    var folder: DirectoryMark
    var released: Bool
}

/// The fixed folder that a person connects to Gemini once. It shows one
/// review at a time. Its identity and all private data stay outside it.
public struct Workspace {
    /// Also the folder's label in Gemini.
    static let name = "GeminiReview"

    let home: String
    var folder: String { "\(home)/\(Self.name)" }
    private var state: String { home + "/.local/share/gemini-review" }
    var reviews: String { state + "/reviews" }
    private var record: String { state + "/workspace.json" }

    init(home: String) throws { self.home = try Files.realPath(home) }

    /// From the user database, so HOME cannot change it.
    public static func userHome() throws -> String {
        guard let user = getpwuid(getuid()), let path = user.pointee.pw_dir
        else { throw Failure(.io, "no home directory") }
        return String(cString: path)
    }

    /// Creates the folder, or checks the one created earlier.
    func setUp() throws {
        for path in [
            home + "/.local", home + "/.local/share", state, reviews,
        ] where !Files.exists(path) { try Files.makeDirectory(path) }
        _ = try Files.mark(state)
        let lock = try FileLock(state + "/workspace.lock")
        try withExtendedLifetime(lock) {
            if Files.exists(record) {
                _ = try check()
                return
            }
            if !Files.exists(folder) { try Files.makeDirectory(folder) }
            let mark = try Files.mark(folder)
            guard try entries().isEmpty else {
                throw Failure(.state, "\(folder) already holds something "
                    + "and was not created by this tool")
            }
            try Files.write(JSONEncoder().encode(mark), to: record)
        }
    }

    func lock() throws -> FileLock {
        guard Files.exists(record) else {
            throw Failure(.state, "no workspace yet; run gemini-review "
                + "workspace first")
        }
        return try FileLock(state + "/workspace.lock")
    }

    func check() throws -> DirectoryMark {
        guard let data = try Files.read(record, limit: 4096),
              let saved = try? JSONDecoder().decode(
                  DirectoryMark.self, from: data)
        else { throw Failure(.state, "no valid workspace record") }
        let mark = try Files.mark(folder)
        guard saved.path == folder, mark.isSameFolder(as: saved) else {
            throw Failure(.state, "\(folder) is not the folder that this "
                + "tool created; a person must check it")
        }
        return mark
    }

    func entries() throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder)
        } catch { throw Failure(.io, "cannot list \(folder)") }
    }

    /// What the folder holds, without names that are not from this tool.
    func contents() throws -> [String] {
        try entries().sorted().map {
            Review.isFolderName($0) ? $0 : "unknown item"
        }
    }

    /// Checks that a new review at `root` can be shown.
    func checkFree(for root: String) throws -> DirectoryMark {
        let mark = try check()
        let contents = try contents()
        guard contents.isEmpty else {
            throw Failure(.state, "\(folder) is in use: "
                + contents.prefix(3).joined(separator: ", ")
                + "; release that review, or move an unknown item away by "
                + "hand (.DS_Store counts too)")
        }
        var info = stat()
        let parent = (root as NSString).deletingLastPathComponent
        guard stat(parent, &info) == 0, Int64(info.st_dev) == mark.device
        else {
            throw Failure(.usage, "the review directory must be on the same "
                + "volume as \(folder)")
        }
        return mark
    }

    /// Keeps private data out of the folder, and reviews out of each other.
    func checkInput(root: String, source: String?, brief: String) throws {
        func overlap(_ one: String, _ two: String) -> Bool {
            let (one, two) = (one.lowercased() + "/", two.lowercased() + "/")
            return one.hasPrefix(two) || two.hasPrefix(one)
        }
        guard !overlap(root, folder),
              try !overlap(Files.realPath(brief), folder)
        else {
            throw Failure(.usage, "the review directory and the brief must "
                + "be outside \(folder)")
        }
        guard let source = try source.map(Files.realPath) else { return }
        guard ![root, folder, state].contains(where: {
            overlap(source, $0)
        }) else {
            throw Failure(.usage, "the source overlaps the workspace or "
                + "private review data")
        }
    }
}
