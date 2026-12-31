import CryptoKit
import Foundation

// Stand-ins for both agents keep their state in the same files as the real programs and write down every call.
enum PluginTests {
    private static let fm = FileManager.default
    private static let id = PluginFiles.id

    @MainActor static func run(at root: URL) throws {
        // A program that ends early must not take the app with it.
        try survivesAProgramThatEnds(at: root.appendingPathComponent("ends"))
        keepsTheFilesFixed()
        try stopsSlowPrograms(at: root.appendingPathComponent("slow"))
        readsCodex()
        readsClaude()
        let done = Finished()
        Task { @MainActor in
            do {
                try await turnsOnAndOff(at: root.appendingPathComponent("round"))
                try await followsTheApproval(at: root.appendingPathComponent("approval"))
                try await followsAccounts(at: root.appendingPathComponent("accounts"))
                try await finishesLater(at: root.appendingPathComponent("later"))
                try await leavesLockedSettings(at: root.appendingPathComponent("locked"))
                try await reportsWhatFailed(at: root.appendingPathComponent("failed"))
                try await refusesTemporaryPlaces(at: root.appendingPathComponent("places"))
                try await sharesTheLink(at: root.appendingPathComponent("link"))
                try await handlesMissingAgents(at: root.appendingPathComponent("missing"))
            } catch { preconditionFailure("\(error)") }
            done.value = true
        }
        while !done.value { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
        print("Plugin setup, approval, accounts, removal and failures passed")
    }

    @MainActor private final class Finished { var value = false }

    // MARK: A private Mac

    // Kept in memory, because macOS leaves a file behind for every named suite.
    private final class Preferences: UserDefaults {
        private var values: [String: Any] = [:]
        convenience init() { self.init(suiteName: nil)! }
        override func object(forKey key: String) -> Any? { values[key] }
        override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
        override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func set(_ value: Bool, forKey key: String) { values[key] = value }
    }

    @MainActor private final class Mac {
        let root: URL, defaults = Preferences()
        var machine: AgentPlugins.Machine
        var accounts: [SessionHome]
        var claudeInstalled = true, codexInstalled = true

        init(_ root: URL, folder: String = "Contextcrew") throws {
            self.root = root
            accounts = [SessionHome(client: .codex, directory: root.appendingPathComponent("codex"), label: ""),
                        SessionHome(client: .claude, directory: root.appendingPathComponent("claude"), label: "")]
            for home in accounts { try fm.createDirectory(at: home.directory, withIntermediateDirectories: true) }
            machine = AgentPlugins.Machine()
            machine.defaults = defaults
            machine.folder = root.appendingPathComponent(folder)
            machine.managed = root.appendingPathComponent("managed")
            machine.limit = 5
            let app = root.appendingPathComponent("Contextcrew.app/Contents/MacOS/Contextcrew")
            try fm.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PluginTests.program("exit 0", at: app)
            machine.app = app
            try PluginTests.program(PluginTests.claude, at: root.appendingPathComponent("bin/claude"))
            try PluginTests.program(PluginTests.codex, at: root.appendingPathComponent("bin/codex"))
            try write("{\"theme\":\"dark\"}", to: "claude/settings.json")
            try write("# mine\nmodel = \"x\"\n", to: "codex/config.toml")
            machine.homes = { [unowned self] in accounts }
            machine.program = { [unowned self] client in
                guard client == .claude ? claudeInstalled : codexInstalled else { return nil }
                return root.appendingPathComponent("bin/" + client.rawValue)
            }
            machine.name = { $0.label.isEmpty ? nil : $0.label }
        }

        // Each one stands for a start of the app.
        func plugins() -> AgentPlugins { AgentPlugins(machine) }
        func write(_ text: String, to path: String) throws {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: false, encoding: .utf8)
        }
        func text(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }
        func calls(_ home: String) -> [String] { text(home + "/calls").split(separator: "\n").map(String.init) }
        func forgetCalls() { for home in accounts { try? fm.removeItem(at: home.directory.appendingPathComponent("calls")) } }
        var link: URL { machine.folder.appendingPathComponent("hook") }
        var linkTarget: String? { try? fm.destinationOfSymbolicLink(atPath: link.path) }
    }

