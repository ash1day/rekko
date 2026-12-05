import AVFoundation
import Foundation
import Testing
@testable import TFTRecorder

// The major brand in a movie file's ftyp box: "qt  " for QuickTime.
private func majorBrand(_ url: URL) throws -> String {
    let header = try FileHandle(forReadingFrom: url).read(upToCount: 12) ?? Data()
    return String(decoding: header.dropFirst(8), as: UTF8.self)
}

struct SessionFinalizerTests {
    @Test("a single part becomes the recording")
    func renamesASinglePart() async throws {
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let part1 = RecordingPaths.partURL(for: final, index: 1)
        try await SyntheticMedia.writeClip(to: part1, seconds: 1)

        let result = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: [part1]))

        #expect(result == .saved(final))
        #expect(FileManager.default.fileExists(atPath: final.path))
        #expect(!FileManager.default.fileExists(atPath: part1.path))
    }

    @Test("a session whose segments never got a frame is nothing recorded, not a failure")
    func reportsNothingRecorded() async throws {
        // An empty segment leaves no file: the stream stopped before its
        // first frame.
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")

        let result = await SessionFinalizer.finalize(
            FinishedSession(originalURL: final, parts: [RecordingPaths.partURL(for: final, index: 1)])
        )

        #expect(result == .nothingRecorded)
    }

    @Test("a file already at the recording's name survives a join that fails")
    func keepsTheExistingFileWhenTheJoinFails() async throws {
        // Left by an earlier finalize whose parts could not be removed; the
        // footage must not be lost to a join that then fails.
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        try Data("earlier".utf8).write(to: final)
        let part1 = RecordingPaths.partURL(for: final, index: 1)
        try await SyntheticMedia.writeClip(to: part1, seconds: 1)

        let result = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: [part1])) { _, _ in
            throw ConcatenatorError.exportFailed("test")
        }

        #expect(result != .saved(final))
        #expect(try Data(contentsOf: final) == Data("earlier".utf8))
        #expect(FileManager.default.fileExists(atPath: part1.path))
    }

    @Test("several parts are joined into the recording and then removed")
    func joinsSeveralParts() async throws {
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let parts = [1, 2].map { RecordingPaths.partURL(for: final, index: $0) }
        for part in parts { try await SyntheticMedia.writeClip(to: part, seconds: 1) }

        let result = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: parts))

        #expect(result == .saved(final))
        let duration = try await AVURLAsset(url: final).load(.duration).seconds
        #expect(abs(duration - 2) < 0.3)
        #expect(parts.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test("a part that does not play is left out of the recording and left on disk")
    func leavesOutABrokenPart() async throws {
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let good = RecordingPaths.partURL(for: final, index: 1)
        let broken = RecordingPaths.partURL(for: final, index: 2)
        try await SyntheticMedia.writeClip(to: good, seconds: 1)
        try Data("not a movie".utf8).write(to: broken)

        let result = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: [good, broken]))

        #expect(result == .saved(final))
        let duration = try await AVURLAsset(url: final).load(.duration).seconds
        #expect(abs(duration - 1) < 0.3)
        #expect(FileManager.default.fileExists(atPath: broken.path))
    }

    @Test("a session with no playable part fails and keeps its files")
    func failsWithoutAPlayablePart() async throws {
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let broken = RecordingPaths.partURL(for: final, index: 1)
        try Data("not a movie".utf8).write(to: broken)

        let result = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: [broken]))

        #expect(result != .saved(final))
        #expect(!FileManager.default.fileExists(atPath: final.path))
        #expect(FileManager.default.fileExists(atPath: broken.path))
    }

    @Test("a recording made of one QuickTime segment comes out as an MP4")
    func remuxesASingleSegmentIntoAnMP4() async throws {
        let dir = try TempDir()
        let final = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let part1 = RecordingPaths.partURL(for: final, index: 1)
        try await SyntheticMedia.writeClip(to: part1, seconds: 1)

        _ = await SessionFinalizer.finalize(FinishedSession(originalURL: final, parts: [part1]))

        #expect(try majorBrand(final) != "qt  ")
    }
}
