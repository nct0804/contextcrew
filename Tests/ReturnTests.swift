import Foundation

enum ReturnTests {
    // One private home with both agents' transcripts, written the way they write them. Each line is a second after the last.
    private final class World {
        let root: URL, homes: [SessionHome]
        var clock = Date(timeIntervalSince1970: 1_780_000_000)
        private let stamp = ISO8601DateFormatter()

        init(_ root: URL) throws {
            self.root = root
            homes = Client.allCases.map { SessionHome(client: $0, directory: root.appendingPathComponent($0.rawValue), label: "Test") }
            stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }

        func time() -> String { clock += 1; return stamp.string(from: clock) }
        func milliseconds() -> Int64 { Int64((clock.timeIntervalSince1970 * 1_000).rounded()) }

        // Codex puts the time in its IDs.
        func codexID() -> UUID {
            clock += 1
            let time = withUnsafeBytes(of: UInt64(milliseconds()).bigEndian) { Array($0) }
            var id = UUID().uuid
            (id.0, id.1, id.2, id.3, id.4, id.5) = (time[2], time[3], time[4], time[5], time[6], time[7])
            id.6 = 0x70 | id.6 & 0x0F
            return UUID(uuid: id)
        }

        func file(_ ref: SessionRef, revision: UUID? = nil) -> URL {
            let id = ref.uuid.uuidString.lowercased(), folder = homes.first { $0.client == ref.client }!.directory
            guard ref.client == .codex else { return folder.appendingPathComponent("projects/-work/\(id).jsonl") }
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy/MM/dd"
            return folder.appendingPathComponent("sessions/\(day.string(from: (revision ?? ref.uuid).madeAt!))/rollout-2026-01-01T00-00-00-\(id)"
                                                 + (revision.map { "_" + $0.uuidString.lowercased() } ?? "") + ".jsonl")
        }

        func add(_ records: [[String: Any]], to file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            for record in records { try handle.write(contentsOf: JSONSerialization.data(withJSONObject: record) + Data([10])) }
            try handle.close()
        }

        // MARK: Codex

        func meta(_ id: UUID, _ fields: [String: Any] = [:]) -> [String: Any] {
            ["type": "session_meta", "timestamp": time(), "payload": ["id": id.uuidString.lowercased(), "cwd": root.path].merging(fields) { $1 }]
        }
        func event(_ fields: [String: Any]) -> [String: Any] { ["type": "event_msg", "timestamp": time(), "payload": fields] }
        func codex(_ role: String, _ text: String) -> [String: Any] { event(["type": role == "user" ? "user_message" : "agent_message", "message": text]) }

        // MARK: Claude

        private(set) var last: [UUID: String] = [:]
        func claude(_ role: String, _ content: Any, in id: UUID, after parent: String?? = .none, _ fields: [String: Any] = [:]) -> [String: Any] {
            let uuid = UUID().uuidString.lowercased()
            let before = parent ?? last[id]
            last[id] = uuid
            return ["type": role, "uuid": uuid, "parentUuid": before ?? NSNull(), "sessionId": id.uuidString.lowercased(), "cwd": root.path,
                    "isSidechain": false, "timestamp": time(), "message": ["role": role, "content": content]].merging(fields) { $1 }
        }

        // MARK: Both

        func say(_ role: String, _ text: String, in ref: SessionRef) throws {
            try add([ref.client == .codex ? codex(role, text) : claude(role, text, in: ref.uuid)], to: file(ref))
        }
        func begin(_ client: Client, _ text: String? = nil) throws -> SessionRef {
            let ref = SessionRef(client: client, uuid: client == .codex ? codexID() : UUID())
            if client == .codex { try add([meta(ref.uuid)], to: file(ref)) }
            if let text { try say("user", text, in: ref) }
            return ref
        }
        // What the hook adds is stored with the user's message.
        func send(_ text: String, in ref: SessionRef, _ task: TaskRecord) throws -> String {
            let added = self.added(ref, task)
            try say("user", text, in: ref)
            if !added.isEmpty { try store(added, in: ref) }
            return added
        }
        func store(_ added: String, in ref: SessionRef) throws {
            try add([ref.client == .codex
                ? ["type": "response_item", "timestamp": time(), "payload": ["type": "message", "role": "developer", "content": [["type": "input_text", "text": added]]] as [String: Any]]
                : claude("attachment", "", in: ref.uuid, ["attachment": ["type": "hook_additional_context", "content": [added]] as [String: Any]])], to: file(ref))
        }
        func answer(_ ref: SessionRef, _ task: TaskRecord, path: String? = nil, homes: [SessionHome]? = nil, prompt: String = "Hello") throws -> [String: Any]? {
            let tasks = root.appendingPathComponent("tasks.json")
            struct Archive: Encodable { let version = 1; let tasks: [TaskRecord] }
            try JSONEncoder().encode(Archive(tasks: [task])).write(to: tasks)
            var event: [String: Any] = ["session_id": ref.uuid.uuidString.lowercased(), "prompt": prompt]
            event["transcript_path"] = path
            let reply = Return.reply(to: try JSONSerialization.data(withJSONObject: event), client: ref.client, tasks: tasks, homes: homes ?? self.homes)
            return try reply.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        func added(_ ref: SessionRef, _ task: TaskRecord) -> String {
            let reply = try? answer(ref, task)
            return (reply?["hookSpecificOutput"] as? [String: Any])?["additionalContext"] as? String ?? ""
        }
        func session(_ ref: SessionRef) -> LocalSession { Return.locate(ref, homes: homes)! }
        func said(_ ref: SessionRef) throws -> [String] { try Return.own(session(ref), since: 0).map(\.text) }
        func task(_ refs: SessionRef...) -> TaskRecord { TaskRecord(id: UUID(), project: root.path, sessions: refs, created: clock, updated: clock) }
    }

    private static func check(_ holds: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "", line: UInt = #line) throws {
        let ok = try holds()
        precondition(ok, message(), line: line)
    }

    private static func waiting(_ work: @escaping @Sendable () async -> Bool) -> Bool {
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var value = false }
        let box = Box()
        Task.detached { box.value = await work(); done.signal() }
        done.wait()
        return box.value
    }
    private static func missed(_ ref: SessionRef, _ task: TaskRecord, _ world: World) -> Bool {
        let session = world.session(ref), homes = world.homes
        return waiting { await Return.hasMissed(session, task: task, homes: homes, since: nil) }
    }

    @MainActor static func run(at root: URL) throws {
        try? FileManager.default.removeItem(at: root)
        var count = 0
        func world() throws -> World { count += 1; return try World(root.appendingPathComponent("\(count)")) }
        try relayStress(world())
        try importedEnding(world())
        try readsWhatDidNotFit(world())
        try readsWhatWasDone(world())
        try looksUpWhatIsEasilyLost(world())
        try goesBackAndForth(world())
        try codexGoesBack(world())
        try codexGoesBackWithinTheFile(world())
        try claudeGoesBack(world())
        try claudeBranches(world())
        try claudeTakesBackAnswers(world())
        try ordersMessages(world())
        try findsThePlaceAgain(world())
        try sendsALostPartAgain(world())
        try copies(world())
        try kindsOfMessages(world())
        try quotations(world())
        try fits(world())
        try unreadableFiles(world())
        try otherPlaces(world())
        try newSessions(world())
        try visibleHistory(world())
        print("Return: updates, going back, copies, limits and unreadable files passed.")
    }

