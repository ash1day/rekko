import AVFoundation
import CoreMedia
import Foundation

// Encodes one segment file: H.264 video and AAC audio into a fragmented
// QuickTime movie. The
// callers (the recorder's stream output, tests) feed it from one serial
// queue, so the first video frame always opens the writing session before any
// audio is appended.
final class SegmentWriter: @unchecked Sendable {
    static let videoKeyframeInterval = 120
    static let audioBitrate = 192_000
    static let audioSampleRate = 48_000
    static let audioChannels = 2
    static let fragmentSeconds = 2.0

    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput.SampleBufferReceiver
    private let audio: AVAssetWriterInput.SampleBufferReceiver
    private var sessionStarted = false
    // Video frames handed to the writer, and those the encoder was not ready
    // for; logged at the end of a segment.
    private(set) var offeredVideoFrames = 0
    private(set) var droppedVideoFrames = 0

    init(
        url: URL,
        dimensions: LockedDimensions,
        bitrate: Int = RecordingSettings.standard.bitrate,
        fragmentSeconds: Double = SegmentWriter.fragmentSeconds
    ) throws {
        // AVAssetWriter raises an uncatchable NSException for a non-positive size.
        guard dimensions.width > 0, dimensions.height > 0 else {
            throw RecorderError.writerSetupFailed("non-positive dimensions \(dimensions.width)x\(dimensions.height)")
        }
        self.url = url
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }

        // A movie file is unreadable until finishWriting writes its header.
        // Fragments put one down every few seconds, so a crash, a force quit or
        // a power cut loses only the last few seconds instead of the whole match.
        // QuickTime rather than mp4: with fragments, finishing an mp4 fails
        // (-16341). Finalizing re-muxes the parts into the .mp4 users get.
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: fragmentSeconds, preferredTimescale: 600)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: dimensions.width,
            AVVideoHeightKey: dimensions.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: Self.videoKeyframeInterval,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.audioSampleRate,
            AVNumberOfChannelsKey: Self.audioChannels,
            AVEncoderBitRateKey: Self.audioBitrate,
        ])
        // Without this, the encoder is "not ready" for most frames of a live
        // source and appendImmediately drops them: 35 of 120 frames at 1080p60.
        // The macOS 27 SDK deprecates it in favour of appendImmediately, which
        // does not do the same; revisit when the minimum system is 27.
        videoInput.expectsMediaDataInRealTime = true
        audioInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw RecorderError.writerSetupFailed("the writer refused an input")
        }
        video = writer.inputReceiver(for: videoInput)
        audio = writer.inputReceiver(for: audioInput)
        try writer.start()
    }

    // Returns false when the encoder was not ready and the frame was dropped,
    // which is what a live source wants. Throws once the writer has failed.
    func appendVideo(_ sampleBuffer: CMSampleBuffer) throws -> Bool {
        if !sessionStarted {
            writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
            sessionStarted = true
        }
        offeredVideoFrames += 1
        let appended = try video.appendImmediately(Self.ready(sampleBuffer))
        if !appended { droppedVideoFrames += 1 }
        return appended
    }

    // Audio that arrives before the first video frame has no session to land in.
    func appendAudio(_ sampleBuffer: CMSampleBuffer) throws -> Bool {
        guard sessionStarted else { return false }
        return try audio.appendImmediately(Self.ready(sampleBuffer))
    }

    // The receiver takes ownership (`sending`) of what it is given. A shallow
    // copy (pixel and audio data are shared, not duplicated) is a buffer no one
    // else holds; the compiler cannot see that through the CoreMedia call, hence
    // the unchecked local.
    private static func ready(_ sampleBuffer: CMSampleBuffer) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent> {
        nonisolated(unsafe) let unshared = try CMSampleBuffer(copying: sampleBuffer)
        return CMReadySampleBuffer(unsafeBuffer: unshared)
    }

    // A segment that never got a frame has nothing to write, and finishing
    // it fails (-11800); it is dropped instead.
    func finish() async throws {
        guard sessionStarted else {
            cancel()
            return
        }
        video.finish()
        audio.finish()
        await writer.finishWriting()
        guard writer.status == .completed else {
            // The whole NSError (with its pointers) goes to the log; the
            // notification gets its description.
            AppLogger.error("finishing \(url.lastPathComponent): status=\(writer.status.rawValue) \(writer.error.map { "\($0)" } ?? "no error")")
            throw RecorderError.writerFinishFailed(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")
        }
    }

    // For a segment that never got going (the stream failed to start): drop
    // the half-made file instead of leaving an empty part behind.
    func cancel() {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: url)
    }
}
