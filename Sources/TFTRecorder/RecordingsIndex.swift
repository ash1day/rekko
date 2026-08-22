import Foundation

/// Scan `root` recursively for `.mp4` files and return the newest `limit` of them,
/// sorted newest-first. Returns an empty array if the directory does not exist or is
/// otherwise unreadable. The only I/O is the filesystem enumerator.
///
/// Part (`.partN.mp4`) files are excluded — they're either in-flight segments of
/// the active session or salvageable leftovers of a concat-failed run, neither of
/// which is user-facing.
///
/// Lives here (rather than in CLI.swift where this started) because the
/// menu-bar app — not the CLI — is the sole production caller; it's also
/// the natural companion to RecordingPaths, though it's kept in its own
/// file so the path-convention helpers there stay pure string/URL math.
public func scanRecentRecordings(at root: URL, limit: Int = 5) -> [URL] {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else {
        AppLogger.info("scanRecentRecordings: enumerator is nil for \(root.path) (directory missing?)")
        return []
    }

    var found: [(URL, Date)] = []
    for case let url as URL in enumerator {
        guard url.pathExtension == "mp4" else { continue }
        if RecordingPaths.isPartFile(url) { continue }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let date = values?.contentModificationDate else { continue }
        found.append((url, date))
    }
    found.sort { $0.1 > $1.1 }
    return Array(found.prefix(limit).map { $0.0 })
}

/// One-shot sweep to delete legacy `.raw.mp4` sidecars from the recordings
/// root. Between 2026-04-22 and 2026-04-25 the recorder kept a pristine
/// raw copy next to every auto-trimmed deliverable as a recovery point;
/// the trim pipeline has since been stable in the wild, and the 2× disk
/// cost stopped being worth the insurance. After this ships, no new raws
/// are written — this function exists to reclaim the bytes users have on
/// disk from the raw-era recordings without requiring manual cleanup.
///
/// Returns the number of files deleted. Safe to call repeatedly; becomes
/// a no-op once the folder has no raws left. Left in the codebase
/// long-term so a user upgrading from a months-old build still gets the
/// cleanup on first launch.
@discardableResult
public func deleteLegacyRaws(at root: URL) -> Int {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else {
        return 0
    }

    var deleted = 0
    for case let url as URL in enumerator {
        guard url.lastPathComponent.hasSuffix(".raw.mp4") else { continue }
        do {
            try fm.removeItem(at: url)
            deleted += 1
            AppLogger.info("legacy raw cleanup: deleted \(url.lastPathComponent)")
        } catch {
            AppLogger.error("legacy raw cleanup: failed to delete \(url.path): \(error.localizedDescription)")
        }
    }
    if deleted > 0 {
        AppLogger.info("legacy raw cleanup: \(deleted) file(s) removed")
    }
    return deleted
}
