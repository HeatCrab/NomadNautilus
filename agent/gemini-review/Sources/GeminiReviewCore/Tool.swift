import Foundation

/// The command line, with the UI driver supplied by the caller.
public struct Tool {
    static let usage = """
    usage: gemini-review COMMAND [options]

    Fallback for agy. setup, connect, attach and send work only while agy has
    at most 3% of its weekly Gemini quota left. They ask agy each time.

      route                                     ask agy which one to use
      doctor     [--tree] [--labels]            read-only UI diagnosis
      workspace                                 create or check the fixed
                                                folder ~/GeminiReview
      prepare    --review DIR --brief FILE --source DIR
                 [--workspace]                  show it in ~/GeminiReview
      release    --review DIR                   move it back out of there
      setup      --review DIR                   select Task, Neon and High
      connect    --review DIR [--dry-run]       connect the new folder once
      attach     --review DIR [--dry-run]       connect ~/GeminiReview again
      send       --review DIR [--dry-run]       verify, then send once
                 [--native-neon-trial]          experiment, not Neon High
      wait       --review DIR [--timeout SEC]   collect the result (10-7200)
      followup   --review DIR --brief FILE [--source DIR]
                 without --source, the latest earlier files are reviewed
      reconcile  --review DIR [--person-confirms-not-sent]
      status     --review DIR

    setup, send, wait and reconcile accept --app-version X for an app version
    other than \(Flow.knownVersion). Output is JSON, except doctor --tree.
    exit: 0 ok, 1 files or state, 2 usage, 3 app or access,
          4 refused, 5 send or connect outcome unknown, 6 person needed,
          7 timeout, 8 invalid result, 9 use agy, 10 quota unknown, blocked
    """

    private static let trialType = "native-neon-trial"

    private let usage: () throws -> Data
    private let makeDriver: () throws -> UIDriver
    private let clock: Clock
    private let home: () throws -> String
    private let output: (String) -> Void

    /// Only tests supply another `home`; no option can.
    public init(
        usage: @escaping () throws -> Data,
        makeDriver: @escaping () throws -> UIDriver,
        clock: Clock = SystemClock(),
        home: @escaping () throws -> String = Workspace.userHome,
        output: @escaping (String) -> Void
    ) {
        self.home = home
        self.usage = usage
        self.makeDriver = makeDriver
        self.clock = clock
        self.output = output
    }

    /// Returns the process exit code.
    public func run(_ words: [String]) -> Int32 {
        do {
            try dispatch(words)
            return 0
        } catch {
            let failure = error as? Failure ?? Failure(.io, "\(error)")
            var out: [String: Any] = [
                "ok": false, "code": failure.code.rawValue,
                "message": Store.sanitize(failure.message),
            ]
            if failure.trial {
                out["reviewType"] = Self.trialType
                out["formalReview"] = false
            }
            printJSON(out)
            return failure.exitCode
        }
    }

    private func dispatch(_ words: [String]) throws {
        let rest = Array(words.dropFirst())
        let command = words.first ?? ""
        switch command {
        case "route":
            _ = try Arguments(rest, values: [], flags: [])
            _ = try askQuota()
            printJSON(["ok": true, "route": "app"])

        case "doctor":
            let args = try Arguments(
                rest, values: [], flags: ["--tree", "--labels"])
            let snapshot = try makeDriver().snapshot()
            if args.has("--tree") {
                output(Doctor.tree(snapshot, labels: args.has("--labels")))
            } else {
                printJSON(Doctor.report(snapshot))
            }

        case "prepare":
            let args = try Arguments(rest, values: [
                "--review", "--brief", "--source",
            ], flags: ["--workspace"])
            let workspace = args.has("--workspace")
                ? try Workspace(home: home()) : nil
            let lock = try workspace?.lock()
            try withExtendedLifetime(lock) {
                let (store, skipped) = try Store.create(
                    at: args.need("--review"), brief: args.need("--brief"),
                    source: args.need("--source"), workspace: workspace)
                printFiles(store, skipped)
            }

        case "workspace":
            _ = try Arguments(rest, values: [], flags: [])
            let workspace = try Workspace(home: home())
            try workspace.setUp()
            printJSON([
                "ok": true, "connectFolder": workspace.folder,
                "reviewsFolder": workspace.reviews,
                "holds": try workspace.contents(),
            ])

        case "release":
            let args = try Arguments(rest, values: ["--review"], flags: [])
            try withStore(args) { store in
                try store.release()
                printJSON(describe(store))
            }

        case "followup":
            let args = try Arguments(
                rest, values: ["--review", "--brief", "--source"], flags: [])
            try withStore(args) { store in
                let skipped = try store.followUp(
                    brief: args.need("--brief"), source: args["--source"])
                printFiles(store, skipped)
            }

        case "status":
            let args = try Arguments(rest, values: ["--review"], flags: [])
            printJSON(describe(try Store.open(args.need("--review"))))

        case "connect":
            try connect(Arguments(
                rest, values: ["--review"], flags: ["--dry-run"]))

        case "attach":
            try attach(Arguments(
                rest, values: ["--review"], flags: ["--dry-run"]))

        case "setup", "send", "wait", "reconcile":
            try drive(command, rest)

        case "help", "--help", "-h":
            output(Self.usage)

        default:
            throw Failure(.usage, "unknown command; try --help")
        }
    }

