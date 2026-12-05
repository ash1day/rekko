import Foundation
import Testing
import TFTRecorder

// Pins the file name conventions: segment parts, sidecar discovery, and
// which files count as recordings (auto-delete only touches those).

struct RecordingPathsTests {
    @Test("partURL names a QuickTime segment after the recording") func partURLNamesAQuickTimeSegmentAfterTheRecording() {
        let base = URL(fileURLWithPath: "/recordings/2026-04-19_122043_TFT.mp4")
        let p1 = RecordingPaths.partURL(for: base, index: 1)
        #expect(p1.path == "/recordings/2026-04-19_122043_TFT.part1.mov")
    }

    @Test("partURL handles arbitrary index") func partURLHandlesArbitraryIndex() {
        // Multi-segment sessions use index = parts.count + 1, so
        // an unbounded counter is the only sensible behaviour.
        let base = URL(fileURLWithPath: "/x/y.mp4")
        let p7 = RecordingPaths.partURL(for: base, index: 7)
        #expect(p7.path == "/x/y.part7.mov")
    }

    @Test("partURL preserves directory") func partURLPreservesDirectory() {
        // Regression guard: the recording lives in the session dir,
        // not in the CWD or a temp location. A move-up or move-down
        // in the path would orphan subsequent parts from concat.
        let base = URL(fileURLWithPath: "/Users/test/Movies/TFTRecorder/a.mp4")
        let p2 = RecordingPaths.partURL(for: base, index: 2)
        #expect(p2.deletingLastPathComponent().path == "/Users/test/Movies/TFTRecorder")
    }

    @Test("sidecarURL replaces the video extension with rounds.json") func sidecarURLReplacesTheVideoExtensionWithRoundsJson() {
        let recording = URL(fileURLWithPath: "/r/clip.mp4")
        let sidecar = RecordingPaths.sidecarURL(for: recording)
        #expect(sidecar.path == "/r/clip.rounds.json")
    }

    @Test("sidecarURL works on paths with dots in the filename") func sidecarURLWorksOnPathsWithDotsInTheFilename() {
        // macOS lets users name files with dots; the current impl uses
        // deletingPathExtension which peels off only the last one.
        // Pins that behaviour so "match.1.mp4" → "match.1.rounds.json".
        let recording = URL(fileURLWithPath: "/r/match.1.mp4")
        let sidecar = RecordingPaths.sidecarURL(for: recording)
        #expect(sidecar.path == "/r/match.1.rounds.json")
    }

    @Test("recordedAt reads the start time from a recording's name") func recordedAtReadsTheStartTimeFromARecordingsName() {
        let url = URL(fileURLWithPath: "/r/2026-04/2026-04-19_122043_TFT.mp4")
        #expect(RecordingPaths.recordedAt(url) == DateFormatter.fileStamp.date(from: "2026-04-19_122043"))
    }

    @Test("recordedAt is nil for a file the recorder did not name") func recordedAtIsNilForAFileTheRecorderDidNotName() {
        // Auto-delete only ever considers files this returns a date for, so
        // a user's own clip in the folder is never touched.
        for name in [
            "2026-04-19_122043_LoL.mp4",      // a League capture from the LoL era
            "2026-04-19_122043_TFT.raw.mp4",  // a legacy raw backup
            "2026-04-19_122043_TFT.part1.mp4",
            "clip_2026-04-19_122043_TFT.mp4",
            "highlight_TFT.mp4",
        ] {
            #expect(RecordingPaths.recordedAt(URL(fileURLWithPath: "/r/\(name)")) == nil, "\(name)")
        }
    }

    // nextOutputURL. fileStamp / monthFolder use the local time zone, so
    // tests reuse those formatters to build the expected string instead
    // of hardcoding a tz-specific value.
    @Test("nextOutputURL nests month folder under the root") func nextOutputURLNestsMonthFolderUnderTheRoot() {
        let now = Date(timeIntervalSince1970: 1_745_700_000)
        let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
        let expectedMonth = DateFormatter.monthFolder.string(from: now)
        #expect(url.deletingLastPathComponent().lastPathComponent == expectedMonth)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().path == "/r")
    }

    @Test("nextOutputURL filename ends with _TFT.mp4") func nextOutputURLFilenameEndsWithTFTMp4() {
        let now = Date(timeIntervalSince1970: 1_745_700_000)
        let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
        #expect(url.lastPathComponent.hasSuffix("_TFT.mp4"))
    }

    @Test("nextOutputURL filename body matches the fileStamp formatter") func nextOutputURLFilenameBodyMatchesTheFileStampFormatter() {
        let now = Date(timeIntervalSince1970: 1_745_700_000)
        let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
        let expectedStamp = DateFormatter.fileStamp.string(from: now)
        #expect(url.lastPathComponent == "\(expectedStamp)_TFT.mp4")
    }

    @Test("nextOutputURL is deterministic for the same timestamp and root") func nextOutputURLIsDeterministicForTheSameTimestampAndRoot() {
        let now = Date(timeIntervalSince1970: 1_745_700_000)
        let root = URL(fileURLWithPath: "/r")
        #expect(RecordingPaths.nextOutputURL(in: root, at: now) == RecordingPaths.nextOutputURL(in: root, at: now))
    }
}
