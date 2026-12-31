import AppKit
import Darwin
import os

// Whether the agent is in the middle of a turn. Unknown never blocks the user.
enum SessionActivity: Equatable, Sendable {
    case running, idle, unknown

    static func read(_ session: LocalSession) -> Self { reader()(session) }

    // Looks at the accounts once, however many sessions are read with it. Do not keep it: the states are those of now.
    static func reader() -> @Sendable (LocalSession) -> Self {
        let states = claudeStates(in: Return.homes().filter { $0.client == .claude }.map(\.directory))
        return { read($0, claude: states, now: Date(), codexAlive: codexProcessAlive) }
    }

    // The defaults above are parameters here so tests only touch fixtures.
    static func read(_ session: LocalSession, claude states: ClaudeStates, now: Date,
                     codexAlive: () -> Bool) -> Self {
        // Codex only compresses finished sessions, and their bytes hold no readable turn.
        if session.compressed { return .idle }
        guard let transcript = openRegular(session.file) else { return .unknown }
        defer { try? transcript.handle.close() }
        switch session.home.client {
        case .claude: return claude(session, among: states)
        case .codex: return codex(transcript, at: session.file, now: now, alive: codexAlive)
        }
    }

    // MARK: Claude Code

    private struct ClaudeProcess: Decodable {
        let sessionId: String
        let pid: Int32
        let status: String?
        let procStart: String?
        let hostSessionId, entrypoint, kind, cwd: String?
    }

    // Desktop publishes the running CLI identity before committing its rewind edge.
    static func claudeWindow(for id: UUID, project: String, home: URL) -> UUID? {
        let directory = home.appendingPathComponent("sessions")
        var windows = Set<UUID>()
        for name in Transcript.names(directory) where name.hasSuffix(".json") {
            guard let pid = Int32(name.dropLast(5)),
                  let file = openRegular(directory.appendingPathComponent(name)), file.size <= 64 * 1_024,
                  let bytes = try? file.handle.read(upToCount: 64 * 1_024),
                  let record = try? JSONDecoder().decode(ClaudeProcess.self, from: bytes),
                  record.pid == pid, record.entrypoint == "claude-desktop", record.kind == "interactive",
                  UUID(uuidString: record.sessionId) == id, record.cwd == project,
                  let host = record.hostSessionId, host.hasPrefix("local_"),
                  let window = UUID(uuidString: String(host.dropFirst(6))),
                  isSameProcess(pid, procStart: record.procStart) else { continue }
            windows.insert(window)
        }
        return windows.count == 1 ? windows.first : nil
    }

    // What the live Claude Code processes say about their sessions.
    struct ClaudeStates: Sendable {
        fileprivate(set) var folders = Set<String>()
        fileprivate(set) var sessions: [UUID:[SessionActivity]] = [:]
    }

    // Claude Code writes <config dir>/sessions/<pid>.json while it is alive. "waiting" is a
    // prompt in the middle of a turn. "shell" means the turn is over and only a background
    // command is left, which may run forever, so it does not hold a continuation.
    // A dead or reused pid proves nothing about the turn.
    static func claudeStates(in homes: [URL]) -> ClaudeStates {
        var states = ClaudeStates()
        for home in homes {
            let directory = home.appendingPathComponent("sessions")
            guard states.folders.insert(directory.resolvingSymlinksInPath().path).inserted else { continue }
            for name in Transcript.names(directory) where name.hasSuffix(".json") && Int32(name.dropLast(5)) != nil {
                guard let file = openRegular(directory.appendingPathComponent(name)), file.size <= 64 * 1_024,
                      let data = try? file.handle.read(upToCount: 64 * 1_024),
                      let record = try? JSONDecoder().decode(ClaudeProcess.self, from: data),
                      let id = UUID(uuidString: record.sessionId),
                      isSameProcess(record.pid, procStart: record.procStart) else { continue }
                let state: Self = switch record.status {
                case "busy", "waiting": .running
                case "idle", "shell": .idle
                default: .unknown
                }
                states.sessions[id, default: []].append(state)
            }
        }
        return states
    }

    // Accounts share their transcripts, so a session listed in one folder may be running in the folder of another account.
    private static func claude(_ session: LocalSession, among known: ClaudeStates) -> Self {
        var states = known.sessions[session.uuid] ?? []
        let own = session.home.directory
        if !known.folders.contains(own.appendingPathComponent("sessions").resolvingSymlinksInPath().path) {
            states += claudeStates(in: [own]).sessions[session.uuid] ?? []
        }
        if states.contains(.running) { return .running }
        return !states.isEmpty && !states.contains(.unknown) ? .idle : .unknown
    }

