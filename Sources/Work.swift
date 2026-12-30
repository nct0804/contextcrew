import Foundation

// What an agent did between its messages: commands, edits and calls to other tools. None of it is passed on with a
// message. The other agent looks it up when it needs to, so it arrives as the output of a tool and not as the user’s words.
struct Step {
    let time: Int64
    let what: String
    let failed: Bool
    let output: String

    // One line for the list. A step that failed also says how, because that is what others would repeat.
    func line(_ number: Int) -> String {
        "[\(number)] " + Self.short(what, 300) + (failed ? " → failed: " + Self.ending(output, 200) : "")
    }

    // Most of a long output repeats itself, and it would stay in the conversation. What stands out is kept: of lines that
    // differ only in their numbers, the first three.
    var brief: String {
        guard output.count > 2_000 else { return output }
        var seen: [String: Int] = [:], kept: [String] = [], similar = 0
        func addSimilar() {
            if similar > 0 { kept.append("[… \(similar) similar lines]") }
            similar = 0
        }
        for line in output.components(separatedBy: .newlines) {
            let shape = line.split(separator: " ").map { $0.contains(where: \.isNumber) ? "#" : $0 }.joined(separator: " ")
            seen[shape, default: 0] += 1
            if seen[shape]! > 3 { similar += 1 } else { addSimilar(); kept.append(line) }
        }
        addSimilar()
        let text = kept.joined(separator: "\n")
        let short = text.count > 4_000 ? text.prefix(1_000) + "\n[… \(text.count - 3_000) characters]\n" + text.suffix(2_000) : text[...]
        return short.count < output.count ? short + "\n[… marks what was left out. Add a word instead of the number to print every line that has it.]" : output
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
    private static let marks = [#""type":"tool_use""#, #""CommandExecution""#, #""FileChange""#, #""McpToolCall""#].map { Array($0.utf8) }

    // Without decoding, because every message waits for this.
    static func isIn(_ lines: [Data]) -> Bool {
        lines.contains { line in marks.contains { Transcript.position($0, in: line) != nil } }
    }

    static func all(in session: LocalSession, from: Int64, to: Int64, time: (String) -> Int64?) throws -> [Step] {
        var calls: [(id: String, time: Int64, what: String)] = [], results: [String: (failed: Bool, output: String)] = [:]
        try Transcript.backwards(session) { line, copied in
            guard !copied, isIn([line]), let record = Transcript.record(line),
                  let at = (record["timestamp"] as? String).flatMap(time), at > from, at <= to else { return !copied }
            if session.home.client == .claude {
                for block in blocks(record).reversed() where block["type"] as? String == "tool_use" {
                    guard let id = block["id"] as? String, let name = block["name"] as? String, !looking.contains(name) else { continue }
                    calls.append((id, at, name + ": " + subject(block["input"])))
                }
            } else if let payload = record["payload"] as? [String: Any], payload["type"] as? String == "item_completed",
                      let item = payload["item"] as? [String: Any], let id = item["id"] as? String, let step = codex(item) {
                calls.append((id, at, step.what))
                results[id] = (step.failed, step.output)
            }
            return true
        }
        if session.home.client == .claude, !calls.isEmpty, let data = Transcript.read(session.file) {
            // Of tools that ran side by side, only one result is part of the conversation’s own line.
            let wanted = Set(calls.map(\.id)), mark = Array(#""tool_result""#.utf8)
            Transcript.backwards(data) { line in
                guard Transcript.position(mark, in: line) != nil, let record = Transcript.record(line) else { return true }
                for block in blocks(record) where block["type"] as? String == "tool_result" {
                    guard let id = block["tool_use_id"] as? String, wanted.contains(id), results[id] == nil else { continue }
                    let output = block["content"] as? String
                        ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                    results[id] = (block["is_error"] as? Bool == true, output)
                }
                return results.count < wanted.count
            }
        }
        // Looking something up here is no step of the task.
        let own = Return.link.lastPathComponent + "' read "
        return calls.reversed().filter { !$0.what.contains(own) }.map { Step(time: $0.time, what: $0.what, failed: results[$0.id]?.failed ?? false, output: results[$0.id]?.output ?? "") }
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
            // The command is the last part, after the shell and its options.
            guard let command = (item["command"] as? [String])?.last ?? item["command"] as? String else { return nil }
            let code = item["exit_code"] as? Int ?? 0, output = item["aggregated_output"] as? String ?? ""
            return ("Shell: " + command, code != 0, code == 0 ? output : "Exit code \(code)\n" + output)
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
