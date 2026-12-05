import CoreGraphics
import Foundation

struct SegmentID: Hashable, Sendable, CustomStringConvertible {
    let raw: Int
    var description: String { "#\(raw)" }
}

// What a running segment reports about itself.
enum SegmentEvent: Sendable, Equatable {
    case streamStopped(byUser: Bool, reason: String)
    case writerFailed(String)
    case stalled
    case windowChanged(WindowChange)
}

enum WindowChange: Sendable, Equatable {
    case moved(CGRect)
    case resized(CGRect)
    case gone

    // nil when nothing changed. `new` is nil when the window no longer exists.
    static func between(_ old: CGRect, _ new: CGRect?) -> WindowChange? {
        guard let new else { return .gone }
        guard new != old else { return nil }
        return new.size == old.size ? .moved(new) : .resized(new)
    }
}

// One segment file being written: a capture stream plus its writer.
@MainActor
protocol Segment: AnyObject {
    var id: SegmentID { get }
    var url: URL { get }
    var dimensions: LockedDimensions { get }
    func stop() async throws
    func move(to frame: CGRect) async throws
}

// A session's segments, handed over for turning into the final recording.
struct FinishedSession: Sendable, Equatable {
    let originalURL: URL
    let parts: [URL]
}

enum FinalizeResult: Sendable, Equatable {
    case saved(URL)
    case failed(String)
    // No part has a frame: the recording stopped before anything was captured.
    case nothingRecorded
}

@MainActor
protocol RecordingBackend: AnyObject {
    // Finds the TFT window and starts writing `url`. Throws
    // WindowDiscoveryError when the window is not there (yet).
    func startSegment(
        id: SegmentID,
        url: URL,
        lockedDimensions: LockedDimensions?,
        report: @escaping @Sendable (SegmentEvent) -> Void
    ) async throws -> any Segment

    func finalize(_ session: FinishedSession) async -> FinalizeResult
}

// What went wrong, kept as data so the menu can word it in the user's language.
enum RecorderProblem: Equatable, Sendable {
    case windowNeverAppeared
    case startFailed(String)
    case writerFailed(String)
    case stalled
    case saveFailed(String)
    case recordingsFolderUnavailable(String)
}

struct RecordingsRoot: Equatable, Sendable {
    let url: URL
    // The folder the user chose, when it could not be used and `url` is the
    // default folder standing in for it.
    var unavailable: URL?
}

struct RecorderStatus: Equatable, Sendable {
    enum Activity: Equatable, Sendable {
        case idle
        case waitingForWindow
        case recording(startedAt: Date, url: URL)
    }

    var activity: Activity = .idle
    var lastError: RecorderProblem?
    var lastRecording: URL?

    var isRecording: Bool {
        if case .recording = activity { return true }
        return false
    }
}

// Owns the recording state machine. Everything that can start, stop or
// disturb a recording arrives as an Event and is handled one at a time, so
// no two of them interleave across an await.
@MainActor
final class RecordingCoordinator {
    enum Event: Sendable {
        case matchBegan
        case matchEnded
        // Periodic; drives the search for the window while one is awaited.
        case tick
        case segment(SegmentID, SegmentEvent)
        case startRequested
        case stopRequested
        case terminate
    }

    // One recording may span several segment files: when the stream dies
    // mid-match, the next segment continues it at the same output size so the
    // parts can be joined without re-encoding.
    private struct Session {
        let startedAt: Date
        let originalURL: URL
        var parts: [URL]
        var dimensions: LockedDimensions?
        // Set when the chosen folder could not be used and the default stands in.
        var unavailableFolder: URL?

        var nextPartURL: URL { RecordingPaths.partURL(for: originalURL, index: parts.count + 1) }
    }

    private enum Phase {
        case idle
        // A recording is wanted but the TFT window has not been found yet.
        // `session` is set when an interrupted recording is to be continued.
        case waitingForWindow(deadline: Date, session: Session)
        case recording(Session, any Segment)
    }

    // The TFT window normally exists long before a match starts; this allows
    // for a client that is still creating it.
    static let windowWait: TimeInterval = 60

    var autoRecord = true
    var onStatusChange: ((RecorderStatus) -> Void)?
    private(set) var status = RecorderStatus() {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }

    private let backend: any RecordingBackend
    private let recordingsRoot: () -> RecordingsRoot
    private let now: () -> Date
    private var phase = Phase.idle {
        didSet {
            switch phase {
            case .idle: status.activity = .idle
            case .waitingForWindow: status.activity = .waitingForWindow
            case .recording(let session, _):
                status.activity = .recording(startedAt: session.startedAt, url: session.originalURL)
            }
        }
    }
    private var terminated = false
    private var queue: [Event] = []
    private var draining: Task<Void, Never>?
    private var nextSegmentID = 1
    private var pendingFinalizations: [Task<Void, Never>] = []

    init(
        backend: any RecordingBackend,
        recordingsRoot: @escaping () -> RecordingsRoot,
        now: @escaping () -> Date = Date.init
    ) {
        self.backend = backend
        self.recordingsRoot = recordingsRoot
        self.now = now
    }

    // Queues an event behind the ones not yet handled. Handling one can await
    // ScreenCaptureKit for a while; whatever arrives meanwhile waits its turn.
    func send(_ event: Event) {
        queue.append(event)
        guard draining == nil else { return }
        draining = Task { [weak self] in await self?.drain() }
    }

    // Returns once every event sent so far has been handled.
    func settle() async {
        while let draining { await draining.value }
    }

