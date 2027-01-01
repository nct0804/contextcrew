import Foundation

// What is known about a Claude account, kept between starts. Older versions also saved names they saw in Claude Desktop.
struct ClaudeReading: Codable {
    var displayName: String?
    var plan: String?
    var email: String?
    var short: Limit?
    var weekly: Limit?
    var sampled: Date?

    mutating func include(_ reading: ClaudeReading) {
        if let name = reading.displayName { displayName = name }
        if let email = reading.email { self.email = email }
        if let plan = reading.plan { self.plan = plan }
        if let sampled = reading.sampled {
            // Only paid plans have these limits.
            if reading.plan == nil, plan == "Free" { plan = nil }
            self.sampled = sampled
            short = reading.short
            weekly = reading.weekly
        }
        if plan == "Free" { short = nil; weekly = nil; sampled = nil }
    }

    func apply(to usage: inout Usage) {
        usage.email = email
        usage.displayName = displayName
        // Claude Desktop only records limits for a paid plan, so the account was upgraded since.
        usage.plan = plan == "Free" && (usage.short != nil || usage.weekly != nil) ? nil : plan
        if usage.isFreePlan { return }
        guard let sampled else { return }
        let currentDate = usage.sampled ?? .distantPast
        let newer = currentDate > sampled
        func merge(_ live: Limit?, _ saved: Limit?, window: UsageWindow) -> Limit? {
            guard let saved else { return live }
            if newer, let live {
                guard let reset = saved.reset else {
                    return saved.inactive && live.used == 0 ? saved : live
                }
                if reset <= currentDate {
                    var updated = live
                    // Project only one weekly cycle, and only after a measured
                    // drop across the verified reset. Never roll a 5h session.
                    let next = reset.addingTimeInterval(window.duration)
                    if window == .weekly, live.estimatedReset == nil, currentDate < next,
                       live.used < saved.used, live.used > 0 {
                        updated.estimatedReset = next
                    }
                    return updated
                }
                return Limit(live.used, reset: saved.reset, inactive: saved.inactive && live.used == 0)
            }
            return saved
        }
        usage.short = merge(usage.short, short, window: .short)
        usage.weekly = merge(usage.weekly, weekly, window: .weekly)
        if !newer { usage.sampled = sampled }
    }
}

enum ClaudeSync {
    static func key(_ id: String, _ scope: String) -> String {
        "claudeReading." + id + "." + scope
    }

    static func cached(_ account: DesktopAccount) -> Usage {
        cached(id: account.id, folder: account.folder)
    }

    private static func cached(id: String, folder: URL) -> Usage {
        var usage = Usage.claude(at: folder)
        if let scope = usage.scope,
           let data = UserDefaults.standard.data(forKey: key(id, scope)),
           let reading = try? JSONDecoder().decode(ClaudeReading.self, from: data) {
            reading.apply(to: &usage)
        }
        return usage
    }

    static func cached(_ folders: [String: URL]) -> [String: Usage] {
        folders.reduce(into: [:]) { readings, entry in
            readings[entry.key] = cached(id: entry.key, folder: entry.value)
        }
    }
}
