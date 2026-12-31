import CryptoKit
import Security
import SwiftUI

struct Version: Comparable, CustomStringConvertible, Sendable {
    let parts: [Int]
    var description: String { parts.map(String.init).joined(separator: ".") }

    init?(_ text: String) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ (1...5).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        parts = fields.compactMap { Int($0) }
    }

    static func < (left: Version, right: Version) -> Bool { left.parts.lexicographicallyPrecedes(right.parts) }
}

// The files of an update. Nothing here depends on the running app.
enum Update {
    static let page = URL(string: "https://github.com/nct0804/contextcrew/releases/latest")!
    static let latest = URL(string: "https://api.github.com/repos/nct0804/contextcrew/releases/latest")!
    static let downloads = URL(string: "https://github.com/nct0804/contextcrew/releases/download")!
    // Tells the next start that nobody asked for the window.
    static let quietly = "--updated-quietly"
    private static let stagePrefix = ".contextcrew-update."

    static func version(in release: Data) -> Version? {
        guard let release = try? JSONSerialization.jsonObject(with: release) as? [String: Any],
              release["draft"] as? Bool != true, release["prerelease"] as? Bool != true,
              let tag = release["tag_name"] as? String, tag.hasPrefix("v") else { return nil }
        return Version(String(tag.dropFirst()))
    }

    // Beside the app, because only a folder on the same disk can change places with it.
    static func makeStage(for app: URL) throws -> URL {
        let stage = app.deletingLastPathComponent().appendingPathComponent(stagePrefix + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw DesktopFailure("Contextcrew can’t change the folder it is in. Download the new version instead.") }
        return stage
    }

    // Left behind when the Mac was turned off during an update.
    static func removeStages(beside app: URL) {
        let fm = FileManager.default, folder = app.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(stagePrefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    static func unpack(_ archive: URL, checksum: Data) throws -> URL {
        let expected = String(decoding: checksum.prefix(64), as: UTF8.self).lowercased()
        let actual = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard expected == actual else { throw DesktopFailure("The download is incomplete or was changed. Nothing was installed.") }
        let folder = archive.deletingLastPathComponent(), ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw DesktopFailure("The download can’t be opened. Nothing was installed.") }
        return folder.appendingPathComponent("Contextcrew.app")
    }

    static func check(_ app: URL, is version: Version, id: String) throws {
        let damaged = DesktopFailure("The downloaded app is damaged. Nothing was installed.")
        guard (try? FileManager.default.attributesOfItem(atPath: app.path))?[.type] as? FileAttributeType == .typeDirectory,
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == id,
              info["CFBundleShortVersionString"] as? String == version.description else { throw damaged }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw damaged }
        let needed = (info["LSMinimumSystemVersion"] as? String ?? "").split(separator: ".").compactMap { Int($0) }
        let least = OperatingSystemVersion(majorVersion: needed.first ?? 0, minorVersion: needed.dropFirst().first ?? 0, patchVersion: 0)
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(least) else {
            throw DesktopFailure("Contextcrew \(version) needs macOS \(least.majorVersion) or later.")
        }
    }

    // In one step, so there is always an app where the plugin and the Dock look for it.
    static func swap(_ new: URL, with app: URL) throws {
        guard renamex_np(new.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw DesktopFailure("macOS didn’t let Contextcrew replace itself. Download the new version instead.")
        }
    }

