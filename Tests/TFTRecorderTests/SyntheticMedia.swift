import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
@testable import TFTRecorder

// Sample buffers shaped like the ones SCStream delivers (420v frames, stereo
// Float32 audio at 48 kHz), so writer and concat tests need no recorded video.
enum SyntheticMedia {
    static let frameRate: Int32 = 30
    static let sampleRate = 48_000
    static let audioChunkFrames = 1_024

    static func videoFrame(width: Int, height: Int, at time: CMTime) -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &pixelBuffer)
        let image = pixelBuffer!
        // Mid-gray: 128 in both the luma and the chroma plane.
        CVPixelBufferLockBaseAddress(image, [])
        for plane in 0..<CVPixelBufferGetPlaneCount(image) {
            memset(
                CVPixelBufferGetBaseAddressOfPlane(image, plane), 128,
                CVPixelBufferGetBytesPerRowOfPlane(image, plane) * CVPixelBufferGetHeightOfPlane(image, plane)
            )
        }
        CVPixelBufferUnlockBaseAddress(image, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: frameRate),
            presentationTimeStamp: time,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: format!,
            sampleTiming: &timing, sampleBufferOut: &sampleBuffer
        )
        return sampleBuffer!
    }

    static func audioChunk(at time: CMTime) -> CMSampleBuffer {
        let bytesPerFrame = 8  // 2 channels × Float32, interleaved
        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerFrame), mChannelsPerFrame: 2,
            mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let length = audioChunkFrames * bytesPerFrame
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: length)
        var sampleBuffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: format!,
            sampleCount: audioChunkFrames, presentationTimeStamp: time,
            packetDescriptions: nil, sampleBufferOut: &sampleBuffer
        )
        return sampleBuffer!
    }

    // A clip of `seconds` gray video with silent audio, written the way the
    // recorder writes one segment.
    static func writeClip(to url: URL, seconds: Int, width: Int = 320, height: Int = 180) async throws {
        let writer = try SegmentWriter(url: url, dimensions: LockedDimensions(width: width, height: height))
        try await feed(writer, seconds: seconds, width: width, height: height)
        try await writer.finish()
    }

    // Appends `seconds` of video and audio, interleaved like a live source but
    // faster. A sample the encoder is not ready for is handed over again until
    // it lands, so the clip comes out whole however busy the machine is;
    // `retry: false` leaves it dropped, as a live source must.
    static func feed(
        _ writer: SegmentWriter, seconds: Int, width: Int = 320, height: Int = 180,
        pace: Duration = .milliseconds(2), retry: Bool = true
    ) async throws {
        let frames = seconds * Int(frameRate)
        let chunks = seconds * sampleRate / audioChunkFrames
        var chunk = 0
        for frame in 0..<frames {
            let time = CMTime(value: CMTimeValue(frame), timescale: frameRate)
            let video = videoFrame(width: width, height: height, at: time)
            try await land(retry) { try writer.appendVideo(video) }
            while chunk < chunks, Double(chunk * audioChunkFrames) / Double(sampleRate) <= time.seconds {
                let audio = audioChunk(at: CMTime(value: CMTimeValue(chunk * audioChunkFrames), timescale: CMTimeScale(sampleRate)))
                try await land(retry) { try writer.appendAudio(audio) }
                chunk += 1
            }
            try await Task.sleep(for: pace)
        }
    }

    private static func land(_ retry: Bool, _ append: () throws -> Bool) async throws {
        while try !append(), retry {
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    // Appends frames on a live source's clock, `fps` a second, with audio
    // interleaved, and returns how many frames were sent.
    static func feedLive(
        _ writer: SegmentWriter, seconds: Int, width: Int, height: Int, fps: Int32
    ) async throws -> Int {
        let clock = ContinuousClock()
        let start = clock.now
        let frames = seconds * Int(fps)
        var chunk = 0
        for frame in 0..<frames {
            let time = CMTime(value: CMTimeValue(frame), timescale: fps)
            try await clock.sleep(until: start + .seconds(time.seconds))
            _ = try writer.appendVideo(videoFrame(width: width, height: height, at: time))
            while Double(chunk * audioChunkFrames) / Double(sampleRate) <= time.seconds {
                let audioTime = CMTime(value: CMTimeValue(chunk * audioChunkFrames), timescale: CMTimeScale(sampleRate))
                _ = try writer.appendAudio(audioChunk(at: audioTime))
                chunk += 1
            }
        }
        return frames
    }

    static func videoSampleCount(in url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return 0 }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        while let buffer = output.copyNextSampleBuffer() {
            count += buffer.numSamples
        }
        return count
    }
}

// A temporary folder that disappears when the test lets go of it.
final class TempDir {
    let url: URL

    init() throws {
        // The real path, so it matches what a directory enumeration reports
        // (/private/var, not the /var symlink; resolvingSymlinksInPath() maps
        // it back to /var on purpose).
        let temp = realpath(FileManager.default.temporaryDirectory.path, nil)!
        defer { free(temp) }
        url = URL(fileURLWithPath: String(cString: temp))
            .appendingPathComponent("TFTRecorderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