    // procStart is the process start time in UTC, as `ps -o lstart` prints it. If the format
    // ever changes, a live pid is all we can check.
    private static func isSameProcess(_ pid: pid_t, procStart: String?) -> Bool {
        guard pid > 0 else { return false }
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0,
              Int32(info.kp_proc.p_stat) != SZOMB else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let normalized = procStart?.split(separator: " ").joined(separator: " ")
        guard let normalized, let recorded = formatter.date(from: normalized) else { return true }
        return abs(recorded.timeIntervalSince1970 - TimeInterval(info.kp_proc.p_starttime.tv_sec)) <= 2
    }

    // MARK: Codex

    private struct CodexRecord: Decodable {
        struct Payload: Decodable { let type: String? }
        let type: String
        let payload: Payload?
    }

    // Staleness: a crash leaves a started turn with no end. Such a turn counts as running
    // only while some Codex process is alive and the rollout was written in the last 30
    // minutes (a live turn writes far more often); otherwise it is unknown.
    static let codexStaleAfter: TimeInterval = 30 * 60
    static let firstWindow = 64 * 1_024
    private static let windowLimit = 8 * 1_024 * 1_024

    // What a rollout said up to its last whole line. A turn only adds lines, often several a second, and its start can be
    // megabytes back. So the next look continues here, as long as the text just before this place is still the same.
    private struct Known {
        let inode: ino_t
        let end: Int
        let tail: Data
        let isRunning: Bool?
    }
    private static let known = OSAllocatedUnfairLock(initialState: [URL: Known]())

    private static func codex(_ file: OpenFile, at url: URL, now: Date, alive: () -> Bool) -> Self {
        func bytes(from start: Int, to end: Int) -> Data? {
            guard (try? file.handle.seek(toOffset: UInt64(start))) != nil,
                  let data = try? file.handle.read(upToCount: end - start) else { return start == end ? Data() : nil }
            return data
        }
        let before = known.withLock { $0[url] }
        var state: Bool?, recent = Data()
        if let before, before.inode == file.inode, before.end <= file.size, file.size - before.end <= windowLimit,
           bytes(from: before.end - before.tail.count, to: before.end) == before.tail,
           let added = bytes(from: before.end, to: file.size) {
            recent = before.tail + added
            state = lastTurn(in: added) ?? before.isRunning
            remember(before.isRunning, added)
        } else {
            var window = firstWindow
            while true {
                let offset = max(0, file.size - window)
                guard var data = bytes(from: offset, to: file.size) else { return .unknown }
                if offset > 0 { data = data.firstIndex(of: 10).map { data[($0 + 1)...] } ?? Data() }
                recent = data
                state = lastTurn(in: data)
                if state != nil || offset == 0 || window >= windowLimit { break }
                window *= 4
            }
            remember(nil, recent)
        }
        // The last line can still be on its way, so it is not kept.
        func remember(_ earlier: Bool?, _ added: Data) {
            let whole = added.lastIndex(of: 10).map { added[...$0] } ?? Data()
            let rest = added.count - whole.count, tail = Data(recent.dropLast(rest).suffix(64))
            let next = Known(inode: file.inode, end: file.size - rest, tail: tail, isRunning: lastTurn(in: whole) ?? earlier)
            known.withLock {
                if $0.count >= 1_000 { $0 = [:] }
                $0[url] = next
            }
        }
        guard let state else { return .unknown }
        return !state ? .idle : now.timeIntervalSince(file.modified) < codexStaleAfter && alive() ? .running : .unknown
    }

    // Whether the last turn named here is still open. Nil if none is.
    private static func lastTurn(in data: Data) -> Bool? {
        for line in data.split(separator: 10).reversed() {
            // Cheap byte check first; most records are conversation text we never decode.
            guard line.range(of: Data("\"event_msg\"".utf8)) != nil,
                  let record = try? JSONDecoder().decode(CodexRecord.self, from: Data(line)),
                  record.type == "event_msg" else { continue }
            switch record.payload?.type {
            case "task_complete", "turn_aborted": return false
            case "task_started": return true
            default: continue
            }
        }
        return nil
    }

