import CoreGraphics
import Foundation
import Testing
@testable import TFTRecorder

@MainActor
final class FakeSegment: Segment {
    let id: SegmentID
    let url: URL
    let dimensions: LockedDimensions
    let report: @Sendable (SegmentEvent) -> Void
    var stopped = false
    var stopError: Error?
    var moves: [CGRect] = []
    var moveError: Error?

    init(id: SegmentID, url: URL, dimensions: LockedDimensions, report: @escaping @Sendable (SegmentEvent) -> Void) {
        self.id = id
        self.url = url
        self.dimensions = dimensions
        self.report = report
    }

    func stop() async throws {
        stopped = true
        if let stopError { throw stopError }
    }

    func move(to frame: CGRect) async throws {
        if let moveError { throw moveError }
        moves.append(frame)
    }
}

// Like the real errors: what the user should read is errorDescription.
struct FakeError: LocalizedError {
    let errorDescription: String?
    init(description: String) { errorDescription = description }
}

@MainActor
final class FakeBackend: RecordingBackend {
    var windowAvailable = true
    var startError: Error?
    // Starting a segment under this folder fails, as on a drive that went away.
    var failingFolder: URL?
    var nativeDimensions = LockedDimensions(width: 1920, height: 1080)
    private(set) var segments: [FakeSegment] = []
    private(set) var lockedDimensionsRequested: [LockedDimensions?] = []
    private(set) var finalized: [FinishedSession] = []
    var finalizeResult: ((FinishedSession) -> FinalizeResult)?
    // Lets a test hold startSegment at its await, as a slow ScreenCaptureKit would.
    var beforeStart: (() async -> Void)?

    var current: FakeSegment? { segments.last }

    func startSegment(
        id: SegmentID, url: URL, lockedDimensions: LockedDimensions?,
        report: @escaping @Sendable (SegmentEvent) -> Void
    ) async throws -> any Segment {
        await beforeStart?()
        guard windowAvailable else { throw WindowDiscoveryError.noMatchingWindow(query: "tft") }
        if let startError { throw startError }
        if let failingFolder, url.path.hasPrefix(failingFolder.path + "/") {
            throw FakeError(description: "no such folder")
        }
        lockedDimensionsRequested.append(lockedDimensions)
        let segment = FakeSegment(id: id, url: url, dimensions: lockedDimensions ?? nativeDimensions, report: report)
        segments.append(segment)
        return segment
    }

    func finalize(_ session: FinishedSession) async -> FinalizeResult {
        finalized.append(session)
        return finalizeResult?(session) ?? .saved(session.originalURL)
    }
}

@MainActor
final class Harness {
    let backend = FakeBackend()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var root = RecordingsRoot(url: URL(fileURLWithPath: "/rec"))
    lazy var coordinator = RecordingCoordinator(
        backend: backend,
        recordingsRoot: { [unowned self] in self.root },
        now: { [unowned self] in self.clock }
    )

    // Where the session started at the current clock writes part `index`.
    func partURL(_ index: Int, startedAt: Date? = nil) -> URL {
        let original = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/rec"), at: startedAt ?? clock)
        return RecordingPaths.partURL(for: original, index: index)
    }
}

@MainActor
struct RecordingCoordinatorTests {
    @Test("a match beginning starts a recording")
    func matchBeginningStartsARecording() async {
        let h = Harness()

        await h.coordinator.handle(.matchBegan)

        #expect(h.coordinator.status.isRecording)
        #expect(h.backend.segments.count == 1)
    }

    @Test("a match ending stops the segment and hands the session to finalize")
    func matchEndingFinalizesTheSession() async {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)

        await h.coordinator.handle(.matchEnded)
        await h.coordinator.finalizations()

