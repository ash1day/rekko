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
}
