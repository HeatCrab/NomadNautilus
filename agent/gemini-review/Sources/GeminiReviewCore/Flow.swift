import Foundation

/// Drives one review through the UI. Every gate fails closed.
public final class Flow {
    public static let bundleID = "com.google.GeminiMacOS"
    public static let knownVersion = "1.159.5.1849"
    /// Fixed here, not in options or saved state, so nothing can lower them.
    static let model = "Neon"
    static let thinking = "High"

    let driver: UIDriver
    let clock: Clock
    private let version: String

    public init(
        driver: UIDriver, clock: Clock = SystemClock(),
        version: String = Flow.knownVersion
    ) {
        self.driver = driver
        self.clock = clock
        self.version = version
    }

    // MARK: Commands

    /// Selects Task, model and thinking level in a fresh main window.
    public func setUp(permit: QuotaPermit) throws {
        try permit.check(clock.date)
        var screen = try freshMain()
        if screen.mode != .task {
            guard let item = screen.menuItem(Vocabulary.switchToTask),
                  item.enabled
            else {
                throw Failure(.mode, "no usable Switch to Task menu item; "
                    + "open a new Task window by hand")
            }
            try? driver.press(item)
            guard let next = poll(5, { () -> Screen? in
                let now = try self.freshMain()
                return now.mode == .task ? now : nil
            }) else {
                throw Failure(.mode, "could not verify Task mode")
            }
            screen = next
        }
        screen = try chooseModel(Self.model, from: screen)
        try chooseThinking(Self.thinking, from: screen)
    }

    static func checkSendable(_ round: Round) throws {
        switch round.status {
        case .ready: break
        case .sending:
            throw Failure(.sendUncertain, "an earlier send has an unknown "
                + "outcome; run wait or reconcile, do not send again")
        case .sent, .done:
            throw Failure(.state, "round \(round.number) was already sent")
        case .redirected:
            throw Failure(.state, "this review moved to agy; prepare a new "
                + "review to use the app again")
        }
    }

    static func checkSent(_ round: Round) throws {
        guard ![.ready, .redirected].contains(round.status) else {
            throw Failure(.state, "this round was not sent")
        }
    }

    /// `trial` accepts Task Neon without any thinking level shown. It does
    /// not stand for High, and is saved with the round.
    public func send(
        _ store: Store, dryRun: Bool = false, trial: Bool = false,
        permit: QuotaPermit
    ) throws {
        let round = store.current
        try Self.checkSendable(round)
        try permit.check(clock.date)
        try store.checkShared()
        let changed = store.changedFiles()
        guard changed.isEmpty else {
            throw Failure(.state, "round files changed since creation: "
                + changed.prefix(5).joined(separator: ", "))
        }

        let first = try verify(store, draft: "", trial: trial)
        if dryRun { return }
        let prompt = store.review.prompt(round)
        let button: Node
        do {
            try driver.setText(first.composer, prompt)
            _ = poll(3) {
                let now = try self.screen(first.window.id)
                return now.draft == prompt
                    && now.button(Vocabulary.send)?.enabled == true
                    ? true : nil
            }
            let last = try verify(store, draft: prompt, trial: trial)
            guard last.window.id == first.window.id,
                  last.composer.id == first.composer.id
            else {
                throw Failure(.ambiguousTarget, "the window changed while "
                    + "the message was entered")
            }
            guard let found = last.button(Vocabulary.send), found.enabled
            else {
                throw Failure(.textNotAccepted, "no single enabled Send "
                    + "button after entering the message")
            }
            button = found
            try store.checkShared()
            try permit.check(clock.date)
            try store.setStatus(.sending, trial: trial)
        } catch {
            throw withdraw(prompt, from: first, after: error)
        }

        // From here on any problem is an unknown outcome, never a retry.
        let pressed = Result { try driver.press(button) }
        let token = store.review.token(round)
        let seen = poll(20) { () -> Bool? in
            let now = try self.screen(first.window.id)
            return now.showsMessage(token) && !now.draft.contains(token)
                ? true : nil
        }
        guard seen == true else {
            var detail = ""
            if case .failure(let error) = pressed { detail = " (\(error))" }
            throw Failure(.sendUncertain, "Send was pressed but the message "
                + "was not seen in the conversation\(detail)")
        }
        try store.setStatus(.sent)
    }

