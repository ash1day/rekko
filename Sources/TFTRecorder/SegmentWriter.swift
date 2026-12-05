import AVFoundation
import CoreMedia
import Foundation

// Encodes one segment file: H.264 video and AAC audio into an mp4. The
// callers (the recorder's stream output, tests) feed it from one serial
// queue, so the first video frame always opens the writing session before any
// audio is appended.
final class SegmentWriter: @unchecked Sendable {
    // Tuned on TFT gameplay: raising the bitrate noticeably sharpened 1080p60;
    // don't drop below ~12 Mbps without re-testing.
    static let videoBitrate = 16_000_000
    static let videoKeyframeInterval = 120
    static let audioBitrate = 192_000
    static let audioSampleRate = 48_000
    static let audioChannels = 2

    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput.SampleBufferReceiver
    private let audio: AVAssetWriterInput.SampleBufferReceiver
    private var sessionStarted = false

    init(url: URL, dimensions: LockedDimensions) throws {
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

        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: dimensions.width,
            AVVideoHeightKey: dimensions.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitrate,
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
        return try video.appendImmediately(Self.ready(sampleBuffer))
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

    func finish() async throws {
        video.finish()
        audio.finish()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw RecorderError.writerFinishFailed(
                "status=\(writer.status.rawValue) \(writer.error.map { "\($0)" } ?? "no error")"
            )
        }
    }
}
