import Foundation

// Segments of recordings that never got finalized: the app crashed, was
// force-quit, or lost power mid-match. Their fragments still play, so they can
// be finalized like any finished session.
enum InterruptedRecordings {
    // `cutoff` keeps out segments a recording started since launch is
    // writing right now.
    static func find(in root: URL, modifiedBefore cutoff: Date) -> [FinishedSession] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return [] }

        // `<stem>.partN.mov`; only the QuickTime segments this version writes.
        // Older `.partN.mp4` leftovers are not touched, and neither is a file
        // whose stem is not a recording's name: the folder is the user's.
        let segmentName = /^(\d{4}-\d{2}-\d{2}_\d{6}_TFT)\.part(\d+)\.mov$/
        var segments: [URL: [(index: Int, url: URL)]] = [:]
        for case let url as URL in enumerator {
            guard let match = url.lastPathComponent.wholeMatch(of: segmentName),
                  let index = Int(match.2),
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff
            else { continue }
            let original = url.deletingLastPathComponent().appendingPathComponent("\(match.1).mp4")
            segments[original, default: []].append((index, url))
        }
        return segments
            .map { FinishedSession(originalURL: $0.key, parts: $0.value.sorted { $0.index < $1.index }.map(\.url)) }
            .sorted { $0.originalURL.path < $1.originalURL.path }
    }
}
