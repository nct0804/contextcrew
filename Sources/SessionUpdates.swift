import Foundation
import Combine
import CoreServices

// One stream for the visible tab. Events are hints only: discovery still validates
// paths, identities and duplicates before a new transcript can enter the list.
final class SessionUpdates {
    struct Batch {
        var changed = Set<String>()
        var created = Set<String>()
        var claudeStatus = false
    }

    private let events: FSEventStreamRef?
    private let send: AsyncStream<Batch>.Continuation
    let batches: AsyncStream<Batch>

    init(homes: [SessionHome]) {
        let paths = Set(homes.flatMap { home in
            (home.stores + (home.client == .claude ? ["sessions"] : [])).map {
                home.directory.appendingPathComponent($0).resolvingSymlinksInPath().path
            }
        })

        (batches, send) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(16))
        let sink = Sink(send)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { _ = Unmanaged<Sink>.fromOpaque($0!).retain(); return $0 },
            release: { Unmanaged<Sink>.fromOpaque($0!).release() }, copyDescription: nil)
        let stream = withExtendedLifetime(sink) {
            FSEventStreamCreate(nil, { _, info, count, raw, flags, _ in
                guard let info else { return }
                let names = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var batch = Batch()
                for index in 0..<count {
                    let path = String(cString: names[index])
                    if path.hasSuffix(".jsonl") {
                        batch.changed.insert(path)
                        if flags[index] & UInt32(kFSEventStreamEventFlagItemCreated) != 0 { batch.created.insert(path) }
                    } else if path.hasSuffix(".json"), path.contains("/sessions/") {
                        batch.claudeStatus = true
                    }
                }
                if !batch.changed.isEmpty || batch.claudeStatus {
                    Unmanaged<Sink>.fromOpaque(info).takeUnretainedValue().send.yield(batch)
                }
            }, &context, Array(paths) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25, UInt32(kFSEventStreamCreateFlagFileEvents))
        }
        guard let stream else { events = nil; return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            events = nil
            return
        }
        events = stream
    }

    private final class Sink {
        let send: AsyncStream<Batch>.Continuation
        init(_ send: AsyncStream<Batch>.Continuation) { self.send = send }
    }

    // An empty batch requests reconciliation after a missed event or an unavailable stream.
    func reconcile() { send.yield(Batch()) }

    deinit {
        send.finish()
        guard let events else { return }
        FSEventStreamStop(events)
        FSEventStreamInvalidate(events)
        FSEventStreamRelease(events)
    }
}

// FSEvents can defer a modification until close. Codex keeps the file open for
// the entire turn, so use vnode notifications for the small set of active files.
enum LiveTranscript {
    static func writes(to url: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let fd = open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { output.finish(); return }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                close(fd)
                output.finish()
                return
            }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend],
                                                                   queue: .global(qos: .utility))
            source.setEventHandler { output.yield(()) }
            source.setCancelHandler { close(fd) }
            output.onTermination = { _ in source.cancel() }
            source.resume()
            output.yield(()) // Close the gap between the initial scan and registration.
        }
    }
}

// Keep only the cursor and displayed messages. Tool output can be much larger
// than the conversation. Claude's parent links require rebuilding its branch.
struct SubagentTranscript {
    private var inode: ino_t?
    private var offset = 0
    private var modified: timespec?
    private(set) var messages: [(role: String, text: String)] = []

    mutating func update(_ session: LocalSession) throws {
        var title: String?
        guard session.home.client == .codex else {
            messages = try SessionDiscovery.transcriptMessages(session, title: &title)
            return
        }
        let fd = open(session.file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw DesktopFailure("Couldn’t open this transcript.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw DesktopFailure("Couldn’t read this transcript.")
        }
        if inode == info.st_ino, offset == info.st_size,
           modified?.tv_sec == info.st_mtimespec.tv_sec, modified?.tv_nsec == info.st_mtimespec.tv_nsec { return }
        let start = inode == info.st_ino && offset < info.st_size ? offset : 0
        try handle.seek(toOffset: UInt64(start))
        let data = try handle.read(upToCount: Int(info.st_size) - start) ?? Data()
        let end = data.lastIndex(of: 10).map { $0 + 1 } ?? 0
        let complete = data.prefix(end)
        if start == 0 || complete.range(of: Data("thread_rolled_back".utf8)) != nil {
            let snapshot = start == 0 ? complete : Transcript.read(session.file, count: start + end)
            var lines: [Data] = []
            try Transcript.backwards(session, snapshot: snapshot) { line, _ in lines.append(line); return true }
            messages = try SessionDiscovery.transcriptMessages(session, title: &title, lines: lines.reversed())
        } else if end > 0 {
            messages += try SessionDiscovery.transcriptMessages(session, title: &title,
                                                               lines: complete.split(separator: 10), isStart: false)
        }
        inode = info.st_ino
        offset = start + end
        modified = info.st_mtimespec
    }
}

// One read at a time. A long conversation takes a while, and its agent can write again before the read is done, so new
// lines wait for the next one. The pause grows with the read, which keeps a busy agent from using up a processor core.
@MainActor final class SubagentReader: ObservableObject {
    @Published private(set) var transcript: SubagentTranscript?
    @Published private(set) var problem: String?
    private var next: LocalSession?
    private var isReading = false

    func update(_ session: LocalSession) {
        next = session
        guard !isReading else { return }
        isReading = true
        Task { [weak self] in
            while let self, let session = self.next {
                self.next = nil
                let previous = self.transcript, began = ContinuousClock.now
                let read = await Task.detached(priority: .utility) {
                    Result {
                        var changed = previous ?? SubagentTranscript()
                        try changed.update(session)
                        return changed
                    }
                }.value
                switch read {
                case .success(let changed): self.transcript = changed; self.problem = nil
                case .failure(let error): self.problem = error.localizedDescription
                }
                try? await Task.sleep(for: (ContinuousClock.now - began) * 9)
            }
            self?.isReading = false
        }
    }
}
