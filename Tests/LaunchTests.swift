import Foundation
import ServiceManagement

enum LaunchTests {
    @MainActor static func run() {
        forgetsTheAgent()
        followsMacOS()
        print("Clean start from an agent and opening at login passed")
    }

    private static func forgetsTheAgent() {
        let own = ["HOME": "/Users/a", "PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": "/x", "CODEX_HOME": "/y"]
        precondition(Launch.inherited(own).isEmpty, "Folders the user has set stay.")
        for sign in ["CLAUDECODE", "CODEX_THREAD_ID", "CODEX_SANDBOX", "CODEX_CI"] {
            let names = Set(Launch.inherited(own.merging([sign: "1", "ANTHROPIC_BASE_URL": "z", "OPENAI_API_KEY": "k"]) { $1 }))
            precondition(names == ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "ANTHROPIC_BASE_URL", "OPENAI_API_KEY", sign], "\(names)")
        }
    }

    @MainActor private static func followsMacOS() {
        struct Refused: Error {}
        var status = SMAppService.Status.notRegistered, calls: [String] = [], temporary = false, fails = false
        var after = SMAppService.Status.enabled
        let system = OpenAtLogin.System(
            status: { status },
            register: { calls.append("on"); if !fails { status = after }; if fails || after == .requiresApproval { throw Refused() } },
            unregister: { calls.append("off"); if fails { throw Refused() }; status = .notRegistered },
            isTemporary: { temporary })
        let login = OpenAtLogin(system)
        precondition(!login.isOn && calls.isEmpty, "It is off until the user turns it on.")
        login.set(true)
        precondition(login.isOn && !login.needsApproval && login.problem.isEmpty)
        // Changed in System Settings meanwhile.
        status = .notRegistered
        login.look()
        precondition(!login.isOn)
        // macOS reports an error, but only waits for the user.
        after = .requiresApproval
        login.set(true)
        precondition(login.isOn && login.needsApproval && login.problem.isEmpty)
        login.set(false)
        precondition(!login.isOn && !login.needsApproval && calls == ["on", "on", "off"])
        fails = true
        login.set(true)
        precondition(!login.isOn && login.problem.contains("Login Items"))
        temporary = true
        login.set(true)
        precondition(!login.isOn && login.problem.contains("Applications folder") && calls.count == 4, "From a disk image it would stop working.")
        temporary = false
        fails = false
        after = .enabled
        login.set(true)
        precondition(login.isOn && login.problem.isEmpty)
    }
}
