import Foundation

// Capacity-based rotation for the recordings folder. When the user opts in, a
// sweep after every saved recording (and at launch) moves the oldest
// recordings, with their sidecars, to the Trash until the folder fits under
// the chosen limit.
//
//   * Only files the recorder named (`<yyyy-MM-dd_HHmmss>_TFT.mp4`) are
//     candidates, ordered by the time in the name. Anything else in the
//     folder is the user's. Segments being written are `.partN.mov` and
//     never match.
//   * The newest recording always stays, even when it alone is over the
//     limit: it is likely the one the user opened the app to find.
//   * A recording's sidecar (`<stem>.rounds.json`, from the analyzer) counts
//     against the budget and goes with it.
public enum RecordingRotator {
    public struct Candidate: Equatable, Sendable {
        public let mp4: URL
        public let sidecar: URL?
        public let sizeBytes: Int64
        public let recordedAt: Date

        public init(mp4: URL, sidecar: URL?, sizeBytes: Int64, recordedAt: Date) {
            self.mp4 = mp4
            self.sidecar = sidecar
            self.sizeBytes = sizeBytes
            self.recordedAt = recordedAt
        }
    }

    // Whether a change in Settings may move recordings to the Trash right
    // away: turning rotation on, or lowering the limit while it is on. Those
    // are confirmed first; the sweep after each recording is not.
    static func settingsChangeMovesRecordings(wasOn: Bool, isOn: Bool, oldLimitGB: Int, newLimitGB: Int) -> Bool {
        isOn && (!wasOn || newLimitGB < oldLimitGB)
    }

    // Pure planning: given the candidates and a byte budget, return which to
    // remove, newest first. Kept apart from the IO below so tests can pin the
    // edge cases without a FileManager.
    public static func planDeletions(
        candidates: [Candidate],
        limitBytes: Int64
    ) -> [Candidate] {
        let sorted = candidates.sorted { $0.recordedAt > $1.recordedAt }
        guard !sorted.isEmpty else { return [] }

        // Keep the newest recordings while they fit; the first that does not
        // goes, and so does everything older than it. The newest always stays.
        var running: Int64 = sorted[0].sizeBytes
        for (index, c) in sorted.enumerated().dropFirst() {
            running += c.sizeBytes
            if running > limitBytes { return Array(sorted[index...]) }
        }
        return []
    }

    // Walk `root` recursively for recordings, pairing each with its sidecar
    // when present. Returns [] if the directory is missing or unreadable.
    public static func scanCandidates(at root: URL) -> [Candidate] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        func size(of url: URL) -> Int64 {
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey]) else { return 0 }
            return Int64(v.fileSize ?? 0)
        }

        var out: [Candidate] = []
        for case let url as URL in enumerator {
            guard let recordedAt = RecordingPaths.recordedAt(url) else { continue }

            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let mp4Size = Int64(values?.fileSize ?? 0)

            let sidecar = RecordingPaths.sidecarURL(for: url)
            let hasSidecar = fm.fileExists(atPath: sidecar.path)
            let sidecarSize: Int64 = hasSidecar ? size(of: sidecar) : 0

            out.append(Candidate(
                mp4: url,
                sidecar: hasSidecar ? sidecar : nil,
                sizeBytes: mp4Size + sidecarSize,
                recordedAt: recordedAt
            ))
        }
        return out
    }

    // Moves recordings past the budget, with their sidecars, out of the
    // folder. Safe to call on any thread; callers run it on a utility task so
    // a large folder on a slow drive cannot stall the menu.
    public static func rotate(
        root: URL,
        limitBytes: Int64,
        remove: (URL) throws -> Void = moveToTrash
    ) {
        for c in planDeletions(candidates: scanCandidates(at: root), limitBytes: limitBytes) {
            do {
                try remove(c.mp4)
                AppLogger.info("rotate: moved \(c.mp4.lastPathComponent) (\(c.sizeBytes) bytes) to the Trash")
            } catch {
                AppLogger.error("rotate: could not remove \(c.mp4.path): \(error.localizedDescription)")
                continue
            }
            // Best-effort: a stray sidecar does not count against the budget
            // and goes on the next sweep once its recording is gone.
            if let sidecar = c.sidecar { try? remove(sidecar) }
        }
    }

    // The Trash rather than an unrecoverable delete: the user can take back
    // a recording they still wanted. The space returns when the Trash is
    // emptied.
    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
