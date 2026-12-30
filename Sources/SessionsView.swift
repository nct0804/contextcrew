import AppKit
import SwiftUI

extension URL {
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

struct SessionsView: View, Equatable {
    let profiles: [Profile]
    let claudeAccounts: [DesktopAccount]
    @ObservedObject var queue: ContinuationQueue
    @ObservedObject var tasks: TaskStore
    @ObservedObject var plugins: AgentPlugins
    // Owned by the popover, so a continuation that fails after this view closes is still reported.
    @Binding var error: String
    @Binding var returning: ReturnRequest?
    @Binding var historySession: LocalSession?
    var refresh = 0
    // A closed popover keeps its views, so they need to be told.
    let isVisible: Bool
    let openClaudeSession: @MainActor (LocalSession) async throws -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("discoverSessions") private var discover = true
    @AppStorage("showSessionTitles") private var showTitles = true
    @AppStorage("askedToReturn") private var asked = false
    @AppStorage("returnHintSeen") private var hintSeen = false
    @AppStorage("dismissedReturnProblem") private var dismissedProblem = ""
    @State private var result: SessionDiscovery.Result?
    @State private var opening: [URL: Client] = [:]
    @State private var search = ""
    @State private var agent: Client?
    @State private var expandedProject: URL?
    @State private var collapsedMatches: Set<URL> = []
    @State private var choseProject = false
    @State private var shown: [URL: Int] = [:]
    @State private var viewing: URL?
    @State private var messageRevision = 0
    // The session whose linked sessions are listed below its row.
    @State private var openChain: URL?
    @State private var unlinking = false
    @State private var waiting = WaitingMessages()

    // The app changes many times an hour. Without this, each change draws the whole list again while nobody sees it.
    nonisolated static func == (before: Self, after: Self) -> Bool { !before.isVisible && !after.isVisible }

    private struct Listed: Equatable {
        let session: URL?
        let on: Bool
    }

    private struct Scan: Equatable {
        let profiles: [UUID]
        let titles: Bool
        let enabled: Bool
        let refresh: Int
        let visible: Bool
    }

    // Every action shares one column, so buttons line up from row to row.
    private static let actionWidth: CGFloat = 84
    private static let chainID = "linked sessions"

