import Foundation

// Pure path / filename conventions for recordings. Extracted from
// RecorderViewModel (which is @MainActor + tightly coupled to AppKit
// and ScreenCaptureKit, so not unit-testable without a full
// dependency-injection refactor) so that the filename invariants —
// part-numbering, TFT-vs-LoL recognition, sidecar path — can be pinned
// by tests in isolation.
//
// Keep logic here side-effect free (no FileManager, no AppLogger) so
// callers can reason about it as plain string/URL math.
public enum RecordingPaths {
    // Part-file URL derived from a base recording URL and a 1-based
    // segment index. SCStream occasionally dies mid-match with error
    // -3817; the view model finalises the current segment and restarts
    // into part(N+1). Final stop passthrough-concats every part back
    // into the base URL.
    //
    // Example: base = /a/b/2026-04-19_122043_TFT.mp4, index = 2
    //       -> /a/b/2026-04-19_122043_TFT.part2.mp4
    public static func partURL(for base: URL, index: Int) -> URL {
        let dir = base.deletingLastPathComponent()
        let stem = base.deletingPathExtension().lastPathComponent
        let ext = base.pathExtension
        return dir.appendingPathComponent("\(stem).part\(index).\(ext)")
    }

    // Sidecar path for a recording — `<stem>.rounds.json` next to the
    // source. The analyser writes this; the menu's "copy chapters"
    // reads it.
    public static func sidecarURL(for recording: URL) -> URL {
        recording.deletingPathExtension().appendingPathExtension("rounds.json")
    }

    // In-progress segment file produced by the multi-part recovery path
    // (stem.partN.mp4). Rotation needs to leave these alone so a failed
    // concat doesn't lose footage, and so a sweep during an active match
    // can't touch the file the writer is still appending to.
    public static func isPartFile(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.range(of: #"\.part\d+$"#, options: .regularExpression) != nil
    }

    // Only TFT recordings carry the round indicator we OCR — LoL
    // Summoner's Rift captures don't. Current filename convention is
    // `<timestamp>_TFT.mp4`. Anchoring on the suffix rather than a naked
    // substring keeps a future unrelated file that happens to contain
    // "_TFT" in its name — or a user-renamed deliverable — from
    // accidentally triggering a rounds-analysis pass. The ideal fix is
    // plumbing game type through recording metadata instead of filename
    // sniffing, but until then the tighter match reduces surface.
    public static func isTFTRecording(_ url: URL) -> Bool {
        url.lastPathComponent.hasSuffix("_TFT.mp4")
    }

    // Path the next recording will be written to: <root>/<yyyy-MM>/<stamp>_TFT.mp4.
    // Pure on `(root, now)` — date formatters use the system locale, which is
    // also what users see in their filesystem.
    public static func nextOutputURL(in root: URL, at now: Date) -> URL {
        let stamp = DateFormatter.fileStamp.string(from: now)
        let month = DateFormatter.monthFolder.string(from: now)
        return root
            .appendingPathComponent(month)
            .appendingPathComponent("\(stamp)_TFT.mp4")
    }
}
