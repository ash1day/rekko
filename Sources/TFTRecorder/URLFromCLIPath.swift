import Foundation

extension URL {
    // Build a file URL from a CLI-supplied path string, expanding a
    // leading `~` against the user's home directory. Centralises what
    // used to be ~14 inline `URL(fileURLWithPath: (raw as NSString)
    // .expandingTildeInPath)` calls across CLI.swift and CLIDebug.swift.
    public static func fromCLIPath(_ raw: String) -> URL {
        URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    }
}