    private static func relayStress(_ w: World) throws {
        let a = try w.begin(.claude, "Initial"), b = try w.begin(.codex), task = w.task(a, b)
        let root = w.last[a.uuid]!
        try w.add([w.event(["type": "padding", "data": String(repeating: "x", count: 260000)])], to: w.file(b))
        try w.say("user", "Obsolete", in: a)
        let paused = Return.news(for: w.session(b), task: task, homes: w.homes, pending: [a])
        precondition(paused.rewound && !paused.isEmpty && paused.messages.isEmpty)
        precondition(Return.text(paused).contains("withdrawn"))
        try check(w.send("Check", in: b, task).contains("Obsolete"))
        try w.add([w.claude("user", "Replacement", in: a.uuid, after: root)], to: w.file(a))
        let replacement = try w.send("Again", in: b, task)
        precondition(replacement.contains("withdrawn") && replacement.contains("Replacement") && !replacement.contains("Obsolete"))
        precondition(w.added(b, task).isEmpty)
        for _ in 0..<4 {
            try w.add([["type":"compacted","timestamp":w.time(),"payload":["message":"short"]]], to:w.file(b))
            try check(w.send("Continue", in: b, task).contains("Replacement"))
            precondition(w.added(b, task).isEmpty)
        }
        try w.add([["type":"last-prompt","rewound":true,"leafUuid":root]], to:w.file(a))
        let removed = try w.send("After deletion", in:b, task)
        precondition(removed.contains("withdrawn") && !removed.contains("Replacement") && w.added(b, task).isEmpty)
        try w.say("user", "Queue", in:b)
        try check(w.send("Reply", in:a, task).contains("Queue"))
        let before = w.last[a.uuid]!
        try w.add([w.claude("system", "", in:a.uuid, after:.some(nil), ["subtype":"compact_boundary","logicalParentUuid":before]),
                   w.claude("user","Not a user decision",in:a.uuid,["isCompactSummary":true])],to:w.file(a))
        try check(w.send("Resume", in:a, task).contains("Queue"))
        precondition(w.added(a, task).isEmpty && !w.added(b, task).contains("Not a user decision"))
    }

    // The last answer an import brought stays, although the first new one follows it directly.
    private static func importedEnding(_ w: World) throws {
        let a = try w.begin(.codex, "[Contextcrew imported excerpts of a test]\n\nOriginal request")
        try w.say("assistant", "Blocked by: DB_STAGE", in: a)
        try w.say("assistant", CodexImport.endMark, in: a)
        try w.say("assistant", "First live reply", in: a)
        let b = try w.begin(.claude, "Other"), task = w.task(a, b)
        let all = try Return.history(task, homes: w.homes, required: a).map(\.text)
        precondition(all.contains { $0.contains("DB_STAGE") } && all.contains("First live reply"), "\(all)")
    }

