import Foundation

enum RecordingsFolder {
    // A folder on an external drive that is not connected right now. Writing
    // there fails, or worse, creates a look-alike folder under /Volumes on the
    // startup disk.
    static func isOnDisconnectedVolume(
        _ folder: URL,
        fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:)
    ) -> Bool {
        let components = folder.standardizedFileURL.pathComponents
        guard components.count >= 3, components[1] == "Volumes" else { return false }
        return !fileExists("/Volumes/\(components[2])")
    }

    // Where recordings may be: the chosen folder, and the default one that
    // stands in while the chosen one is unusable.
    // A folder inside the other is covered by scanning the outer one.
    static func foldersToScan(chosen: URL, fallback: URL) -> [URL] {
        func isWithin(_ inner: URL, _ outer: URL) -> Bool {
            let inner = inner.standardizedFileURL.path, outer = outer.standardizedFileURL.path
            return inner == outer || inner.hasPrefix(outer + "/")
        }
        if isWithin(fallback, chosen) { return [chosen] }
        if isWithin(chosen, fallback) { return [fallback] }
        return [chosen, fallback]
    }

    // Whether recordings can go under `folder`: the folder, or the nearest
    // one above it that exists (the recorder creates the rest), is a folder
    // the app may write to. Creates nothing itself.
    static func isWritable(_ folder: URL) -> Bool {
        let fm = FileManager.default
        var url = folder.standardizedFileURL
        while !fm.fileExists(atPath: url.path) {
            let parent = url.deletingLastPathComponent()
            guard parent.path != url.path else { return false }
            url = parent
        }
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && fm.isWritableFile(atPath: url.path)
    }
}