    private enum RowState: Equatable {
        case ready, running, waiting(Client), opening(Client), unavailable, duplicate
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var projects: [(key: URL, value: [LocalSession])] {
        let query = query
        let sessions = (result?.sessions ?? []).filter { session in
            guard agent == nil || session.home.client == agent else { return false }
            return query.isEmpty || (session.origin != .primary && session.origin.rawValue.localizedStandardContains(query))
                || session.workspace.path.localizedStandardContains(query)
                || session.workspace.abbreviatedPath.localizedStandardContains(query)
                || (showTitles && session.title?.localizedStandardContains(query) == true)
                || session.uuid.uuidString.localizedStandardContains(query)
        }
        let groups = Dictionary(grouping: sessions, by: \.group)
        return groups.sorted { lhs, rhs in
            let left = lhs.value.first?.updated ?? .distantPast
            let right = rhs.value.first?.updated ?? .distantPast
            return left == right ? lhs.key.path < rhs.key.path : left > right
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !discover {
                placeholder("Session discovery is off", detail: "You can turn it on in Settings.", symbol: "eye.slash")
            } else if let viewing, let session = result?.sessions.first(where: { $0.id == viewing && $0.origin == .subagent }) {
                HStack {
                    Button { self.viewing = nil } label: { Label("Sessions", systemImage: "chevron.left") }
                    Text(name(session)).lineLimit(1)
                    Spacer()
                    if queue.activity[session.id] == .running { RunningLabel(agent: session.home.client, loading: isVisible && session.origin == .subagent) }
                }.frame(height: 32)
                SubagentMessages(session: session, revision: messageRevision).id(session.id)
            } else if let session = historySession, let task = tasks.task(for: session) {
                SharedHistory(task: task, session: session, homes: SessionHome.local(profiles: profiles), refresh: refresh) {
                    historySession = nil
                }
            } else {
                toolbar
                if let result {
                    let matchingProjects = projects
                    if result.sessions.isEmpty {
                        placeholder("No local sessions found", detail: "Codex and Claude Code sessions on this Mac appear here.",
                                    symbol: "bubble.left.and.bubble.right")
                    } else if matchingProjects.isEmpty {
                        placeholder("No matching sessions", detail: "Try another search or agent.", symbol: "magnifyingglass")
                    } else {
                        list(matchingProjects)
                    }
                    if returning == nil { notice(result.sessions) }
                    if result.unreadableStores > 0 {
                        Text("Some local session folders could not be read.").font(.caption).foregroundStyle(.secondary)
                    }
                    if result.compressedUnreadable {
                        Text("Older Codex sessions couldn’t be read. Check that Codex Desktop is installed and up to date.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem = tasks.problem {
                        Text(problem).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ProgressView("Finding local sessions…").controlSize(.small)
                        .frame(maxWidth: .infinity).frame(height: Look.listHeight)
                }
            }
        }
        .disabled(returning != nil).accessibilityHidden(returning != nil)
        .opacity(returning == nil ? 1 : 0.15)
        // The top edge stays in place while the steps change.
        .overlay(alignment: .top) {
            if let returning { card(returning).padding(.top, 84).transition(.opacity) }
        }
        .refreshing(plugins, while: isVisible)
        .task(id: Listed(session: openChain, on: isVisible && plugins.isOn)) { await countWaiting() }
        .task(id: watchedFiles) {
            let paths = Set(watchedFiles)
            guard !paths.isEmpty else { return }
            await withTaskGroup(of: Void.self) { group in
                for session in result?.sessions ?? [] where paths.contains(session.file) {
                    group.addTask { @MainActor in
                        for await _ in LiveTranscript.writes(to: session.file) {
                            // Collapse bursts of tool output without starving continuous writers.
                            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                            if viewing == session.id { messageRevision += 1 }
                            await queue.refresh([session], partial: true)
                        }
                    }
                }
            }
        }
        .task(id: Scan(profiles: profiles.map(\.id), titles: showTitles, enabled: discover, refresh: refresh, visible: isVisible)) {
            if !discover || !isVisible { viewing = nil }
            guard discover else { result = nil; returning = nil; SessionDiscovery.forget(); return }
            guard isVisible else { return }
            let updates = SessionUpdates(homes: SessionHome.local(profiles: profiles))
            let fallback = Task {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(30))
                    updates.reconcile()
                }
            }
            // A scan looks at every session, and an agent can start many in a row.
            var scanned = Date.distantPast, later: Task<Void, Error>?
            defer { fallback.cancel(); later?.cancel() }
            updates.reconcile()
            for await batch in updates.batches {
                guard !Task.isCancelled else { return }
                if let sessions = result?.sessions, !batch.changed.isEmpty || batch.claudeStatus {
                    let workers = sessions.filter {
                        $0.origin == .subagent && (batch.changed.contains($0.file.path)
                            || (batch.claudeStatus && $0.home.client == .claude))
                    }
                    if let viewing, batch.changed.contains(viewing.path) { messageRevision += 1 }
                    if !workers.isEmpty { await queue.refresh(workers, partial: true) }
                    // Ordinary writes never rescan the store. A newly created session needs discovery.
                    guard batch.created.contains(where: { path in
                        let file = URL(fileURLWithPath: path)
                        return (Transcript.codexName(file.lastPathComponent) != nil
                            || UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil)
                            && !sessions.contains { $0.file.path == path }
                    }) else { continue }
                    let wait = Self.scanInterval - Date().timeIntervalSince(scanned)
                    if wait > 0 {
                        if later == nil {
                            later = Task {
                                try await Task.sleep(for: .seconds(wait))
                                updates.reconcile()
                            }
                        }
                        continue
                    }
                }
                later?.cancel()
                later = nil
                let scan = scan(.utility)
                let reading = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
                guard !Task.isCancelled else { return }
                scanned = Date()
                result = reading
                tasks.reconcile(with: reading.sessions)
                await queue.refresh(reading.sessions)
                revealFirstProject(in: reading.sessions)
            }
        }
    }

    private static let scanInterval: TimeInterval = 5

