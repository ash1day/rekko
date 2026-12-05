import AVFoundation
import Foundation
import Testing
@testable import TFTRecorder

struct SegmentWriterTests {
    @Test("SegmentWriter writes the appended frames to a playable mp4")
    func writesAPlayableMP4() async throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mp4")

        try await SyntheticMedia.writeClip(to: url, seconds: 2)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2) < 0.2)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
    }

    @Test("SegmentWriter drops audio that arrives before the first video frame")
    func dropsAudioBeforeTheFirstVideoFrame() async throws {
        let dir = try TempDir()
        let writer = try SegmentWriter(
            url: dir.url.appendingPathComponent("clip.mp4"),
            dimensions: LockedDimensions(width: 320, height: 180)
        )

        let appended = try writer.appendAudio(SyntheticMedia.audioChunk(at: .zero))

        #expect(appended == false)
    }
}
