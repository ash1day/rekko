import Foundation

// Capacity-based rotation for the recordings folder. When the user opts in, a
// sweep after every finalize (and at app launch) deletes the oldest mp4 +
// sidecar pairs until the total fits under the chosen limit.
//
// Design notes:
//   * The *newest* recording is always preserved even when it alone exceeds
//     the limit — shrinking below 1 recording would surprise the user and
//     hide the clip they likely opened the app to get.
//   * `.partN.mp4` segments are never deleted here. They're either being
//     appended to right now (live session) or are the only surviving copy
//     of a concat-failed session the user may recover manually.
//   * Each recording is a pair: deliverable `<stem>.mp4` and sidecar
//     `<stem>.rounds.json`. Sidecar may be missing (analysis in-flight or
//     failed) and is rotated together with the deliverable so we never
//     orphan metadata pointing at a deleted clip.
public enum RecordingRotator {
    public struct Candidate: Equatable {
        public let mp4: URL
        public let sidecar: URL?
        public let sizeBytes: Int64
        public let mtime: Date

        public init(mp4: URL, sidecar: URL?, sizeBytes: Int64, mtime: Date) {
            self.mp4 = mp4
            self.sidecar = sidecar
            self.sizeBytes = sizeBytes
            self.mtime = mtime
        }
    }

    // Pure planning: given a bag of candidates and a byte budget, return which
    // to delete (oldest-first past the safety-kept newest). Kept separate from
    // the IO wrapper below so tests can pin the edge cases without a
    // FileManager.
    public static func planDeletions(
        candidates: [Candidate],
        limitBytes: Int64
    ) -> [Candidate] {
        let sorted = candidates.sorted { $0.mtime > $1.mtime }
        guard !sorted.isEmpty else { return [] }

        var running: Int64 = sorted[0].sizeBytes  // always keep newest
        var toDelete: [Candidate] = []
        for c in sorted.dropFirst() {
            if running + c.sizeBytes > limitBytes {
                toDelete.append(c)
            } else {
                running += c.sizeBytes
            }
        }
        return toDelete
    }

    // Walk `root` recursively for `.mp4` recordings, pairing each deliverable
    // with its sidecar when present. Part files and anything in `excluding`
    // are skipped. Returns [] if the directory is missing or unreadable.
    public static func scanCandidates(
        at root: URL,
        excluding: Set<URL> = []
    ) -> [Candidate] {
        let fm = FileManager.default
        let excluded = Set(excluding.map { $0.standardizedFileURL.path })
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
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
            guard url.pathExtension == "mp4" else { continue }
            if RecordingPaths.isPartFile(url) { continue }
            if excluded.contains(url.standardizedFileURL.path) { continue }

            let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey, .fileSizeKey, .isRegularFileKey,
            ])
            guard values?.isRegularFile == true,
                  let mtime = values?.contentModificationDate else { continue }
            let mp4Size = Int64(values?.fileSize ?? 0)

            let sidecar = RecordingPaths.sidecarURL(for: url)
            let hasSidecar = fm.fileExists(atPath: sidecar.path)
            let sidecarSize: Int64 = hasSidecar ? size(of: sidecar) : 0

            out.append(Candidate(
                mp4: url,
                sidecar: hasSidecar ? sidecar : nil,
                sizeBytes: mp4Size + sidecarSize,
                mtime: mtime
            ))
        }
        return out
    }

    public struct RotationOutcome: Equatable {
        public let deletedCount: Int
        public let bytesReclaimed: Int64
    }

    // Scan + plan + execute. Safe to call on any thread (FileManager is
    // thread-safe for these operations); callers typically hop to a utility
    // priority detached task so the main actor stays responsive.
    @discardableResult
    public static func rotate(
        root: URL,
        limitBytes: Int64,
        excluding: Set<URL> = []
    ) -> RotationOutcome {
        let candidates = scanCandidates(at: root, excluding: excluding)
        let toDelete = planDeletions(candidates: candidates, limitBytes: limitBytes)
        let fm = FileManager.default
        var reclaimed: Int64 = 0
        var deleted = 0
        for c in toDelete {
            do {
                try fm.removeItem(at: c.mp4)
                deleted += 1
                reclaimed += c.sizeBytes
                if let sidecar = c.sidecar {
                    // Sidecar removal is best-effort — a stray rounds.json
                    // doesn't hurt the quota story and will get picked up on
                    // the next sweep.
                    try? fm.removeItem(at: sidecar)
                }
                AppLogger.info("rotate: deleted \(c.mp4.lastPathComponent) (\(c.sizeBytes) bytes)")
            } catch {
                AppLogger.error("rotate: failed to delete \(c.mp4.path): \(error.localizedDescription)")
            }
        }
        if deleted > 0 {
            AppLogger.info("rotate: \(deleted) recording(s) deleted, \(reclaimed) bytes reclaimed")
        }
        return RotationOutcome(deletedCount: deleted, bytesReclaimed: reclaimed)
    }
}
