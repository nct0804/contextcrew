import CryptoKit
import Foundation

enum UpdateTests {
    private static let fm = FileManager.default

    @MainActor static func run(at root: URL) throws {
        readsVersions()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var result: Result<Void, Error>?
        Task { @MainActor in
            do {
                try await looks(at: root)
                try await installs(at: root)
                result = .success(())
            } catch { result = .failure(error) }
        }
        let end = Date().addingTimeInterval(60)
        while result == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard let result else { preconditionFailure("The update tests did not end.") }
        try result.get()
        print("Update versions, checks, automatic updates and replacing the app passed")
    }

    private static func release(_ tag: String, _ more: [String: Any] = [:]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["tag_name": tag].merging(more) { $1 })
    }

    private static func readsVersions() {
        precondition(Version("0.1.10")! > Version("0.1.9")! && Version("1.0.0")! > Version("0.9.9")! && Version("0.1.9") == Version("0.1.9"))
        for text in ["", "1", "1.2", "1.2.3.4", "1.2.x", "1..2", "-1.2.3", "1.2.3/../x", "1.2.123456", "1.2.٣"] {
            precondition(Version(text) == nil, text)
        }
        precondition(Update.version(in: release("v0.2.0")) == Version("0.2.0"))
        precondition(Update.version(in: release("0.2.0")) == nil && Update.version(in: Data("no".utf8)) == nil)
        precondition(Update.version(in: release("v0.2.0", ["draft": true])) == nil && Update.version(in: release("v0.2.0", ["prerelease": true])) == nil)
    }

    private final class Web: @unchecked Sendable {
        var files: [URL: Data] = [:]
        var asked: [URL] = []
        var whileDownloading: () -> Void = {}
    }

    private static func program(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, path)
    }

    private static func makeApp(_ app: URL, version: String, id: String = "test.contextcrew", system: String = "14.0") throws {
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.copyItem(atPath: "/usr/bin/true", toPath: contents.path + "/MacOS/Contextcrew")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Contextcrew",
                                   "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": system]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try program("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    }

    private static func version(of app: URL) -> String? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")))?["CFBundleShortVersionString"] as? String
    }

    // Publishes an app the way a release does.
    private static func publish(_ app: URL, as version: String, on web: Web, checksum: String? = nil) throws {
        let archive = app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zip")
        try program("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
        let data = try Data(contentsOf: archive), folder = Update.downloads.appendingPathComponent("v" + version)
        let sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        web.files[Update.latest] = release("v" + version)
        web.files[folder.appendingPathComponent("Contextcrew.zip")] = data
        web.files[folder.appendingPathComponent("Contextcrew.zip.sha256")] = Data(((checksum ?? sum) + "  Contextcrew.zip\n").utf8)
    }

    @MainActor private static func system(_ web: Web, app: URL, now: @escaping () -> Date = { Date() }) -> (Updates.System, UserDefaults, String) {
        let suite = "contextcrew.test.updates." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        var system = Updates.System()
        system.app = app
        system.id = "test.contextcrew"
        system.installed = Version("0.1.9")
        system.defaults = defaults
        system.now = now
        system.fetch = { address in
            web.asked.append(address)
            if address.lastPathComponent == "Contextcrew.zip" { await MainActor.run { web.whileDownloading() } }
            guard let data = web.files[address] else { throw URLError(.notConnectedToInternet) }
            return data
        }
        system.restart = { _, _, _ in preconditionFailure("Nothing to restart.") }
        return (system, defaults, suite)
    }

    @MainActor private static func looks(at root: URL) async throws {
        let web = Web()
        var now = Date(timeIntervalSince1970: 1_000_000)
        let (system, defaults, suite) = system(web, app: root.appendingPathComponent("None.app"), now: { now })
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = Updates(system)
        precondition(!updates.automatic, "It is off until the user turns it on.")
        await updates.tick()
        precondition(web.asked == [Update.latest] && updates.problem.isEmpty && !updates.checked, "Being offline is no error.")
        await updates.look(asked: true)
        precondition(updates.problem.contains("GitHub"))
        web.files[Update.latest] = release("v0.1.9")
        await updates.look(asked: true)
        precondition(updates.checked && updates.available == nil && updates.problem.isEmpty)
        web.files[Update.latest] = release("v0.1.8")
        await updates.look(asked: true)
        precondition(updates.available == nil, "Never back to an earlier version.")
        web.files[Update.latest] = release("v0.1.10")
        web.asked = []
        now += 3000
        await updates.look(ifOlderThan: 3600)
        precondition(web.asked.isEmpty, "Opening the window again and again does not ask each time.")
        now += 700
        await updates.look(ifOlderThan: 3600)
        precondition(web.asked == [Update.latest] && updates.available == Version("0.1.10"))
        now += 6 * 3600
        await updates.tick()
        precondition(web.asked == [Update.latest, Update.latest], "Nothing is downloaded while automatic updates are off.")
    }

    @MainActor private static func installs(at root: URL) async throws {
        let applications = root.appendingPathComponent("Applications"), app = applications.appendingPathComponent("Contextcrew.app")
        let made = root.appendingPathComponent("made")
        func new(_ name: String, version: String = "0.1.10", id: String = "test.contextcrew", system: String = "14.0") throws -> URL {
            let app = made.appendingPathComponent(name + "/Contextcrew.app")
            try makeApp(app, version: version, id: id, system: system)
            return app
        }
        try makeApp(app, version: "0.1.9")
        let good = try new("good"), web = Web()
        var (system, defaults, suite) = system(web, app: app)
        defer { defaults.removePersistentDomain(forName: suite) }
        var restarts: [Bool] = [], refuses = false
        system.restart = { _, stage, quietly in
            precondition(version(of: stage.appendingPathComponent("Contextcrew.app")) == "0.1.9", "The previous app is kept until the new one opens.")
            if refuses { throw CocoaError(.executableLoad) }
            restarts.append(quietly)
        }
        let updates = Updates(system)
        func unchanged(_ reason: String) {
            precondition(version(of: app) == "0.1.9" && restarts.isEmpty && !updates.installing, reason)
            precondition((try? fm.contentsOfDirectory(atPath: applications.path)) == ["Contextcrew.app"], reason)
        }

        try publish(good, as: "0.1.10", on: web, checksum: String(repeating: "0", count: 64))
        await updates.look(asked: true)
        await updates.install()
        unchanged("wrong checksum")
        precondition(updates.problem.contains("Nothing was installed"))

        for (name, bad) in [("other version", try new("version", version: "0.1.11")), ("other app", try new("id", id: "other.app"))] {
            try publish(bad, as: "0.1.10", on: web)
            await updates.install()
            unchanged(name)
            precondition(updates.problem.contains("damaged"))
        }
        let changed = try new("changed")
        try Data("x".utf8).write(to: changed.appendingPathComponent("Contents/extra"))
        try publish(changed, as: "0.1.10", on: web)
        await updates.install()
        unchanged("changed after signing")
        try publish(try new("system", system: "99.0"), as: "0.1.10", on: web)
        await updates.install()
        unchanged("needs a later macOS")
        precondition(updates.problem.contains("macOS 99"))

        try publish(good, as: "0.1.10", on: web)
        refuses = true
        await updates.install()
        unchanged("could not restart")
        refuses = false
        updates.blocker = { "Still working." }
        web.asked = []
        await updates.install()
        unchanged("work is running")
        precondition(updates.problem == "Still working." && web.asked.isEmpty)
        updates.blocker = { nil }

        // Automatic updates stay out of the way, and say nothing when they cannot go on.
        updates.problem = ""
        updates.automatic = true
        precondition(Updates(system).automatic, "The choice is kept.")
        updates.isInUse = { true }
        await updates.tick()
        unchanged("the window is open")
        updates.isInUse = { false }
        web.whileDownloading = { updates.blocker = { "Started meanwhile." } }
        await updates.tick()
        unchanged("work started during the download")
        precondition(updates.problem.isEmpty)
        updates.blocker = { nil }
        web.whileDownloading = {}
        await updates.tick()
        precondition(version(of: app) == "0.1.10" && restarts == [true] && updates.problem.isEmpty)
        let kept = try fm.contentsOfDirectory(atPath: applications.path)
        precondition(kept.count == 2)
        Update.removeStages(beside: app)
        let left = try fm.contentsOfDirectory(atPath: applications.path)
        precondition(left == ["Contextcrew.app"])

        // One failure by itself is not repeated every few minutes.
        web.files[Update.downloads.appendingPathComponent("v0.1.10/Contextcrew.zip")] = Data()
        web.asked = []
        await updates.tick()
        await updates.tick()
        precondition(web.asked.filter { $0.lastPathComponent == "Contextcrew.zip" }.count == 1 && updates.problem.isEmpty)
    }
}