    /// Polls for the result file. The UI is only read, to report prompts.
    public static func wait(
        _ store: Store, flow: Flow?, clock: Clock = SystemClock(),
        timeout: TimeInterval
    ) throws {
        try checkSent(store.current)
        if store.current.status == .done { return }
        let deadline = clock.now + timeout
        var nextLook = clock.now
        var previous = Store.Reply.absent
        var changes: Set<String> = []
        var looked = false
        func look() {
            guard let found = flow?.selectorChanges(store) else { return }
            looked = true
            changes.formUnion(found)
        }
        while true {
            let reply = try store.readReply()
            // Two equal reads guard against a file still being replaced.
            if case .complete(let body) = reply, reply == previous {
                look()
                return try store.accept(body, selectors: !changes.isEmpty
                    ? "changed: " + changes.sorted().joined(separator: ", ")
                    : looked ? "no change seen" : "not observed")
            }
            previous = reply
            if clock.now >= nextLook {
                nextLook = clock.now + 10
                if flow?.asksPermission(store) == true {
                    throw Failure(.needsUser, "Gemini is asking for "
                        + "permission; decide in the app, then run wait "
                        + "again")
                }
                look()
            }
            guard clock.now < deadline else {
                let state = reply == .partial
                    ? "a result file without valid BEGIN and END lines"
                    : "no stable result file"
                throw Failure(.timeout, "\(state) after \(Int(timeout)) s; "
                    + "check the app, then run wait again")
            }
            clock.sleep(2)
        }
    }

    /// Resolves an unknown send from evidence, or from a person's word.
    public func reconcile(_ store: Store, personSaysNotSent: Bool) throws {
        guard store.current.status == .sending else {
            throw Failure(.state, "nothing to reconcile")
        }
        let token = store.review.token(store.current)
        let snapshot = try read()
        let screens = snapshot.windows.compactMap {
            try? Screen(window: $0, in: snapshot)
        }
        if try store.readReply() != .absent
            || screens.contains(where: { $0.showsMessage(token) }) {
            return try store.setStatus(.sent)
        }
        guard personSaysNotSent else {
            throw Failure(.sendUncertain, "no evidence of the message; "
                + "scroll to it in the app and retry")
        }
        // The next send must choose its type again.
        try store.setStatus(.ready, trial: false)
    }

    // MARK: Gates

    func read() throws -> Snapshot {
        var snapshot = try driver.snapshot()
        for _ in 0..<2 where !snapshot.complete {
            clock.sleep(0.3)
            snapshot = try driver.snapshot()
        }
        guard snapshot.app.bundleID == Self.bundleID,
              snapshot.app.signedByGoogle
        else {
            throw Failure(.appIdentity, "target is not the signed Gemini app")
        }
        guard snapshot.app.version == version else {
            throw Failure(.appVersion, "app is \(snapshot.app.version), "
                + "expected \(version); run doctor, then pass --app-version")
        }
        guard snapshot.complete else {
            throw Failure(.uiUnreadable, "the accessibility tree could not "
                + "be read completely")
        }
        return snapshot
    }

    func screen(_ id: Int) throws -> Screen {
        let snapshot = try read()
        guard let window = snapshot.windows.first(where: { $0.id == id })
        else { throw Failure(.noTarget, "the window closed") }
        return try Screen(window: window, in: snapshot)
    }

    func checkPrompts(_ snapshot: Snapshot) throws {
        guard !snapshot.windows.contains(where: {
            Screen.isDialog($0) || Screen.asksPermission($0)
        }) else {
            throw Failure(.needsUser, "a dialog or permission request is "
                + "open in Gemini; close it by hand")
        }
    }

    func freshMain() throws -> Screen {
        let snapshot = try read()
        try checkPrompts(snapshot)
        guard let window = snapshot.windows.first(where: {
            $0.id == snapshot.mainWindowID
        }) else {
            throw Failure(.noTarget, "no main window; click a new Task "
                + "window")
        }
        let screen = try Screen(window: window, in: snapshot)
        guard screen.draft.isEmpty else {
            throw Failure(.draftPresent, "the message field is not empty")
        }
        guard screen.looksFresh, !screen.busy else {
            throw Failure(.notFresh, "the main window shows a conversation; "
                + "open a new Task window")
        }
        return screen
    }

