import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit
import os

enum RecorderError: Error, LocalizedError {
    case writerSetupFailed(String)
    case writerFinishFailed(String)
    case windowLeftDisplay

    var errorDescription: String? {
        switch self {
        case .writerSetupFailed(let detail): return "could not set up the video writer: \(detail)"
        case .writerFinishFailed(let detail): return "could not finish the video file: \(detail)"
        case .windowLeftDisplay: return "the TFT window moved to another display"
        }
    }
}

// Output pixel dimensions (even, positive). Shared across segments of the same
// recording session so the parts can be joined without re-encoding.
struct LockedDimensions: Equatable, Sendable, CustomStringConvertible {
    let width: Int
    let height: Int

    var description: String { "\(width)x\(height)" }
}

// Captures the TFT window into one segment file: an SCStream feeding a
// SegmentWriter. Reports what goes wrong through `onEvent`.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private static let targetFrameRate: Int32 = 60
    // A match never goes this long without a new frame; a stream that does
    // has died without telling us.
    private static let stallSeconds: UInt64 = 20

    private let outputURL: URL
    private let target: CaptureTarget
    private let lockedDimensions: LockedDimensions?
    private let settings: RecordingSettings

    // Set before start(). Called from the capture queue.
    var onEvent: (@Sendable (SegmentEvent) -> Void)?

    private(set) var capturedDimensions: LockedDimensions?
    var displayID: CGDirectDisplayID { target.display.displayID }

    // The latest video sample's time, for the log when the stream dies.
    private let ptsState = OSAllocatedUnfairLock<CMTime>(initialState: .invalid)
    var lastVideoPTS: CMTime { ptsState.withLock { $0 } }

    private var stream: SCStream?
    private var configuration: SCStreamConfiguration?
    private var writer: SegmentWriter?
    private let stopTask = OSAllocatedUnfairLock<Task<Void, Error>?>(initialState: nil)

    // Video and audio arrive on this one queue, so the first video frame opens
    // the writer's session before any audio sample can be appended. The state
    // below is only touched on it.
    private let sampleQueue = DispatchQueue(label: "tft.recorder.samples")
    private var writerFailed = false
    private var lastFrameUptime = DispatchTime.now().uptimeNanoseconds
    private var stallReported = false
    private var watchdog: DispatchSourceTimer?

    init(
        target: CaptureTarget,
        outputURL: URL,
        lockedDimensions: LockedDimensions? = nil,
        settings: RecordingSettings = .load()
    ) {
        self.target = target
        self.outputURL = outputURL
        self.lockedDimensions = lockedDimensions
        self.settings = settings
    }

    func start() async throws {
        let display = target.display
        let sourceRect = CaptureGeometry.sourceRect(window: target.window.frame, display: display.frame)

        // Display capture filtered to TFT's windows. A window-only filter stalls
        // when the window is in a fullscreen Space. Audio follows the same
        // filter: only TFT's sound, no Discord, music or system alerts.
        let filter = SCContentFilter(display: display, including: [target.application], exceptingWindows: [])

        // A continued segment keeps the first one's size so the parts can be
        // joined; SCStream scales the window into it.
        let dims = lockedDimensions ?? CaptureGeometry.outputSize(
            sourceRect: sourceRect, scale: CGFloat(filter.pointPixelScale), maxHeight: settings.maxHeight
        )
        let writer = try SegmentWriter(url: outputURL, dimensions: dims, bitrate: settings.bitrate)

        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = dims.width
        config.height = dims.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: Self.targetFrameRate)
        // The H.264 encoder's native input, so frames need no conversion first.
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = false
        config.capturesAudio = true
        config.sampleRate = SegmentWriter.audioSampleRate
        config.channelCount = SegmentWriter.audioChannels
        config.queueDepth = 6

        do {
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            self.writer = writer
            try await stream.startCapture()
            self.stream = stream
        } catch {
            writer.cancel()
            throw error
        }
        configuration = config
        capturedDimensions = dims
        startWatchdog()
    }

    // Follows the window to `windowFrame` on the same display without
    // restarting the stream.
    func move(to windowFrame: CGRect) async throws {
        guard let stream, let configuration else { return }
        configuration.sourceRect = CaptureGeometry.sourceRect(window: windowFrame, display: target.display.frame)
        try await stream.updateConfiguration(configuration)
    }

    // Safe to call more than once: later calls wait for the first to finish.
    func stop() async throws {
        let task = stopTask.withLock { task -> Task<Void, Error> in
            if let task { return task }
            let new = Task { try await self.performStop() }
            task = new
            return new
        }
        try await task.value
    }

    private func performStop() async throws {
        if let stream {
            do {
                try await stream.stopCapture()
            } catch {
                // Expected when the stream already died on its own.
                AppLogger.info("stopCapture: \(error.localizedDescription)")
            }
        }
        // Let samples already queued land before the inputs are finished.
        let frames = sampleQueue.sync {
            watchdog?.cancel()
            watchdog = nil
            return writer.map { ($0.offeredVideoFrames, $0.droppedVideoFrames) }
        }
        if let (offered, dropped) = frames {
            AppLogger.info("\(outputURL.lastPathComponent): \(offered) frames, \(dropped) dropped")
        }
        try await writer?.finish()
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: sampleQueue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in self?.checkForStall() }
        sampleQueue.sync {
            lastFrameUptime = DispatchTime.now().uptimeNanoseconds
            watchdog = timer
        }
        timer.resume()
    }

    private func checkForStall() {
        let silent = (DispatchTime.now().uptimeNanoseconds - lastFrameUptime) / 1_000_000_000
        guard silent >= Self.stallSeconds, !stallReported else { return }
        stallReported = true
        AppLogger.error("no frame for \(silent)s from \(outputURL.lastPathComponent)")
        onEvent?(.stalled)
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        switch type {
        case .screen: handleVideo(sampleBuffer)
        case .audio: append { try $0.appendAudio(sampleBuffer) }
        default: break
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        lastFrameUptime = DispatchTime.now().uptimeNanoseconds
        stallReported = false
        // Only .complete frames carry an image; .idle ones just say nothing changed.
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            SCFrameStatus(rawValue: rawStatus) == .complete
        else { return }

        let pts = sampleBuffer.presentationTimeStamp
        ptsState.withLock { $0 = pts }
        append { try $0.appendVideo(sampleBuffer) }
    }

    // A false return (encoder busy, sample dropped) is normal for a live
    // source; a throw means the file is broken from here on.
    private func append(_ body: (SegmentWriter) throws -> Bool) {
        guard let writer, !writerFailed else { return }
        do {
            _ = try body(writer)
        } catch {
            writerFailed = true
            AppLogger.error("writing \(outputURL.lastPathComponent) failed: \(error)")
            onEvent?(.writerFailed(error.localizedDescription))
        }
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let snapshot = Diagnostics.snapshot(error: error, lastVideoPTS: lastVideoPTS)
        AppLogger.error("stream for \(outputURL.lastPathComponent) stopped:\n\(snapshot)")
        onEvent?(StreamStop.event(for: error))
    }
}
