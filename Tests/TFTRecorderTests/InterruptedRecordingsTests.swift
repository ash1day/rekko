import Foundation
import Testing
@testable import TFTRecorder

struct InterruptedRecordingsTests {
    @Test("segments left behind by an interrupted recording are found as one session, in order")
    func findsLeftoverSegments() throws {
        let dir = try TempDir()
        let month = dir.url.appendingPathComponent("2026-12")
        try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
        let original = month.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        let parts = [1, 2, 10].map { RecordingPaths.partURL(for: original, index: $0) }
        for part in parts.reversed() { try Data().write(to: part) }

        let found = InterruptedRecordings.find(in: dir.url, modifiedBefore: Date().addingTimeInterval(60))

        #expect(found == [FinishedSession(originalURL: original, parts: parts)])
    }

    @Test("segments written since launch belong to the recording in progress and are left alone")
    func skipsSegmentsWrittenSinceLaunch() throws {
        let dir = try TempDir()
        let original = dir.url.appendingPathComponent("2026-12-05_120000_TFT.mp4")
        try Data().write(to: RecordingPaths.partURL(for: original, index: 1))

        let found = InterruptedRecordings.find(in: dir.url, modifiedBefore: Date().addingTimeInterval(-60))

        #expect(found.isEmpty)
    }
}