    /// Finds the single window proven to belong to this review and checks
    /// mode, model and draft in the same snapshot.
    private func locate(
        _ store: Store, draft: String, trial: Bool = false
    ) throws -> Screen {
        let snapshot = try read()
        try checkPrompts(snapshot)
        let review = store.review
        let earlier = review.rounds.dropLast().last
        let shared = review.shared != nil
        let label = shared ? Workspace.name : review.folder
        let connectByHand = Failure(.noTarget, "no matching window has the "
            + "folder \(label), and nothing else, connected; connect "
            + "\(store.folderToConnect) by hand"
            + (earlier == nil ? " in a new Task window" : ""))
        let matches = snapshot.windows.compactMap {
            try? Screen(window: $0, in: snapshot)
        }.filter { screen in
            earlier.map { screen.showsMessage(review.token($0)) }
                ?? (shared ? screen.connectsOnly(label)
                    : screen.showsFolder(label))
        }
        guard let screen = matches.first else {
            throw earlier == nil ? connectByHand
                : Failure(.noTarget, "no window shows the previous round; "
                    + "open that conversation and scroll to its last request")
        }
        guard matches.count == 1 else {
            throw Failure(.ambiguousTarget, "several windows match")
        }
        guard !shared || screen.connectsOnly(label) else {
            throw connectByHand
        }
        // The workspace label says nothing about the review, so a new
        // conversation must not show any review at all.
        let isNew = shared && earlier == nil
        guard screen.reviewIDs.isSubset(of: isNew ? [] : [review.folder])
        else {
            throw Failure(.foreignReview, "the window also shows another "
                + "review")
        }
        guard !isNew || !screen.asksForFollowUp else {
            throw Failure(.notFresh, "the window already holds a "
                + "conversation")
        }
        guard !screen.busy else {
            throw Failure(.busy, "Gemini is still responding")
        }
        guard earlier != nil || screen.looksFresh else {
            throw Failure(.notFresh, "the window already holds a "
                + "conversation")
        }
        let ongoing = trial && version == Self.knownVersion
            && review.rounds.dropLast().allSatisfy {
                $0.trial == true && $0.status == .done
            }
            && earlier.map {
                screen.isOngoingTask(
                    folder: label,
                    requestStart: review.requestStart($0),
                    token: review.token($0))
            } == true
        guard screen.mode == .task || ongoing else {
            throw Failure(.mode, "Task mode not verified: "
                + screen.mode.rawValue)
        }
        try check(model: Self.model, in: screen)
        guard screen.draft == draft else {
            throw draft.isEmpty
                ? Failure(.draftPresent, "the message field is not empty")
                : Failure(.textNotAccepted, "the message field does not "
                    + "hold exactly the request")
        }
        return screen
    }

    private func verify(
        _ store: Store, draft: String, trial: Bool
    ) throws -> Screen {
        let first = try locate(store, draft: draft, trial: trial)
        if trial {
            if let level = try first.thinkingLevel() {
                throw Failure(.thinking, "the app shows thinking level "
                    + "\(level); the trial is only for no level at all")
            }
            guard first.hasNoThinkingHint else {
                throw Failure(.thinking, "a thinking control is present but "
                    + "its level is unclear")
            }
            return first
        }
        let wanted = Self.thinking
        if let level = try first.thinkingLevel() {
            try check(level, wanted)
            return first
        }
        // The level may be listed only inside the model menu.
        let open = try openModelMenu(first)
        let level = Result { try open.thinkingLevel() }
        try closeMenu(first)
        try check(level.get(), wanted)
        let again = try locate(store, draft: draft)
        guard again.window.id == first.window.id,
              again.composer.id == first.composer.id
        else {
            throw Failure(.ambiguousTarget, "the window changed during "
                + "verification")
        }
        return again
    }

    func check(model: String, in screen: Screen) throws {
        guard let seen = screen.model else {
            throw Failure(.model, "no single, consistent model selector "
                + "found")
        }
        guard seen.lowercased() == model.lowercased() else {
            throw Failure(.model, "model is \(seen), requested \(model)")
        }
    }

    private func check(_ level: String?, _ wanted: String) throws {
        guard let level else {
            throw Failure(.thinking, "no thinking level found")
        }
        guard Vocabulary.sameLevel(level, wanted) else {
            throw Failure(.thinking, "thinking level is \(level), "
                + "requested \(wanted)")
        }
    }

    private func asksPermission(_ store: Store) -> Bool {
        let token = store.review.token(store.current)
        guard let snapshot = try? read() else { return false }
        return snapshot.windows.contains { window in
            guard Screen.asksPermission(window) else { return false }
            if Screen.isDialog(window) { return true }
            return (try? Screen(window: window, in: snapshot))?
                .showsMessage(token) == true
        }
    }

    /// Model or level now shown in this conversation if not as requested.
    /// Nil if the conversation or its model cannot be seen.
    private func selectorChanges(_ store: Store) -> [String]? {
        let token = store.review.token(store.current)
        guard let snapshot = try? read(),
              let screen = snapshot.windows.compactMap({
                  try? Screen(window: $0, in: snapshot)
              }).first(where: { $0.showsMessage(token) }),
              let model = screen.model
        else { return nil }
        var changes: [String] = []
        if model.lowercased() != Self.model.lowercased() {
            changes.append("model \(model)")
        }
        if store.current.trial == true {
            if !screen.hasNoThinkingHint {
                changes.append("a thinking control appeared")
            }
        } else if let level = try? screen.thinkingLevel(),
                  !Vocabulary.sameLevel(level, Self.thinking) {
            changes.append("thinking \(level)")
        }
        return changes.map(Store.sanitize)
    }