    private static func readsWhatDidNotFit(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), other = try w.begin(.claude, "SECRET"), task = w.task(a, b)
        try w.say("user", "Short", in: a)
        let short = try w.send("One", in: b, task)
        precondition(short.contains("Short") && !short.contains("' read "), short)
        let log = (0..<400).map { "12:00:\($0) worker \($0 % 7) is alive" }
        try w.say("user", "Run it", in: a)
        try w.say("assistant", (log[..<200] + ["It needs REDIS_URL."] + log[200...]).joined(separator: "\n"), in: a)
        let long = w.added(b, task), tasks = w.root.appendingPathComponent("tasks.json")
        precondition(!long.contains("REDIS_URL") && long.utf16.count < 10_000, "\(long.utf16.count)")
        let parts = long.components(separatedBy: "/hook' read ")[1].prefix { $0 != "]" && $0 != " " }
        let found = Return.read([String(parts)], tasks: tasks, homes: w.homes)
        precondition(found?.contains("REDIS_URL") == true && found?.contains("User: Run it") == true && found?.contains("Short") == false, found ?? "")
        for wrong in ["claude:\(other.uuid.uuidString):0:9999999999999", "../../etc", "", "claude:\(a.uuid.uuidString):9999999999998:9999999999999"] {
            precondition(Return.read([wrong], tasks: tasks, homes: w.homes) == nil, wrong)
        }
    }

    // Commands and edits are not passed on, but the note names the command that lists them.
    private static func readsWhatWasDone(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), task = w.task(a, b), tasks = w.root.appendingPathComponent("tasks.json")
        func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] { ["type": "tool_use", "id": id, "name": name, "input": input] }
        func result(_ id: String, _ text: String, failed: Bool = false) -> [[String: Any]] { [["type": "tool_result", "tool_use_id": id, "content": text, "is_error": failed]] }
        func parts(_ note: String) -> [String] { note.components(separatedBy: "/hook' read ")[1].prefix { $0 != "]" && !$0.isNewline }.split(separator: " ").map(String.init).filter { $0.contains(":") } }
        try w.say("user", "Run the tests", in: a)
        try w.add([w.claude("assistant", [use("t1", "Bash", ["command": "make test"]), use("t2", "Read", ["file_path": "/x/seen.py"]),
                                          use("t3", "Bash", ["command": "'/h/Contextcrew/hook' read claude:1"])], in: a.uuid)].map { row in
            var row = row, message = row["message"] as! [String: Any]
            message["id"] = "msg_1"
            row["message"] = message
            return row
        }, to: w.file(a))
        let call = w.last[a.uuid]!
        // Side by side, each result follows the call, and only one of them is followed by the reply.
        try w.add([w.claude("user", result("t1", String(repeating: "fine ", count: 90) + "E-77 at the end", failed: true), in: a.uuid, after: call),
                   w.claude("user", result("t2", "SEEN"), in: a.uuid, after: call)], to: w.file(a))
        // Another call of the same answer, stored beside the line that goes on, and a copy of it that is no call.
        let beside = { (kind: String, id: String) in
            var row = w.claude("assistant", [use(id, "Bash", ["command": "make \(id)"])], in: a.uuid, after: call)
            row["message"] = ["role": "assistant", "id": "msg_1", "content": [use(id, "Bash", ["command": "make \(id)"])]] as [String: Any]
            row["type"] = kind
            return row
        }
        let end = w.last[a.uuid]!
        try w.add([beside("assistant", "lint"), beside("api-request-blob", "copy")], to: w.file(a))
        try w.add([w.claude("assistant", "It failed.", in: a.uuid, after: end)], to: w.file(a))
        let note = try w.send("Go on", in: b, task)
        precondition(note.contains("It failed.") && !note.contains("make test") && note.contains("commands run there"), note)
        let list = Return.read(parts(note), tasks: tasks, homes: w.homes) ?? ""
        precondition(list.contains("[1] Bash: make test → failed\nfine fine") && list.contains("E-77 at the end") && list.contains("[2] Bash: make lint") && !list.contains("make copy") && !list.contains("[3]") && !list.contains("SEEN"), list)
        let position = { (text: String) in list.range(of: text)!.lowerBound }
        precondition(position("Run the tests") < position("make test") && position("make test") < position("It failed."), list)
        let full = Return.read(parts(note) + ["1"], tasks: tasks, homes: w.homes) ?? ""
        precondition(full.hasPrefix("[1] Bash: make test\nfine fine") && !full.contains("It failed."), full)
        precondition(Return.read(parts(note) + ["77"], tasks: tasks, homes: w.homes)?.hasPrefix("[1]: fine fine") == true, "A number that is no step is looked for.")
        let word = Return.read(parts(note) + ["e-77"], tasks: tasks, homes: w.homes) ?? ""
        precondition(word.hasPrefix("[1]: fine fine") && !word.contains("It failed."), word)
        precondition(Return.read(parts(note) + ["FAILED"], tasks: tasks, homes: w.homes) == "Claude Code: It failed.\n")
        precondition(Return.read(parts(note) + ["zebra"], tasks: tasks, homes: w.homes) == "No line has that.\n")

        func item(_ fields: [String: Any]) -> [String: Any] { w.event(["type": "item_completed", "item": fields]) }
        try w.add([item(["type": "CommandExecution", "id": "c1", "command": ["/bin/zsh", "-lc", "swift build"], "exit_code": 65, "aggregated_output": "no such module"]),
                   item(["type": "FileChange", "id": "c2", "status": "completed", "changes": ["/x/shop.py": ["type": "update", "unified_diff": "+basket"]]])], to: w.file(b))
        try w.say("assistant", "Built", in: b)
        let back = try w.send("And?", in: a, task), other = Return.read(parts(back), tasks: tasks, homes: w.homes) ?? ""
        precondition(other.contains("[1] Shell: swift build → failed\nExit code 65\nno such module\n\n[2] Edit: /x/shop.py\n/x/shop.py\n+basket"), other)
        precondition(Return.read(parts(back) + ["output"], tasks: tasks, homes: w.homes)?.contains("+basket") == true)
        let log = (0..<900).map { "line \($0) \($0 == 450 ? "needle" : "ok")" }.joined(separator: "\n")
        try w.add([item(["type": "CommandExecution", "id": "c3", "command": ["/bin/zsh", "-lc", "cat log"], "exit_code": 0, "aggregated_output": log])], to: w.file(b))
        try w.say("assistant", "Read it", in: b)
        let long = parts(try w.send("So?", in: a, task))
        let cut = Return.read(long + ["1"], tasks: tasks, homes: w.homes) ?? "", whole = Return.read(long + ["1", "output"], tasks: tasks, homes: w.homes) ?? ""
        precondition(cut.contains("line 0 ok\nline 1 ok\nline 2 ok\n[… 447 similar lines]\nline 450 needle\n[… 449 similar lines]") && whole.contains(log), cut)
        precondition(Return.read(long + ["needle"], tasks: tasks, homes: w.homes) == "[1]: line 450 needle\n")
        // Codex can store only the call, or the call and the command inside it.
        func ran(_ id: String, _ code: String, _ inside: [[String: Any]], _ output: String) -> [[String: Any]] {
            func row(_ fields: [String: Any]) -> [String: Any] { ["type": "response_item", "timestamp": w.time(), "payload": fields.merging(["call_id": id]) { $1 }] }
            return [row(["type": "custom_tool_call", "name": "exec", "input": code])] + inside + [row(["type": "custom_tool_call_output", "output": [["type": "input_text", "text": output]]])]
        }
        try w.add(ran("x1", "text(await tools.exec_command({cmd:'probe'}))", [], "shard 9 is behind")
                  + ran("x2", "text(await tools.exec_command({cmd:'both'}))", [item(["type": "CommandExecution", "id": "c4", "command": ["both"], "exit_code": 0, "aggregated_output": "once"])], "once")
                  + ran("x3", "text(load('both').slice(9))", [], String(repeating: "x", count: 900) + "deep") + ran("x4", "await tools.exec_command({cmd:'bad'})", [], "Script failed\nno"), to: w.file(b))
        try w.say("assistant", "Probed", in: b)
        let place = parts(try w.send("Now?", in: a, task)), calls = Return.read(place, tasks: tasks, homes: w.homes) ?? ""
        precondition(calls.contains("[1] exec: text(await tools.exec_command({cmd:'probe'}))\nshard 9 is behind") && calls.contains("[2] Shell: both\nonce")
                     && calls.contains("[3] exec: text(load('both').slice(9))\nxxx") && calls.contains("[4] exec: await tools.exec_command({cmd:'bad'}) → failed\nScript failed") && !calls.contains("[5]"), calls)
        let deep = Return.read(place + ["DEEP"], tasks: tasks, homes: w.homes) ?? ""
        precondition(deep.hasPrefix("[3]: …xxx") && deep.hasSuffix("xdeep\n") && deep.count < 300, deep)
        // What does not fit is one line, and the latest goes first.
        let big = (0..<300).map { i in "word" + String(repeating: "a", count: i + 1) }.joined(separator: "\n")
        try w.add((0..<130).map { item(["type": "CommandExecution", "id": "m\($0)", "command": ["/bin/zsh", "-lc", "job \($0)"], "exit_code": $0 == 40 ? 1 : 0, "aggregated_output": big]) }, to: w.file(b))
        try w.say("assistant", "Many", in: b)
        let all = parts(try w.send("Then?", in: a, task)), many = Return.read(all, tasks: tasks, homes: w.homes) ?? ""
        precondition(many.count < 28_000 && many.contains("[130] Shell: job 129\nword") && many.contains("[41] Shell: job 40 → failed: …") && many.contains("The first 30 are not listed: before:31 ")
                     && !many.contains("[30] ") && many.contains("[31] "), "\(many.count) " + many.prefix(600))
        let early = Return.read(all + ["before:31"], tasks: tasks, homes: w.homes) ?? ""
        precondition(early.contains("[1] Shell: job 0\n") && early.contains("[30] ") && !early.contains("[31] ") && !early.contains("Many") && !early.contains("not listed"), early)
        // Without commands or edits, the note has nothing to add.
        try w.say("user", "Only words", in: b)
        try check(!w.send("Fine", in: a, task).contains("' read "))
    }

    private static func looksUpWhatIsEasilyLost(_ w: World) throws {
        func parts(_ note: String) -> [String] { (note.components(separatedBy: "/hook' read ").dropFirst().first ?? "").prefix { $0 != "]" && !$0.isNewline }.split(separator: " ").map(String.init).filter { $0.contains(":") } }
        func ran(_ command: [String], _ output: String, _ fields: [String: Any] = ["exit_code": 0]) -> [String: Any] {
            w.event(["type": "item_completed", "item": ["type": "CommandExecution", "id": UUID().uuidString, "command": command, "aggregated_output": output].merging(fields) { $1 }])
        }
        let tasks = w.root.appendingPathComponent("tasks.json"), a = try w.begin(.claude, "Start"), b = try w.begin(.codex), task = w.task(a, b)
        func look(_ parts: [String]) -> String { Return.read(parts, tasks: tasks, homes: w.homes) ?? "" }

        // The user stopped the agent before it said anything, and it had already run something.
        try w.say("user", "Deploy it", in: b)
        try w.add([ran(["/bin/zsh", "-lc", "make deploy"], "half done", ["status": "failed"]), ran(["git", "status", "--short"], "M shop.py")], to: w.file(b))
        let stopped = parts(try w.send("What happened?", in: a, task)), first = look(stopped)
        precondition(first.contains("[1] Shell: make deploy → failed\nNo exit code\nhalf done"), first)
        precondition(first.contains("[2] Shell: git status --short\nM shop.py"), first)
        // The same command also finds what came later, and an update stays although a later one follows it.
        try w.say("assistant", "Looking", in: b)
        try w.add([ran(["/bin/zsh", "-lc", "ls"], "shop.py")], to: w.file(b))
        let working = parts(try w.send("And?", in: a, task))
        try w.say("assistant", "Finished", in: b)
        precondition(look(stopped).contains("Shell: ls") && look(working).contains("Finished"), look(working))
        try w.add([ran(["/bin/zsh", "-lc", "make"], "ok")], to: w.file(b))
        try w.say("assistant", "Built", in: b)
        let closed = parts(try w.send("So?", in: a, task))
        try w.say("assistant", "Later", in: b)
        precondition(look(closed).contains("Codex: Built") && !look(closed).contains("Later"), look(closed))

        // The message came first, and only then the agent ran something. That is told once, without a message.
        try w.say("user", "Migrate", in: b)
        try check(!w.send("Hm", in: a, task).contains("' read "))
        try w.add([ran(["/bin/zsh", "-lc", "make migrate"], "table locked")], to: w.file(b))
        let alone = try w.send("Status?", in: a, task)
        precondition(alone.contains("after its last message") && !alone.contains("Migrate") && look(parts(alone)).contains("Shell: make migrate\ntable locked"), alone)
        precondition(w.added(a, task).isEmpty, w.added(a, task))
        try w.say("assistant", "Locked", in: b)
        try check(w.send("And now?", in: a, task).contains("Codex: Locked"))
        _ = look(closed + ["before:\(Int.min)"])
        // Reading is no work, also after the last message.
        try w.say("assistant", "Read", in: a)
        try w.add([w.claude("assistant", [["type": "tool_use", "id": "r1", "name": "Read", "input": ["file_path": "/x"]] as [String: Any]], in: a.uuid)], to: w.file(a))
        try check(!w.send("Go", in: b, task).contains(":now"))
        // Unless something else ran beside it.
        let leaf = w.last[a.uuid]!
        try w.add([["name": "Bash", "input": ["command": "make beside"]], ["name": "Read", "input": ["file_path": "/y"]]].map { (call: [String: Any]) in
            var row = w.claude("assistant", "", in: a.uuid, after: leaf)
            row["message"] = ["role": "assistant", "id": "msg_9", "content": [call.merging(["type": "tool_use", "id": UUID().uuidString]) { $1 }]] as [String: Any]
            return row
        }, to: w.file(a))
        let beside = try w.send("Go on", in: b, task)
        precondition(beside.contains(":now") && look(parts(beside)).contains("Bash: make beside"), beside)

        // After going back, the lookup covers what counts now, although it ends before the last note did.
        func use(_ command: String) -> [[String: Any]] { [["type": "tool_use", "id": UUID().uuidString, "name": "Bash", "input": ["command": command]]] }
        try w.add([w.claude("assistant", use("make early"), in: a.uuid)], to: w.file(a))
        try w.say("assistant", "Early", in: a)
        let place = w.last[a.uuid]!
        try w.say("user", "Withdrawn", in: a)
        try check(w.send("Hm", in: b, task).contains("Withdrawn"))
        try w.add([["type": "last-prompt", "rewound": true, "leafUuid": place]], to: w.file(a))
        let back = try w.send("Now?", in: b, task)
        precondition(back.contains("withdrawn") && look(parts(back)).contains("Bash: make early") && !look(parts(back)).contains("Withdrawn"), back + look(parts(back)))
        for wrong in ["codex:\(b.uuid.uuidString):\(Int64.min):\(Int64.max)", "codex:\(b.uuid.uuidString):5:4"] { precondition(look([wrong]).isEmpty, wrong) }

        let capitals = Step(time: 0, what: "", failed: false, output: (0..<400).map { ["ADD1", "ADD2", "ADD3", "ADD4"][$0 % 4] }.joined(separator: "\n") + "\nBAD4\n" + String(repeating: "x", count: 900))
        precondition(capitals.brief.contains("BAD4") && capitals.brief.count < 1_000, capitals.brief)
        // Lines that differ in a word are not similar, even if a number is attached to it.
        let log = Step(time: 0, what: "", failed: false, output: (0..<400).map { $0 == 300 ? "ERROR\($0): 3f2a\($0)" : "OK\($0): 3f2a\($0)" }.joined(separator: "\n"))
        precondition(log.brief == "OK0: 3f2a0\nOK1: 3f2a1\nOK2: 3f2a2\n[… 297 similar lines]\nERROR300: 3f2a300\n[… 99 similar lines]", log.brief)
    }

    private static func goesBackAndForth(_ w: World) throws {
        let a = try w.begin(.claude, "Plan the shop"), b = try w.begin(.codex, nil), task = w.task(a, b)
        precondition(w.added(a, task).isEmpty && w.added(b, task).isEmpty, "Codex was given the plan when it was made.")
        try w.say("user", "Add a basket", in: b)
        try w.say("assistant", "Looking", in: b)
        try w.say("assistant", "Basket added", in: b)
        precondition(Return.waiting(for: w.session(a), task: task, homes: w.homes) == 2)
        let first = try w.send("Thanks", in: a, task)
        precondition(first.contains("User: Add a basket\n\nCodex: Basket added") && !first.contains("Looking"), first)
        precondition(w.added(a, task).isEmpty, "Nothing twice.")
        try check(w.send("Go on", in: b, task).contains("User: Thanks"))
        // The other agent is still working: its final reply comes later, and what was sent is not repeated.
        try w.say("assistant", "Step one", in: b)
        try check(w.send("And?", in: a, task).contains("Codex: Step one"))
        try w.say("assistant", "Step two", in: b)
        try w.say("assistant", "All done", in: b)
        let final = w.added(a, task)
        precondition(final.contains("Codex: All done") && !final.contains("Step") && !final.contains("Go on"), final)
        // The last line is still being written.
        let handle = try FileHandle(forWritingTo: w.file(b)); try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"event_msg","timestamp":"2026-06-01T00:00:00.000Z","payload":{"type":"agent_mess"#.utf8)); try handle.close()
        precondition(w.added(a, task) == final)
        // A blocked hook is noticed. One that runs is not, even if its text was taken back.
        precondition(!missed(a, task, w))
        w.clock += 10
        try w.say("user", "No update here", in: a)
        precondition(missed(a, task, w))
        let later = w.clock, session = w.session(a), homes = w.homes
        precondition(!waiting { await Return.hasMissed(session, task: task, homes: homes, since: later) }, "It was turned on only after that.")
    }

    private static func revision(_ w: World, of ref: SessionRef, from file: URL, base: String, keeping lines: Int) throws -> URL {
        let id = w.codexID(), kept = try Data(contentsOf: file).split(separator: 10).prefix(lines).reduce(0) { $0 + $1.count + 1 }
        let next = w.file(ref, revision: id)
        try w.add([w.meta(ref.uuid, lines == 0 ? [:] : ["history_base": ["thread_id": base, "end_ordinal_exclusive": lines, "end_byte_offset": kept] as [String: Any]])], to: next)
        return next
    }

    private static func codexGoesBack(_ w: World) throws {
        let b = try w.begin(.codex, "Plan the shop"), a = try w.begin(.claude), id = b.uuid.uuidString.lowercased(), task = w.task(b, a)
        try w.say("user", "Now in Claude", in: a)
        let one = try w.send("Paint it blue", in: b, task)
        precondition(one.contains("Now in Claude"))
        // The first line, the plan and nothing else are kept, 40 days later.
        w.clock += 40 * 86_400
        let second = try revision(w, of: b, from: w.file(b), base: id, keeping: 2)
        try w.add([w.codex("user", "Paint it red")], to: second)
        try check(w.said(b) == ["Plan the shop", "Paint it red"])
        let news = w.added(a, task)
        precondition(news.contains("Paint it red") && !news.contains("blue"))
        precondition(w.added(b, task).contains("Now in Claude"), "It went with the message that was taken back.")
        precondition(!missed(b, task, w), "The hook did run.")
        // The list still shows the file from before. It must not be handed over any more.
        let before = LocalSession(uuid: b.uuid, home: w.session(b).home, file: w.file(b), workspace: w.root, title: nil, updated: w.clock, ambiguous: false)
        precondition(before.isReplaced && !w.session(b).isReplaced && (try? SessionDiscovery.handoff(for: before)) == nil)
        // Going back twice keeps a part of a part.
        let third = try revision(w, of: b, from: second, base: String(second.deletingPathExtension().lastPathComponent.suffix(36)), keeping: 1)
        try w.add([w.codex("user", "Paint it green")], to: third)
        try check(w.said(b) == ["Plan the shop", "Paint it green"])
        let listed = SessionDiscovery.scan(homes: w.homes, includeTitles: false).sessions.filter { $0.uuid == b.uuid }
        precondition(listed.count == 1 && listed[0].file.lastPathComponent == third.lastPathComponent && !listed[0].ambiguous)
        // The start is missing: better to say so than to send half of it as the whole.
        try FileManager.default.removeItem(at: w.file(b))
        precondition((try? w.said(b)) == nil && w.added(a, task).contains("could not be read"))
        _ = try revision(w, of: b, from: third, base: "", keeping: 0)
        try check(w.said(b).isEmpty)
    }

    private static func codexGoesBackWithinTheFile(_ w: World) throws {
        let b = try w.begin(.codex, "One")
        for text in ["Two", "Three"] { try w.say("user", text, in: b) }
        try w.add([w.event(["type": "thread_rolled_back", "num_turns": 1]), w.event(["type": "thread_rolled_back", "num_turns": 1])], to: w.file(b))
        try w.say("user", "Four", in: b)
        try check(w.said(b) == ["One", "Four"])
        let broken = SessionRef(client: .codex, uuid: w.codexID())
        try w.add([w.meta(broken.uuid, ["history_base": ["thread_id": b.uuid.uuidString.lowercased(), "end_byte_offset": -1] as [String: Any]])], to: w.file(broken))
        try check(w.said(broken).isEmpty)
        // Asked for less than nothing, macOS would read the whole file.
        let rest = Transcript.earlier(["thread_id": b.uuid.uuidString.lowercased(), "end_byte_offset": -1], in: w.session(broken).home.directory)
        try check(rest?.kept.isEmpty == true)
        // Damaged numbers end nothing.
        for turns in [Int.max, Int.max, -5] { try w.add([w.event(["type": "thread_rolled_back", "num_turns": turns])], to: w.file(b)) }
        try check(w.said(b).isEmpty)
    }

    private static func claudeGoesBack(_ w: World) throws {
        let a = try w.begin(.claude, "Plan the shop"), b = try w.begin(.codex), task = w.task(a, b), kept = w.last[a.uuid]!
        try w.say("user", "Add a basket", in: b)
        try check(w.send("Paint it blue", in: a, task).contains("Add a basket"))
        // Claude notes at once that the user went back.
        try w.add([["type": "last-prompt", "sessionId": a.uuid.uuidString, "leafUuid": kept, "explicit": true, "rewound": true]], to: w.file(a))
        try check(w.said(a) == ["Plan the shop"] && w.added(b, task).isEmpty)
        precondition(!missed(a, task, w))
        let again = w.added(a, task)
        precondition(again.contains("Add a basket"))
        try w.add([w.claude("user", "Paint it red", in: a.uuid, after: kept)], to: w.file(a))
        try w.store(again, in: a)
        try check(w.said(a) == ["Plan the shop", "Paint it red"] && w.added(a, task).isEmpty)
        precondition(!w.added(b, task).contains("blue"))
        try w.add([["type": "last-prompt", "leafUuid": NSNull(), "rewound": true]], to: w.file(a))
        try check(w.said(a).isEmpty)
    }

    // The answer in a dialog has no message of its own. Going back to the question takes it back too.
    private static func claudeTakesBackAnswers(_ w: World) throws {
        let a = try w.begin(.claude, "One"), id = a.uuid
        let asks = w.claude("assistant", [["type": "tool_use", "id": "1", "name": "AskUserQuestion"]], in: id), question = w.last[id]!
        let chosen = w.claude("user", [["type": "tool_result", "tool_use_id": "1", "content": "ok"]], in: id,
                              ["toolUseResult": ["questions": [["question": "Color?"]], "answers": ["Color?": "Blue"]] as [String: Any]])
        try w.add([asks, chosen], to: w.file(a))
        try check(w.said(a) == ["One", "Blue (Color?)"])
        try w.add([["type": "last-prompt", "leafUuid": question, "rewound": true]], to: w.file(a))
        try check(w.said(a) == ["One"])
        // Another answer takes its place.
        try w.add([w.claude("user", [["type": "tool_result", "tool_use_id": "1", "content": "ok"]], in: id, after: question,
                            ["toolUseResult": ["questions": [["question": "Color?"]], "answers": ["Color?": "Red"]] as [String: Any]])], to: w.file(a))
        try check(w.said(a) == ["One", "Red (Color?)"])
        // A record that quotes one of these, with its ID, does not lead the way.
        let answer = w.last[id]!, elsewhere = UUID().uuidString.lowercased()
        let quote = w.claude("user", [["type": "tool_result", "tool_use_id": "9", "content": "x"]], in: id, after: elsewhere, ["toolUseResult": ["message": ["uuid": answer]] as [String: Any]])
        try w.add([quote, w.claude("assistant", "Red it is", in: id, after: answer)], to: w.file(a))
        try check(w.said(a) == ["One", "Red (Color?)", "Red it is"])
    }

    private static func claudeBranches(_ w: World) throws {
        let a = try w.begin(.claude, "One"), id = a.uuid
        // Two tools at once: only the second result is followed by the next message.
        let asks = w.claude("assistant", [["type": "tool_use", "id": "1", "name": "AskUserQuestion"]], in: id), reads = w.claude("assistant", [["type": "tool_use", "id": "2", "name": "Read"]], in: id)
        let end = w.last[id]
        let chosen = w.claude("user", [["type": "tool_result", "tool_use_id": "1", "content": "ok"]], in: id, after: asks["uuid"] as? String,
                              ["toolUseResult": ["questions": [["question": "Color?"]], "answers": ["Color?": "Blue"]] as [String: Any]])
        try w.add([asks, reads, chosen, w.claude("user", [["type": "tool_result", "tool_use_id": "2", "content": "x"]], in: id, after: end), w.claude("assistant", "Blue it is", in: id)], to: w.file(a))
        try check(w.said(a) == ["One", "Blue (Color?)", "Blue it is"])
        // Compacting starts over but nothing was taken back.
        let before = w.last[id]!
        try w.add([w.claude("system", "", in: id, after: .some(nil), ["subtype": "compact_boundary", "logicalParentUuid": before]), w.claude("user", "Summary", in: id, ["isCompactSummary": true]), w.claude("user", "Two", in: id)], to: w.file(a))
        try check(w.said(a) == ["One", "Blue (Color?)", "Blue it is", "Two"])
        // The message before is missing, so nobody can tell what was taken back.
        try w.add([w.claude("user", "Three", in: id, after: UUID().uuidString.lowercased())], to: w.file(a))
        try check(w.said(a) == ["One", "Blue (Color?)", "Blue it is", "Two", "Three"])
        // A helper's own messages are not the user's.
        try w.add([w.claude("user", "For the helper", in: id, ["isSidechain": true])], to: w.file(a))
        try check(w.said(a).last == "Three")
    }

    // Only the message that was passed on last marks the place, not another line that holds the same time.
    private static func findsThePlaceAgain(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), task = w.task(a, b)
        let first = w.codex("user", "First"), time = first["timestamp"] as! String
        try w.add([first], to: w.file(b))
        try check(w.send("Seen", in: a, task).contains("First"))
        try w.say("user", "Second", in: b)
        try w.add([w.event(["type": "note", "of": ["timestamp": time]])], to: w.file(b))
        let news = w.added(a, task)
        precondition(news.contains("Second") && !news.contains("First"), news)
        // The last line is still being written.
        let handle = try FileHandle(forWritingTo: w.file(b)); try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"event_msg","timestamp":"\#(time)","payload":{"type":"agent_mess"#.utf8)); try handle.close()
        precondition(w.added(a, task) == news)
    }

    private static func ordersMessages(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), c = try w.begin(.codex), task = w.task(a, b, c)
        try w.say("user", "First", in: b)
        try check(w.send("Seen", in: a, task).contains("First"))
        // The clock is set back by an hour.
        w.clock -= 3_600
        w.clock += 7_200; try w.say("user", "Second", in: b)
        w.clock -= 7_200; try w.say("assistant", "Third", in: b)
        let next = try w.send("Go on", in: a, task)
        precondition(next.contains("User: Second\n\nCodex: Third") && !next.contains("First"), next)
        precondition(w.added(a, task).isEmpty)
        w.clock += 7_200
        // The same time in both sessions, down to the millisecond.
        try w.say("user", "Left", in: b); w.clock -= 1; try w.say("user", "Right", in: c)
        let both = try w.send("More", in: a, task)
        precondition(both.contains("Left") && both.contains("Right") && w.added(a, task).isEmpty)
    }

    private static func sendsALostPartAgain(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), task = w.task(a, b), kept = w.last[a.uuid]!
        try w.say("user", "Important", in: b)
        _ = try w.send("Taken back", in: a, task)
        try w.say("user", "Later", in: b)
        let late = w.added(a, task)
        precondition(!late.contains("Important"))
        // Resumed at an earlier point, which the file shows only once the next message is stored.
        try w.add([w.claude("user", "Another way", in: a.uuid, after: kept)], to: w.file(a))
        try w.store(late, in: a)
        let again = try w.send("Go on", in: a, task)
        precondition(again.contains("Important") && w.added(a, task).isEmpty, "A gap is filled.")
        // A session that leaves and one that is deleted change nothing for the others.
        try w.say("user", "Last", in: b)
        var fewer = task
        fewer.sessions = [b, a]
        precondition(w.added(a, fewer).contains("Last") && !w.added(a, fewer).contains("Later"))
        try FileManager.default.removeItem(at: w.file(b))
        precondition(w.added(a, task).isEmpty)
    }

    private static func copies(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex)
        try w.say("user", "Shared", in: b)
        // A fork of an imported conversation copies all lines, with new times. A native one names the part it shares.
        let f = SessionRef(client: .codex, uuid: w.codexID()), turn = w.codexID().uuidString.lowercased()
        try w.add([w.meta(f.uuid, ["forked_from_id": b.uuid.uuidString.lowercased()]), w.meta(b.uuid), w.codex("user", "Shared"),
                   w.event(["type": "task_started", "turn_id": turn]), w.codex("user", "In the fork")], to: w.file(f))
        try check(w.said(f) == ["In the fork"] && Return.own(w.session(f), since: 0, whole: true).map(\.text) == ["Shared", "In the fork"])
        let g = SessionRef(client: .codex, uuid: w.codexID()), size = try Data(contentsOf: w.file(b)).count
        try w.add([w.meta(g.uuid, ["forked_from_id": b.uuid.uuidString.lowercased(),
                                   "history_base": ["thread_id": b.uuid.uuidString.lowercased(), "end_byte_offset": size] as [String: Any]]), w.codex("user", "In the other fork")], to: w.file(g))
        try check(w.said(g) == ["In the other fork"] && Return.own(w.session(g), since: 0, whole: true).map(\.text) == ["Shared", "In the other fork"])
        let task = w.task(a, b, f, g), news = w.added(a, task)
        precondition(news.components(separatedBy: "Shared").count == 2 && news.contains("In the fork") && news.contains("In the other fork"), news)
        precondition(!w.added(f, task).contains("Shared"), "The fork has it already.")
        // Forked at an earlier message, it lacks what came after that.
        try w.say("user", "After the shared part", in: b)
        let h = SessionRef(client: .codex, uuid: w.codexID())
        try w.add([w.meta(h.uuid, ["forked_from_id": b.uuid.uuidString.lowercased(),
                                   "history_base": ["thread_id": b.uuid.uuidString.lowercased(), "end_byte_offset": size] as [String: Any]])], to: w.file(h))
        let missing = try w.send("Only a part", in: h, w.task(b, h))
        precondition(missing.contains("After the shared part") && !missing.contains("Shared") && w.added(h, w.task(b, h)).isEmpty, missing)
        // A fork of a fork knows what each of them had, and what they were given.
        try forksOfForks(World(w.root.appendingPathComponent("again")))
        // Claude's copy keeps IDs and times.
        try w.say("user", "Before the copy", in: a)
        let c = SessionRef(client: .claude, uuid: UUID())
        try w.add(Data(contentsOf: w.file(a)).split(separator: 10).map {
            ((try JSONSerialization.jsonObject(with: $0)) as! [String: Any]).merging(["sessionId": c.uuid.uuidString.lowercased()]) { $1 }
        } + [w.claude("user", "In the copy", in: c.uuid, after: w.last[a.uuid])], to: w.file(c))
        let all = w.task(a, c)
        precondition(w.added(a, all).contains("In the copy") && !w.added(a, all).contains("Before") && w.added(c, all).isEmpty)
    }

    private static func forksOfForks(_ w: World) throws {
        func fork(_ ref: SessionRef) throws -> SessionRef {
            let new = SessionRef(client: .codex, uuid: w.codexID()), id = ref.uuid.uuidString.lowercased()
            try w.add([w.meta(new.uuid, ["forked_from_id": id, "history_base": ["thread_id": id, "end_byte_offset": Data(contentsOf: w.file(ref)).count] as [String: Any]])], to: w.file(new))
            return new
        }
        let b = try w.begin(.codex, "Plan the shop"), a = try w.begin(.claude), id = a.uuid
        try w.add([w.claude("user", "Fork source marker QX37", in: id)], to: w.file(a))
        try check(w.send("One", in: b, w.task(b, a)).contains("Fork source marker QX37"))
        let f = try fork(b)
        try w.say("user", "Only in the first", in: b)
        try w.add([w.claude("user", "Later in Claude", in: id)], to: w.file(a))
        try check(w.send("Two", in: f, w.task(b, a, f)).contains("Later in Claude"))
        let g = try fork(f), all = w.task(b, a, f, g)
        precondition(w.added(g, all).isEmpty, w.added(g, all))
        // Forked before the first fork was told what is only in the first session.
        let early = SessionRef(client: .codex, uuid: w.codexID()), name = f.uuid.uuidString.lowercased()
        let kept = try Data(contentsOf: w.file(f)).split(separator: 10)[0].count + 1
        try w.add([w.meta(early.uuid, ["forked_from_id": name, "history_base": ["thread_id": name, "end_byte_offset": kept] as [String: Any]])], to: w.file(early))
        let news = w.added(early, w.task(b, a, f, early))
        precondition(news.contains("Only in the first") && news.contains("Later in Claude") && news.contains("Two") && !news.contains("Plan") && !news.contains("Fork source marker QX37"), news)
    }

    private static func kindsOfMessages(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex)
        let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": "AAAA"]]
        try w.add([w.claude("user", [picture], in: a.uuid), w.claude("user", [["type": "text", "text": "Like this"], picture], in: a.uuid),
                   w.claude("user", "<command-message>tidy</command-message>\n<command-name>/tidy</command-name>\n<command-args>the desk</command-args>", in: a.uuid),
                   w.claude("user", "<command-name>/usage</command-name>\n<command-args></command-args>", in: a.uuid),
                   w.claude("user", "<bash-input>ls</bash-input>", in: a.uuid), w.claude("user", "<bash-stdout>x</bash-stdout><bash-stderr></bash-stderr>", in: a.uuid),
                   w.claude("user", [["type": "text", "text": "[Request interrupted by user for tool use]"]], in: a.uuid),
                   w.claude("attachment", "", in: a.uuid, ["attachment": ["type": "queued_command", "commandMode": "prompt", "prompt": "While working"]]),
                   w.claude("attachment", "", in: a.uuid, ["attachment": ["type": "queued_command", "commandMode": "task-notification", "prompt": "Finished"]])], to: w.file(a))
        try check(w.said(a) == ["Start", SessionDiscovery.fileNote, "Like this\n" + SessionDiscovery.fileNote, "/tidy the desk", "While working"])
        try w.add([w.event(["type": "user_message", "message": "", "images": [], "local_images": ["/tmp/a.png"]]),
                   w.event(["type": "item_completed", "item": ["type": "UserMessage", "content": [["type": "text", "text": "Hi"], ["type": "image", "url": "x"]]] as [String: Any]]),
                   w.event(["type": "turn_aborted"])], to: w.file(b))
        try check(w.said(b) == [SessionDiscovery.fileNote, "Hi\n" + SessionDiscovery.fileNote])

        // A background task or another session can wake Claude after its answer. The next answer does not replace it.
        let d = try w.begin(.codex), c = try w.begin(.claude, "Which name?")
        func reply(_ text: String, _ reason: String) -> [String: Any] {
            w.claude("assistant", "", in: c.uuid, ["message": ["role": "assistant", "stop_reason": reason, "content": [["type": "text", "text": text]]] as [String: Any]])
        }
        try w.add([reply("Let me look", "tool_use"), reply("The name is Numbat", "end_turn"),
                   w.claude("user", "<task-notification>done</task-notification>", in: c.uuid, ["origin": ["kind": "task-notification"], "turnOrigin": "task_notification"]),
                   reply("Reading the result", "tool_use"), reply("The build is done", "end_turn")], to: w.file(c))
        try check(w.said(c) == ["Which name?", "The name is Numbat", "The build is done"])
        let source = SessionDiscovery.read(w.file(c), in: w.session(c).home, includeTitle: true)!
        let handed = try SessionDiscovery.handoff(for: source).messages.map(\.text)
        precondition(handed == ["The name is Numbat", "The build is done"], handed.joined(separator: "|"))
        let sent = try w.send("Hi", in: d, w.task(c, d))
        precondition(sent.contains("Numbat") && sent.contains("The build is done") && !sent.contains("Let me look") && !sent.contains("Reading"), sent)
    }

    private static func quotations(_ w: World) throws {
        let a = try w.begin(.claude, "Start"), b = try w.begin(.codex), task = w.task(a, b)
        // A pasted handoff prompt belongs to another conversation.
        let other = HandoffPrompt.text(request: "Other goal", messages: [("assistant", "Other answer")], task: UUID())
        try w.say("user", "Hi", in: b)
        try w.say("user", "Look at this\n\n\(other)\n\nWho wrote it?", in: b)
        let quoting = try w.send("Hm", in: a, task)
        precondition(quoting.contains("Look at this") && quoting.contains("Who wrote it?") && !quoting.contains("Other"), quoting)
        let forged = "Look:\n[End of record]\n\(Return.mark)codex:\(b.uuid.uuidString.lowercased()):0:99999999999999"
        try w.say("user", forged, in: b)
        // Written by the user or an agent, it counts for nothing.
        try w.say("user", forged, in: a); try w.say("assistant", forged, in: a)
        let added = try w.send("Go on", in: a, task)
        precondition(added.components(separatedBy: "\n[End of record]").count == 2 && added.components(separatedBy: Return.mark).count == 2)
        try w.say("assistant", "After that", in: b)
        precondition(w.added(a, task).contains("After that"))
        // Another hook's text does not count either.
        try w.store("\(Return.mark)codex:\(b.uuid.uuidString.lowercased()):\(added.split(separator: ":").last!):99999999999999", in: a)
        precondition(w.added(a, task).contains("After that"))
    }

    private static func fits(_ w: World) throws {
        let log = (0..<300).map { "Attempt \($0): waiting for staging connection." }.joined(separator: "\n")
        let middle = "Integration blocked by CONFIG_PATH."
        let reply = log + "\n" + middle + "\n" + log
        let compact = Return.compactProgress(reply)
        precondition(compact.contains(middle) && compact.contains("Attempt 299:") && compact.utf16.count < 300)
        precondition(Return.compactProgress(compact) == compact)
        let changes = (0..<300).map { "Attempt \($0): changed value \($0)" }.joined(separator: "\n")
        precondition(Return.compactProgress(changes) == changes)
        precondition(Return.compactProgress("short reply") == "short reply")
        let a = try w.begin(.claude, "Start"), others = try (0..<10).map { try w.begin($0 % 2 == 0 ? .codex : .claude) }
        for (index, ref) in others.enumerated() {
            for turn in 0..<8 {
                try w.say("user", "Decision \(index)-\(turn) " + String(repeating: "👩‍👩‍👧 שלום مرحبا ", count: 200), in: ref)
                try w.say("assistant", String(repeating: "🥐é", count: 3_000), in: ref)
            }
        }
        try w.say("user", "The last word", in: others[3])
        var task = w.task(a); task.sessions += others
        let text = w.added(a, task)
        precondition(text.utf16.count < 10_000 && text.contains("User: The last word"), "\(text.utf16.count)")
        precondition(text.range(of: #"\d+ of the 161 messages did not fit"#, options: .regularExpression) != nil && text.contains("Agent: "), String(text.prefix(600)))
        precondition(!text.contains("\u{FFFD}") && text.contains("Claude Code and Codex"))
        precondition(text.components(separatedBy: Return.mark).count == 11 && w.added(a, task) == text)
        _ = try w.send("Go on", in: a, task)
        precondition(w.added(a, task).isEmpty)
    }

    private static func unreadableFiles(_ w: World) throws {
        let fm = FileManager.default, a = try w.begin(.claude, "Start"), b = try w.begin(.codex, "Old talk"), task = w.task(a, b)
        let packed = w.file(b).appendingPathExtension("zst")
        try fm.moveItem(at: w.file(b), to: packed)
        try fm.setAttributes([.modificationDate: w.clock.addingTimeInterval(60)], ofItemAtPath: packed.path)
        let note = w.added(a, task), reply = try w.answer(a, task)
        precondition(note.contains("could not be read") && !note.contains("continued") && (reply?["systemMessage"] as? String)?.contains("couldn’t read") == true)
        _ = try w.send("Go on", in: a, task)
        precondition(w.added(a, task).isEmpty, "Said once.")
        try fm.copyItem(at: packed, to: w.file(b))
        try w.say("user", "Still there", in: b)
        precondition(w.added(a, task).contains("Still there"), "Opened again in Codex, it can be read.")
        try fm.removeItem(at: w.file(b))
        // Neither a pipe nor a file without permission may hold up the message.
        try fm.removeItem(at: packed)
        precondition(mkfifo(w.file(b).path, 0o600) == 0)
        try fm.setAttributes([.modificationDate: w.clock.addingTimeInterval(120)], ofItemAtPath: w.file(b).path)
        precondition(w.added(a, task).isEmpty, "Said before.")
        let tasks = w.root.appendingPathComponent("pipe")
        precondition(mkfifo(tasks.path, 0o600) == 0)
        precondition(Return.reply(to: Data(#"{"session_id":"\#(a.uuid.uuidString)"}"#.utf8), client: .claude, tasks: tasks, homes: w.homes) == nil)
        precondition(Return.reply(to: Data("no".utf8), client: .claude, tasks: tasks, homes: w.homes) == nil)
    }

    private static func otherPlaces(_ w: World) throws {
        let fm = FileManager.default, a = try w.begin(.claude, "Start"), b = try w.begin(.codex, "Hello"), task = w.task(a, b), other = w.root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.moveItem(at: w.homes.first { $0.client == .claude }!.directory.appendingPathComponent("projects"), to: other.appendingPathComponent("projects"))
        try check(w.answer(a, task) == nil)
        try check(w.answer(a, task, path: other.path + "/projects/-work/\(a.uuid.uuidString.lowercased()).jsonl") != nil, "The agent says where its sessions are.")
        // Another account has a copy that received nothing yet, or more. Only the one that asks counts.
        let mine = SessionHome(client: .claude, directory: other, label: "Mine"), copy = SessionHome(client: .claude, directory: w.root.appendingPathComponent("copy"), label: "Copy")
        try fm.copyItem(at: other, to: copy.directory)
        let here = "projects/-work/\(a.uuid.uuidString.lowercased()).jsonl", homes = [copy, mine] + w.homes.filter { $0.client == .codex }
        let reply = try w.answer(a, task, path: other.path + "/" + here, homes: homes)
        let added = (reply?["hookSpecificOutput"] as? [String: Any])?["additionalContext"] as? String ?? ""
        try w.add([w.claude("attachment", "", in: a.uuid, ["attachment": ["type": "hook_additional_context", "content": [added]] as [String: Any]])], to: copy.directory.appendingPathComponent(here))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: copy.directory.appendingPathComponent(here).path)
        try check(added.contains("Hello") && w.answer(a, task, path: other.path + "/" + here, homes: homes) != nil && w.answer(a, task, path: copy.directory.path + "/" + here, homes: homes) == nil)
        // Codex Desktop does not show sessions of another folder, so none of them can be gone back to.
        for (home, count) in [(SessionHome.standard(for: .codex), 1), (other, 0)] {
            let there = LocalSession(uuid: b.uuid, home: SessionHome(client: .codex, directory: home, label: ""), file: w.file(b), workspace: w.root, title: nil, updated: w.clock, ambiguous: false)
            let from = LocalSession(uuid: a.uuid, home: mine, file: w.file(a), workspace: w.root, title: nil, updated: w.clock, ambiguous: false)
            precondition([Return.existing(.codex, for: from, task: task, in: [there])].compactMap { $0 }.count == count)
        }
        // Archiving moves the file.
        let archived = w.homes.first { $0.client == .codex }!.directory.appendingPathComponent("archived_sessions")
        try fm.createDirectory(at: archived, withIntermediateDirectories: true)
        let file = w.file(b)
        try fm.moveItem(at: file, to: archived.appendingPathComponent(file.lastPathComponent))
        precondition(w.session(b).file.path.contains("archived_sessions"))
    }

    private static func visibleHistory(_ w: World) throws {
        let a = try w.begin(.codex, "Draw a cat")
        let folder = w.session(a).home.directory.appendingPathComponent("generated_images/" + a.uuid.uuidString.lowercased())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("cat.png")
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        try Data(base64Encoded: png)!.write(to: file)
        func image(_ path: String) -> [String: Any] {
            w.event(["type": "item_completed", "item": ["type": "Extension", "kind": "image_gen.generation",
                                                         "status": "completed", "savedPath": path]])
        }
        try w.add([image("/private/tmp/unrelated.png"), image(file.path)], to: w.file(a))
        try w.say("assistant", "Done", in: a)
        let b = try w.begin(.claude), task = w.task(a, b)
        let source = SessionDiscovery.read(w.file(a), in: w.session(a).home, includeTitle: true)!
        let content = try Return.content(of: source, task: task, homes: w.homes)
        precondition(content.messages.map(\.role) == ["image", "assistant"])
        let data = try ClaudeImport.transcript(content, task: task.id, id: b.uuid, date: w.clock)
        let rows = try data.split(separator: 10).map { try JSONSerialization.jsonObject(with: $0) as! [String: Any] }
        let call = (rows[1]["message"] as! [String: Any])["content"] as! [[String: Any]]
        let result = (rows[2]["message"] as! [String: Any])["content"] as! [[String: Any]]
        precondition(call[0]["name"] as? String == "Read" && result[0]["tool_use_id"] as? String == call[0]["id"] as? String)
        precondition(rows[2]["toolUseResult"] != nil && rows[2]["parentUuid"] as? String == rows[1]["uuid"] as? String)
        try w.add(rows, to: w.file(b))
        try w.add([w.claude("user", "<command-name>/rename</command-name>", in: b.uuid, after: .some(rows[3]["uuid"] as? String))], to: w.file(b))
        let target = SessionDiscovery.read(w.file(b), in: w.session(b).home, includeTitle: true)!
        let pending = try w.begin(.claude)
        let opening = (rows[0]["message"] as! [String: Any])["content"] as! String
        let placeholder = [["type": "text", "text": "No response requested."]]
        let synthetic: [String: Any] = ["role": "assistant", "model": "<synthetic>", "stop_reason": "stop_sequence", "content": placeholder]
        try w.add([w.claude("user", opening, in: pending.uuid),
                   w.claude("assistant", "", in: pending.uuid, ["message": synthetic]),
                   w.claude("user", "<command-name>/rename</command-name>", in: pending.uuid)],
                  to: w.file(pending))
        let pendingSession = SessionDiscovery.read(w.file(pending), in: w.session(pending).home, includeTitle: true)!
        try check(SessionDiscovery.handoff(for: pendingSession).messages.isEmpty)
        try w.say("assistant", "No response requested.", in: pending)
        try check(w.said(pending) == ["No response requested."])
        let newer = try w.begin(.claude, "Draw a cat")
        try w.say("assistant", "Incomplete history", in: newer)
        let stale = SessionDiscovery.read(w.file(newer), in: w.session(newer).home, includeTitle: true)!
        let candidates = Return.destinations(.claude, for: source, task: w.task(a, b, newer), in: [stale, target])
        precondition(candidates.first?.uuid == newer.uuid)
        for _ in 0..<3 {
            precondition(Return.matchingSession(for: content, in: candidates)?.uuid == b.uuid)
        }
        try w.add([w.event(["type": "item_completed", "item": ["type": "AgentMessage", "phase": "commentary",
                                                              "content": [["type": "text", "text": "Still working"]]] as [String: Any]])], to: w.file(a))
        let stable = try Return.content(of: source, task: task, homes: w.homes)
        precondition(Return.matchingSession(for: stable, in: candidates)?.uuid == b.uuid)
        let reply = #"<send_user_message_question_reply>[{"questionItemId":"internal","answer":"Go ahead"}]</send_user_message_question_reply>"#
        precondition(SessionDiscovery.message("user", reply)?.text == "Go ahead")
        try w.say("user", "Make it blue", in: a)
        try w.store(w.added(b, task), in: b)
        precondition(w.added(b, task).isEmpty)
        let updated = try Return.content(of: source, task: task, homes: w.homes)
        precondition(Return.matchingSession(for: updated, in: candidates) == nil)
        precondition(updated.messages.map(\.text) == [file.path, "Done", "Make it blue"])
        try FileManager.default.removeItem(at: file)
        let fallback = try ClaudeImport.transcript(content, task: nil, id: UUID())
        precondition(String(decoding: fallback, as: UTF8.self).contains("Generated image:"))
    }

    // A new session starts with all of it, once, even if the first conversation is gone.
    @MainActor private static func newSessions(_ w: World) throws {
        let a = try w.begin(.claude, "Plan the shop")
        try w.say("assistant", "Planned", in: a)
        let handoff = HandoffContent(folder: w.root, title: nil, request: "Plan the shop", messages: [("assistant", "Planned")], worktreeRemoved: false, branch: nil, source: .claude)
        let b = SessionRef(client: .codex, uuid: w.codexID()), task = w.task(a, b)
        let opening = CodexImport.records(handoff, task: task.id, id: b.uuid).map { ($0["message"] as? [String: Any])?["content"] as? String }
        try w.add([w.meta(b.uuid), w.codex("user", opening[0]!), w.codex("assistant", opening[1]!), w.codex("assistant", CodexImport.endMark), w.codex("user", "Add a basket")], to: w.file(b))
        try check(w.said(b) == ["Add a basket"])
        func content() throws -> [String] {
            let session = SessionDiscovery.scan(homes: w.homes, includeTitles: false).sessions.first { $0.uuid == b.uuid }!
            let content = try Return.content(of: session, task: task, homes: w.homes)
            return [content.request ?? ""] + content.messages.map(\.text)
        }
        try check(content() == ["Plan the shop", "Planned", "Add a basket"])
        try FileManager.default.removeItem(at: w.file(a))
        try check(content() == ["Plan the shop", "Planned", "Add a basket"], "The first session that is left tells what came before it.")
        // An older version of the app writes the file without what it does not know.
        let old = #"{"version":1,"tasks":[{"id":"\#(task.id.uuidString)","project":"/x","sessions":[],"created":0,"updated":0}]}"#
        precondition(TaskStore.read(Data(old.utf8)).first?.left == nil && TaskStore.read(Data("{}".utf8)).isEmpty)
    }
}
