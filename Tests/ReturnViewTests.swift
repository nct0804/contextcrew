import Foundation

enum ReturnViewTests {
    private static let on: [Client: AgentPlugins.State] = [.claude: .on, .codex: .on]
    private static let half: [Client: AgentPlugins.State] = [.claude: .on, .codex: .waiting]
    private static let broken: [Client: AgentPlugins.State] = [.claude: .on, .codex: .failed("Update Codex.")]

    @MainActor static func run(at root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        stepsThroughSetup(at: root)
        saysOneThingAtATime()
        try countsOnlyAfterChanges(at: root)
        restsWhileClosed(at: root)
        print("Setup steps, session list notices and counts of new messages passed")
    }

    private static func session(_ client: Client, at root: URL) -> LocalSession {
        LocalSession(uuid: UUID(), home: SessionHome(client: client, directory: root, label: "Test"),
                     file: root.appendingPathComponent(client.rawValue + ".jsonl"), workspace: root, title: nil,
                     updated: Date(), ambiguous: false)
    }

    private static func stepsThroughSetup(at root: URL) {
        var request = ReturnRequest(session: session(.claude, at: root), existing: session(.codex, at: root))
        func step(_ states: [Client: AgentPlugins.State], isOn: Bool = true, isChanging: Bool = false) -> ReturnStep {
            ReturnStep(request, isOn: isOn, isChanging: isChanging, states: states)
        }
        precondition(request.destination == .codex)
        // Nothing starts before the user agrees, whatever the plugins say.
        precondition(step(on) == .question && step([:], isOn: false) == .question)
        request.agreed = true
        request.isWorking = true
        precondition(step([:], isOn: false) == .working)
        request.isWorking = false
        precondition(step(on, isChanging: true) == .working)
        precondition(step(half) == .approval && step(on) == .ready && step(broken) == .failed("Update Codex."))
        // An agent that is not installed must not look ready.
        for states in [[:], [.claude: .on, .codex: .missing], [.claude: .off, .codex: .off]] as [[Client: AgentPlugins.State]] {
            guard case .failed = step(states) else { preconditionFailure("Setup cannot be finished without the destination") }
        }
        precondition(step([.claude: .failed("Move the app."), .codex: .failed("Move the app.")], isOn: false) == .failed("Move the app."))
        guard case .failed = step(on, isOn: false) else { preconditionFailure("Setup did not turn anything on") }
        // Going to Claude still needs the approval in Codex first.
        let back = ReturnRequest(session: session(.codex, at: root), existing: session(.claude, at: root), agreed: true)
        precondition(ReturnStep(back, isOn: true, isChanging: false, states: half) == .approval)
        precondition(ReturnStep(back, isOn: true, isChanging: false, states: [.claude: .on, .codex: .missing]) == .ready)
    }

    private static func saysOneThingAtATime() {
        func notice(_ states: [Client: AgentPlugins.State], isOn: Bool = true, isChanging: Bool = false, hasLinks: Bool = true,
                    hintSeen: Bool = false, dismissed: String = "") -> ReturnNotice? {
            ReturnNotice(isOn: isOn, isChanging: isChanging, states: states, hasLinks: hasLinks, hintSeen: hintSeen, dismissed: dismissed)
        }
        precondition(notice(on) == .hint && notice(on, hintSeen: true) == nil && notice(on, hasLinks: false) == nil)
        precondition(notice(half) == .approval && notice(half, hintSeen: true) == .approval)
        precondition(notice(broken) == .failed("Update Codex.") && notice(broken, dismissed: "Update Codex.") == nil)
        precondition(notice(broken, dismissed: "Something else") != nil)
        for states in [on, half, broken] { precondition(notice(states, isOn: false) == nil && notice(states, isChanging: true) == nil) }
        // States are not known yet right after the app starts.
        precondition(notice([:]) == nil)
    }

    // A closed popover keeps its views. Without this they are drawn again whenever something in the app changes.
    @MainActor private static func restsWhileClosed(at root: URL) {
        func list(_ isVisible: Bool, refresh: Int = 0) -> SessionsView {
            SessionsView(profiles: [], claudeAccounts: [], queue: ContinuationQueue(), tasks: TaskStore(file: root.appendingPathComponent("none.json")),
                         plugins: AgentPlugins(), error: .constant(""), returning: .constant(nil), historySession: .constant(nil), refresh: refresh, isVisible: isVisible) { _ in false }
        }
        precondition(list(false) == list(false, refresh: 1), "Closed, nothing is drawn.")
        precondition(list(false) != list(true) && list(true) != list(false) && list(true) != list(true), "Open, or opening, everything is.")
    }

    private static func countsOnlyAfterChanges(at root: URL) throws {
        let claude = session(.claude, at: root), codex = session(.codex, at: root)
        for file in [claude.file, codex.file] { try Data("one\n".utf8).write(to: file) }
        let task = TaskRecord(id: UUID(), project: root.path, sessions: [SessionRef(claude), SessionRef(codex)], created: Date(), updated: Date())
        var reads = 0
        func read(_ previous: WaitingMessages, _ task: TaskRecord, receivers: [LocalSession]) -> WaitingMessages {
            previous.updated(for: task, members: [claude, codex], receivers: receivers) { _ in reads += 1; return reads }
        }
        let first = read(WaitingMessages(), task, receivers: [claude])
        precondition(reads == 1 && first.counts == [SessionRef(claude): 1])
        precondition(read(first, task, receivers: [claude]) == first && reads == 1)
        // A new message in the other session counts, although that one cannot receive.
        try Data("one\ntwo\n".utf8).write(to: codex.file)
        let second = read(first, task, receivers: [claude])
        precondition(reads == 2 && second.counts == [SessionRef(claude): 2])
        // The approval arrived, or a session was unlinked.
        precondition(read(second, task, receivers: [claude, codex]).counts.count == 2 && reads == 4)
        var left = task
        left.sessions.removeLast()
        _ = read(second, left, receivers: [claude])
        precondition(reads == 5)
        try FileManager.default.removeItem(at: codex.file)
        _ = read(second, task, receivers: [claude])
        precondition(reads == 6)
        precondition([0, 1, 3].map { WaitingMessages.label($0) } == ["Up to date", "1 new", "3 new"])
        precondition([0, 1, 3].map { WaitingMessages.label($0, long: true) } == ["Up to date", "1 new message", "3 new messages"])
    }
}
