import Foundation

// TFT's window mode, from its GameUserSettings.ini. Only a window in Windowed
// mode can be captured continuously: Fullscreen and Borderless put the game in
// a Space of its own, and ScreenCaptureKit stops delivering frames while
// another Space is shown.
public enum TFTWindowMode: Equatable, Sendable {
    case fullscreen
    case borderless
    case windowed

    public static let settingsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Epic/TFT/Saved/Config/MacClient/GameUserSettings.ini")

    // `FullscreenMode=N` is Unreal's EWindowMode. nil when the setting is not
    // there (TFT has never been launched, or the file changed shape).
    public static func parse(ini: String) -> TFTWindowMode? {
        for line in ini.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("FullscreenMode=") else { continue }
            switch line.dropFirst("FullscreenMode=".count).trimmingCharacters(in: .whitespaces) {
            case "0": return .fullscreen
            case "1": return .borderless
            case "2": return .windowed
            default: return nil
            }
        }
        return nil
    }
}
