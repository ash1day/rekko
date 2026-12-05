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

    // Encoding parameters — tuned empirically on TFT gameplay. Raising bitrate noticeably
    // improved perceived sharpness at 1080p60; don't drop below ~12 Mbps without re-testing.
    private static let videoBitrate = 16_000_000
    private static let audioBitrate = 192_000
    private static let audioSampleRate = 48_000
    private static let videoKeyframeInterval = 120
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
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?

    private struct State {
        var sessionStarted = false
        var stopped = false
    }
    private let state = OSAllocatedUnfairLock<State>(initialState: State())

    private let videoQueue = DispatchQueue(label: "tft.recorder.video")
    private let audioQueue = DispatchQueue(label: "tft.recorder.audio")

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

        // Defense in depth: AVAssetWriter throws an uncatchable NSException if the
        // video settings dictionary specifies a non-positive width or height. Even
        // though WindowDiscovery now filters out stub windows, a window that shrinks
        // mid-launch could still slip through, so reject impossible dimensions here
        // with a real Swift error before reaching AVFoundation.
        guard dims.width > 0, dims.height > 0 else {
            throw RecorderError.writerSetupFailed("non-positive capture dimensions \(dims.width)x\(dims.height) from window frame \(target.window.frame)")
        }

        self.capturedDimensions = dims
        let width = dims.width
        let height = dims.height

        try setupWriter(width: width, height: height)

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
        config.sampleRate = Self.audioSampleRate
        config.channelCount = 2
        config.queueDepth = 6

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        self.stream = stream

        try await stream.startCapture()
    }

    func stop() async throws {
        let alreadyStopped = state.withLock { s -> Bool in
            if s.stopped { return true }
            s.stopped = true
            return false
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

        // Drain in-flight sample buffers before we mark the writer inputs finished.
        // Without this, a sample still queued on videoQueue/audioQueue can hit
        // AVAssetWriterInput.append AFTER markAsFinished, which is a precondition
        // failure on an input in the .completed state.
        videoQueue.sync {}
        audioQueue.sync {}

        videoInput?.markAsFinished()
        audioInput?.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            guard let writer else {
                cont.resume()
                return
            }
            writer.finishWriting {
                cont.resume()
            }
        }

        // .completed is the only happy terminal state. .failed / .cancelled / .unknown all
        // mean we produced an unusable or truncated file.
        if let writer, writer.status != .completed {
            let nsErr = writer.error as NSError?
            let detail = "status=\(writer.status.rawValue) \(writer.error?.localizedDescription ?? "unknown") | code=\(nsErr?.code ?? -1) domain=\(nsErr?.domain ?? "?")"
            throw RecorderError.writerFinishFailed(detail)
        }
    }

    private func backingScaleFactor(for display: SCDisplay) -> CGFloat {
        let displayID = display.displayID
        let screen = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }
        return screen?.backingScaleFactor ?? 2.0
    }

    private func setupWriter(width: Int, height: Int) throws {
        let parentDir = outputURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } catch {
            throw RecorderError.writerSetupFailed("create parent dir \(parentDir.path): \(error.localizedDescription)")
        }

        // Only remove if it exists — ignore-no-such-file, but surface permission/locked errors.
        if FileManager.default.fileExists(atPath: outputURL.path) {
            do {
                try FileManager.default.removeItem(at: outputURL)
            } catch {
                throw RecorderError.writerSetupFailed("remove existing file \(outputURL.path): \(error.localizedDescription)")
            }
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw RecorderError.writerSetupFailed(error.localizedDescription)
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitrate,
                AVVideoMaxKeyFrameIntervalKey: Self.videoKeyframeInterval,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.audioSampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: Self.audioBitrate,
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput) else {
            throw RecorderError.writerSetupFailed("cannot add video input")
        }
        writer.add(videoInput)
        guard writer.canAdd(audioInput) else {
            throw RecorderError.writerSetupFailed("cannot add audio input")
        }
        writer.add(audioInput)

        guard writer.startWriting() else {
            throw RecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "startWriting returned false")
        }

        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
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

        let shouldStartSession = state.withLock { s -> Bool in
            if s.sessionStarted { return false }
            s.sessionStarted = true
            return true
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        ptsState.withLock { $0 = pts }
        if shouldStartSession {
            writer?.startSession(atSourceTime: pts)
        }

        guard let videoInput, videoInput.isReadyForMoreMediaData else { return }
        videoInput.append(sampleBuffer)
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        let started = state.withLock { $0.sessionStarted }
        guard started else { return }
        guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        AppLogger.error("stream stopped with error: \(error.localizedDescription)")
        onStreamError?(error)
    }
}