    // MARK: Actions

    private func chooseModel(
        _ model: String, from start: Screen
    ) throws -> Screen {
        var screen = start
        var seen: Set<String> = []
        while true {
            guard let name = screen.model else {
                throw Failure(.model, "no single model selector found")
            }
            if name.lowercased() == model.lowercased() { return screen }
            guard seen.insert(name).inserted, seen.count <= 8 else {
                throw Failure(.model, "\(model) is not offered; the app is "
                    + "now on \(name)")
            }
            guard let item = screen.menuItem(Vocabulary.nextModel),
                  item.enabled
            else {
                throw Failure(.model, "no usable Next Model menu item; "
                    + "select \(model) by hand")
            }
            try? driver.press(item)
            guard let next = poll(5, { () -> Screen? in
                let now = try self.freshMain()
                return now.model != nil && now.model != name ? now : nil
            }) else {
                throw Failure(.model, "the model did not change from \(name)")
            }
            screen = next
        }
    }

    private func chooseThinking(_ level: String, from start: Screen) throws {
        var screen = start
        var opened = false
        if let now = try screen.thinkingLevel(),
           Vocabulary.sameLevel(now, level) { return }
        if screen.thinkingControls.isEmpty {
            screen = try openModelMenu(screen)
            opened = true
        }
        if let now = try? screen.thinkingLevel(),
           Vocabulary.sameLevel(now, level) {
            if opened { try closeMenu(start) }
            return
        }
        if screen.thinkingOption(level) == nil,
           let control = screen.thinkingControls.first?.node,
           control.role != "AXStaticText" {
            try? driver.press(control)
            opened = true
            screen = poll(3) {
                let now = try self.screen(start.window.id)
                return now.thinkingOption(level) != nil ? now : nil
            } ?? screen
        }
        guard let option = screen.thinkingOption(level) else {
            if opened { try? closeMenu(start) }
            throw Failure(.thinking, "cannot select \(level); select it by "
                + "hand")
        }
        try? driver.press(option)
        clock.sleep(0.5)
        try closeMenu(start)
        screen = try self.screen(start.window.id)
        var now = try screen.thinkingLevel()
        if now == nil {
            now = try openModelMenu(screen).thinkingLevel()
            try closeMenu(screen)
        }
        try check(now, level)
    }

    private func openModelMenu(_ screen: Screen) throws -> Screen {
        guard let selector = screen.modelSelector else {
            throw Failure(.model, "no single model selector found")
        }
        // Opening a native menu can time out the press although it worked,
        // so only the next snapshot counts.
        try? driver.press(selector)
        guard let open = poll(3, { () -> Screen? in
            let now = try self.screen(screen.window.id)
            return now.thinkingControls.isEmpty ? nil : now
        }) else {
            try? closeMenu(screen)
            throw Failure(.thinking, "no thinking level found")
        }
        return open
    }

    private func closeMenu(_ screen: Screen) throws {
        let id = screen.window.id
        guard let popup = try self.screen(id).popup else { return }
        try? driver.dismiss(popup)
        let closed = { () -> Bool? in
            try self.screen(id).popup == nil ? true : nil
        }
        if poll(1.5, closed) == true { return }
        if let selector = try self.screen(id).modelSelector {
            try? driver.press(selector)
        }
        guard poll(1.5, closed) == true else {
            throw Failure(.uiUnreadable, "a menu stayed open; close it by "
                + "hand")
        }
    }

    /// Removes our own text after a refusal. Anything else is left alone.
    private func withdraw(
        _ prompt: String, from screen: Screen, after error: Error
    ) -> Error {
        let cause = error as? Failure ?? Failure(.io, "\(error)")
        if let now = try? self.screen(screen.window.id),
           now.composer.id == screen.composer.id {
            if now.draft.isEmpty { return cause }
            if now.draft == prompt,
               (try? driver.setText(now.composer, "")) != nil {
                return cause
            }
        }
        return Failure(cause.code, cause.message + "; nothing was sent, but "
            + "check the message field for leftover text")
    }

    func poll<T>(
        _ seconds: TimeInterval, _ probe: () throws -> T?
    ) -> T? {
        let deadline = clock.now + seconds
        while true {
            if let found = try? probe() { return found }
            guard clock.now < deadline else { return nil }
            clock.sleep(0.25)
        }
    }
}
