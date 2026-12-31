import ServiceManagement
import SwiftUI

enum Launch {
    // An agent that installs the app also opens it, and `open` hands over the variables of its session. With them,
    // Contextcrew would look in that session’s folders and pass its account on to the apps it opens.
    static func inherited(_ environment: [String: String]) -> [String] {
        guard ["CLAUDECODE", "CODEX_THREAD_ID", "CODEX_SANDBOX", "CODEX_CI"].contains(where: { environment[$0] != nil }) else { return [] }
        return environment.keys.filter { name in ["CLAUDE", "ANTHROPIC", "CODEX", "OPENAI"].contains { name.hasPrefix($0) } }
    }

    // Call before anything reads the environment.
    static func forgetAgent() { inherited(ProcessInfo.processInfo.environment).forEach { unsetenv($0) } }

    // Nobody asked for the window when macOS opened the app after signing in.
    static var isAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    // macOS runs a downloaded app from a changing place until it is moved, and a disk image goes away.
    static func isTemporary(_ app: URL) -> Bool {
        app.path.contains("/AppTranslocation/")
            || (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }
}

// macOS keeps this choice, and the user can also change it in System Settings.
@MainActor final class OpenAtLogin: ObservableObject {
    struct System {
        var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
        var register: () throws -> Void = { try SMAppService.mainApp.register() }
        var unregister: () throws -> Void = { try SMAppService.mainApp.unregister() }
        var isTemporary: () -> Bool = { Launch.isTemporary(Bundle.main.bundleURL) }
    }

    @Published private(set) var isOn = false
    @Published private(set) var needsApproval = false
    @Published private(set) var problem = ""
    private let system: System

    init(_ system: System = System()) {
        self.system = system
        look()
    }

    func look() {
        let status = system.status()
        isOn = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    func set(_ on: Bool) {
        problem = ""
        if on, system.isTemporary() {
            problem = "Move Contextcrew to the Applications folder and open it again first."
            return look()
        }
        do { try on ? system.register() : system.unregister() }
        catch { problem = "macOS didn’t change this. Try again, or use System Settings → General → Login Items." }
        look()
        // Registering can report an error although it only waits for the user.
        if isOn == on { problem = "" }
    }
}

struct OpenAtLoginOption: View {
    @ObservedObject var login: OpenAtLogin
    let isVisible: Bool

    var body: some View {
        VStack(spacing: 0) {
            option("Open at login", detail: "Contextcrew starts in the menu bar when you turn on or restart your Mac.",
                   error: login.problem, isOn: Binding(get: { login.isOn }, set: login.set))
            if login.needsApproval {
                HStack {
                    Text("Turn on Contextcrew in Login Items.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                }.settingRow()
            }
        }
        .onChange(of: isVisible) { if isVisible { login.look() } }
    }
}
