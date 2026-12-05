import Foundation
import Testing

// The UI is English in the source and Japanese from Resources/ja.lproj. A
// string added to the UI without a translation shows up in English for
// Japanese users; this catches it.
struct LocalizationTests {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    // Literals the UI shows: SwiftUI labels and String(localized:).
    private static let uiLiteral = try! NSRegularExpression(
        pattern: #"(?:\b(?:Text|Button|Toggle|Menu|Picker|Section|Tab|LabeledContent)\(|localized: )"((?:[^"\\]|\\.)*)""#
    )

    // The key the literal looks up: interpolations become format specifiers.
    private static func key(_ literal: String) -> String {
        literal.replacingOccurrences(of: #"\\\([^)]*(\([^)]*\))*[^)]*\)"#, with: "%@", options: .regularExpression)
            .replacingOccurrences(of: #"\""#, with: "\"")
    }

    private static func uiKeys() throws -> Set<String> {
        let sources = repo.appendingPathComponent("Sources/TFTRecorder")
        var keys = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in uiLiteral.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                keys.insert(key(String(text[Range(match.range(at: 1), in: text)!])))
            }
        }
        return keys
    }

    private static func japanese() throws -> [String: String] {
        let url = repo.appendingPathComponent("Resources/ja.lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    @Test("every UI string has a Japanese translation") func everyUIStringHasAJapaneseTranslation() throws {
        let missing = try Self.uiKeys().subtracting(Self.japanese().keys)
        #expect(missing.isEmpty, "no Japanese for: \(missing.sorted())")
    }
}
