import Foundation

// What an agent did between its messages: commands, edits and calls to other tools. None of it is passed on with a
// message. The other agent looks it up when it needs to, so it arrives as the output of a tool and not as the user’s words.
struct Step {
    let time: Int64
    let what: String
    let failed: Bool
    let output: String

    // One line for the list. A step that failed also says how, because that is what others would repeat.
    func line(_ number: Int, withOutput: Bool = false) -> String {
        "[\(number)] " + Self.short(what, 300) + (failed ? " → failed" + (withOutput ? "" : ": " + Self.ending(output, 200)) : "")
    }

    // Most of a long output repeats itself, and it would stay in the conversation. What stands out is kept: of lines that
    // differ only in their numbers, the first three.
    var brief: String {
        guard output.count > 2_000 else { return output }
        var seen: [[UInt8]: Int] = [:], kept: [String] = [], similar = 0
        func addSimilar() {
            if similar > 0 { kept.append("[… \(similar) similar lines]") }
            similar = 0
        }
        for line in output.components(separatedBy: .newlines) {
            let shape = Self.shape(line)
            seen[shape, default: 0] += 1
            if seen[shape]! > 3 { similar += 1 } else { addSimilar(); kept.append(line) }
        }
        addSimilar()
        let text = kept.joined(separator: "\n")
        let short = text.count > 4_000 ? text.prefix(1_000) + "\n[… \(text.count - 3_000) characters]\n" + text.suffix(2_000) : text[...]
        return short.count < output.count ? String(short) : output
    }

    // Numbers and IDs do not count, but the word a number is attached to does: OK1 is like OK2 and unlike ERROR3.
    private static func shape(_ line: String) -> [UInt8] {
        var shape: [UInt8] = [], word: [UInt8] = []
        func isDigit(_ byte: UInt8) -> Bool { 48...57 ~= byte }
        func addWord() {
            defer { word.removeAll(keepingCapacity: true) }
            guard word.contains(where: isDigit) else { shape += word; return }
            // Short words in capitals, such as BAD4, are no IDs.
            if word.allSatisfy({ isDigit($0) || 97...102 ~= (word.count < 8 ? $0 : $0 | 32) }) { shape.append(35); return }
            for byte in word where !isDigit(byte) || shape.last != 35 { shape.append(isDigit(byte) ? 35 : byte) }
        }
        for byte in line.utf8 {
            if isDigit(byte) || 97...122 ~= byte | 32 || byte > 127 { word.append(byte) } else { addWord(); shape.append(byte) }
        }
        addWord()
        return shape
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? line.prefix(limit) + "…" : line
    }

    // What went wrong stands at the end.
    private static func ending(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? "…" + line.suffix(limit) : line
    }

