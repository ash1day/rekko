import Foundation

// Path and file name conventions for recordings: where the next one goes,
// its segments, its analysis sidecar, and recognising a name the recorder
// gave. Side-effect free (no FileManager, no AppLogger).
public enum RecordingPaths {
    // Segment file of a recording: `<stem>.partN.mov`, 1-based. Segments are
    // QuickTime movies written in fragments (see SegmentWriter); finalizing
    // re-muxes them into the recording's .mp4.
    //
    // Example: base = /a/b/2026-04-19_122043_TFT.mp4, index = 2
    //       -> /a/b/2026-04-19_122043_TFT.part2.mov
    public static func partURL(for base: URL, index: Int) -> URL {
        let dir = base.deletingLastPathComponent()
        let stem = base.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent("\(stem).part\(index).mov")
    }

    // Sidecar path for a recording — `<stem>.rounds.json` next to the
    // source. The separate analyzer writes it; auto-delete removes it with
    // its recording.
    public static func sidecarURL(for recording: URL) -> URL {
        recording.deletingPathExtension().appendingPathExtension("rounds.json")
    }

    // A segment file (`<stem>.partN.<ext>`). Segments used to be .mp4, so one
    // left by an older version sits among the recordings; the recent list
    // leaves them out.
    public static func isPartFile(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.range(of: #"\.part\d+$"#, options: .regularExpression) != nil
    }

    // When the recording named `url` started, or nil when the recorder did
    // not name the file: `<yyyy-MM-dd_HHmmss>_TFT.mp4` and nothing else.
    public static func recordedAt(_ url: URL) -> Date? {
        guard let match = url.lastPathComponent.wholeMatch(of: /(\d{4}-\d{2}-\d{2}_\d{6})_TFT\.mp4/) else {
            return nil
        }
        return DateFormatter.fileStamp.date(from: String(match.1))
    }

    // Path the next recording will be written to: <root>/<yyyy-MM>/<stamp>_TFT.mp4,
    // in local time.
    public static func nextOutputURL(in root: URL, at now: Date) -> URL {
        let stamp = DateFormatter.fileStamp.string(from: now)
        let month = DateFormatter.monthFolder.string(from: now)
        return root
            .appendingPathComponent(month)
            .appendingPathComponent("\(stamp)_TFT.mp4")
    }
}

extension DateFormatter {
    public static let fileStamp = fixedFormat("yyyy-MM-dd_HHmmss")
    public static let monthFolder = fixedFormat("yyyy-MM")

    // File and folder names keep one shape whatever calendar and region the
    // user has chosen. The time zone stays the user's: names are local time.
    private static func fixedFormat(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = format
        return f
    }
}