    // Waits for this app to quit, opens the new one, and goes back to the previous one if macOS refuses.
    static func reopen(_ app: URL, stage: URL, quietly: Bool, after pid: Int32 = ProcessInfo.processInfo.processIdentifier) throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            if /usr/bin/open -n "$2" ${4:+--args "$4"}; then /bin/rm -rf "$3"
            else /bin/mv "$2" "$3/Refused.app" && /bin/mv "$3/Contextcrew.app" "$2" && /usr/bin/open -n "$2" && /bin/rm -rf "$3"
            fi
            """, "contextcrew-update", String(pid), app.path, stage.path, quietly ? Self.quietly : ""]
        shell.currentDirectoryURL = URL(fileURLWithPath: "/")
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
    }
}

@MainActor final class Updates: ObservableObject {
    struct System {
        var app = Bundle.main.bundleURL
        var id = Bundle.main.bundleIdentifier ?? ""
        var installed = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(Version.init)
        var defaults = UserDefaults.standard
        var now: () -> Date = { Date() }
        var fetch: @Sendable (URL) async throws -> Data = { address in
            let (data, response) = try await session.data(from: address)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        var restart: @MainActor (_ app: URL, _ stage: URL, _ quietly: Bool) throws -> Void = { app, stage, quietly in
            try Update.reopen(app, stage: stage, quietly: quietly)
            NSApp.terminate(nil)
        }
        // Keeps no cookies and nothing on disk.
        private static let session: URLSession = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 600
            return URLSession(configuration: configuration)
        }()
    }

    @Published private(set) var available: Version?
    @Published private(set) var checking = false
    @Published private(set) var installing = false
    @Published private(set) var checked = false
    @Published var problem = ""
    @Published var automatic: Bool { didSet { system.defaults.set(automatic, forKey: "installUpdatesAutomatically") } }
    // Says what an update would interrupt.
    var blocker: () -> String? = { nil }
    // An update nobody asked for waits until this ends.
    var isInUse: () -> Bool = { false }
    var installed: Version? { system.installed }
    private let system: System
    private var lastLook = Date.distantPast
    // An update that failed by itself waits for the next look at GitHub.
    private var failed = false
    private var monitor: Task<Void, Never>?

    init(_ system: System = System()) {
        self.system = system
        automatic = system.defaults.bool(forKey: "installUpdatesAutomatically")
    }

    func start() {
        Update.removeStages(beside: system.app)
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    func tick() async {
        await look(ifOlderThan: 6 * 3600)
        if automatic, available != nil, !failed, !isInUse(), blocker() == nil { await install(quietly: true) }
    }

    func look(ifOlderThan age: TimeInterval) async {
        guard system.now().timeIntervalSince(lastLook) >= age else { return }
        await look()
    }

    // Only a look the user asked for reports that it failed.
    func look(asked: Bool = false) async {
        guard let installed = system.installed, !checking, !installing else { return }
        checking = true
        defer { checking = false }
        if asked { problem = "" }
        lastLook = system.now()
        failed = false
        guard let release = try? await system.fetch(Update.latest), let latest = Update.version(in: release) else {
            if asked { problem = "Couldn’t reach GitHub to look for a new version. Try again later." }
            return
        }
        checked = true
        available = latest > installed ? latest : nil
    }

    func install(quietly: Bool = false) async {
        guard let version = available, !installing else { return }
        problem = ""
        if let blocker = blocker() { problem = blocker; return }
        installing = true
        defer { installing = false }
        let app = system.app, id = system.id, fetch = system.fetch
        var stage: URL?
        do {
            guard !Launch.isTemporary(app) else { throw DesktopFailure("Move Contextcrew to the Applications folder and open it again first.") }
            let folder = try Update.makeStage(for: app)
            stage = folder
            let new = try await Task.detached(priority: .userInitiated) {
                let source = Update.downloads.appendingPathComponent("v\(version)"), archive = folder.appendingPathComponent("Contextcrew.zip")
                async let checksum = fetch(source.appendingPathComponent("Contextcrew.zip.sha256"))
                try await fetch(source.appendingPathComponent("Contextcrew.zip")).write(to: archive)
                let new = try Update.unpack(archive, checksum: await checksum)
                try Update.check(new, is: version, id: id)
                return new
            }.value
            // Work can have started during the download.
            if quietly, isInUse() || blocker() != nil { throw CancellationError() }
            if let blocker = blocker() { throw DesktopFailure(blocker) }
            try Update.swap(new, with: app)
            do { try system.restart(app, folder, quietly) } catch {
                try? Update.swap(new, with: app)
                throw error
            }
        } catch {
            if let stage { try? FileManager.default.removeItem(at: stage) }
            if quietly {
                failed = !(error is CancellationError)
            } else {
                problem = (error as? DesktopFailure)?.localizedDescription ?? "The new version couldn’t be downloaded. Try again later."
            }
        }
    }
}

// Beside the name of the app, so it shows in every section.
struct UpdateButton: View {
    @ObservedObject var updates: Updates

    var body: some View {
        if updates.installing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Updating…").font(.callout).foregroundStyle(.secondary)
            }.fixedSize()
        } else if let version = updates.available {
            Button("Update to \(version.description)") { Task { await updates.install() } }
                .buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                .help("Downloads the new version and opens Contextcrew again")
        }
    }
}

struct UpdateProblem: View {
    @ObservedObject var updates: Updates

    var body: some View {
        if !updates.problem.isEmpty {
            Notice(message: updates.problem, isError: true) {
                if updates.available != nil { Button("Open download page") { NSWorkspace.shared.open(Update.page) } }
                Button("Dismiss") { updates.problem = "" }
            }
        }
    }
}

struct UpdatesOption: View {
    @ObservedObject var updates: Updates

    var body: some View {
        VStack(spacing: 0) {
            option("Update automatically", detail: "Installs new versions while this window is closed and nothing is running in Contextcrew. macOS may ask for Accessibility access again afterwards.",
                   isOn: $updates.automatic)
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if updates.available == nil {
                    Button("Check for updates") { Task { await updates.look(asked: true) } }
                        .controlSize(.small).disabled(updates.checking)
                } else { UpdateButton(updates: updates) }
            }.settingRow()
        }
    }

    private var status: String {
        let version = "Version " + (updates.installed?.description ?? "unknown")
        if updates.checking { return version + " · Checking…" }
        if updates.available != nil { return version }
        return updates.checked ? version + " · Up to date" : version
    }
}