    // Bound the file descriptor count even when the store holds years of history.
    private var watchedFiles: [URL] {
        guard isVisible, discover, let result else { return [] }
        var files = [URL]()
        if let viewing { files.append(viewing) }
        for session in result.sessions where session.origin == .subagent && session.id != viewing {
            if files.count == 16 { break }
            if queue.activity[session.id] == .running || session.updated.timeIntervalSinceNow > -300 {
                files.append(session.file)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    private func scan(_ priority: TaskPriority) -> Task<SessionDiscovery.Result, Never> {
        let homes = SessionHome.local(profiles: profiles), titles = showTitles, accounts = claudeAccounts
        return Task.detached(priority: priority) { SessionDiscovery.scan(homes: homes, includeTitles: titles, claudeAccounts: accounts) }
    }

    // For a handoff that knows of a session the list does not have yet.
    private func rescan() async -> [LocalSession] {
        let reading = await scan(.userInitiated).value
        if discover { result = reading }
        return reading.sessions
    }

    // Start on the project that is waiting to continue, otherwise the latest one.
    private func revealFirstProject(in sessions: [LocalSession]) {
        guard !choseProject, let session = sessions.first(where: { queue.pending[$0.id] != nil }) ?? sessions.first else { return }
        choseProject = true
        expandedProject = session.group
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search sessions and projects", text: $search).textFieldStyle(.plain)
                    .onChange(of: search) { collapsedMatches = [] }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
            Picker("Agent", selection: $agent) {
                Text("All agents").tag(nil as Client?)
                ForEach(Client.allCases, id: \.self) { Text($0.agentName).tag($0 as Client?) }
            }
            .pickerStyle(.menu).labelsHidden().buttonStyle(.borderless).fixedSize()
            .help("Filter by agent")
        }
        .font(.callout)
    }

    private func placeholder(_ title: String, detail: String, symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tertiary).padding(.bottom, 4).accessibilityHidden(true)
            Text(title).fontWeight(.medium)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 48)
        .accessibilityElement(children: .combine)
    }

    private func list(_ projects: [(key: URL, value: [LocalSession])]) -> some View {
        ScrollViewReader { scroll in
            MarginScroll {
                // Not lazy: a lazy stack misjudges cards this uneven and leaves blank space to scroll.
                VStack(spacing: 8) {
                    ForEach(projects, id: \.key) { project in card(project.key, sessions: project.value) }
                }
            }
            // A row at the bottom would list its linked sessions out of sight.
            .onChange(of: openChain) {
                guard openChain != nil else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { scroll.scrollTo(Self.chainID) }
            }
        }
        .frame(height: Look.listHeight)
    }

    // A project can hold hundreds of sessions, so a card starts with the latest few.
    private func card(_ project: URL, sessions: [LocalSession]) -> some View {
        let expanded = isExpanded(project)
        let limit = shown[project] ?? 6
        return VStack(spacing: 0) {
            projectHeader(project, sessions: sessions, expanded: expanded)
            if expanded {
                ForEach(sessions.prefix(limit)) { session in
                    Divider().padding(.horizontal, 12)
                    row(session)
                    if openChain == session.id, links(session).count > 1 { chain(session).id(Self.chainID) }
                }
                if sessions.count > limit {
                    Divider().padding(.horizontal, 12)
                    Button { shown[project] = limit + 20 } label: {
                        Text("Show \(min(20, sessions.count - limit)) more").font(.callout)
                            .frame(maxWidth: .infinity).frame(height: 36)
                    }.buttonStyle(QuietButtonStyle())
                }
            }
        }
        .panel()
    }

    private func isExpanded(_ project: URL) -> Bool {
        query.isEmpty ? expandedProject == project : !collapsedMatches.contains(project)
    }

    private func toggle(_ project: URL) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if !query.isEmpty { collapsedMatches.formSymmetricDifference([project]) }
            else {
                expandedProject = expandedProject == project ? nil : project
                openChain = nil
            }
        }
    }

