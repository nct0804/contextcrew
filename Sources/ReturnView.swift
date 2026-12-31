import AppKit
import SwiftUI

// A handoff to an agent that already has a session in this task, held while the user sets up going back to it (ADR 0013).
struct ReturnRequest {
    let session: LocalSession
    let existing: LocalSession
    var agreed = false
    var isWorking = false

    var destination: Client { existing.home.client }
}

enum ReturnStep: Equatable {
    case question, working, approval, ready
    case failed(String)

    init(_ request: ReturnRequest, isOn: Bool, isChanging: Bool, states: [Client: AgentPlugins.State]) {
        if !request.agreed { self = .question }
        else if request.isWorking || isChanging { self = .working }
        else if let problem = Self.problem(states) { self = .failed(problem) }
        else if isOn, states.values.contains(.waiting) { self = .approval }
        else if isOn, states[request.destination] == .on { self = .ready }
        else { self = .failed("The plugin couldn’t be added.") }
    }

    static func problem(_ states: [Client: AgentPlugins.State]) -> String? {
        let problems = Client.allCases.compactMap { client -> String? in
            if case .failed(let reason) = states[client] { return reason }
            return nil
        }
        // Both can have the same cause.
        return problems.isEmpty ? nil : Set(problems).sorted().joined(separator: "\n")
    }
}

// What the session list says about the feature. At most one line at a time.
enum ReturnNotice: Equatable {
    case approval, hint
    case failed(String)

    init?(isOn: Bool, isChanging: Bool, states: [Client: AgentPlugins.State], hasLinks: Bool, hintSeen: Bool, dismissed: String) {
        guard isOn, !isChanging else { return nil }
        if let problem = ReturnStep.problem(states) {
            guard problem != dismissed else { return nil }
            self = .failed(problem)
        } else if states.values.contains(.waiting) {
            self = .approval
        } else if hasLinks, !hintSeen, Client.allCases.allSatisfy({ states[$0] == .on }) {
            self = .hint
        } else { return nil }
    }
}

enum ReturnText {
    static let approval = "In Codex’s settings, click Hooks on the left and trust Contextcrew."
    static let hint = "From now on, just switch windows and type. What’s new goes with your next message."
}

// How many new messages go with the next one in each session of a task. Reads the transcripts again only after a change.
struct WaitingMessages: Equatable, Sendable {
    private struct Stamp: Equatable {
        let file: URL
        let size: Int?
        let changed: Date?
    }

    private(set) var counts: [SessionRef: Int] = [:]
    private var task: TaskRecord?
    private var receivers: [SessionRef] = []
    private var stamps: [Stamp] = []

    init() {}

    // Every member can hold something new, also one that cannot receive.
    func updated(for task: TaskRecord, members: [LocalSession], receivers: [LocalSession], count: (LocalSession) -> Int) -> Self {
        var next = Self()
        next.task = task
        next.receivers = receivers.map(SessionRef.init)
        next.stamps = members.map { member in
            // A new URL, because this one may have kept earlier values.
            let info = try? URL(fileURLWithPath: member.file.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return Stamp(file: member.file, size: info?.fileSize, changed: info?.contentModificationDate)
        }
        if next.task == self.task, next.receivers == self.receivers, next.stamps == stamps { return self }
        for session in receivers { next.counts[SessionRef(session)] = count(session) }
        return next
    }

    static func label(_ count: Int, long: Bool = false) -> String {
        guard count > 0 else { return "Up to date" }
        return "\(count) new" + (long ? count == 1 ? " message" : " messages" : "")
    }
}

extension View {
    // The approval happens in Codex and nothing announces it. A closed popover keeps its views, so they say when they are seen.
    func refreshing(_ plugins: AgentPlugins, while isVisible: Bool) -> some View {
        let waiting = plugins.states.values.contains(.waiting)
        return task(id: [isVisible, plugins.isOn, waiting]) {
            guard isVisible, plugins.isOn || plugins.hasLeftovers else { return }
            repeat {
                if !plugins.isChanging { await plugins.refresh() }
                guard waiting else { return }
                try? await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled
        }
    }
}

// The question, the setup and its result, in front of the session list.
struct ReturnCard: View {
    let request: ReturnRequest
    let step: ReturnStep
    let setUp: () -> Void
    let openCodex: () -> Void
    // Hands off with what works now: back to the existing session, or a new one as before.
    let goOn: () -> Void
    let decline: () -> Void
    let finish: () -> Void

    private var destination: Client { request.destination }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                switch step {
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityLabel("Error")
                case .ready:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityHidden(true)
                default: EmptyView()
                }
                Text(title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(details, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 8) { actions }.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).panel()
        .accessibilityElement(children: .contain)
        .onChange(of: step) { AccessibilityNotification.Announcement(title).post() }
    }