        #expect(h.coordinator.status.activity == .idle)
        #expect(h.backend.current?.stopped == true)
        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1)]])
    }

    @Test("a match whose window is not up yet is recorded once the window appears")
    func waitsForTheWindow() async {
        let h = Harness()
        h.backend.windowAvailable = false
        await h.coordinator.handle(.matchBegan)
        #expect(h.coordinator.status.activity == .waitingForWindow)

        h.backend.windowAvailable = true
        await h.coordinator.handle(.tick)

        #expect(h.coordinator.status.isRecording)
        #expect(h.coordinator.status.lastError == nil)
    }

    @Test("a match that ends before its window appears is not recorded")
    func stopsWaitingWhenTheMatchEnds() async {
        let h = Harness()
        h.backend.windowAvailable = false
        await h.coordinator.handle(.matchBegan)

        await h.coordinator.handle(.matchEnded)
        h.backend.windowAvailable = true
        await h.coordinator.handle(.tick)

        #expect(h.coordinator.status.activity == .idle)
        #expect(h.backend.segments.isEmpty)
        #expect(h.coordinator.status.lastError == nil)
    }

    @Test("waiting for a window that never appears gives up with an error")
    func givesUpOnAWindowThatNeverAppears() async {
        let h = Harness()
        h.backend.windowAvailable = false
        await h.coordinator.handle(.matchBegan)

        h.clock += RecordingCoordinator.windowWait + 1
        await h.coordinator.handle(.tick)

        #expect(h.coordinator.status.activity == .idle)
        #expect(h.coordinator.status.lastError != nil)
    }

    @Test("a recording that fails to start reports why and stops trying")
    func reportsAFailedStart() async {
        let h = Harness()
        h.backend.startError = FakeError(description: "disk full")

        await h.coordinator.handle(.matchBegan)

        #expect(h.coordinator.status.activity == .idle)
        #expect(h.coordinator.status.lastError == .startFailed("disk full"))
    }

    @Test("a stream the system stops continues the session in a new segment of the same size")
    func continuesAfterTheSystemStopsTheStream() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)

        await h.coordinator.handle(.segment(first.id, .streamStopped(byUser: false, reason: "-3821")))

        #expect(first.stopped)
        #expect(h.backend.current?.url == h.partURL(2))
        #expect(h.backend.lockedDimensionsRequested.last == first.dimensions)
        #expect(h.coordinator.status.isRecording)
        await h.coordinator.handle(.matchEnded)
        await h.coordinator.finalizations()
        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1), h.partURL(2)]])
    }

    @Test("a stream the user stops ends the recording instead of continuing it")
    func endsWhenTheUserStopsTheStream() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)

        await h.coordinator.handle(.segment(first.id, .streamStopped(byUser: true, reason: "-3817")))
        await h.coordinator.finalizations()

        #expect(h.backend.segments.count == 1)
        #expect(h.coordinator.status.activity == .idle)
        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1)]])
    }

    @Test("a writer that fails mid-match is reported and the recording continues in a new segment")
    func continuesAfterTheWriterFails() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)

        await h.coordinator.handle(.segment(first.id, .writerFailed("disk full")))

        #expect(h.coordinator.status.lastError == .writerFailed("disk full"))
        #expect(h.backend.current?.url == h.partURL(2))
        #expect(h.coordinator.status.isRecording)
    }

    @Test("a recording that cannot continue is saved, and a new one starts in the folder now in use")
    func startsOverWhenTheRecordingCannotContinue() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        // The drive holding the recording goes away; the default folder stands in.
        let chosen = URL(fileURLWithPath: "/rec")
        h.backend.failingFolder = chosen
        h.root = RecordingsRoot(url: URL(fileURLWithPath: "/default"), unavailable: chosen)

        await h.coordinator.handle(.segment(first.id, .writerFailed("drive gone")))
        await h.coordinator.finalizations()

        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1)]])
        #expect(h.coordinator.status.isRecording)
        #expect(h.backend.current?.url.path.hasPrefix("/default/") == true)
    }

    @Test("a recording that can neither continue nor start over stops and says why")
    func stopsWhenNoRecordingCanStart() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        h.backend.startError = FakeError(description: "disk full")

        await h.coordinator.handle(.segment(first.id, .writerFailed("disk full")))
        await h.coordinator.finalizations()

        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1)]])
        #expect(h.coordinator.status.activity == .idle)
        #expect(h.coordinator.status.lastError == .startFailed("disk full"))
    }

    @Test("a recording that captured nothing ends without a failure to report")
    func nothingRecordedIsNotAFailure() async {
        let h = Harness()
        h.backend.finalizeResult = { _ in .nothingRecorded }
        await h.coordinator.handle(.matchBegan)

        await h.coordinator.handle(.matchEnded)
        await h.coordinator.finalizations()

        #expect(h.coordinator.status.lastError == nil)
        #expect(h.coordinator.status.lastRecording == nil)
    }

    @Test("a segment that stops receiving frames is reported while it keeps recording")
    func reportsAStalledSegment() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)

        await h.coordinator.handle(.segment(first.id, .stalled))

        #expect(h.coordinator.status.lastError == .stalled)
        #expect(h.coordinator.status.isRecording)
    }

    @Test("a window that only moves is followed without splitting the recording")
    func followsAMovedWindow() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        let moved = CGRect(x: 100, y: 50, width: 1920, height: 1112)

        await h.coordinator.handle(.segment(first.id, .windowChanged(.moved(moved))))

        #expect(first.moves == [moved])
        #expect(h.backend.segments.count == 1)
        #expect(h.coordinator.status.isRecording)
    }

    @Test("a resized window ends the recording and starts a new one at the new size")
    func splitsOnAResizedWindow() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        let firstStart = h.clock
        h.clock += 600

        await h.coordinator.handle(.segment(first.id, .windowChanged(.resized(CGRect(x: 0, y: 0, width: 1280, height: 752)))))
        await h.coordinator.finalizations()

        #expect(h.backend.finalized.map(\.parts) == [[h.partURL(1, startedAt: firstStart)]])
        #expect(h.backend.current?.url == h.partURL(1))
        #expect(h.backend.lockedDimensionsRequested.last == .some(nil))
        #expect(h.coordinator.status.isRecording)
    }

    @Test("a move the segment cannot follow continues the recording in a new segment")
    func continuesWhenAMoveCannotBeFollowed() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        first.moveError = FakeError(description: "window left the display")

        await h.coordinator.handle(.segment(first.id, .windowChanged(.moved(CGRect(x: 3000, y: 0, width: 1920, height: 1112)))))

        #expect(first.stopped)
        #expect(h.backend.current?.url == h.partURL(2))
    }

    @Test("the menu starts and stops a recording even with auto record off")
    func startsAndStopsFromTheMenu() async {
        let h = Harness()
        h.coordinator.autoRecord = false

        await h.coordinator.handle(.startRequested)
        #expect(h.coordinator.status.isRecording)

        await h.coordinator.handle(.stopRequested)
        await h.coordinator.finalizations()
        #expect(h.coordinator.status.activity == .idle)
        #expect(h.backend.finalized.count == 1)
    }

    @Test("quitting mid-match finishes the recording before the app goes away, and nothing starts after")
    func finishesTheRecordingOnQuit() async {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)

        await h.coordinator.handle(.terminate)
        #expect(h.backend.finalized.count == 1)

        await h.coordinator.handle(.matchBegan)
        #expect(h.backend.segments.count == 1)
    }

    @Test("a match that ends while its recording is starting is finished, not left running")
    func handlesEventsOneAtATime() async {
        let h = Harness()
        h.backend.beforeStart = { await Task.yield() }

        h.coordinator.send(.matchBegan)
        h.coordinator.send(.matchEnded)
        await h.coordinator.settle()
        await h.coordinator.finalizations()

        #expect(h.coordinator.status.activity == .idle)
        #expect(h.backend.finalized.count == 1)
    }

    @Test("what a segment reports from its own threads reaches the coordinator")
    func segmentReportsReachTheCoordinator() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)

        first.report(.streamStopped(byUser: false, reason: "-3821"))
        try await Task.sleep(for: .milliseconds(50))
        await h.coordinator.settle()

        #expect(h.backend.current?.url == h.partURL(2))
    }

    @Test("with auto record off a match is not recorded")
    func autoRecordOffIgnoresMatches() async {
        let h = Harness()
        h.coordinator.autoRecord = false

        await h.coordinator.handle(.matchBegan)

        #expect(h.backend.segments.isEmpty)
    }

    @Test("a late report from a segment that was already replaced is ignored")
    func ignoresReportsFromReplacedSegments() async throws {
        let h = Harness()
        await h.coordinator.handle(.matchBegan)
        let first = try #require(h.backend.current)
        await h.coordinator.handle(.segment(first.id, .streamStopped(byUser: false, reason: "-3821")))

        await h.coordinator.handle(.segment(first.id, .streamStopped(byUser: true, reason: "late")))

        #expect(h.coordinator.status.isRecording)
        #expect(h.backend.segments.count == 2)
    }

    @Test("recording into the fallback folder says the chosen folder could not be used")
    func reportsAnUnavailableRecordingsFolder() async {
        let h = Harness()
        let chosen = URL(fileURLWithPath: "/Volumes/Crucial X9/movies/tft")
        h.root = RecordingsRoot(url: URL(fileURLWithPath: "/rec"), unavailable: chosen)

        await h.coordinator.handle(.matchBegan)

        #expect(h.coordinator.status.isRecording)
        #expect(h.coordinator.status.lastError == .recordingsFolderUnavailable(chosen.path))
    }
}
