import Foundation

// Claude Desktop records usage only while its own menu is in use, so its history can be a day old. Claude Code keeps
// the latest usage of the account it is signed in to, and its /usage command updates that without calling a model.
// Every added account has its own Claude Code folder, with its own file.
struct ClaudeCodeUsage {
    let scope: String
    let reading: ClaudeReading

    static let standardFile = file(in: nil)

    // No folder means the standard one, which keeps this file beside it.
    static func file(in home: URL?) -> URL {
        (home ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(".claude.json")
    }

    private struct Config: Decodable {
        struct Account: Decodable {
            let accountUuid: String
            let organizationUuid: String
            let organizationType: String?
            let emailAddress: String?

            // Free accounts have their own status and no usage windows, so they are left to the Desktop reading.
            var plan: String? {
                ["claude_pro": "Pro", "claude_max": "Max", "claude_team": "Team", "claude_enterprise": "Enterprise"][organizationType ?? ""]
            }
            var email: String? { emailAddress.flatMap { $0.isEmpty ? nil : $0 } }
        }
        struct Cache: Decodable {
            struct Windows: Decodable {
                struct Window: Decodable {
                    let utilization: Double?
                    let resets_at: String?
                }
                let five_hour: Window?
                let seven_day: Window?
            }
            let accountUuid: String
            let fetchedAtMs: Double
            let utilization: Windows
        }
        let oauthAccount: Account
        let cachedUsageUtilization: Cache?

        var scope: String { oauthAccount.accountUuid + "." + oauthAccount.organizationUuid }

        init?(_ file: URL) {
            guard let data = try? Data(contentsOf: file), let config = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
            self = config
        }
    }

    // Claude Desktop’s own sessions store this too, so it is there without a separate sign-in to Claude Code.
    static func identity(_ file: URL = standardFile) -> ClaudeCodeUsage? {
        guard let config = Config(file) else { return nil }
        return ClaudeCodeUsage(scope: config.scope, reading: ClaudeReading(plan: config.oauthAccount.plan, email: config.oauthAccount.email))
    }

    static func read(_ file: URL = standardFile) -> ClaudeCodeUsage? {
        // Another account may have signed in since the usage was stored.
        guard let config = Config(file), let cache = config.cachedUsageUtilization,
              cache.accountUuid == config.oauthAccount.accountUuid else { return nil }
        func limit(_ window: Config.Cache.Windows.Window?) -> Limit? {
            guard let used = window?.utilization, (0...100).contains(used) else { return nil }
            let reset = window?.resets_at.flatMap(date)
            return Limit(Int(used.rounded()), reset: reset, inactive: used == 0 && reset == nil)
        }
        let short = limit(cache.utilization.five_hour), weekly = limit(cache.utilization.seven_day)
        guard short != nil || weekly != nil else { return nil }
        return ClaudeCodeUsage(scope: config.scope, reading: ClaudeReading(
            plan: config.oauthAccount.plan, email: config.oauthAccount.email, short: short, weekly: weekly, sampled: Date(timeIntervalSince1970: cache.fetchedAtMs / 1000)))
    }

    // Asks only when Claude Code is signed in to one of these accounts. Waits for the command to end.
    static func refresh(for scopes: Set<String>, home: URL? = nil, executable: URL? = ClaudeImport.executable(),
                        file: URL? = nil) -> ClaudeCodeUsage? {
        let file = file ?? Self.file(in: home)
        guard let executable, let config = Config(file), scopes.contains(config.scope) else { return nil }
        _ = try? ClaudeImport.launch(executable, ["--no-session-persistence", "/usage"],
                                     in: FileManager.default.temporaryDirectory, home: home, timeout: 15)
        return read(file)
    }

    // MARK: From the plugin

    // Claude Code tells its plugins the limits that came with its last reply. The plugin passes them to the hook, which
    // keeps one small file per account. So usage needs no sign-in, request or permission of its own.
    static var reports: URL { Storage.folder.appendingPathComponent("Usage") }

    // Runs in the hook, not in the app. A reading that may belong to another account is dropped.
    static func keep(_ report: Data, environment: [String: String], home: URL? = nil, in folder: URL = reports, now: Date = Date()) {
        struct Window: Decodable {
            let kind: String
            let percentUsed: Double
            let resetsAt: String?
        }
        // Claude Code started by another session inherits the name of that session’s account, but can use its own login.
        guard environment["CLAUDE_CODE_CHILD_SESSION"] == nil, let windows = try? JSONDecoder().decode([Window].self, from: report) else { return }
        let config = Config(file(in: environment[Client.claude.configKey].map { URL(fileURLWithPath: $0) } ?? home))
        let account = environment["CLAUDE_CODE_ACCOUNT_UUID"], organization = environment["CLAUDE_CODE_ORGANIZATION_UUID"]
        let scope: String
        if account != nil || organization != nil {
            // Claude Desktop names the account of its session. The folder can belong to another one.
            guard let account, let organization else { return }
            scope = account + "." + organization
        } else if let config, ["CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY"].allSatisfy({ environment[$0] == nil }) {
            scope = config.scope
        } else { return }
        // The name becomes a file name.
        let parts = scope.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ UUID(uuidString: String($0)) != nil }) else { return }
        func limit(_ kind: String) -> Limit? {
            guard let window = windows.first(where: { $0.kind == kind }), window.percentUsed >= 0 else { return nil }
            let reset = window.resetsAt.flatMap(date)
            // The last reply can be older than the reset.
            if let reset, reset <= now { return nil }
            return Limit(Int(min(window.percentUsed, 100).rounded()), reset: reset, inactive: window.percentUsed == 0 && reset == nil)
        }
        let short = limit("five_hour"), weekly = limit("seven_day"), details = config?.scope == scope ? config?.oauthAccount : nil
        guard short != nil || weekly != nil, let data = try? JSONEncoder().encode(ClaudeReading(
            plan: details?.plan, email: details?.email, short: short, weekly: weekly, sampled: now)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: folder.appendingPathComponent(scope + ".json"), options: .atomic)
    }

    static func reported(in folder: URL = reports) -> [ClaudeCodeUsage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let reading = try? JSONDecoder().decode(ClaudeReading.self, from: data) else { return nil }
            return ClaudeCodeUsage(scope: file.deletingPathExtension().lastPathComponent, reading: reading)
        }
    }

    private static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        if let date = format.date(from: text) { return date }
        format.formatOptions.insert(.withFractionalSeconds)
        return format.date(from: text)
    }
}

extension ClaudeSync {
    static func save(_ usage: ClaudeCodeUsage, for id: String) {
        let key = key(id, usage.scope)
        var saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ClaudeReading.self, from: $0) }
            ?? ClaudeReading()
        let newer = (usage.reading.sampled ?? .distantPast) > (saved.sampled ?? .distantPast)
        guard newer || (saved.email == nil && usage.reading.email != nil) || (saved.plan == nil && usage.reading.plan != nil) else { return }
        if newer { saved.include(usage.reading) }
        // Details read in Claude Desktop itself stay.
        saved.email = saved.email ?? usage.reading.email
        saved.plan = saved.plan ?? usage.reading.plan
        guard let data = try? JSONEncoder().encode(saved) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
