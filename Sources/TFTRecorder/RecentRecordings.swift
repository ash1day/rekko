import Foundation

// The newest `limit` .mp4 files under `root` (recursively), newest first, for
// the menu's Recent Recordings. Returns [] if the folder is missing or
// unreadable. Leaves out segment files left by older versions (.partN.mp4).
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
