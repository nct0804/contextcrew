// Compiled in the same file as ReturnTests to reuse its private transcript fixtures.
extension ReturnTests {
    struct Update: Codable {
        let user, answer, note: String
        let facts: [String]
    }

    static func replay(_ updates: [Update], root: URL, start: Client) throws -> [String] {
        let w = try World(root)
        let a = try w.begin(start, "Investigate duplicate webhook deliveries.")
        let b = try w.begin(start == .claude ? .codex : .claude)
        let task = w.task(a, b)
        var deliveries = [String]()
        for (i, update) in updates.enumerated() {
            let (source, target) = i.isMultiple(of: 2) ? (b, a) : (a, b)
            // Store the previous delivery with the next user message, as Desktop does.
            let added = try w.send(update.user, in: source, task)
            precondition(added == (deliveries.last ?? ""), "Unexpected delivery")
            try w.say("assistant", update.answer, in: source)
            deliveries.append(w.added(target, task))
        }
        return deliveries
    }
}

@main
struct WorkflowReplay {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let updates = try JSONDecoder().decode([ReturnTests.Update].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let runs = try [Client.claude, .codex].map {
            try ReturnTests.replay(updates, root: root.appendingPathComponent($0.rawValue), start: $0)
        }
        FileHandle.standardOutput.write(try JSONEncoder().encode(runs))
    }
}