    private func projectHeader(_ project: URL, sessions: [LocalSession], expanded: Bool) -> some View {
        let loose = project == LocalSession.noProject
        let name = loose ? "No project" : project.lastPathComponent.isEmpty ? "/" : project.lastPathComponent
        let parent = loose ? "Started without a folder" : project.deletingLastPathComponent().abbreviatedPath
        let waiting = sessions.contains { queue.pending[$0.id] != nil }
        let running = Client.allCases.filter { client in
            sessions.contains { $0.home.client == client && queue.activity[$0.id] == .running }
        }
        return Button { toggle(project) } label: {
            HStack(spacing: 8) {
                Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Text(parent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 64, alignment: .leading)
                Spacer(minLength: 0)
                Group {
                    if waiting { Label("Waiting", systemImage: "hourglass") }
                    else if !running.isEmpty { RunningAgents(agents: running) }
                    else if let updated = sessions.first?.updated { Text(updated.relativeLabel) }
                }
                .font(.caption).foregroundStyle(.secondary).labelStyle(CompactLabelStyle()).fixedSize()
                Text("\(sessions.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: 20, alignment: .trailing)
                    .accessibilityLabel(sessions.count == 1 ? "1 session" : "\(sessions.count) sessions")
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle())
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .help(loose ? "Sessions you started without choosing a folder" : project.path)
    }

    private func state(_ session: LocalSession) -> RowState {
        if let pending = queue.pending[session.id] { return .waiting(pending.destination ?? session.home.client) }
        if let destination = opening[session.id] { return .opening(destination) }
        if session.ambiguous { return .duplicate }
        if !session.workspaceAvailable { return .unavailable }
        return queue.activity[session.id] == .running ? .running : .ready
    }

    private func row(_ session: LocalSession) -> some View {
        let state = state(session)
        let title = name(session)
        let blocked = state == .unavailable || state == .duplicate
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if session.origin != .primary {
                        Text(session.origin.rawValue).font(.caption.weight(.semibold)).fixedSize()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    Text(title).font(.callout).lineLimit(2).help(title)
                        .foregroundStyle(blocked ? .secondary : .primary)
                }
                details(session, state: state)
                    .font(.caption).foregroundStyle(.secondary).labelStyle(CompactLabelStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.origin == .subagent {
                Button { viewing = session.id } label: { Text("Open").frame(maxWidth: .infinity) }
                    .controlSize(.small).frame(width: Self.actionWidth)
                    .help("View subagent messages without interrupting the task")
                    .accessibilityLabel("Open subagent messages for " + title)
            } else if !blocked {
                actions(session, title: title, state: state).frame(width: Self.actionWidth)
            }
        }
        .padding(.horizontal, 12).frame(height: 68)
        .contentShape(Rectangle())
        .contextMenu { menu(session) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(session.origin == .primary ? title : session.origin.rawValue + ", " + title)
    }

    @ViewBuilder private func menu(_ session: LocalSession) -> some View {
        if links(session).count > 1 {
            let destination = session.home.client.other
            Button("View shared history") { historySession = session }
            Button("Open in \(destination.title) with full history") {
                continueSession(session, destination: destination, mode: .history)
            }.disabled(isOpening)
            if canGoBack(session, to: destination) {
                Button("Start a new session in \(destination.title)") { continueSession(session, destination: destination, mode: .fresh) }
                    .disabled(isOpening)
            }
            Button("Unlink this session…") {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { openChain = session.id }
                unlinking = true
            }
        }
    }

    private func canGoBack(_ session: LocalSession, to destination: Client) -> Bool {
        plugins.isReady(destination) && existing(destination, for: session) != nil
    }

    @ViewBuilder private func details(_ session: LocalSession, state: RowState) -> some View {
        switch state {
        case .waiting(let destination):
            Label("\(destination == session.home.client ? "Continues in \(destination.agentName)" : "Opens in \(destination.title)") when this turn ends",
                  systemImage: "hourglass").fixedSize(horizontal: false, vertical: true)
        case .opening(let destination):
            Text("Opening in \(destination == session.home.client ? destination.agentName : destination.title)…")
        case .unavailable:
            HStack(spacing: 4) {
                Text(session.home.client.agentName + " ·")
                Label("Workspace unavailable", systemImage: "folder.badge.questionmark").help(session.workspace.path)
            }
        case .duplicate:
            HStack(spacing: 4) {
                Text(session.home.client.agentName + " ·")
                Label("Duplicate transcript", systemImage: "doc.on.doc")
                    .help("More than one transcript has this ID in the same store")
            }
        case .ready, .running:
            HStack(spacing: 4) {
                if state == .running {
                    RunningLabel(agent: session.home.client, loading: isVisible && session.origin == .subagent)
                } else {
                    Text(session.home.client.agentName).fixedSize().help(session.home.label)
                    Text("·").accessibilityHidden(true)
                    Text(session.updated.relativeLabel).fixedSize()
                        .help(session.updated.formatted(date: .complete, time: .shortened))
                        .accessibilityLabel(session.updated.formatted(date: .abbreviated, time: .shortened))
                }
                let inWorktree = session.workspace.path != session.project.path
                chainButton(session, crowding: (state == .running ? 1 : 0) + (inWorktree ? 1 : 0))
                if inWorktree {
                    Label(session.workingDirectory.lastPathComponent, systemImage: "arrow.triangle.branch")
                        .lineLimit(1).truncationMode(.middle).padding(.leading, 4)
                        .help("Worktree: " + session.workingDirectory.path)
                        .accessibilityLabel("Worktree " + session.workingDirectory.lastPathComponent)
                }
                if session.home.label != "Default store" {
                    Text("· " + session.home.label).lineLimit(1)
                }
            }
        }
    }

    // Counts the task’s sessions and lists them on a click. A tooltip was slow and easy to miss.
    @ViewBuilder private func chainButton(_ session: LocalSession, crowding: Int) -> some View {
        let count = links(session).count
        if count > 1 {
            let open = openChain == session.id
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { openChain = open ? nil : session.id }
                unlinking = false
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "link").imageScale(.small)
                    // The running label and the worktree each leave less room.
                    Text(crowding == 0 ? "\(count) linked sessions" : crowding == 1 ? "\(count) linked" : "\(count)")
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .fixedSize().padding(.horizontal, 6).padding(.vertical, 8)
            }
            .buttonStyle(QuietButtonStyle())
            // A larger target that takes no extra room in the row.
            .padding(.horizontal, -2).padding(.vertical, -8)
            .accessibilityLabel("\(count) linked sessions")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
        }
    }

    // The task’s sessions in the order of its handoffs. A deleted original stays, so the first one is always the original.
    private func links(_ session: LocalSession) -> [ChainLink] {
        guard let original = tasks.task(for: session)?.original else { return [] }
        let members = tasks.chain(of: session, in: result?.sessions ?? [])
        guard members.count > 1 else { return [] }
        let links = members.map {
            ChainLink(client: $0.home.client, title: name($0), started: $0.started, isSelected: $0.id == session.id, status: status($0))
        }
        return members.first.map(SessionRef.init) == original ? links
            : [ChainLink(client: original.client, title: "No longer on this Mac", isMissing: true)] + links
    }

    // Nil while the feature is off, and then the list says when each session started.
    private func status(_ session: LocalSession) -> ChainLink.Status? {
        guard plugins.isOn else { return nil }
        if receives(session) { return .waiting(waiting.counts[SessionRef(session)]) }
        return .note(plugins.states[session.home.client] == .waiting ? "Needs approval" : "Not updated")
    }

    private func chain(_ session: LocalSession) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Handoff order")
                Spacer()
                Text(plugins.isOn ? "Goes with your next message" : "Started")
            }
            .font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 20)
            .accessibilityHidden(true)
            ForEach(Array(links(session).enumerated()), id: \.offset) { ChainRow(number: $0.offset + 1, link: $0.element) }
            if unlinking { confirmUnlinking(session) }
        }
        .padding(4)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 12)
    }

    private func confirmUnlinking(_ session: LocalSession) -> some View {
        HStack(spacing: 8) {
            Text("It stays, but no longer shares what’s new.").foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Cancel") { unlinking = false }
            Button("Unlink") {
                unlinking = false
                openChain = nil
                tasks.leave(session)
            }
        }
        .font(.caption).controlSize(.small).padding(.horizontal, 8).frame(height: 30)
        .overlay(alignment: .top) { Divider().padding(.horizontal, 8) }
        .padding(.top, 4)
    }

    private func name(_ session: LocalSession) -> String {
        (showTitles ? session.title : nil) ?? "Session " + session.uuid.uuidString.prefix(8)
    }

    @ViewBuilder private func actions(_ session: LocalSession, title: String, state: RowState) -> some View {
        switch state {
        case .unavailable, .duplicate:
            EmptyView()
        case .opening:
            ProgressView().controlSize(.small).accessibilityLabel("Opening")
        case .waiting:
            Button { queue.cancel(session.id) } label: { Text("Cancel").frame(maxWidth: .infinity) }.controlSize(.small)
                .help("Stop waiting for this turn").accessibilityLabel("Cancel continuing \(title)")
        case .ready, .running:
            let destination = session.home.client.other
            let wait = state == .running ? " when the current turn ends" : ""
            VStack(spacing: 4) {
                Button { continueSession(session) } label: { Text("Continue").frame(maxWidth: .infinity) }
                    .controlSize(.small)
                    .help("Open this conversation in \(session.home.client.agentName)\(wait)")
                    .accessibilityLabel("Continue \(title)")
                Button { continueSession(session, destination: destination) } label: { OpenInLabel(destination: destination) }
                    .buttonStyle(QuietButtonStyle()).font(.caption)
                    .help((canGoBack(session, to: destination) ? "Go back to the \(destination.title) conversation. What’s new goes with your next message"
                            : "Bring this conversation into \(destination.title) Desktop as earlier turns") + wait)
                    .accessibilityLabel("Open in \(destination.title), \(title)")
            }
            .disabled(isOpening)
        }
    }

    // A session waiting for its turn to end must not block the others.
    private var isOpening: Bool { opening.keys.contains { queue.pending[$0] == nil } }

    private func continueSession(_ session: LocalSession, destination: Client? = nil, mode: Return.Mode = .resume) {
        guard !isOpening, opening[session.id] == nil, returning == nil else { return }
        if mode == .resume, let destination, let question = question(session, to: destination) {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { returning = question }
            return
        }
        opening[session.id] = destination ?? session.home.client
        error = ""
        Task {
            defer { opening[session.id] = nil }
            do {
                try await queue.request(session, destination: destination) {
                    if let destination {
                        try await Return.go(from: session, to: destination, mode: mode, tasks: tasks, sessions: result?.sessions ?? [],
                                            homes: SessionHome.local(profiles: profiles), plugins: plugins, rescan: rescan,
                                            openClaudeSession: openClaudeSession)
                        // Until the list has the new session, it offers the same handoff once more.
                        if discover { _ = await rescan() }
                    } else {
                        try await session.resume(openClaudeSession: openClaudeSession)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Going back to the existing session

    private func card(_ request: ReturnRequest) -> some View {
        ReturnCard(request: request,
                   step: ReturnStep(request, isOn: plugins.isOn, isChanging: plugins.isChanging, states: plugins.states),
                   setUp: setUp, openCodex: ReturnOption.openCodex,
                   goOn: { finish(); continueSession(request.session, destination: request.destination) },
                   decline: { asked = true; finish(); continueSession(request.session, destination: request.destination) },
                   finish: finish)
    }

    // Closes the card. If it said how things work from now on, once is enough.
    private func finish() {
        guard let request = returning else { return }
        if ReturnStep(request, isOn: plugins.isOn, isChanging: plugins.isChanging, states: plugins.states) == .ready { hintSeen = true }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { returning = nil }
    }

    private func setUp() {
        guard let request = returning, !request.isWorking else { return }
        returning?.agreed = true
        returning?.isWorking = true
        asked = true
        Task {
            await plugins.turnOn()
            guard returning?.isWorking == true else { return }
            returning?.isWorking = false
            // Nothing is left to do, so the handoff goes on by itself. The list says how it works from now on.
            if let request = returning,
               ReturnStep(request, isOn: plugins.isOn, isChanging: plugins.isChanging, states: plugins.states) == .ready {
                returning = nil
                continueSession(request.session, destination: request.destination)
            }
        }
    }

    // The session that agent already has in this task, if there is one to go back to.
    private func existing(_ client: Client, for session: LocalSession) -> LocalSession? {
        guard let task = tasks.task(for: session) else { return nil }
        return Return.existing(client, for: session, task: task, in: result?.sessions ?? [])
    }

    // Asks once, at the first handoff that could have gone back.
    private func question(_ session: LocalSession, to destination: Client) -> ReturnRequest? {
        guard !asked, !plugins.isOn, !plugins.isChanging,
              NSWorkspace.shared.urlForApplication(withBundleIdentifier: destination.bundleID) != nil,
              let there = existing(destination, for: session) else { return nil }
        return ReturnRequest(session: session, existing: there)
    }

    @ViewBuilder private func notice(_ sessions: [LocalSession]) -> some View {
        switch ReturnNotice(isOn: plugins.isOn, isChanging: plugins.isChanging, states: plugins.states,
                            hasLinks: sessions.contains { tasks.task(for: $0) != nil }, hintSeen: hintSeen, dismissed: dismissedProblem) {
        case .approval:
            Notice(message: "Codex is waiting for your approval.") {
                Button("Open Codex", action: ReturnOption.openCodex).help(ReturnText.approval)
            }
        case .hint:
            Notice(message: ReturnText.hint) { Button("Got it") { hintSeen = true } }
        case .failed(let problem):
            Notice(message: problem, isError: true) {
                Button("Dismiss") { dismissedProblem = problem }
                Button("Try again") { Task { await plugins.turnOn() } }
            }
        case nil: EmptyView()
        }
    }

    // Runs while a list of linked sessions is open.
    private func countWaiting() async {
        guard isVisible, plugins.isOn, let openChain else { return }
        while !Task.isCancelled {
            if let session = result?.sessions.first(where: { $0.id == openChain }), let task = tasks.task(for: session) {
                let members = tasks.chain(of: session, in: result?.sessions ?? []), receivers = members.filter(receives)
                let homes = SessionHome.local(profiles: profiles), previous = waiting
                let count = Task.detached(priority: .utility) {
                    previous.updated(for: task, members: members, receivers: receivers) {
                        Task.isCancelled ? 0 : Return.waiting(for: $0, task: task, homes: homes)
                    }
                }
                let updated = await withTaskCancellationHandler { await count.value } onCancel: { count.cancel() }
                guard !Task.isCancelled else { return }
                if updated != waiting { waiting = updated }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func receives(_ session: LocalSession) -> Bool {
        plugins.isReady(session.home.client) && session.opensInDesktop && !session.ambiguous && !session.compressed
            && !session.file.path.contains("/archived_sessions/")
    }
}

private struct SubagentMessages: View {
    let session: LocalSession
    let revision: Int
    private struct Update: Equatable { let modified: Date; let revision: Int }
    @StateObject private var reader = SubagentReader()

    var body: some View {
        MarginScroll {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(session.home.client.agentName + " · Subagent · Read only").font(.caption).foregroundStyle(.secondary)
                if let problem = reader.problem {
                    Text(problem)
                } else if let transcript = reader.transcript {
                    let messages = transcript.messages
                    if messages.isEmpty { Text("No messages recorded yet.") }
                    ForEach(messages.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(messages[index].role == "assistant" ? "Subagent" : "Request").font(.caption.bold())
                            Text(verbatim: messages[index].text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .frame(height: Look.listHeight)
        .task(id: Update(modified: session.updated, revision: revision)) { reader.update(session) }
    }
}

private struct ChainLink {
    let client: Client
    let title: String
    // The time it was last used is on the session’s own row, and would not follow this order.
    var started: Date?
    var isMissing = false
    // The session whose row opened the list.
    var isSelected = false
    // How many new messages go with the next one, nil while they are counted. Or why none do.
    enum Status { case waiting(Int?), note(String) }
    var status: Status?
}

private struct ChainRow: View {
    let number: Int
    let link: ChainLink
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = link.client.tint(scheme)
        HStack(spacing: 8) {
            Text("\(number)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 10, alignment: .trailing)
            Text(link.client.title).fontWeight(.semibold).foregroundStyle(tint).frame(width: 44, alignment: .leading)
            Text(link.title).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(link.isMissing ? .secondary : .primary)
            if number == 1 {
                Text("Original").fontWeight(.medium).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(tint.opacity(0.16), in: Capsule())
            }
            Spacer(minLength: 0)
            if let status = link.status {
                switch status {
                case .waiting(let count):
                    if let count {
                        Text(WaitingMessages.label(count)).fontWeight(count == 0 ? .regular : .medium)
                            .foregroundStyle(count == 0 ? .secondary : .primary).fixedSize()
                            .accessibilityLabel(WaitingMessages.label(count, long: true))
                    }
                case .note(let text): Text(text).foregroundStyle(.secondary).fixedSize()
                }
            } else if let started = link.started {
                Text(started.relativeOrDateLabel).foregroundStyle(.secondary).fixedSize()
                    .help(started.formatted(date: .complete, time: .shortened))
            }
        }
        .font(.caption).padding(.horizontal, 8).frame(height: 24)
        .background(.primary.opacity(link.isSelected ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(link.isSelected ? .isSelected : [])
    }
}

private struct SharedHistory: View {
    let task: TaskRecord
    let session: LocalSession
    let homes: [SessionHome]
    let refresh: Int
    let close: () -> Void
    @State private var messages: [Return.Message] = []
    @State private var problem: String?
    @State private var loading = true

    var body: some View {
        ScrollViewReader { reader in
            HStack(spacing: 12) {
                Button("Back", systemImage: "chevron.left", action: close)
                Text("Shared history").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button("First", systemImage: "arrow.up.to.line") { reader.scrollTo("first", anchor: .top) }
                Button("Latest", systemImage: "arrow.down.to.line") { reader.scrollTo("latest", anchor: .bottom) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 1).id("first")
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    ForEach(messages.indices, id: \.self) { index in
                        HistoryTurn(message: messages[index])
                    }
                    Color.clear.frame(height: 1).id("latest")
                }.padding(.horizontal, 4)
            }
            .frame(height: 480)
        }
        .task(id: refresh) {
            loading = true
            let read = Task.detached(priority: .userInitiated) { [task, homes, session] in
                try Return.history(task, homes: homes, required: SessionRef(session))
            }
            let result = await read.result
            guard !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let turns):
                messages = turns
                problem = turns.isEmpty ? "No readable messages." : nil
            case .failure(let error):
                problem = error.localizedDescription
            }
        }
    }
}

private struct HistoryTurn: View {
    let message: Return.Message

    var body: some View {
        let user = message.role == "user"
        let agent = message.source.client.title
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(user ? "You · " + agent : agent).font(.callout.bold())
                    .foregroundStyle(user ? Color.accentColor : Color.primary)
                Spacer()
                Text(Date(timeIntervalSince1970: Double(message.time) / 1000), format: .dateTime.day().month().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            if message.role == "image", let image = NSImage(contentsOfFile: message.text) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Generated image")
            } else {
                Text(Self.formatted(message.text)).textSelection(.enabled).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(user ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    // Render locally. Preserve line breaks and literal code without loading linked resources.
    static func formatted(_ text: String) -> AttributedString {
        var result = AttributedString()
        var code = false
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("```") { code.toggle(); continue }
            var body = line
            if !code, line.hasPrefix("|"), line.hasSuffix("|") {
                if line.allSatisfy({ "| :-".contains($0) }) { continue }
                body = line.dropFirst().dropLast().split(separator: "|").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }.joined(separator: "   ·   ")
            }
            let heading = !code && body.hasPrefix("#") && body.drop(while: { $0 == "#" }).first == " "
            if heading { body = String(body.drop(while: { $0 == "#" }).dropFirst()) }
            if !code, body.hasPrefix("- ") { body = "• " + body.dropFirst(2) }
            var part = AttributedString(body)
            if code {
                part.font = .system(.body, design: .monospaced)
            } else {
                part = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? part
                part.link = nil
                if heading { part.font = .headline }
            }
            if !result.characters.isEmpty { result += AttributedString("\n") }
            result += part
        }
        return result
    }
}