    private static func codexProcessAlive() -> Bool {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else { return false }
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = processes.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 3, &processes, &size, nil, 0) == 0 else { return false }
        return processes.prefix(size / MemoryLayout<kinfo_proc>.stride).contains {
            var process = $0
            return withUnsafeBytes(of: &process.kp_proc.p_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self).lowercased().hasPrefix("codex")
            }
        }
    }

    // MARK: Safe reads

    private struct OpenFile {
        let handle: FileHandle
        let inode: ino_t
        let size: Int
        let modified: Date
    }

    private static func openRegular(_ url: URL) -> OpenFile? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return OpenFile(handle: handle, inode: info.st_ino, size: Int(info.st_size),
                        modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
    }
}

// Holds a continuation while its source turn is running. Lives in MenuApp so a
// pending request survives closing the popover.
@MainActor final class ContinuationQueue: ObservableObject {
    struct Pending: Identifiable, Equatable {
        let id: URL
        let destination: Client?
        let requested: Date
    }

    @Published private(set) var pending: [URL:Pending] = [:]
    @Published private(set) var activity: [URL:SessionActivity] = [:]

    // Makes a new reader for each look.
    private let reader: @Sendable () -> @Sendable (LocalSession) -> SessionActivity
    private let now: () -> Date
    private let interval: Duration
    // Requests that can still be cancelled: everything whose action hasn't started.
    private var waiting: [URL:(token: UUID, task: Task<Void, Error>)] = [:]
    private var performing = false
    var isBusy: Bool { performing || !waiting.isEmpty }

    init(reader: @escaping @Sendable () -> @Sendable (LocalSession) -> SessionActivity = { SessionActivity.reader() },
         now: @escaping () -> Date = { Date() }, interval: Duration = .seconds(2)) {
        self.reader = reader
        self.now = now
        self.interval = interval
    }

    func refresh(_ sessions: [LocalSession], partial: Bool = false) async {
        let reader = self.reader
        let read = await Task.detached(priority: .utility) {
            let read = reader()
            return Dictionary(sessions.map { ($0.id, read($0)) }, uniquingKeysWith: { first, _ in first })
        }.value
        guard !Task.isCancelled else { return }
        if partial {
            for (id, value) in read where activity[id] != value { activity[id] = value }
            return
        }
        // A pending session may have left the list; keep what its own polling last saw.
        activity = read.merging(activity.filter { pending[$0.key] != nil }) { first, _ in first }
    }

    // Runs the action now, or once the running turn ends. Throws CancellationError if cancelled.
    func request(_ session: LocalSession, destination: Client?,
                 perform: @escaping @MainActor () async throws -> Void) async throws {
        let id = session.id, token = UUID()
        cancel(id)
        let task = Task { @MainActor in
            try await self.run(session, destination: destination, token: token, perform: perform)
        }
        waiting[id] = (token, task)
        defer { release(id, token) }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func cancel(_ id: URL) {
        waiting.removeValue(forKey: id)?.task.cancel()
        pending[id] = nil
    }

    // Only the request that still owns the session may clear its entry.
    private func release(_ id: URL, _ token: UUID) {
        guard waiting[id]?.token == token else { return }
        waiting[id] = nil
        pending[id] = nil
    }

    private func run(_ session: LocalSession, destination: Client?, token: UUID,
                     perform: @MainActor () async throws -> Void) async throws {
        var held = await fresh(session) == .running
        while true {
            try Task.checkCancellation()
            if held {
                if pending[session.id] == nil {
                    pending[session.id] = Pending(id: session.id, destination: destination, requested: now())
                }
                try await turnEnd(session)
            }
            if !performing { break }
            // One action at a time. A turn may start again while we wait our place.
            while performing { try await Task.sleep(for: interval) }
            if !held { held = await fresh(session) == .running }
        }
        try Task.checkCancellation()
        performing = true
        defer { performing = false }
        release(session.id, token)
        try await perform()
    }

    // Two idle reads in a row, so the gap between two turns doesn't release the action.
    // Unknown is not evidence that the turn ended: give up instead of waiting forever.
    private func turnEnd(_ session: LocalSession) async throws {
        var idle = 0, unknown = 0
        while idle < 2 {
            try await Task.sleep(for: interval)
            let state = await fresh(session)
            try Task.checkCancellation()
            idle = state == .idle ? idle + 1 : 0
            unknown = state == .unknown ? unknown + 1 : 0
            if unknown >= 3 {
                throw DesktopFailure("Couldn’t confirm the running turn ended (its transcript or process is gone), so nothing was opened. Try again.")
            }
        }
    }

    private func fresh(_ session: LocalSession) async -> SessionActivity {
        let reader = self.reader
        let state = await Task.detached(priority: .userInitiated) { reader()(session) }.value
        activity[session.id] = state
        return state
    }
}
