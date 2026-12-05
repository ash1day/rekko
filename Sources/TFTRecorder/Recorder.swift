import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit
import os

enum RecorderError: Error, CustomStringConvertible {
    case writerSetupFailed(String)
    case writerFinishFailed(String)
    case streamAborted(String)

    var description: String {
        switch self {
        case .writerSetupFailed(let msg): return "AVAssetWriter setup failed: \(msg)"
        case .writerFinishFailed(let msg): return "AVAssetWriter finish failed: \(msg)"
        case .streamAborted(let msg): return "SCStream aborted: \(msg)"
        }
    }
}

// Output pixel dimensions (even, positive). Shared across segments of the same
// recording session so Concatenator's passthrough export can join them without
// a codec-mismatch error.
struct LockedDimensions: Equatable, Sendable {
    let width: Int
    let height: Int
}

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    // Empirically measured on macOS Tahoe — 28pt left a sliver, 32pt is clean.
    // The standalone TFT client's window is 1920×1112 pt for a 1920×1080 game,
    // so the same 32 pt applies. Re-measure if the window chrome changes.
    private static let titleBarHeightPoints: CGFloat = 32

    private static let targetFrameRate: Int32 = 60

    private let outputURL: URL
    private let target: CaptureTarget
    private let lockedDimensions: LockedDimensions?

    // Callback fired when SCStream posts didStopWithError. The view model wires this to
    // surface the failure to the user and drive cleanup; without it, stream aborts are invisible.
    var onStreamError: (@Sendable (Error) -> Void)?

    // Populated once start() succeeds so callers can lock subsequent segments to the
    // same output dimensions. Needed for passthrough concat across session parts.
    private(set) var capturedDimensions: LockedDimensions?

    // Monotonically updated to the most recent video sample PTS. Read at stream-failure
    // time to tell how close to live the stream was when the system killed it.
    private let ptsState = OSAllocatedUnfairLock<CMTime>(initialState: .invalid)
    var lastVideoPTS: CMTime { ptsState.withLock { $0 } }

    private var stream: SCStream?
    private var writer: SegmentWriter?
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    // Video and audio arrive on this one queue, so the first video frame opens
    // the writer's session before any audio sample can be appended.
    private let sampleQueue = DispatchQueue(label: "tft.recorder.samples")

    init(target: CaptureTarget, outputURL: URL, lockedDimensions: LockedDimensions? = nil) {
        self.target = target
        self.outputURL = outputURL
        self.lockedDimensions = lockedDimensions
    }

    func start() async throws {
        let display = target.display

        // Crop to the TFT window's content area, excluding the macOS title bar.
        // SCWindow.frame is the whole window frame in points (top-left origin); shifting
        // the origin down by the title bar height and shrinking the height by the same
        // removes the title bar from the capture.
        var sourceRect = target.window.frame
        sourceRect.origin.y += Self.titleBarHeightPoints
        sourceRect.size.height = max(2, sourceRect.size.height - Self.titleBarHeightPoints)

        let dims: LockedDimensions
        if let locked = lockedDimensions {
            // Restart path: force the same output dimensions as the first segment so the
            // session's parts can later be passthrough-concatenated. SCStream will scale
            // the (possibly differently-sized) source into these pixels.
            dims = locked
        } else {
            // Compute output pixel size at the display's actual backing scale so we record at
            // native resolution. Hardcoding ×2 makes the result blurry on non-2x displays or
            // wastes pixels on higher-density ones.
            let scaleFactor = backingScaleFactor(for: display)
            var width = Int((sourceRect.width * scaleFactor).rounded())
            var height = Int((sourceRect.height * scaleFactor).rounded())
            width &= ~1
            height &= ~1
            dims = LockedDimensions(width: width, height: height)
        }

        let width = dims.width
        let height = dims.height
        writer = try SegmentWriter(url: outputURL, dimensions: dims)
        self.capturedDimensions = dims

        // Display capture filtered to only show TFT's windows.
        // Window-only capture (SCContentFilter(desktopIndependentWindow:)) stalls when the
        // window lives in a fullscreen Space — frames stop after a fraction of a second.
        // Display+app filter keeps frames flowing regardless of Space.
        //
        // Audio scope follows the same filter: capturesAudio=true picks up only the
        // filter's included applications, so the recording carries TFT's sound
        // and nothing else — no Discord, no Spotify, no system alerts. If a mic or
        // system-wide audio is ever needed, add an AVCaptureDevice input separately
        // rather than widening this filter (which would also start recording the
        // other apps' windows).
        let filter = SCContentFilter(
            display: display,
            including: [target.application],
            exceptingWindows: []
        )

        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: Self.targetFrameRate)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = true
        config.sampleRate = SegmentWriter.audioSampleRate
        config.channelCount = SegmentWriter.audioChannels
        config.queueDepth = 6

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        self.stream = stream

        try await stream.startCapture()
    }

    func stop() async throws {
        let alreadyStopped = stopped.withLock { s -> Bool in
            defer { s = true }
            return s
        }
        if alreadyStopped { return }

        if let stream {
            do {
                try await stream.stopCapture()
            } catch {
                // Expected when the stream already aborted itself (didStopWithError path).
                // Keep going so we still finalize the writer with whatever we have.
                AppLogger.info("stopCapture threw (likely already stopped): \(error.localizedDescription)")
            }
        }

        // Let samples already queued land before the inputs are finished.
        sampleQueue.sync {}
        try await writer?.finish()
    }

    private func backingScaleFactor(for display: SCDisplay) -> CGFloat {
        let displayID = display.displayID
        let screen = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }
        return screen?.backingScaleFactor ?? 2.0
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .screen:
            handleVideo(sampleBuffer)
        case .audio:
            handleAudio(sampleBuffer)
        default:
            break
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        // Check the SCFrameStatus attachment — only .complete frames have usable pixel data.
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let info = attachments.first,
            let rawStatus = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus),
            status == .complete
        else {
            return
        }

        let pts = sampleBuffer.presentationTimeStamp
        ptsState.withLock { $0 = pts }
        _ = try? writer?.appendVideo(sampleBuffer)
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        _ = try? writer?.appendAudio(sampleBuffer)
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        AppLogger.error("stream stopped with error: \(error.localizedDescription)")
        onStreamError?(error)
    }
}