    fileprivate static func program(_ body: String, at file: URL) throws {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + body).write(to: file, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    fileprivate static let claude = #"""
    d="$CLAUDE_CONFIG_DIR"; echo "$*" >> "$d/calls"
    [ -f "$d/refuse" ] && { cat >/dev/null; exit 1; }
    [ -f "$d/hang" ] && exec sleep 30
    case "$*" in
    "plugin marketplace add "*) if [ -f "$d/slow" ]; then mkdir -p "$d/plugins"; echo "$4" > "$d/plugins/known_marketplaces.json"; sleep 0.4; fi;;
    "plugin marketplace remove contextcrew") rm -f "$d/plugins/known_marketplaces.json";;
    "plugin install contextcrew@contextcrew") echo '{"theme":"dark","enabledPlugins":{"contextcrew@contextcrew":true}}' > "$d/settings.json";;
    "plugin uninstall contextcrew@contextcrew") echo '{"theme":"dark","enabledPlugins":{}}' > "$d/settings.json";;
    "plugin list --json")
        if grep -q 'contextcrew":true' "$d/settings.json"; then echo '[{"id":"contextcrew@contextcrew","enabled":true}]'
        elif grep -q 'contextcrew":false' "$d/settings.json"; then echo '[{"id":"contextcrew@contextcrew","enabled":false}]'
        else echo '[]'; fi;;
    esac
    """#

    fileprivate static let codex = #"""
    d="$CODEX_HOME"; echo "$*" >> "$d/calls"
    [ -f "$d/refuse" ] && exit 1
    case "$*" in
    "plugin marketplace add "*) [ -f "$d/elsewhere" ] && exit 1; echo '[marketplaces.contextcrew]' >> "$d/config.toml";;
    "plugin marketplace remove contextcrew") rm -f "$d/elsewhere"; sed -i '' '/marketplaces.contextcrew/d' "$d/config.toml";;
    "plugin add contextcrew@contextcrew") grep -q '^.plugins' "$d/config.toml" || echo '[plugins."contextcrew@contextcrew"]' >> "$d/config.toml";;
    "plugin remove contextcrew@contextcrew") sed -i '' '/^.plugins/d' "$d/config.toml";;
    app-server)
        while read -r line; do
            id=$(printf '%s' "$line" | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
            case "$line" in
            *hooks*list*)
                trust=untrusted; grep -q '^approved' "$d/config.toml" && trust=trusted
                hook='{"pluginId":"contextcrew@contextcrew","enabled":true,"trustStatus":"'$trust'"}'
                grep -q '^.plugins' "$d/config.toml" || hook=
                result='{"data":[{"hooks":['$hook']}]}';;
            *config*read*)
                plugins='"contextcrew@contextcrew":{"enabled":true}'; grep -q '^.plugins' "$d/config.toml" || plugins=
                result='{"config":{"plugins":{'$plugins'}}}';;
            *batchWrite*) echo "$line" >> "$d/edits"; sed -i '' '/^approved/d' "$d/config.toml"; result='{}';;
            *) result='{}';;
            esac
            [ -n "$id" ] && echo '{"id":'$id',"result":'$result'}'
        done;;
    esac
    """#

    // MARK: Parts

    private static func keepsTheFilesFixed() {
        // Codex asks every user again when one byte of its plugin changes. Never adjust its sums to a change after the
        // first release. Claude Code does not ask, so its files may change on purpose.
        let sums = PluginFiles.all.mapValues { SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16) }
        precondition(sums == PluginTests.sums, "\(sums)")
        for (path, text) in PluginFiles.all where path.hasSuffix(".json") {
            let json = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
            guard path.hasSuffix("/hooks.json") else { continue }
            let groups = (json["hooks"] as! [String: [[String: Any]]])["UserPromptSubmit"]!
            let hook = (groups[0]["hooks"] as! [[String: Any]])[0]
            let client = path.hasPrefix("codex") ? "codex" : "claude"
            precondition(hook["command"] as? String == "/bin/sh -c 'h=\"$HOME/Library/Application Support/Contextcrew/hook\"; "
                         + "[ -x \"$h\" ] && \"$h\" \(client) 2>/dev/null; exit 0'")
            precondition(hook["timeout"] as? Int == 5 && hook["args"] == nil)
        }
        let module = PluginFiles.all["claude/contextcrew/hooks/usage.js"]!
        precondition(module.contains("[ -x \"$h\" ] && \"$h\" usage 2>/dev/null; exit 0") && PluginFiles.all["claude/contextcrew/hooks/usage.json"]!.contains("\"./usage.js\"")
                     && PluginFiles.all["claude/contextcrew/hooks/usage.json"]!.contains("\"hooks\": {}"), "Older versions report an error without it.")
        precondition(PluginFiles.all.count == 8 && Return.link.lastPathComponent == "hook")
    }

    private static func stopsSlowPrograms(at root: URL) throws {
        let slow = root.appendingPathComponent("slow"), home = SessionHome(client: .claude, directory: root, label: "")
        // It also waits for input, ignores a polite request to end, and leaves a child behind that keeps the output open.
        try program("trap '' TERM; cat; sleep 20 & sleep 20", at: slow)
        let begun = Date(), outcome = AgentPlugins.run(slow, [], home: home, limit: 0.5)
        precondition(outcome == .slow && Date().timeIntervalSince(begun) < 3)
        precondition(AgentPlugins.run(root.appendingPathComponent("nothing"), [], home: home, limit: 1) == .refused)
        let tell = root.appendingPathComponent("tell")
        try program("echo \"$CLAUDE_CONFIG_DIR|$ANTHROPIC_API_KEY|$1\"; echo noise >&2", at: tell)
        setenv("ANTHROPIC_API_KEY", "sample", 1)
        defer { unsetenv("ANTHROPIC_API_KEY") }
        precondition(AgentPlugins.run(tell, ["a b"], home: home, limit: 5) == .done(root.path + "||a b\n"))
        // Naming the usual folder would make Claude Code keep its state elsewhere, also when the folder was only just created.
        for ending in [false, true] {
            let usual = URL(fileURLWithPath: SessionHome.standard(for: .claude).path, isDirectory: ending)
            precondition(AgentPlugins.run(tell, ["x"], home: SessionHome(client: .claude, directory: usual, label: ""), limit: 5) == .done("||x\n"))
        }
    }

    private static func survivesAProgramThatEnds(at root: URL) throws {
        let program = root.appendingPathComponent("codex")
        try self.program("read line; echo '{\"id\":1,\"result\":{}}'; read line", at: program)
        let process = Process(), server = CodexServer(root: root, executable: program, process: process)
        try server.start(timeout: 5)
        process.waitUntilExit()
        do {
            _ = try server.request("hooks/list")
            preconditionFailure("A program that ended can’t answer.")
        } catch {}
    }

    private static func readsCodex() {
        func state(_ hook: [String: Any]?, config: [String: Any]? = ["plugins": [id: ["enabled": true]]], rules: [String: Any]? = nil) -> AgentPlugins.Reading {
            let others: [[String: Any]] = [["pluginId": "other@market", "enabled": true, "trustStatus": "trusted"]]
            return AgentPlugins.codex(hooks: ["data": [["hooks": others + (hook.map { [["pluginId": id].merging($0) { $1 }] } ?? [])]]],
                                      config: config.map { ["config": $0] }, rules: rules.map { ["requirements": $0] })
        }
        precondition(state(["enabled": true, "trustStatus": "trusted"]) == .on)
        precondition(state(["enabled": true, "trustStatus": "managed"]) == .on)
        // Not yet approved, approved for an earlier version, or withdrawn.
        for status in ["untrusted", "modified", "something new"] { precondition(state(["enabled": true, "trustStatus": status]) == .waiting) }
        precondition(state(["enabled": false, "trustStatus": "trusted"]) == .problem(.hookOff))
        let allowed: [String: Any] = ["enabled": true, "trustStatus": "trusted"]
        precondition(state(allowed, rules: ["allowManagedHooksOnly": true]) == .problem(.organization))
        precondition(state(nil, rules: ["featureRequirements": ["hooks": false]]) == .problem(.organization))
        precondition(state(nil, config: ["features": ["hooks": false], "plugins": [id: ["enabled": true]]]) == .problem(.hooksOff))
        precondition(state(nil, config: ["features": ["codex_hooks": false]]) == .problem(.hooksOff))
        precondition(state(nil, config: ["features": ["plugins": false]]) == .problem(.pluginsOff))
        precondition(state(nil, config: ["plugins": [id: ["enabled": false]]]) == .problem(.pluginOff))
        precondition(state(nil, config: ["plugins": [:]]) == .problem(.removed) && state(nil, config: [:]) == .problem(.removed))
        precondition(state(nil) == .problem(.broken))
        precondition(state(nil, config: nil) == .problem(.unreadable))
        precondition(AgentPlugins.codex(hooks: [:], config: nil, rules: nil) == .problem(.unreadable))
    }

    private static func readsClaude() {
        func state(_ list: String, _ settings: [String: Any] = ["enabledPlugins": [id: true]], rules: [[String: Any]] = []) -> AgentPlugins.Reading {
            AgentPlugins.claude(list: list, settings: settings, rules: rules)
        }
        let other = "{\"id\":\"other@market\",\"enabled\":true}"
        precondition(state("[\(other),{\"id\":\"\(id)\",\"enabled\":true}]") == .on)
        precondition(state("[\(other)]") == .problem(.removed))
        precondition(state("[{\"id\":\"\(id)\",\"enabled\":false}]", ["enabledPlugins": [id: false]]) == .problem(.pluginOff))
        // One wrong value makes Claude Code ignore the whole file, although the plugin is on there.
        precondition(state("[{\"id\":\"\(id)\",\"enabled\":false}]") == .problem(.unreadable))
        precondition(state("[{\"id\":\"\(id)\",\"enabled\":true,\"errors\":[\"Marketplace failed to load\"]}]") == .problem(.broken))
        precondition(state("[{\"id\":\"\(id)\",\"enabled\":true}]", ["disableAllHooks": true]) == .problem(.hooksOff))
        let on = "[{\"id\":\"\(id)\",\"enabled\":true}]"
        for rule: [String: Any] in [["allowManagedHooksOnly": true], ["disableAllHooks": true], ["enabledPlugins": [id: false]]] {
            precondition(state(on, rules: [[:], rule]) == .problem(.organization))
        }
        precondition(state(on, rules: [["allowManagedHooksOnly": false]]) == .on)
        precondition(state("no list") == .problem(.silent))
    }

    // MARK: Whole rounds

    @MainActor private static func turnsOnAndOff(at root: URL) async throws {
        let mac = try Mac(root), plugins = mac.plugins()
        let settings = mac.text("claude/settings.json"), config = mac.text("codex/config.toml")
        precondition(!plugins.isOn && plugins.states == [.codex: .off, .claude: .off] && plugins.turnedOn(.claude) == nil)
        // Until the user agrees, no program runs and nothing is written.
        plugins.start()
        await plugins.refresh()
        precondition(mac.calls("claude").isEmpty && mac.calls("codex").isEmpty && !fm.fileExists(atPath: mac.machine.folder.path))

        // Two clicks do the work once.
        async let first: Void = plugins.turnOn()
        async let second: Void = plugins.turnOn()
        _ = await (first, second)
        precondition(plugins.isOn && !plugins.isChanging && mac.linkTarget == mac.machine.app!.path)
        precondition(plugins.states == [.codex: .waiting, .claude: .on], "\(plugins.states)")
        precondition(plugins.isReady(.claude) && !plugins.isReady(.codex))
        let source = mac.machine.folder.path + "/Plugins/"
        precondition(mac.calls("claude") == ["plugin marketplace add " + source + "claude", "plugin install " + id, "plugin list --json"], "\(mac.calls("claude"))")
        precondition(mac.calls("codex") == ["plugin marketplace add " + source + "codex", "plugin add " + id, "app-server"], "\(mac.calls("codex"))")
        for (path, text) in PluginFiles.all { precondition(mac.text("Contextcrew/Plugins/" + path) == text) }

        try mac.write("{}", to: "Contextcrew/Usage/a.json")
        await plugins.turnOff()
        precondition(!plugins.isOn && plugins.states == [.codex: .off, .claude: .off] && plugins.turnedOn(.claude) == nil)
        precondition(!fm.fileExists(atPath: mac.link.path) && !fm.fileExists(atPath: source))
        precondition(!fm.fileExists(atPath: mac.machine.folder.path + "/Usage"), "What the plugin wrote goes with it.")
        precondition(!mac.text("claude/settings.json").contains("contextcrew") && mac.text("codex/config.toml") == config, settings)
        // With nothing left behind, the next start asks no program.
        mac.forgetCalls()
        let later = mac.plugins()
        later.start()
        await later.refresh()
        precondition(mac.calls("claude").isEmpty && mac.calls("codex").isEmpty && !later.isOn)
    }

    @MainActor private static func followsTheApproval(at root: URL) async throws {
        let mac = try Mac(root), plugins = mac.plugins()
        await plugins.turnOn()
        let since = plugins.turnedOn(.claude)!
        precondition(plugins.turnedOn(.codex) == nil)
        mac.forgetCalls()
        // Waiting for the user costs no program until the settings change.
        for _ in 0..<20 { await plugins.refresh() }
        precondition(mac.calls("codex").isEmpty && mac.calls("claude").isEmpty)
        let config = mac.text("codex/config.toml")
        try mac.write(config + "approved\n", to: "codex/config.toml")
        await plugins.refresh()
        precondition(plugins.isReady(.codex) && mac.calls("codex") == ["app-server"] && mac.calls("claude").isEmpty)
        // What was said before the approval does not count as missed.
        precondition(plugins.turnedOn(.codex)! > since && plugins.turnedOn(.claude) == since)
        let approved = plugins.turnedOn(.codex)!

        // The next start reads both once and keeps the time.
        let next = mac.plugins()
        precondition(next.isOn && !next.isReady(.codex))
        next.start()
        await next.refresh()
        precondition(next.isReady(.codex) && next.isReady(.claude) && next.turnedOn(.codex) == approved && next.turnedOn(.claude) == since)

        // Withdrawn in Codex, and switched off in Claude Code.
        try mac.write(config, to: "codex/config.toml")
        try mac.write("{\"enabledPlugins\":{\"contextcrew@contextcrew\":false}}", to: "claude/settings.json")
        await next.refresh()
        precondition(next.states[.codex] == .waiting && !next.isReady(.claude))
        precondition(next.states[.claude] == .failed(AgentPlugins.Problem.pluginOff.text(.claude)))
        // Removed by hand. It stays removed until the user turns it on again.
        try mac.write("{}", to: "claude/settings.json")
        await next.refresh()
        precondition(next.states[.claude] == .failed(AgentPlugins.Problem.removed.text(.claude)))
        precondition(!mac.calls("claude").contains("plugin install " + id))
        await next.turnOn()
        precondition(next.isReady(.claude))
        // Turning off clears the approval too, by its own key.
        try mac.write(mac.text("codex/config.toml") + "approved = \"\(PluginFiles.approval)\"\n", to: "codex/config.toml")
        await next.turnOff()
        let edits = mac.text("codex/edits").replacingOccurrences(of: "\\/", with: "/")
        precondition(mac.text("codex/config.toml") == "# mine\nmodel = \"x\"\n" && edits.contains(PluginFiles.approval), edits)
        precondition(edits.contains("null") && !edits.contains("trusted_hash"))
    }

    @MainActor private static func followsAccounts(at root: URL) async throws {
        let mac = try Mac(root), plugins = mac.plugins()
        await plugins.turnOn()
        // An account whose folder does not exist yet is left alone.
        let added = SessionHome(client: .claude, directory: root.appendingPathComponent("second"), label: "sam@example.com")
        mac.accounts.append(added)
        await plugins.refresh()
        precondition(!fm.fileExists(atPath: added.directory.path) && plugins.isReady(.claude))
        try mac.write("{}", to: "second/settings.json")
        mac.forgetCalls()
        await plugins.refresh()
        precondition(mac.text("second/settings.json").contains(id) && plugins.isReady(.claude) && mac.calls("claude").isEmpty)
        // A problem names the account.
        try mac.write("{\"disableAllHooks\":true}", to: "second/settings.json")
        await plugins.refresh()
        guard case .failed(let text) = plugins.states[.claude] else { preconditionFailure() }
        precondition(text.hasPrefix("Claude account sam@example.com: "), text)
        // Removing the account takes the plugin out of it and leaves the others.
        try mac.write("{\"enabledPlugins\":{\"\(id)\":true}}", to: "second/settings.json")
        mac.accounts.removeLast()
        await plugins.refresh()
        precondition(!mac.text("second/settings.json").contains(id) && mac.text("claude/settings.json").contains(id) && plugins.isReady(.claude))
        // A folder deleted by hand needs no removal.
        mac.accounts.append(added)
        await plugins.refresh()
        try fm.removeItem(at: added.directory)
        mac.accounts.removeLast()
        await plugins.turnOff()
        precondition(plugins.states[.claude] == .off && !fm.fileExists(atPath: added.directory.path))
        precondition((mac.defaults.dictionary(forKey: "pluginPlaces") ?? [:]).isEmpty)
    }

    @MainActor private static func finishesLater(at root: URL) async throws {
        // The app quit after it had begun to add the plugin.
        let mac = try Mac(root)
        mac.defaults.set(true, forKey: "keepLinkedUpToDate")
        mac.defaults.set(["claude:" + root.appendingPathComponent("claude").path: false], forKey: "pluginPlaces")
        let plugins = mac.plugins()
        plugins.start()
        precondition(mac.linkTarget == mac.machine.app!.path, "The link is there before anything slow happens.")
        await plugins.refresh()
        precondition(plugins.isReady(.claude) && plugins.states[.codex] == .waiting)
        // Codex would ask again for an extra or a changed file.
        try mac.write("x", to: "Contextcrew/Plugins/codex/plugins/contextcrew/.DS_Store")
        try mac.write("{}", to: "Contextcrew/Plugins/codex/plugins/contextcrew/hooks/hooks.json")
        mac.plugins().start()
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("Contextcrew/Plugins/codex/plugins/contextcrew/.DS_Store").path))
        precondition(mac.text("Contextcrew/Plugins/codex/plugins/contextcrew/hooks/hooks.json") == PluginFiles.all["codex/plugins/contextcrew/hooks/hooks.json"])
        // A deleted data folder comes back at the next start.
        try fm.removeItem(at: mac.machine.folder)
        let restarted = mac.plugins()
        restarted.start()
        await restarted.refresh()
        precondition(mac.linkTarget != nil && mac.text("Contextcrew/Plugins/claude/contextcrew/hooks/hooks.json") == PluginFiles.all["claude/contextcrew/hooks/hooks.json"])

        // The app quit while turning off.
        mac.defaults.set(false, forKey: "keepLinkedUpToDate")
        let off = mac.plugins()
        off.start()
        precondition(!fm.fileExists(atPath: mac.link.path))
        await off.refresh()
        precondition(!mac.text("claude/settings.json").contains(id) && !mac.text("codex/config.toml").contains(id) && off.states[.claude] == .off)
    }

    @MainActor private static func leavesLockedSettings(at root: URL) async throws {
        let mac = try Mac(root), plugins = mac.plugins()
        // Kept in a dotfiles folder and read-only. Claude Code itself would replace such a file.
        let settings = root.appendingPathComponent("claude/settings.json"), dotfile = root.appendingPathComponent("dotfiles/settings.json")
        try fm.createDirectory(at: dotfile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: settings, to: dotfile)
        try fm.createSymbolicLink(atPath: settings.path, withDestinationPath: "../dotfiles/settings.json")
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: dotfile.path)
        let before = mac.text("dotfiles/settings.json")
        await plugins.turnOn()
        precondition(mac.calls("claude").isEmpty && mac.text("dotfiles/settings.json") == before)
        guard case .failed(let text) = plugins.states[.claude] else { preconditionFailure() }
        precondition(text.contains("read-only") && text.contains("settings.json") && plugins.states[.codex] == .waiting, text)
        // Once the user allows changes, it continues without another click.
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dotfile.path)
        await plugins.refresh()
        precondition(plugins.isReady(.claude) && mac.text("dotfiles/settings.json").contains(id))
        precondition((try? fm.destinationOfSymbolicLink(atPath: settings.path)) == "../dotfiles/settings.json")

        // Locked again: turning off still works at once, and says what is left.
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: dotfile.path)
        await plugins.turnOff()
        precondition(!plugins.isOn && !fm.fileExists(atPath: mac.link.path) && mac.text("dotfiles/settings.json").contains(id))
        precondition(plugins.states[.codex] == .off && plugins.states[.claude] == .failed(AgentPlugins.Problem.left.text(.claude)))
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dotfile.path)
        await plugins.refresh()
        precondition(plugins.states[.claude] == .off && !mac.text("dotfiles/settings.json").contains(id))

        // A file with a mistake is not touched either.
        try mac.write("{\"theme\": ", to: "dotfiles/settings.json")
        mac.forgetCalls()
        await plugins.turnOn()
        precondition(mac.calls("claude").isEmpty && mac.text("dotfiles/settings.json") == "{\"theme\": ")
        guard case .failed(let mistake) = plugins.states[.claude] else { preconditionFailure() }
        precondition(mistake.contains("can’t read"), mistake)
        await plugins.turnOff()
        precondition(plugins.states[.claude] == .off)
    }

    @MainActor private static func reportsWhatFailed(at root: URL) async throws {
        let mac = try Mac(root)
        mac.machine.limit = 0.6
        try mac.write("", to: "claude/hang")
        try mac.write("", to: "codex/elsewhere")
        let plugins = mac.plugins()
        let begun = Date()
        async let on: Void = plugins.turnOn()
        // The user changes their mind while Claude Code hangs. The link goes at once.
        try await Task.sleep(for: .milliseconds(200))
        precondition(plugins.isOn && plugins.isChanging && mac.linkTarget != nil)
        async let off: Void = plugins.turnOff()
        try await Task.sleep(for: .milliseconds(50))
        precondition(!plugins.isOn && mac.linkTarget == nil)
        _ = await (on, off)
        precondition(Date().timeIntervalSince(begun) < 6 && plugins.states == [.codex: .off, .claude: .off], "\(plugins.states)")

        // The same after the first of two steps, which must be taken back.
        try fm.removeItem(at: root.appendingPathComponent("claude/hang"))
        try mac.write("", to: "claude/slow")
        mac.forgetCalls()
        async let again: Void = plugins.turnOn()
        try await Task.sleep(for: .milliseconds(200))
        async let end: Void = plugins.turnOff()
        _ = await (again, end)
        precondition(!mac.calls("claude").contains("plugin install " + id) && mac.calls("claude").contains("plugin marketplace remove contextcrew"))
        precondition(!fm.fileExists(atPath: root.appendingPathComponent("claude/plugins/known_marketplaces.json").path))
        try fm.removeItem(at: root.appendingPathComponent("claude/slow"))
        try mac.write("", to: "claude/hang")

        try mac.write("", to: "codex/elsewhere")
        // A source with this name that the user added is not removed.
        let config = mac.text("codex/config.toml"), theirs = root.appendingPathComponent("theirs").path
        func from(_ folder: String) throws { try mac.write(config + "[marketplaces.contextcrew]\nsource_type = \"local\"\nsource = \"\(folder)\"\n", to: "codex/config.toml") }
        try fm.createDirectory(atPath: theirs, withIntermediateDirectories: true)
        mac.forgetCalls()
        for source in [theirs, "https://example.com/plugins.git"] {
            try from(source)
            await plugins.turnOn()
            precondition(plugins.states[.codex] == .failed(AgentPlugins.Problem.taken.text(.codex)) && !mac.calls("codex").contains("plugin marketplace remove contextcrew"), "\(plugins.states)")
        }
        try from(theirs + "/gone")
        await plugins.turnOn()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.silent.text(.claude)))
        // A plugin source left from an earlier attempt somewhere else is replaced.
        precondition(plugins.states[.codex] == .waiting && mac.calls("codex").contains("plugin marketplace remove contextcrew"))

        try fm.removeItem(at: root.appendingPathComponent("claude/hang"))
        await plugins.turnOn()
        precondition(plugins.isReady(.claude))
        // Neither the plugin nor the link can be removed. Then it is not off, and must not say so.
        try mac.write("", to: "claude/refuse")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: mac.machine.folder.path)
        await plugins.turnOff()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.stays.text(.claude)), "\(plugins.states)")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mac.machine.folder.path)
        await plugins.refresh()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.left.text(.claude)) && mac.linkTarget == nil, "\(plugins.states)")
        await plugins.turnOn()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.refused.text(.claude)))
        // The organization is the reason if it restricts where plugins come from.
        try mac.write("{\"strictKnownMarketplaces\":[]}", to: "managed/Application Support/ClaudeCode/managed-settings.json")
        await plugins.turnOn()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.organization.text(.claude)))
        try fm.removeItem(at: root.appendingPathComponent("claude/refuse"))
        try mac.write("{\"allowManagedHooksOnly\":true}", to: "managed/Application Support/ClaudeCode/managed-settings.d/10-hooks.json")
        await plugins.turnOn()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.organization.text(.claude)))
        try fm.removeItem(at: root.appendingPathComponent("managed"))
        await plugins.refresh()
        precondition(plugins.isReady(.claude))
        // An agent that was busy when the app started is asked again soon, but not at every look.
        try mac.write("", to: "claude/hang")
        mac.machine.rest = 4
        let busy = mac.plugins()
        busy.start()
        await busy.refresh()
        precondition(busy.states[.claude] == .failed(AgentPlugins.Problem.silent.text(.claude)))
        try fm.removeItem(at: root.appendingPathComponent("claude/hang"))
        await busy.refresh()
        precondition(!busy.isReady(.claude))
        try await Task.sleep(for: .milliseconds(250))
        await busy.refresh()
        precondition(busy.isReady(.claude))
        // One busy moment does not end what worked.
        try mac.write("", to: "claude/hang")
        try mac.write(mac.text("claude/settings.json") + " ", to: "claude/settings.json")
        mac.forgetCalls()
        await plugins.refresh()
        precondition(plugins.isReady(.claude) && mac.calls("claude") == ["plugin list --json"])
        try fm.removeItem(at: root.appendingPathComponent("claude/hang"))

        // The user removes by hand what an agent did not. Looking again is enough to see it.
        try mac.write("", to: "claude/refuse")
        await plugins.turnOff()
        precondition(plugins.states == [.codex: .off, .claude: .failed(AgentPlugins.Problem.left.text(.claude))] && plugins.hasLeftovers, "\(plugins.states)")
        try mac.write("{}", to: "claude/settings.json")
        await plugins.refresh()
        precondition(plugins.states[.claude] == .off && !plugins.hasLeftovers, "\(plugins.states)")
        try fm.removeItem(at: root.appendingPathComponent("claude/refuse"))

        // Codex may write our folder another way. Its source goes all the same.
        await plugins.turnOn()
        try mac.write("[marketplaces.contextcrew]\nsource = \"\(root.path)/gone\"\n", to: "codex/config.toml")
        await plugins.turnOff()
        precondition(!mac.text("codex/config.toml").contains("marketplaces.contextcrew") && plugins.states[.codex] == .off, "\(plugins.states)")
    }

    @MainActor private static func refusesTemporaryPlaces(at root: URL) async throws {
        // macOS runs a downloaded app from a changing place until the user moves it.
        let mac = try Mac(root.appendingPathComponent("temporary"))
        let installed = mac.machine.app!
        let temporary = mac.root.appendingPathComponent("AppTranslocation/1/d/Contextcrew.app/Contents/MacOS/Contextcrew")
        try fm.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: installed, to: temporary)
        mac.machine.app = temporary
        let plugins = mac.plugins()
        await plugins.turnOn()
        precondition(!plugins.isOn && mac.linkTarget == nil && mac.calls("claude").isEmpty && !fm.fileExists(atPath: mac.machine.folder.path))
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.move.text(.claude)) && plugins.states[.codex] != .off)
        mac.machine.app = installed
        let moved = mac.plugins()
        await moved.turnOn()
        precondition(moved.isReady(.claude))
        // Opened from there later, it leaves a working link alone.
        mac.machine.app = temporary
        let again = mac.plugins()
        again.start()
        await again.refresh()
        precondition(mac.linkTarget == installed.path && again.isReady(.claude))

        // The accounts are still in the earlier folder. A new folder would stop them from being moved.
        let earlier = try Mac(root.appendingPathComponent("earlier"), folder: Storage.earlierName)
        let waiting = earlier.plugins()
        await waiting.turnOn()
        precondition(!waiting.isOn && !fm.fileExists(atPath: earlier.machine.folder.path) && earlier.calls("codex").isEmpty)
        precondition(waiting.states[.codex] == .failed(AgentPlugins.Problem.moving.text(.codex)))
        // A test build looks at the new name although the folder has not been moved.
        try fm.createDirectory(at: earlier.machine.folder, withIntermediateDirectories: true)
        earlier.machine.folder = earlier.root.appendingPathComponent("Contextcrew")
        let other = earlier.plugins()
        await other.turnOn()
        precondition(!other.isOn && !fm.fileExists(atPath: earlier.machine.folder.path))
    }

    @MainActor private static func sharesTheLink(at root: URL) async throws {
        let mac = try Mac(root), plugins = mac.plugins()
        await plugins.turnOn()
        // A second copy takes over when it starts, and the first takes the link back once the second is gone.
        let first = mac.machine.app!, second = root.appendingPathComponent("Copy.app/Contents/MacOS/Contextcrew")
        try fm.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: first, to: second)
        mac.machine.app = second
        let copy = mac.plugins()
        copy.start()
        precondition(mac.linkTarget == second.path)
        await copy.refresh()
        await plugins.refresh()
        precondition(mac.linkTarget == second.path)
        try fm.removeItem(at: second)
        await plugins.refresh()
        precondition(mac.linkTarget == first.path && plugins.isReady(.claude))
        // No copy is left where the link points, so nothing works until the app is back.
        let hidden = root.appendingPathComponent("hidden")
        try fm.moveItem(at: first, to: hidden)
        await plugins.refresh()
        precondition(plugins.states[.claude] == .failed(AgentPlugins.Problem.move.text(.claude)) && plugins.turnedOn(.claude) == nil)
        try fm.moveItem(at: hidden, to: first)
        await plugins.refresh()
        precondition(plugins.isReady(.claude) && plugins.turnedOn(.claude) != nil)
        // Turned off in the other copy.
        try fm.copyItem(at: first, to: second)
        await copy.turnOff()
        await plugins.refresh()
        precondition(!plugins.isOn && plugins.states[.claude] == .off && mac.linkTarget == nil)
    }

    @MainActor private static func handlesMissingAgents(at root: URL) async throws {
        let mac = try Mac(root)
        mac.codexInstalled = false
        let plugins = mac.plugins()
        await plugins.turnOn()
        precondition(plugins.states == [.codex: .missing, .claude: .on] && mac.calls("codex").isEmpty)
        // Installed later.
        mac.codexInstalled = true
        await plugins.refresh()
        precondition(plugins.states[.codex] == .waiting)
        // Uninstalled before turning off. The rest is removed if the agent comes back.
        mac.codexInstalled = false
        try mac.write("{}", to: "Contextcrew/Usage/a.json")
        await plugins.turnOff()
        precondition(plugins.states == [.codex: .off, .claude: .off] && mac.text("codex/config.toml").contains(id))
        precondition(!fm.fileExists(atPath: mac.machine.folder.path + "/Usage"), "An agent that keeps the plugin does not keep these.")
        mac.codexInstalled = true
        let later = mac.plugins()
        later.start()
        await later.refresh()
        precondition(!mac.text("codex/config.toml").contains(id))
    }

    private static let sums: [String: String.SubSequence] = [
        "claude/.claude-plugin/marketplace.json": "275e21dea045942c",
        "claude/contextcrew/.claude-plugin/plugin.json": "9df20bf3a0d681ce",
        "claude/contextcrew/hooks/hooks.json": "86d0e5465db40718",
        "claude/contextcrew/hooks/usage.json": "e25d62237e41b350",
        "claude/contextcrew/hooks/usage.js": "631d2373142eb655",
        "codex/.agents/plugins/marketplace.json": "aa0dfaadf881a1d8",
        "codex/plugins/contextcrew/.codex-plugin/plugin.json": "402c4b83521c376b",
        "codex/plugins/contextcrew/hooks/hooks.json": "e44646c44767a5ce",
    ]
}
