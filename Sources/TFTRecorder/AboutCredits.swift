import AppKit

// The About panel's credits: what the app does and does not do, and Riot's
// required notice that it is not endorsed by them.
enum AboutCredits {
    static var text: NSAttributedString {
        let body = [
            String(localized: "Records your Teamfight Tactics matches automatically. It reads TFT's log, using only the lines where a match starts and ends, and the window mode from TFT's settings file. It records only the TFT window and sends nothing anywhere. It does not read the game's memory or change any of its files."),
            String(localized: "\(AppIdentity.name) isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties. Riot Games, Teamfight Tactics, and all associated properties are trademarks or registered trademarks of Riot Games, Inc."),
            String(localized: "MIT License."),
        ].joined(separator: "\n\n")
        return NSAttributedString(string: body, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }
}