    private var title: String {
        switch step {
        case .question: "Keep using the same two conversations?"
        case .working: "Setting up…"
        case .approval: "One step left: approve it in Codex"
        case .ready: "All set"
        case .failed: "Setup didn’t finish"
        }
    }

    private var details: [String] {
        switch step {
        case .question:
            let source = request.session.home.client
            return ["Contextcrew can go back to your \(destination.title) conversation and bring along what’s new from \(source.title).",
                    "This adds a small plugin to Claude Code and Codex. It only adds something to messages in linked conversations. In Claude Code, it also reads your usage limits for Contextcrew.",
                    "“Not now” opens a new session. You can set this up later in Settings."]
        case .working: return ["Adding the plugin to Claude Code and Codex."]
        case .approval: return [ReturnText.approval]
        case .ready: return [ReturnText.hint]
        case .failed(let reason): return [reason]
        }
    }

    @ViewBuilder private var actions: some View {
        switch step {
        case .question:
            Spacer()
            Button("Not now", action: decline)
            Button("Set up", action: setUp).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        case .working:
            ProgressView().controlSize(.small).accessibilityHidden(true)
        case .approval:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).accessibilityHidden(true)
                Text("Waiting for approval").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Later", action: goOn)
                .help("Open \(destination.title) now. Until you approve the plugin, handoffs to Codex make a new session.")
            Button("Open Codex", action: openCodex).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        case .ready:
            Spacer()
            Button("Close", action: finish)
            Button("Open in \(destination.title)", action: goOn).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        case .failed:
            Spacer()
            Button("Not now", action: goOn).help("Open \(destination.title) without it. You can try again in Settings.")
            Button("Try again", action: setUp).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }
}

// Settings > Memory and privacy.
struct ReturnOption: View {
    @ObservedObject var plugins: AgentPlugins
    let isVisible: Bool
    let turnedOff: () -> Void
    @AppStorage("askedToReturn") private var asked = false
    // What the user just chose, until the plugins have followed.
    @State private var chosen: Bool?

    private var isOn: Bool { chosen ?? plugins.isOn }
    private var isBusy: Bool { chosen != nil || plugins.isChanging }

    var body: some View {
        VStack(spacing: 0) {
            option("Keep linked conversations up to date",
                   detail: "What’s new goes with your next message. " + (isOn ? "The plugin also keeps your Claude usage current. Turning this off removes it and keeps your conversations."
                       : "This adds a small plugin to Claude Code and Codex. It also keeps your Claude usage current."),
                   isOn: Binding(get: { isOn }, set: choose))
                .disabled(isBusy)
            if isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(isOn ? "Setting up…" : "Turning off…")
                    Spacer()
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.bottom, 10)
                .accessibilityElement(children: .combine)
            } else if isOn || ReturnStep.problem(plugins.states) != nil {
                VStack(spacing: 6) { ForEach(Client.allCases, id: \.self, content: state) }
                    .font(.caption).padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .refreshing(plugins, while: isVisible)
    }

    private func choose(_ on: Bool) {
        guard !isBusy else { return }
        chosen = on
        // Someone who found the switch does not need the question.
        asked = true
        if !on { turnedOff() }
        Task {
            if on { await plugins.turnOn() } else { await plugins.turnOff() }
            chosen = nil
        }
    }

    @ViewBuilder private func state(_ client: Client) -> some View {
        let state = plugins.states[client]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(client.agentName)
                Spacer()
                switch state {
                case .on: Label("On", systemImage: "checkmark").labelStyle(CompactLabelStyle()).foregroundStyle(.secondary)
                case .waiting: Text("Needs your approval").foregroundStyle(.secondary)
                case .missing: Text("Not installed").foregroundStyle(.secondary)
                case .failed: Label("Not working", systemImage: "exclamationmark.triangle.fill").labelStyle(CompactLabelStyle()).foregroundStyle(.red)
                case .off: Text("Off").foregroundStyle(.secondary)
                case nil: Text("Checking…").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            if state == .waiting {
                explanation(ReturnText.approval) { Button("Open Codex") { ReturnOption.openCodex() } }
            } else if case .failed(let reason) = state {
                // While it is off, the switch itself tries again.
                explanation(reason) { if isOn { Button("Try again") { choose(true) } } }
            }
        }
    }

    private func explanation(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action().controlSize(.small)
        }
    }

    // Codex has no link to its Hooks page. This one opens the settings with Hooks in view, two lines above.
    static func openCodex() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Client.codex.bundleID),
              let settings = URL(string: "codex://settings/connections") else { return }
        NSWorkspace.shared.open([settings], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
