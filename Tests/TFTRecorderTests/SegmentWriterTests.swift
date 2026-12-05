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

    @Test("SegmentWriter keeps the frames of a live 1080p 60 fps source")
    func keepsTheFramesOfALiveSource() async throws {
        // A live source cannot wait for the encoder: a frame it is not ready
        // for is gone, and the video freezes until the next one lands.
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mov")
        let writer = try SegmentWriter(url: url, dimensions: LockedDimensions(width: 1920, height: 1080))

        let sent = try await SyntheticMedia.feedLive(writer, seconds: 2, width: 1920, height: 1080, fps: 60)
        try await writer.finish()

        let kept = try await SyntheticMedia.videoSampleCount(in: url)
        #expect(kept >= sent * 95 / 100, "kept \(kept) of \(sent) frames")
    }

    @Test("SegmentWriter counts the frames it is handed and the ones it drops")
    func countsOfferedAndDroppedFrames() async throws {
        // Fed faster than any encoder keeps up with, so some are dropped.
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mov")
        let writer = try SegmentWriter(url: url, dimensions: LockedDimensions(width: 1920, height: 1080))

        try await SyntheticMedia.feed(writer, seconds: 2, width: 1920, height: 1080, pace: .zero, retry: false)
        try await writer.finish()

        let kept = try await SyntheticMedia.videoSampleCount(in: url)
        #expect(writer.offeredVideoFrames == 2 * Int(SyntheticMedia.frameRate))
        #expect(writer.offeredVideoFrames - writer.droppedVideoFrames == kept)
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

    @Test("a segment cut off before it finished still plays up to its last fragment")
    func unfinishedSegmentStillPlays() async throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mov")
        let writer = try SegmentWriter(
            url: url, dimensions: LockedDimensions(width: 320, height: 180), fragmentSeconds: 0.5
        )
        // The writer lands a fragment on disk a couple of seconds of media
        // after it begins; four seconds gets several down.
        try await SyntheticMedia.feed(writer, seconds: 4)

        // What a crash leaves behind: the file as it is mid-write.
        let snapshot = dir.url.appendingPathComponent("snapshot.mov")
        try FileManager.default.copyItem(at: url, to: snapshot)

        #expect(await SessionFinalizer.isPlayable(snapshot))
        try await writer.finish()
    }

    @Test("a segment that never received a frame finishes quietly and leaves no file")
    func finishesAnEmptySegment() async throws {
        // The stream started but stopped before its first frame (the match
        // ended, the window closed): nothing was recorded, nothing failed.
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mov")
        let writer = try SegmentWriter(url: url, dimensions: LockedDimensions(width: 320, height: 180))

        try await writer.finish()

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("a cancelled segment leaves no file behind")
    func cancelRemovesTheFile() async throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("clip.mov")
        let writer = try SegmentWriter(url: url, dimensions: LockedDimensions(width: 320, height: 180))
        try await SyntheticMedia.feed(writer, seconds: 1)

        writer.cancel()

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