    private func attach(_ args: Arguments) throws {
        let dryRun = args.has("--dry-run")
        try withStore(args) { store in
            try store.checkAttachable()
            let uiLock = try lockUI()
            let connected = try withExtendedLifetime(uiLock) {
                let permit = try askQuota()
                return try makeFlow(Flow.knownVersion).attach(
                    store, dryRun: dryRun, permit: permit, renew: askQuota)
            }
            var out = describe(store)
            out["dryRun"] = dryRun
            out["folderConnected"] = connected
            printJSON(out)
        }
    }

    private func connect(_ args: Arguments) throws {
        let dryRun = args.has("--dry-run")
        try withStore(args) { store in
            _ = try store.checkConnectable()
            let uiLock = try lockUI()
            try withExtendedLifetime(uiLock) {
                let permit = try askQuota()
                try makeFlow(Flow.knownVersion).connect(
                    store, dryRun: dryRun, permit: permit, renew: askQuota)
            }
            var out = describe(store)
            out["dryRun"] = dryRun
            out["folderConnected"] = !dryRun
            out["pathProven"] = true
            printJSON(out)
        }
    }

    private func drive(_ command: String, _ words: [String]) throws {
        var values: Set<String> = ["--review", "--app-version"]
        if command == "wait" { values.insert("--timeout") }
        let flags: [String: Set<String>] = [
            "send": ["--dry-run", "--native-neon-trial"],
            "reconcile": ["--person-confirms-not-sent"],
        ]
        let args = try Arguments(
            words, values: values, flags: flags[command] ?? [])
        guard let timeout = Double(args["--timeout"] ?? "900"),
              (10...7200).contains(timeout)
        else { throw Failure(.usage, "--timeout must be 10 to 7200") }
        let version = args["--app-version"] ?? Flow.knownVersion
        let trial = args.has("--native-neon-trial")
        guard !trial || version == Flow.knownVersion else {
            throw Failure(.usage, "the trial supports only app version "
                + Flow.knownVersion)
        }

        // A long wait only reads, so it does not block the workspace.
        try withStore(args, locksWorkspace: command != "wait") { store in
            do {
                try drive(command, args, store, version, timeout, trial)
            } catch var failure as Failure {
                failure.trial = isTrial(store.current, checked: trial) == true
                throw failure
            }
        }
    }

    private func drive(
        _ command: String, _ args: Arguments, _ store: Store,
        _ version: String, _ timeout: Double, _ trial: Bool
    ) throws {
        if command == "wait" {
            try Flow.checkSent(store.current)
            if store.current.status != .done {
                try store.checkShared(alone: false)
            }
            // Waiting needs only the file; the UI adds early notice.
            let flow = (try? makeDriver()).map {
                Flow(driver: $0, clock: clock, version: version)
            }
            try Flow.wait(store, flow: flow, clock: clock, timeout: timeout)
            var out = describe(store)
            out["changedByReviewer"] = store.changedFiles()
            return printJSON(out)
        }
        let uiLock = try lockUI()
        try withExtendedLifetime(uiLock) {
            if command == "reconcile" {
                // Only reads the UI, so it needs no quota.
                try store.checkShared(alone: false)
                return try makeFlow(version).reconcile(
                    store, personSaysNotSent:
                        args.has("--person-confirms-not-sent"))
            }
            // A round that cannot be sent must not be sent to agy.
            try Flow.checkSendable(store.current)
            try store.checkShared()
            let dryRun = args.has("--dry-run")
            let permit: QuotaPermit
            do { permit = try askQuota() } catch let failure as Failure {
                if failure.code == .useAgy, command == "send", !dryRun {
                    try store.setStatus(.redirected)
                }
                throw failure
            }
            let flow = try makeFlow(version)
            if command == "setup" {
                try flow.setUp(permit: permit)
            } else {
                try flow.send(
                    store, dryRun: dryRun, trial: trial, permit: permit)
            }
        }
        printJSON(describe(store, checked: command == "send" ? trial : nil))
    }

