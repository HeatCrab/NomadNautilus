import Foundation

/// Proof that agy's weekly Gemini quota was just seen to be nearly used up.
/// Only `init(usage:...)` can create one, and setup and send require one.
public struct QuotaPermit {
    /// A fraction, as agy reports it. Never compare a rounded percentage.
    static let threshold = 0.03
    static let maxAge: TimeInterval = 120

    private let checked: Date
    private let reset: Date

    /// `started` is when the query began, `now` when its output arrived.
    init(usage: Data, started: Date, now: Date) throws {
        guard let report = try? JSONDecoder().decode(
            Report.self, from: usage)
        else { throw Self.unknown("its output was not understood") }
        guard report.status == "SUCCESS", report.command.name == "usage"
        else { throw Self.unknown("it did not report success") }

        let found = report.command.data.groups.flatMap { group in
            group.buckets.filter { $0.id == "gemini-weekly" }
                .map { (group, $0) }
        }
        guard found.count == 1, let (group, bucket) = found.first else {
            throw Self.unknown("expected one gemini-weekly entry, found "
                + "\(found.count)")
        }
        guard bucket.window == "weekly",
              group.buckets.filter({ $0.window == "weekly" }).count == 1
        else { throw Self.unknown("the weekly entry is ambiguous") }
        guard group.disabled != true, group.enabled != false,
              bucket.disabled != true, bucket.enabled != false
        else { throw Self.unknown("the weekly entry is disabled") }
        guard let left = bucket.remaining_fraction, (0...1).contains(left)
        else { throw Self.unknown("the remaining quota is invalid") }
        guard let text = bucket.reset_time, let reset = Self.date(text)
        else { throw Self.unknown("the reset time is invalid") }

        checked = started
        self.reset = reset
        try check(now)
        guard left <= Self.threshold else {
            throw Failure(.useAgy, "agy has more than 3% of its weekly "
                + "Gemini quota left; use agy and give it the full context, "
                + "as it cannot see app conversations. Nothing was sent")
        }
    }

    /// Call again right before sending: the quota may have reset since.
    func check(_ now: Date) throws {
        let age = now.timeIntervalSince(checked)
        guard now < reset else {
            throw Self.unknown("the reported quota period has ended")
        }
        guard (0...Self.maxAge).contains(age) else {
            throw Self.unknown("the quota check is too old")
        }
    }

    static func unknown(_ reason: String) -> Failure {
        Failure(.quotaUnknown, "cannot confirm agy's weekly quota: "
            + "\(reason). The app is blocked and nothing was sent")
    }

    private static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        if let date = format.date(from: text) { return date }
        format.formatOptions.insert(.withFractionalSeconds)
        return format.date(from: text)
    }

    private struct Report: Decodable {
        struct Command: Decodable {
            let name: String
            let data: Usage
        }
        struct Usage: Decodable { let groups: [Group] }
        struct Group: Decodable {
            let buckets: [Bucket]
            let disabled: Bool?
            let enabled: Bool?
        }
        struct Bucket: Decodable {
            let id: String
            let window: String?
            let remaining_fraction: Double?
            let reset_time: String?
            let disabled: Bool?
            let enabled: Bool?
        }
        let status: String
        let command: Command
    }
}

/// Runs `agy usage --json`. Raw output and errors are never shown.
public enum AgyUsage {
    public static func fetch() throws -> Data {
        guard let user = getpwuid(getuid()) else {
            throw QuotaPermit.unknown("no user record")
        }
        let home = String(cString: user.pointee.pw_dir)
        let name = String(cString: user.pointee.pw_name)
        // Fixed places and a clean environment: PATH, HOME or agy settings
        // of the caller must not be able to substitute another answer.
        let places = [
            home + "/.local/bin/agy", "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        guard let path = places.first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else { throw QuotaPermit.unknown("agy was not found") }
        return try run(path, ["usage", "--json"], environment: [
            "HOME": home, "USER": name, "LOGNAME": name,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
            "TMPDIR": Files.userTemporaryDirectory(),
        ])
    }

    static func run(
        _ path: String, _ arguments: [String],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30, limit: Int = 1 << 20
    ) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        let ended = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch {
            throw QuotaPermit.unknown("agy did not start")
        }
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }

        let clock = ProcessInfo.processInfo
        let deadline = clock.systemUptime + timeout
        let file = pipe.fileHandleForReading.fileDescriptor
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        // A plain read could outlast the timeout, so poll before each one.
        while true {
            let left = deadline - clock.systemUptime
            guard left > 0 else {
                throw QuotaPermit.unknown("agy timed out")
            }
            var request = pollfd(fd: file, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, Int32(min(left, 1) * 1000) + 1)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            let count = ready < 0 ? -1 : read(file, &buffer, buffer.count)
            guard count >= 0 else {
                throw QuotaPermit.unknown("agy's output was unreadable")
            }
            if count == 0 { break }
            data.append(contentsOf: buffer[..<count])
            guard data.count <= limit else {
                throw QuotaPermit.unknown("agy's output was too large")
            }
        }
        let left = max(0, deadline - clock.systemUptime)
        guard ended.wait(timeout: .now() + left) == .success else {
            throw QuotaPermit.unknown("agy timed out")
        }
        guard process.terminationReason == .exit,
              process.terminationStatus == 0
        else { throw QuotaPermit.unknown("agy failed") }
        return data
    }
}