    // Reading and searching leave nothing behind, and the agent can do it again.
    private static let looking: Set<String> = ["Read", "Grep", "Glob", "LS", "ToolSearch", "TodoWrite"]
    private static let marks = [#""type":"tool_use""#, #""CommandExecution""#, #""FileChange""#, #""McpToolCall""#,
                                #""type":"custom_tool_call""#, #""type":"custom_tool_call_output""#, #""type":"function_call""#, #""type":"function_call_output""#].map { Array($0.utf8) }

    private static let running: Set<String> = ["exec", "exec_command", "shell", "shell_command", "apply_patch"]

    // Without decoding, because every message waits for this.
    static func isIn(_ lines: [Data]) -> Bool {
        lines.contains { line in marks.contains { Transcript.position($0, in: line) != nil } }
    }

    static func all(in session: LocalSession, from: Int64, to: Int64, time: (String) -> Int64?) throws -> [Step] {
        var calls: [(id: String, time: Int64, what: String)] = [], results: [String: (failed: Bool, output: String)] = [:]
        // Codex does not always note each command. Then only the call that ran it and what the agent got back are stored. A call
        // can also run nothing and only print more of an earlier output, which may be the part that matters.
        var known: Set<String> = [], items = 0, open: [String: (items: Int, output: String)] = [:]
        var answers: Set<[UInt8]> = [], first = Int.max
        func add(_ record: [String: Any], at: Int64) {
            for block in blocks(record).reversed() where block["type"] as? String == "tool_use" {
                guard let id = block["id"] as? String, let name = block["name"] as? String, !looking.contains(name),
                      known.insert(id).inserted else { continue }
                calls.append((id, at, name + ": " + subject(block["input"])))
            }
        }
        try Transcript.backwards(session) { line, copied in
            guard !copied else { return false }
            if session.home.client == .claude, let answer = answer(line) { answers.insert(answer) }
            guard isIn([line]), let record = Transcript.record(line), let at = (record["timestamp"] as? String).flatMap(time) else { return true }
            // A clock can be set back a little. The rest of a long conversation is not needed.
            guard at > from, at <= to else { return at > from - 3_600_000 }
            first = min(first, line.startIndex)
            if session.home.client == .claude {
                add(record, at: at)
            } else if let payload = record["payload"] as? [String: Any], payload["type"] as? String == "item_completed",
                      let item = payload["item"] as? [String: Any], let id = item["id"] as? String, let step = codex(item) {
                items += 1
                calls.append((id, at, step.what))
                results[id] = (step.failed, step.output)
            } else if let call = record["payload"] as? [String: Any], let id = call["call_id"] as? String, let type = call["type"] as? String {
                if type.hasSuffix("_output") {
                    open[id] = (items, text(call["output"]))
                } else if let name = call["name"] as? String, running.contains(name), let what = (call["input"] ?? call["arguments"]) as? String,
                          open[id].map({ $0.items == items }) ?? true {
                    calls.append((id, at, name + ": " + what))
                    let output = open[id]?.output ?? ""
                    results[id] = (output.hasPrefix("Script failed"), output)
                }
            }
            return true
        }
        if session.home.client == .claude, !calls.isEmpty, let data = Transcript.read(session.file) {
            // Of tools that ran side by side, only one call and one result are part of the conversation’s own line.
            let mark = Array(#""tool_result""#.utf8), use = marks[0], copy = Array(#""type":"api-request-blob""#.utf8)
            Transcript.backwards(data) { line in
                guard let answer = answer(line), answers.contains(answer) else { return line.startIndex >= first }
                if Transcript.position(use, in: line) != nil, Transcript.position(copy, in: line) == nil, let record = Transcript.record(line),
                   let at = (record["timestamp"] as? String).flatMap(time), at > from, at <= to { add(record, at: at) }
                return true
            }
            let wanted = Set(calls.map(\.id))
            Transcript.backwards(data) { line in
                guard line.startIndex >= first else { return false }
                guard Transcript.position(mark, in: line) != nil, Transcript.position(copy, in: line) == nil, let record = Transcript.record(line) else { return true }
                for block in blocks(record) where block["type"] as? String == "tool_result" {
                    guard let id = block["tool_use_id"] as? String, wanted.contains(id), results[id] == nil else { continue }
                    results[id] = (block["is_error"] as? Bool == true, text(block["content"]))
                }
                return results.count < wanted.count
            }
        }
        // Looking something up here is no step of the task.
        let own = Return.link.lastPathComponent + "' read "
        return calls.reversed().enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element).filter { !$0.what.contains(own) }.map { Step(time: $0.time, what: $0.what, failed: results[$0.id]?.failed ?? false, output: results[$0.id]?.output ?? "") }
    }

    // The parts of one answer are stored in several records, which share its ID.
    private static func answer(_ line: Data) -> [UInt8]? {
        let key = Array(#""id":"msg_"#.utf8)
        return Transcript.position(key, in: line).map { Array(line.dropFirst($0 + key.count).prefix { $0 != 34 }) }
    }

    private static func text(_ content: Any?) -> String {
        content as? String ?? (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    private static func blocks(_ record: [String: Any]) -> [[String: Any]] {
        (record["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    private static func subject(_ input: Any?) -> String {
        guard let input = input as? [String: Any] else { return "" }
        for key in ["command", "file_path", "notebook_path"] { if let text = input[key] as? String { return text } }
        return json(input)
    }

    private static func json(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func codex(_ item: [String: Any]) -> (what: String, failed: Bool, output: String)? {
        switch item["type"] as? String {
        case "CommandExecution":
            let parts = item["command"] as? [String] ?? []
            // The command is the last part, after the shell and its option.
            guard let command = parts.count == 3 && parts[1].hasPrefix("-") && parts[1].hasSuffix("c") ? parts[2] : parts.isEmpty ? item["command"] as? String : parts.joined(separator: " ") else { return nil }
            // A command that was stopped or refused has no exit code.
            let code = item["exit_code"] as? Int, output = item["aggregated_output"] as? String ?? "", failed = code.map { $0 != 0 } ?? (item["status"] as? String == "failed")
            return ("Shell: " + command, failed, failed ? (code.map { "Exit code \($0)\n" } ?? "No exit code\n") + output : output)
        case "FileChange":
            guard let changes = item["changes"] as? [String: Any] else { return nil }
            let diffs = changes.sorted { $0.key < $1.key }.map { path, change in
                path + "\n" + ((change as? [String: Any])?["unified_diff"] as? String ?? (change as? [String: Any])?["content"] as? String ?? "")
            }
            return ("Edit: " + changes.keys.sorted().joined(separator: ", "), item["status"] as? String == "failed", diffs.joined(separator: "\n"))
        case "McpToolCall":
            let name = [item["server"], item["tool"]].compactMap { $0 as? String }.joined(separator: ".")
            return (name + ": " + json(item["arguments"]), item["status"] as? String == "failed", json(item["result"]))
        default:
            return nil
        }
    }
}
