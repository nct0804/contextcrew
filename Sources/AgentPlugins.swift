import AppKit

// The small plugin in Claude Code and Codex that runs Return.answer (ADR 0013).
@MainActor final class AgentPlugins: ObservableObject {
    enum State: Equatable {
        case off, on
        // Codex runs a new hook only after the user has reviewed it there.
        case waiting
        // The agent is not installed on this Mac.
        case missing
        // Something the user can read and act on.
        case failed(String)
    }

    @Published private(set) var states: [Client: State] = [:]
    // What the user chose. Off until they agree.
    @Published private(set) var isOn = false
    @Published private(set) var isChanging = false
    // Since when this agent has worked without a gap.
    func turnedOn(_ client: Client) -> Date? { since[client.rawValue] }

    private let machine: Machine
    private var changes = 0 { didSet { isChanging = changes > 0 } }
    // The last step, which the next one waits for.
    private var last: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    // What each place looked like when it was last read or could not be changed.
    private var known: [String: (mark: String, reading: Reading, time: Date)] = [:]

    init(_ machine: Machine = Machine()) {
        self.machine = machine
        isOn = machine.defaults.bool(forKey: Self.choice)
        if !isOn { states = [.codex: .off, .claude: .off] }
    }

    // An agent did not let go of the plugin. It may once the user has changed something there.
    var hasLeftovers: Bool { !isOn && !places.isEmpty }

    func isReady(_ client: Client) -> Bool { isOn && states[client] == .on }

    // Call once when the app starts, after the accounts are known. The app may have been moved, or quit halfway.
    func start() {
        if isOn { _ = prepare(renew: true) } else if !places.isEmpty { removeLink() }
        Task { await refresh() }
    }

    // Also repairs: whatever does not work is added again.
    func turnOn() async {
        changes += 1
        defer { changes -= 1 }
        if let problem = prepare(renew: true) { return show(problem) }
        choose(true)
        await update(repair: true)
    }

    // Works at once, even if an agent refuses: without the link, the plugin does nothing.
    func turnOff() async {
        changes += 1
        defer { changes -= 1 }
        choose(false)
        removeLink()
        show([.codex: .off, .claude: .off])
        await update(repair: true)
    }

    // Reads the state again, for example when the window opens or while waiting for the approval. Costs a few file dates
    // unless something changed, so it may be called every second or two.
    func refresh() async {
        if let waiting { return await waiting.value }
        let task = Task {
            await last?.value
            waiting = nil
            await update(repair: false)
        }
        waiting = task
        await task.value
    }

    private func update(repair: Bool) async {
        let earlier = last
        let task = Task {
            await earlier?.value
            await settle(repair: repair)
        }
        last = task
        await task.value
    }

    // MARK: What is kept

    private static let choice = "keepLinkedUpToDate"

    private func choose(_ on: Bool) {
        machine.defaults.set(on, forKey: Self.choice)
        if isOn != on { isOn = on }
        if !on { since = [:] }
    }

    // Where the plugin was added, and whether that was finished. Written before anything is changed there.
    private var places: [String: Bool] {
        get { machine.defaults.dictionary(forKey: "pluginPlaces") as? [String: Bool] ?? [:] }
        set { machine.defaults.set(newValue, forKey: "pluginPlaces") }
    }

    private var since: [String: Date] {
        get { machine.defaults.dictionary(forKey: "pluginSince") as? [String: Date] ?? [:] }
        set { if newValue != since { machine.defaults.set(newValue, forKey: "pluginSince") } }
    }

    private func show(_ new: [Client: State]) { if states != new { states = new } }
    private func show(_ problem: Problem) {
        show([.codex: .failed(problem.text(.codex)), .claude: .failed(problem.text(.claude))])
    }

    // MARK: The link and the plugin files

    private var link: URL { machine.folder.appendingPathComponent(Return.link.lastPathComponent) }
    private var source: URL { machine.folder.appendingPathComponent("Plugins") }

