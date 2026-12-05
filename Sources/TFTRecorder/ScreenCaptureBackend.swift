import CoreGraphics
import Foundation
import ScreenCaptureKit

// The real RecordingBackend: ScreenCaptureKit and AVFoundation behind the
// coordinator's protocols.
@MainActor
final class ScreenCaptureBackend: RecordingBackend {
    func startSegment(
        id: SegmentID,
        url: URL,
        lockedDimensions: LockedDimensions?,
        report: @escaping @Sendable (SegmentEvent) -> Void
    ) async throws -> any Segment {
        let target = try await WindowDiscovery.findTFTTarget()
        let recorder = Recorder(target: target, outputURL: url, lockedDimensions: lockedDimensions)
        recorder.onEvent = report
        try await recorder.start()
        guard let dimensions = recorder.capturedDimensions else {
            try? await recorder.stop()
            throw RecorderError.writerSetupFailed("the recorder started without an output size")
        }
        AppLogger.info(
            "segment \(id) started: \(url.lastPathComponent) \(dimensions) window=\(target.window.windowID) "
                + "frame=\(DiagnosticsFormatter.formatRect(target.window.frame)) display=\(target.display.displayID)"
        )
        return RecorderSegment(
            id: id, url: url, dimensions: dimensions, recorder: recorder, window: target.window, report: report
        )
    }

    func finalize(_ session: FinishedSession) async -> FinalizeResult {
        let result = await SessionFinalizer.finalize(session)
        switch result {
        case .saved(let url): AppLogger.info("recording saved: \(url.path) (\(session.parts.count) part(s))")
        case .failed(let reason): AppLogger.error("recording not saved: \(reason)")
        case .nothingRecorded: AppLogger.info("nothing recorded for \(session.originalURL.lastPathComponent)")
        }
        return result
    }
}

@MainActor
final class RecorderSegment: Segment {
    // How often the window is checked for a move, a resize or a recreation
    // (TFT replaces its window when switching to and from fullscreen).
    private static let windowCheckInterval: Duration = .seconds(5)

    let id: SegmentID
    let url: URL
    let dimensions: LockedDimensions
    private let recorder: Recorder
    private let windowID: CGWindowID
    private var windowFrame: CGRect
    private var watcher: Task<Void, Never>?

    init(
        id: SegmentID, url: URL, dimensions: LockedDimensions, recorder: Recorder, window: SCWindow,
        report: @escaping @Sendable (SegmentEvent) -> Void
    ) {
        self.id = id
        self.url = url
        self.dimensions = dimensions
        self.recorder = recorder
        self.windowID = window.windowID
        self.windowFrame = window.frame
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.windowCheckInterval)
                guard let self, !Task.isCancelled else { return }
                guard await self.checkWindow(report: report) else { return }
            }
        }
    }

    func stop() async throws {
        watcher?.cancel()
        try await recorder.stop()
    }

    // A running stream is tied to one display; a move onto another throws.
    func move(to frame: CGRect) async throws {
        let displays = try await WindowDiscovery.shareableContent().displays
        guard let index = CaptureGeometry.displayIndex(for: frame, among: displays.map(\.frame)),
              displays[index].displayID == recorder.displayID
        else { throw RecorderError.windowLeftDisplay }
        try await recorder.move(to: frame)
        AppLogger.info("segment \(id) follows the window to \(DiagnosticsFormatter.formatRect(frame))")
    }

    // Reports a change of the window. Returns false once there is nothing
    // left to watch (the window is gone or no longer this size).
    private func checkWindow(report: @Sendable (SegmentEvent) -> Void) async -> Bool {
        guard let content = try? await WindowDiscovery.shareableContent() else { return true }
        let current = content.windows.first { $0.windowID == windowID }?.frame
        guard let change = WindowChange.between(windowFrame, current) else { return true }
        AppLogger.info("window \(windowID): \(change)")
        report(.windowChanged(change))
        guard case .moved(let frame) = change else { return false }
        windowFrame = frame
        return true
    }
}
