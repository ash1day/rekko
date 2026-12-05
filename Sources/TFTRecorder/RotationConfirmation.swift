import AppKit

// Asks before a change in Settings moves recordings to the Trash.
@MainActor
enum RotationConfirmation {
    static func ask(count: Int, bytes: Int64) -> Bool {
        let alert = NSAlert()
        let recordings = String(count)
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        alert.messageText = String(localized: "Move \(recordings) old recordings (\(size)) to the Trash?")
        alert.informativeText = String(localized: "These are the oldest recordings this app made, beyond the limit. They stay in the Trash until it is emptied.")
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
