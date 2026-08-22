import Foundation
import TFTRecorder

// Pins the filename conventions used by RecorderViewModel for segment
// parts, sidecar discovery, and TFT-vs-LoL gating. These tests stand
// in for direct RecorderViewModel coverage (the view model itself is
// @MainActor + tightly coupled to ScreenCaptureKit / AVFoundation /
// AppKit, which would need a full DI refactor to test — see
// docs/refactor-backlog.md #2 for the deferral note). At minimum, a
// regression in these path rules means multi-segment concat stops
// finding its inputs or the sidecar can't be discovered.

enum RecordingPathsTests {
    static let tests: [TestCase] = [
        TestCase(name: "partURL inserts .partN before the extension") {
            let base = URL(fileURLWithPath: "/recordings/2026-04-19_122043_TFT.mp4")
            let p1 = RecordingPaths.partURL(for: base, index: 1)
            try expectEqual(p1.path, "/recordings/2026-04-19_122043_TFT.part1.mp4")
        },

        TestCase(name: "partURL handles arbitrary index") {
            // Multi-segment sessions use index = parts.count + 1, so
            // an unbounded counter is the only sensible behaviour.
            let base = URL(fileURLWithPath: "/x/y.mp4")
            let p7 = RecordingPaths.partURL(for: base, index: 7)
            try expectEqual(p7.path, "/x/y.part7.mp4")
        },

        TestCase(name: "partURL preserves directory") {
            // Regression guard: the recording lives in the session dir,
            // not in the CWD or a temp location. A move-up or move-down
            // in the path would orphan subsequent parts from concat.
            let base = URL(fileURLWithPath: "/Users/test/Movies/TFTRecorder/a.mp4")
            let p2 = RecordingPaths.partURL(for: base, index: 2)
            try expectEqual(p2.deletingLastPathComponent().path,
                            "/Users/test/Movies/TFTRecorder")
        },

        TestCase(name: "sidecarURL replaces the video extension with rounds.json") {
            let recording = URL(fileURLWithPath: "/r/clip.mp4")
            let sidecar = RecordingPaths.sidecarURL(for: recording)
            try expectEqual(sidecar.path, "/r/clip.rounds.json")
        },

        TestCase(name: "sidecarURL works on paths with dots in the filename") {
            // macOS lets users name files with dots; the current impl uses
            // deletingPathExtension which peels off only the last one.
            // Pins that behaviour so "match.1.mp4" → "match.1.rounds.json".
            let recording = URL(fileURLWithPath: "/r/match.1.mp4")
            let sidecar = RecordingPaths.sidecarURL(for: recording)
            try expectEqual(sidecar.path, "/r/match.1.rounds.json")
        },

        TestCase(name: "isTFTRecording accepts the current filename convention") {
            let tft = URL(fileURLWithPath: "/r/2026-04-19_122043_TFT.mp4")
            try expectEqual(RecordingPaths.isTFTRecording(tft), true)
        },

        TestCase(name: "isTFTRecording rejects LoL captures") {
            // Summoner's Rift recordings use the "_LoL" suffix. The rounds
            // analyser only understands TFT's HUD round indicator, so firing
            // it on a Rift recording would waste analyzer time and produce
            // a useless sidecar.
            let rift = URL(fileURLWithPath: "/r/2026-04-19_122043_LoL.mp4")
            try expectEqual(RecordingPaths.isTFTRecording(rift), false)
        },

        TestCase(name: "isTFTRecording rejects legacy .raw.mp4 files") {
            // The raw backup convention is gone (2026-04-25). Any stray
            // .raw.mp4 left on disk between upgrade and the one-shot
            // cleanup must NOT route through rounds analysis — the
            // cleanup will sweep it regardless.
            let legacy = URL(fileURLWithPath: "/r/2026-04-19_122043_TFT.raw.mp4")
            try expectEqual(RecordingPaths.isTFTRecording(legacy), false)
        },

        TestCase(name: "isTFTRecording rejects names where _TFT sits mid-filename") {
            // Previous implementation used `contains("_TFT")` which admitted
            // "_TFT_highlight.mp4" / "clip_TFT_trimmed.mp4" into the rounds
            // pipeline even though those aren't the recorder's naming
            // convention. The suffix anchor refuses them — if a user renames
            // a recording, they have to keep the "_TFT.mp4" suffix to get
            // analysed.
            let mid = URL(fileURLWithPath: "/r/_TFT_highlight.mp4")
            try expectEqual(RecordingPaths.isTFTRecording(mid), false)
        },

        // nextOutputURL — extracted from RecorderViewModel so the timestamp
        // and month-folder convention is pinned independently of @MainActor
        // recorder state. fileStamp / monthFolder use the system locale, so
        // tests reuse those formatters to build the expected string instead
        // of hardcoding a tz-specific value.
        TestCase(name: "nextOutputURL nests month folder under the root") {
            let now = Date(timeIntervalSince1970: 1_745_700_000)
            let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
            let expectedMonth = DateFormatter.monthFolder.string(from: now)
            try expectEqual(url.deletingLastPathComponent().lastPathComponent, expectedMonth)
            try expectEqual(url.deletingLastPathComponent().deletingLastPathComponent().path, "/r")
        },

        TestCase(name: "nextOutputURL filename ends with _TFT.mp4") {
            let now = Date(timeIntervalSince1970: 1_745_700_000)
            let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
            try expectTrue(url.lastPathComponent.hasSuffix("_TFT.mp4"))
        },

        TestCase(name: "nextOutputURL filename body matches the fileStamp formatter") {
            let now = Date(timeIntervalSince1970: 1_745_700_000)
            let url = RecordingPaths.nextOutputURL(in: URL(fileURLWithPath: "/r"), at: now)
            let expectedStamp = DateFormatter.fileStamp.string(from: now)
            try expectEqual(url.lastPathComponent, "\(expectedStamp)_TFT.mp4")
        },

        TestCase(name: "nextOutputURL is deterministic for the same timestamp and root") {
            let now = Date(timeIntervalSince1970: 1_745_700_000)
            let root = URL(fileURLWithPath: "/r")
            try expectEqual(
                RecordingPaths.nextOutputURL(in: root, at: now),
                RecordingPaths.nextOutputURL(in: root, at: now)
            )
        },
    ]
}