    private func drain() async {
        while !queue.isEmpty {
            await handle(queue.removeFirst())
        }
        draining = nil
    }

    func handle(_ event: Event) async {
        guard !terminated else { return }
        switch event {
        case .matchBegan:
            guard autoRecord, case .idle = phase else { return }
            await waitForWindow(continuing: newSession())
        case .matchEnded:
            await finishSession()
        case .tick:
            guard case .waitingForWindow(let deadline, let session) = phase else { return }
            guard now() < deadline else {
                phase = .idle
                status.lastError = .windowNeverAppeared
                finalize(session)
                return
            }
            await startSegment(for: session)
        case .segment(let id, let event):
            guard case .recording(let session, let segment) = phase, segment.id == id else { return }
            await handle(event, session: session, segment: segment)
        case .startRequested:
            guard case .idle = phase else { return }
            await waitForWindow(continuing: newSession())
        case .stopRequested:
            await finishSession()
        case .terminate:
            terminated = true
            await finishSession()
            await finalizations()
        }
    }

    private func handle(_ event: SegmentEvent, session: Session, segment: any Segment) async {
        switch event {
        case .writerFailed(let reason):
            status.lastError = .writerFailed(reason)
            fallthrough
        case .streamStopped(byUser: false, _):
            await stop(segment)
            await waitForWindow(continuing: session)
        case .streamStopped(byUser: true, _):
            // Stopped from the system's screen-sharing control: honour it until
            // the next match.
            await finishSession()
        case .stalled:
            // Not fatal on its own (a minimized window delivers nothing), but
            // a recording that silently stops growing is what the user must hear about.
            status.lastError = .stalled
        case .windowChanged(.moved(let frame)):
            do {
                try await segment.move(to: frame)
            } catch {
                // Typically a move to another display, which a running stream
                // cannot follow. The size is unchanged, so a new segment can
                // still be joined to this one.
                await stop(segment)
                await waitForWindow(continuing: session)
            }
        case .windowChanged(.resized), .windowChanged(.gone):
            // Joining parts without re-encoding needs one size throughout, so a
            // new size (or a recreated window, as a fullscreen toggle does)
            // means a second recording of the same match.
            await finishSession()
            await waitForWindow(continuing: newSession())
        }
    }

    private func newSession() -> Session {
        let startedAt = now()
        let root = recordingsRoot()
        return Session(
            startedAt: startedAt,
            originalURL: RecordingPaths.nextOutputURL(in: root.url, at: startedAt),
            parts: [],
            dimensions: nil,
            unavailableFolder: root.unavailable
        )
    }

    private func waitForWindow(continuing session: Session) async {
        phase = .waitingForWindow(deadline: now().addingTimeInterval(Self.windowWait), session: session)
        await startSegment(for: session)
    }

    // Opens the session's next part. Without the window it keeps waiting; the
    // next tick tries again.
    private func startSegment(for session: Session) async {
        var session = session
        let url = session.nextPartURL
        let id = makeSegmentID()
        // Segments report from capture and writer queues; hop onto the main
        // actor and join the queue like every other event.
        let report: @Sendable (SegmentEvent) -> Void = { [weak self] event in
            Task { @MainActor in self?.send(.segment(id, event)) }
        }
        do {
            let segment = try await backend.startSegment(
                id: id, url: url, lockedDimensions: session.dimensions, report: report
            )
            // A fresh recording clears the last problem; a continued one keeps
            // what interrupted it on show.
            if session.parts.isEmpty {
                status.lastError = session.unavailableFolder.map { .recordingsFolderUnavailable($0.path) }
            }
            session.parts.append(url)
            session.dimensions = session.dimensions ?? segment.dimensions
            phase = .recording(session, segment)
        } catch is WindowDiscoveryError {
        } catch {
            finalize(session)
            if !session.parts.isEmpty {
                // The recording cannot go on where it was (its drive went away,
                // say). Keep what it has and start a new one, which picks the
                // folder afresh; if that fails too, stop below.
                await waitForWindow(continuing: newSession())
                return
            }
            phase = .idle
            status.lastError = .startFailed(error.localizedDescription)
        }
    }

    private func stop(_ segment: any Segment) async {
        do {
            try await segment.stop()
        } catch {
            status.lastError = .saveFailed(error.localizedDescription)
        }
    }

    private func finishSession() async {
        switch phase {
        case .idle:
            return
        case .waitingForWindow(_, let session):
            phase = .idle
            finalize(session)
        case .recording(let session, let segment):
            phase = .idle
            await stop(segment)
            finalize(session)
        }
    }

    // Finalizing runs off the event queue: a long concat must not delay the
    // next match.
    private func finalize(_ session: Session) {
        guard !session.parts.isEmpty else { return }
        let finished = FinishedSession(originalURL: session.originalURL, parts: session.parts)
        let backend = backend
        pendingFinalizations.append(Task { @MainActor [weak self] in
            let result = await backend.finalize(finished)
            self?.finalized(result)
        })
    }

    private func finalized(_ result: FinalizeResult) {
        switch result {
        case .saved(let url): status.lastRecording = url
        case .failed(let message): status.lastError = .saveFailed(message)
        case .nothingRecorded: break
        }
    }

    // Waits for the sessions handed to finalize so far.
    func finalizations() async {
        while !pendingFinalizations.isEmpty {
            await pendingFinalizations.removeFirst().value
        }
    }

    private func makeSegmentID() -> SegmentID {
        defer { nextSegmentID += 1 }
        return SegmentID(raw: nextSegmentID)
    }
}
