import Foundation

extension URL {
    // Build a file URL from a CLI-supplied path string, expanding a
    // leading `~` against the user's home directory.
    public static func fromCLIPath(_ raw: String) -> URL {
        URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    }
}