    /// Nil while undecided. Once sent, only the saved type counts.
    private func isTrial(_ round: Round, checked: Bool?) -> Bool? {
        [.ready, .redirected].contains(round.status)
            ? checked : round.trial == true
    }

    private func makeFlow(_ version: String) throws -> Flow {
        Flow(driver: try makeDriver(), clock: clock, version: version)
    }

    private func askQuota() throws -> QuotaPermit {
        let started = clock.date
        let data = try usage()
        return try QuotaPermit(
            usage: data, started: started, now: clock.date)
    }

    /// Opens the store twice: state may change until the lock is held.
    private func withStore(
        _ args: Arguments, locksWorkspace: Bool = true,
        _ body: (Store) throws -> Void
    ) throws {
        let path = try args.need("--review")
        let lock = try Store.open(path).lock()
        try withExtendedLifetime(lock) {
            let store = try Store.open(path)
            if store.review.shared != nil {
                store.workspace = try Workspace(home: home())
            }
            let shared = locksWorkspace ? try store.workspace?.lock() : nil
            try withExtendedLifetime(shared) { try body(store) }
        }
    }

    /// One UI driver per user session.
    private func lockUI() throws -> FileLock {
        try FileLock(
            Files.userTemporaryDirectory() + "gemini-review-ui.lock")
    }

    /// `checked` is the type just verified by a dry run.
    private func describe(
        _ store: Store, checked: Bool? = nil
    ) -> [String: Any] {
        let round = store.current
        let type: String, thinking: String
        switch isTrial(round, checked: checked) {
        case true?:
            (type, thinking) = (Self.trialType, "unspecified by the app")
        case false?: (type, thinking) = ("neon-high", Flow.thinking)
        case nil: (type, thinking) = ("undecided", "not verified")
        }
        var out: [String: Any] = [
            "ok": true, "round": round.number,
            "status": round.status.rawValue, "model": Flow.model,
            "thinking": thinking, "reviewType": type,
            "formalReview": type == "neon-high",
            "trialRounds": store.review.rounds.filter { $0.trial == true }
                .map(\.number),
            "reviewsFilesIn": store.review.path(store.review.input(of: round))
                + "/snapshot",
            "connectFolder": store.folderToConnect,
        ]
        if let shared = store.review.shared {
            out["workspace"] = true
            out["released"] = shared.released
        }
        if round.status == .done {
            out["result"] = store.acceptedPath
            out["resultIsUntrusted"] = true
            out["selectorsAfterSend"] = round.selectors ?? "not observed"
        }
        return out
    }

    private func printFiles(_ store: Store, _ skipped: [String]) {
        var out = describe(store)
        out["files"] = store.current.manifest.keys.sorted()
        out["skipped"] = skipped
        printJSON(out)
    }

    private func printJSON(_ object: [String: Any]) {
        let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        output(String(decoding: data ?? Data("{}".utf8), as: UTF8.self))
    }
}

private struct Arguments {
    private var values: [String: String] = [:]
    private var flags: Set<String> = []

    init(_ words: [String], values: Set<String>, flags: Set<String>) throws {
        var rest = words[...]
        while let word = rest.popFirst() {
            if flags.contains(word) {
                self.flags.insert(word)
            } else if values.contains(word), self.values[word] == nil,
                      let value = rest.popFirst(), !value.isEmpty,
                      !value.hasPrefix("--") {
                self.values[word] = value
            } else {
                throw Failure(.usage, "unexpected or incomplete \(word)")
            }
        }
    }

    func has(_ flag: String) -> Bool { flags.contains(flag) }
    subscript(_ name: String) -> String? { values[name] }
    func need(_ name: String) throws -> String {
        guard let value = values[name] else {
            throw Failure(.usage, "\(name) is required")
        }
        return value
    }
}