    private func prepare(renew: Bool) -> Problem? {
        let fm = FileManager.default
        // A new folder would stop the earlier one from being moved here.
        let earlier = machine.folder.deletingLastPathComponent().appendingPathComponent(Storage.earlierName)
        if machine.folder.lastPathComponent == Storage.earlierName
            || !fm.fileExists(atPath: machine.folder.path) && fm.fileExists(atPath: earlier.path) { return .moving }
        let works = fm.isExecutableFile(atPath: link.path)
        guard renew || !works else { return nil }
        do {
            if let app = machine.app, fm.isExecutableFile(atPath: app.path), !Launch.isTemporary(app) {
                if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != app.path {
                    try fm.createDirectory(at: machine.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    // In one step, because an agent may be using the link right now.
                    let new = machine.folder.appendingPathComponent("hook." + UUID().uuidString)
                    try fm.createSymbolicLink(at: new, withDestinationURL: app)
                    guard rename(new.path, link.path) == 0 else {
                        try? fm.removeItem(at: new)
                        return .folder
                    }
                }
            } else if !works { return .move }
            try PluginFiles.write(to: source)
        } catch { return .folder }
        return nil
    }

    private func removeLink() { unlink(link.path) }

    // MARK: Adding, reading and removing

    private func settle(repair: Bool) async {
        // Another copy of the app may have changed the choice.
        let chosen = machine.defaults.bool(forKey: Self.choice)
        if isOn != chosen { isOn = chosen }
        if isOn, let problem = prepare(renew: repair) {
            since = [:]
            return show(problem)
        }
        let homes = isOn ? machine.homes().filter {
            Self.isStandard($0) || FileManager.default.fileExists(atPath: $0.directory.path)
        } : []
        async let codex: Void = settle(.codex, homes.filter { $0.client == .codex }, repair: repair)
        async let claude: Void = settle(.claude, homes.filter { $0.client == .claude }, repair: repair)
        _ = await (codex, claude)
        if !isOn {
            if places.isEmpty { try? FileManager.default.removeItem(at: source) }
            // Also if an agent keeps the plugin.
            try? FileManager.default.removeItem(at: machine.folder.appendingPathComponent(ClaudeCodeUsage.reports.lastPathComponent))
        }
    }

    private func settle(_ client: Client, _ homes: [SessionHome], repair: Bool) async {
        let on = isOn, program = machine.program(client)
        let wanted = Set(homes.map(Self.key))
        var left = false
        for key in places.keys where key.hasPrefix(client.rawValue + ":") && !wanted.contains(key) {
            let folder = URL(fileURLWithPath: String(key.dropFirst(client.rawValue.count + 1)))
            let home = SessionHome(client: client, directory: folder, label: "")
            if await !remove(home, program: program, repair: repair) { left = program != nil }
        }
        if !on, left { removeLink() }
        // The choice changed meanwhile, and the next step follows it.
        guard isOn == on else { return }
        var state: State
        if !on {
            // Without the link, a plugin that is left does nothing. With it, messages are still passed on.
            let works = FileManager.default.isExecutableFile(atPath: link.path)
            state = left ? .failed((works ? Problem.stays : .left).text(client)) : .off
        } else if let program {
            state = .on
            for home in homes {
                let reading = await reading(home, program: program, repair: repair)
                guard isOn else { return }
                switch reading {
                case .on: continue
                case .waiting: if state == .on { state = .waiting }
                case .problem(let problem):
                    if case .failed = state { continue }
                    let account = machine.name(home).map { "Claude account " + $0 + ": " } ?? ""
                    state = .failed(account + problem.text(client, file: Self.settings(home).path))
                }
            }
        } else { state = .missing }
        if state != .on { since[client.rawValue] = nil }
        else if since[client.rawValue] == nil { since[client.rawValue] = Date() }
        if states[client] != state { states[client] = state }
    }

    // Adds the plugin where that is not finished, or where the user asks for it again.
    private func reading(_ home: SessionHome, program: URL, repair: Bool) async -> Reading {
        let key = Self.key(home)
        if places[key] == true {
            let current = await read(home, program: program)
            guard repair, case .problem = current, isOn else { return current }
        } else if !repair, let known = known[key], known.mark == mark(home, program) { return known.reading }
        changes += 1
        defer { changes -= 1 }
        if let problem = await add(home, program: program) {
            known[key] = (mark(home, program), .problem(problem), Date())
            return .problem(problem)
        }
        since[home.client.rawValue] = nil
        return await read(home, program: program)
    }

    private func read(_ home: SessionHome, program: URL) async -> Reading {
        let key = Self.key(home), mark = mark(home, program), earlier = known[key]
        // An agent that did not respond is asked again after half a minute.
        let rest = earlier?.reading == .problem(.silent) ? machine.rest / 20 : machine.rest
        if let earlier, earlier.mark == mark, Date().timeIntervalSince(earlier.time) < rest { return earlier.reading }
        let managed = machine.managed, limit = machine.limit
        var new = await Self.away { Self.read(home, program: program, managed: managed, limit: limit) }
        // One busy moment does not end what worked.
        if new == .problem(.silent), let earlier, earlier.reading == .on { new = .on }
        known[key] = (mark, new, Date())
        return new
    }

    private func add(_ home: SessionHome, program: URL) async -> Problem? {
        let key = Self.key(home), client = home.client, managed = machine.managed, limit = machine.limit
        if let problem = Self.obstacle(home) { return problem }
        places[key] = false
        known[key] = nil
        let market = ["plugin", "marketplace", "add", source.appendingPathComponent(client.rawValue).path]
        var steps = [market, ["plugin", client == .codex ? "add" : "install", PluginFiles.id]]
        while !steps.isEmpty, isOn {
            let step = steps.removeFirst()
            var outcome = await run(program, step, home)
            // Codex keeps a source of this name from an earlier attempt elsewhere. One the user added themselves stays.
            if outcome == .refused, client == .codex, step == market, let old = Self.codexSource(home) {
                guard Self.isOurs(old) else { return .taken }
                _ = await run(program, ["plugin", "marketplace", "remove", PluginFiles.name], home)
                outcome = await run(program, step, home)
            }
            switch outcome {
            case .done: continue
            case .slow: return .silent
            case .refused:
                return await Self.away { Self.reason(home, program: program, managed: managed, limit: limit) }
            }
        }
        if isOn { places[key] = true }
        return nil
    }

    // Where Codex has the plugin source of this name from, as it writes that in its settings.
    private nonisolated static func codexSource(_ home: SessionHome) -> String? {
        guard home.client == .codex else { return nil }
        let lines = ((try? String(contentsOf: settings(home), encoding: .utf8)) ?? "").components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "[marketplaces.\(PluginFiles.name)]") else { return nil }
        let source = lines[(start + 1)...].prefix { !$0.hasPrefix("[") }.first { $0.hasPrefix("source = ") }
        return source.map { $0.dropFirst("source = ".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
    }

    private nonisolated static func isOurs(_ source: String) -> Bool {
        guard source.hasPrefix("/") else { return false }
        guard FileManager.default.fileExists(atPath: source) else { return true }
        let hooks = try? String(contentsOfFile: source + "/plugins/\(PluginFiles.name)/hooks/hooks.json", encoding: .utf8)
        return hooks?.contains("/Library/Application Support/Contextcrew/hook") == true
    }

    // Returns whether nothing is left to do.
    private func remove(_ home: SessionHome, program: URL?, repair: Bool) async -> Bool {
        let key = Self.key(home), ours = [PluginFiles.id, source.path]
        func finish() -> Bool {
            places[key] = nil
            known[key] = nil
            return true
        }
        func isGone() -> Bool { !Self.mentions(ours, in: home) && Self.codexSource(home).map(Self.isOurs) != true }
        if isGone() { return finish() }
        // If the agent comes back, this continues.
        guard let program else { return false }
        if !repair, let known = known[key], known.mark == mark(home, program), known.reading == .problem(.left) { return false }
        changes += 1
        defer { changes -= 1 }
        if Self.obstacle(home) == nil {
            _ = await run(program, ["plugin", home.client == .codex ? "remove" : "uninstall", PluginFiles.id], home)
            if Self.codexSource(home).map(Self.isOurs) != false {
                _ = await run(program, ["plugin", "marketplace", "remove", PluginFiles.name], home)
            }
            if home.client == .codex {
                let limit = machine.limit
                await Self.away { Self.forgetApproval(home, program: program, limit: limit) }
            }
            if isGone() { return finish() }
        }
        known[key] = (mark(home, program), .problem(.left), Date())
        return false
    }

    private func run(_ program: URL, _ arguments: [String], _ home: SessionHome) async -> Outcome {
        let limit = machine.limit
        return await Self.away { Self.run(program, arguments, home: home, limit: limit) }
    }

    private nonisolated static func away<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { result in
            DispatchQueue.global(qos: .userInitiated).async { result.resume(returning: work()) }
        }
    }

    private static func key(_ home: SessionHome) -> String { home.client.rawValue + ":" + home.directory.path }

    // Changes whenever a file that decides about the plugin does, or the agent is updated.
    private func mark(_ home: SessionHome, _ program: URL) -> String {
        let files = home.client == .codex
            ? ["config.toml", "plugins/cache/" + PluginFiles.name].map { home.directory.appendingPathComponent($0) }
                + ["requirements.toml", "managed_config.toml"].map { URL(fileURLWithPath: "/etc/codex/" + $0) }
            : ["settings.json", "remote-settings.json", "plugins/installed_plugins.json", "plugins/known_marketplaces.json"]
                .map { home.directory.appendingPathComponent($0) } + Self.rules(machine.managed)
        return ([program, home.directory] + files).map { file in
            var info = stat()
            guard stat(file.path, &info) == 0 else { return "-" }
            // Folders change with every conversation, so only their permissions count.
            if info.st_mode & S_IFMT == S_IFDIR { return "\(info.st_ino) \(info.st_mode)" }
            // The time of the last change includes permissions.
            return "\(info.st_ino) \(info.st_size) \(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        }.joined(separator: "|")
    }
}

// MARK: - One agent

extension AgentPlugins {
    enum Reading: Equatable {
        case on, waiting
        case problem(Problem)
    }

    enum Problem {
        case organization, hooksOff, pluginsOff, hookOff, pluginOff, removed, broken
        case unreadable, locked, refused, taken, silent, left, stays, folder, move, moving

        func text(_ client: Client, file: String = "") -> String {
            let agent = client.agentName
            let file = (file as NSString).abbreviatingWithTildeInPath
            switch self {
            case .organization: return "Your organization doesn’t allow this plugin in \(agent). Ask your administrator to allow it."
            case .hooksOff:
                return client == .codex ? "Hooks are turned off in Codex. Turn on “hooks” under [features] in its config.toml."
                    : "Hooks are turned off in Claude Code. Remove “disableAllHooks” from its settings.json."
            case .pluginsOff: return "Plugins are turned off in \(agent). Turn them on there, then try again."
            case .hookOff: return "The Contextcrew hook is turned off in \(agent). Turn it on there."
            case .pluginOff: return "The Contextcrew plugin is turned off in \(agent). Try again to turn it on."
            case .removed: return "The Contextcrew plugin was removed from \(agent). Try again to add it."
            case .broken: return "\(agent) couldn’t load the Contextcrew plugin. Try again to add it."
            case .unreadable: return "\(agent) can’t read its settings. Correct \(file)."
            case .locked: return "\(agent)’s settings are read-only. Allow changes to \(file)."
            case .refused: return "\(agent) couldn’t add the Contextcrew plugin. Update \(agent), then try again."
            case .taken: return "\(agent) already has another plugin source named contextcrew. Remove it there under Plugins, then try again."
            case .silent: return "\(agent) didn’t respond. Try again."
            case .left: return "The Contextcrew plugin is off, but \(agent) couldn’t remove it. Remove it there under Plugins."
            case .stays: return "The Contextcrew plugin is still on in \(agent), because it couldn’t be removed. Remove it there under Plugins."
            case .folder: return "Contextcrew can’t save its files. Allow changes to its folder in Library/Application Support, then try again."
            case .move: return "Move Contextcrew to the Applications folder, open it again, then turn this on."
            case .moving: return "Contextcrew is still moving your accounts. Quit Claude and Codex, open Contextcrew again, then turn this on."
            }
        }
    }

    enum Outcome: Equatable {
        case done(String)
        case refused, slow
    }

    // What this Mac offers. Tests use a private one.
    struct Machine {
        var defaults = UserDefaults.standard
        var folder = Storage.folder
        var app = Bundle.main.executableURL
        // Where an organization keeps its rules for Claude Code.
        var managed = URL(fileURLWithPath: "/Library")
        // Commands take well under a second.
        var limit: TimeInterval = 20
        // How long a reading counts while no file changes. An organization can change its rules without changing one of them.
        var rest: TimeInterval = 600
        var program: (Client) -> URL? = { client in
            if client == .claude { return ClaudeImport.executable() }
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client.bundleID)
            let own = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex")
            return ([app.map(CodexServer.program(in:)), own].compactMap { $0 }
                    + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"].map { URL(fileURLWithPath: $0) })
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
        // Accounts in Codex share its folder. Each added Claude account has its own.
        var homes: () -> [SessionHome] = {
            Client.allCases.map { SessionHome(client: $0, directory: SessionHome.standard(for: $0), label: "") }
                + Self.accounts.map { SessionHome(client: .claude, directory: $0.directory, label: "") }
        }
        var name: (SessionHome) -> String? = { home in
            guard let profile = Self.accounts.first(where: { $0.directory.path == home.directory.path }) else { return nil }
            guard let email = ClaudeSync.cached(DesktopAccount(client: .claude, profile: profile)).email else { return "without a name" }
            return UserDefaults.standard.bool(forKey: "maskEmails") ? email.prefix(1) + "•••@•••" : email
        }

        private static var accounts: [Profile] {
            let data = UserDefaults.standard.data(forKey: "profiles") ?? Data()
            return ((try? JSONDecoder().decode([Profile].self, from: data)) ?? []).filter { $0.client == .claude }
        }
    }

    private nonisolated static func isStandard(_ home: SessionHome) -> Bool {
        home.directory.path == SessionHome.standard(for: home.client).path
    }

    nonisolated static func settings(_ home: SessionHome) -> URL {
        home.directory.appendingPathComponent(home.client == .codex ? "config.toml" : "settings.json")
    }

    // Checked before every change, because Claude Code replaces even a read-only file.
    nonisolated static func obstacle(_ home: SessionHome) -> Problem? {
        let fm = FileManager.default
        let file = settings(home).resolvingSymlinksInPath()
        for path in [home.directory.path, file.deletingLastPathComponent().path, file.path]
        where fm.fileExists(atPath: path) && !fm.isWritableFile(atPath: path) { return .locked }
        return home.client == .claude && object(file) == nil ? .unreadable : nil
    }

    // An empty or missing file is fine. Returns nil if the agent could not read it.
    private nonisolated static func object(_ file: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if data.isEmpty { return [:] }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    fileprivate nonisolated static func mentions(_ texts: [String], in home: SessionHome) -> Bool {
        let files = home.client == .codex ? ["config.toml"]
            : ["settings.json", "plugins/installed_plugins.json", "plugins/known_marketplaces.json"]
        return files.contains { name in
            guard let data = try? Data(contentsOf: home.directory.appendingPathComponent(name)) else { return false }
            return texts.contains { data.range(of: Data($0.utf8)) != nil }
        }
    }

    nonisolated static func run(_ program: URL, _ arguments: [String], home: SessionHome, limit: TimeInterval) -> Outcome {
        let fm = FileManager.default, process = Process()
        // A file, because a program left behind could keep a pipe open.
        let output = fm.temporaryDirectory.appendingPathComponent("contextcrew-" + UUID().uuidString)
        guard fm.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let writer = try? FileHandle(forWritingTo: output) else { return .refused }
        defer { try? fm.removeItem(at: output) }
        process.executableURL = program
        process.arguments = arguments
        // Settings in the current folder would count as those of a project.
        process.currentDirectoryURL = fm.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment.filter { name, _ in
            !["CLAUDE", "ANTHROPIC", "CODEX", "OPENAI"].contains { name.hasPrefix($0) }
        }
        if !isStandard(home) { environment[home.client.configKey] = home.directory.path }
        // The user did not start these commands, so they should send nothing.
        environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        // Installed with npm, both need the Node.js beside them, which an app opened from Finder does not find.
        environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin") + ":" + program.deletingLastPathComponent().path
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writer
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return .refused }
        guard ended.wait(timeout: .now() + limit) == .success else {
            kill(process.processIdentifier, SIGKILL)
            return .slow
        }
        guard process.terminationStatus == 0 else { return .refused }
        return .done((try? String(contentsOf: output, encoding: .utf8)) ?? "")
    }

    // MARK: Reading

    fileprivate nonisolated static func read(_ home: SessionHome, program: URL, managed: URL, limit: TimeInterval) -> Reading {
        if home.client == .claude {
            guard let settings = object(settings(home)) else { return .problem(.unreadable) }
            let rules = (rules(managed) + [home.directory.appendingPathComponent("remote-settings.json")]).compactMap(rule)
            guard case .done(let list) = run(program, ["plugin", "list", "--json"], home: home, limit: limit) else { return .problem(.silent) }
            return claude(list: list, settings: settings, rules: rules)
        }
        let server = CodexServer(root: home.directory, executable: program)
        defer { server.stop() }
        do {
            try server.start(timeout: limit)
            // `codex plugin list` can hang, so the state comes from here.
            let hooks = try server.request("hooks/list", params: ["cwds": [FileManager.default.homeDirectoryForCurrentUser.path]])
            return codex(hooks: hooks, config: try? server.request("config/read", params: ["includeLayers": false]),
                         rules: try? server.request("configRequirements/read"))
        } catch { return .problem(.silent) }
    }

    nonisolated static func codex(hooks: [String: Any], config: [String: Any]?, rules: [String: Any]?) -> Reading {
        let rules = rules?["requirements"] as? [String: Any] ?? [:]
        let allowed = rules["featureRequirements"] as? [String: Any] ?? [:]
        if rules["allowManagedHooksOnly"] as? Bool == true
            || ["hooks", "codex_hooks", "plugins"].contains(where: { allowed[$0] as? Bool == false }) { return .problem(.organization) }
        let listed = (hooks["data"] as? [[String: Any]] ?? []).flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
        if let hook = listed.first(where: { $0["pluginId"] as? String == PluginFiles.id }) {
            if hook["enabled"] as? Bool == false { return .problem(.hookOff) }
            return ["trusted", "managed"].contains(hook["trustStatus"] as? String) ? .on : .waiting
        }
        guard let config = config?["config"] as? [String: Any] else { return .problem(.unreadable) }
        let features = config["features"] as? [String: Any] ?? [:]
        if ["hooks", "codex_hooks"].contains(where: { features[$0] as? Bool == false }) { return .problem(.hooksOff) }
        if features["plugins"] as? Bool == false { return .problem(.pluginsOff) }
        guard let plugin = (config["plugins"] as? [String: Any])?[PluginFiles.id] as? [String: Any] else { return .problem(.removed) }
        return .problem(plugin["enabled"] as? Bool == false ? .pluginOff : .broken)
    }

    nonisolated static func claude(list: String, settings: [String: Any], rules: [[String: Any]] = []) -> Reading {
        func enabled(_ settings: [String: Any]) -> Bool? { (settings["enabledPlugins"] as? [String: Any])?[PluginFiles.id] as? Bool }
        if rules.contains(where: { $0["allowManagedHooksOnly"] as? Bool == true || $0["disableAllHooks"] as? Bool == true
            || enabled($0) == false }) { return .problem(.organization) }
        if settings["disableAllHooks"] as? Bool == true { return .problem(.hooksOff) }
        guard let plugins = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [[String: Any]] else { return .problem(.silent) }
        guard let plugin = plugins.first(where: { $0["id"] as? String == PluginFiles.id }) else { return .problem(.removed) }
        // One wrong value elsewhere makes Claude Code ignore the whole file.
        if plugin["enabled"] as? Bool != true { return .problem(enabled(settings) == true ? .unreadable : .pluginOff) }
        return (plugin["errors"] as? [Any])?.isEmpty == false ? .problem(.broken) : .on
    }

    // Why an agent did not add the plugin.
    fileprivate nonisolated static func reason(_ home: SessionHome, program: URL, managed: URL, limit: TimeInterval) -> Problem {
        if home.client == .claude {
            let limited = rules(managed).compactMap(rule).contains { $0["strictKnownMarketplaces"] != nil || $0["blockedMarketplaces"] != nil }
            return limited ? .organization : .refused
        }
        switch read(home, program: program, managed: managed, limit: limit) {
        case .problem(let problem) where [.organization, .pluginsOff, .unreadable].contains(problem): return problem
        default: return .refused
        }
    }

    // The files of an organization, whether or not they exist.
    nonisolated static func rules(_ library: URL) -> [URL] {
        let folder = library.appendingPathComponent("Application Support/ClaudeCode")
        let more = folder.appendingPathComponent("managed-settings.d")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: more.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return [folder.appendingPathComponent("managed-settings.json")] + names.map { more.appendingPathComponent($0) }
            + ["", NSUserName() + "/"].map { library.appendingPathComponent("Managed Preferences/" + $0 + "com.anthropic.claudecode.plist") }
    }

    private nonisolated static func rule(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (file.pathExtension == "plist" ? try? PropertyListSerialization.propertyList(from: data, format: nil)
                : try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // Codex keeps the approval of a removed plugin. Without it, Codex asks again if the user turns this on later.
    fileprivate nonisolated static func forgetApproval(_ home: SessionHome, program: URL, limit: TimeInterval) {
        guard mentions([PluginFiles.approval], in: home) else { return }
        let server = CodexServer(root: home.directory, executable: program)
        defer { server.stop() }
        let edit: [String: Any] = ["keyPath": "hooks.state.\"\(PluginFiles.approval)\"", "value": NSNull(), "mergeStrategy": "replace"]
        do {
            try server.start(timeout: limit)
            _ = try server.request("config/batchWrite", params: ["reloadUserConfig": true, "edits": [edit]])
        } catch {}
    }
}

// MARK: - The files

// The files for Codex are fixed for good: it asks every user to approve the hook again if one byte of its plugin changes,
// even a space or the version. Change what the app does behind the link instead. Claude Code reads its files from this
// folder and does not ask again.
enum PluginFiles {
    static let name = "contextcrew"
    static let id = "contextcrew@contextcrew"
    // Where Codex keeps the approval of the hook.
    static let approval = "contextcrew@contextcrew:hooks/hooks.json:user_prompt_submit:0:0"

    static let all = [
        "claude/.claude-plugin/marketplace.json": #"""
        {
          "name": "contextcrew",
          "owner": { "name": "Contextcrew" },
          "plugins": [
            {
              "name": "contextcrew",
              "source": "./contextcrew",
              "description": "Keeps conversations you linked with Contextcrew up to date."
            }
          ]
        }

        """#,
        "claude/contextcrew/.claude-plugin/plugin.json": #"""
        {
          "name": "contextcrew",
          "version": "1.1.0",
          "description": "Keeps conversations you linked with Contextcrew up to date, and passes your usage limits to Contextcrew on this Mac. Runs when you send a message and after a reply.",
          "hooks": "./hooks/usage.json"
        }

        """#,
        // Claude Code runs a module from 2.1.287 on, and 2.1.286 in Claude Desktop. It has a file of its own, so that an
        // earlier version cannot stumble over it in the one with the hook. The empty "hooks" keeps versions such as
        // 2.1.240 from reporting a load error.
        "claude/contextcrew/hooks/usage.json": #"""
        {
          "hooks": {},
          "modules": ["./usage.js"]
        }

        """#,
        "claude/contextcrew/hooks/usage.js": #"""
        // Tells Contextcrew on this Mac how much of your limits is used. It sends nothing anywhere else.
        const pass = 'h="$HOME/Library/Application Support/Contextcrew/hook"; [ -x "$h" ] && "$h" usage 2>/dev/null; exit 0'

        export function register(on) {
          on('session.measure', async ($, e, next) => {
            const result = await next(e)
            try {
              if (Array.isArray(e.rateLimits) && e.rateLimits.length > 0) {
                const limits = e.rateLimits.map(({ kind, percentUsed, resetsAt }) => ({ kind, percentUsed, resetsAt }))
                await $.process.run(['/bin/sh', '-c', pass], { cwd: '/', stdin: JSON.stringify(limits), timeoutMs: 5000 })
              }
            } catch {}
            return result
          })
        }

        """#,
        "claude/contextcrew/hooks/hooks.json": #"""
        {
          "hooks": {
            "UserPromptSubmit": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "/bin/sh -c 'h=\"$HOME/Library/Application Support/Contextcrew/hook\"; [ -x \"$h\" ] && \"$h\" claude 2>/dev/null; exit 0'",
                    "timeout": 5
                  }
                ]
              }
            ]
          }
        }

        """#,
        "codex/.agents/plugins/marketplace.json": #"""
        {
          "name": "contextcrew",
          "plugins": [
            {
              "name": "contextcrew",
              "source": { "source": "local", "path": "./plugins/contextcrew" },
              "policy": { "installation": "AVAILABLE", "authentication": "ON_INSTALL" },
              "category": "Productivity"
            }
          ]
        }

        """#,
        "codex/plugins/contextcrew/.codex-plugin/plugin.json": #"""
        {
          "name": "contextcrew",
          "version": "1.0.0",
          "description": "Keeps conversations you linked with Contextcrew up to date. Runs when you send a message.",
          "hooks": "./hooks/hooks.json",
          "interface": {
            "displayName": "Contextcrew",
            "shortDescription": "Keeps linked conversations up to date"
          }
        }

        """#,
        "codex/plugins/contextcrew/hooks/hooks.json": #"""
        {
          "hooks": {
            "UserPromptSubmit": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "/bin/sh -c 'h=\"$HOME/Library/Application Support/Contextcrew/hook\"; [ -x \"$h\" ] && \"$h\" codex 2>/dev/null; exit 0'",
                    "timeout": 5,
                    "additionalContextLimit": 0
                  }
                ]
              }
            ]
          }
        }

        """#,
    ]

    // Leaves exactly these files, because Codex also asks again for an extra one.
    static func write(to folder: URL) throws {
        let fm = FileManager.default
        for path in fm.enumerator(atPath: folder.path)?.allObjects as? [String] ?? [] where all[path] == nil {
            if !all.keys.contains(where: { $0.hasPrefix(path + "/") }) { try? fm.removeItem(at: folder.appendingPathComponent(path)) }
        }
        for (path, text) in all {
            let file = folder.appendingPathComponent(path), data = Data(text.utf8)
            if (try? Data(contentsOf: file)) == data { continue }
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
    }
}
