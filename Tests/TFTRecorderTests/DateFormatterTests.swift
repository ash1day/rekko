import Foundation
import TFTRecorder

enum DateFormatterTests {
    private static func fixedDate() -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 4
        comps.day = 12
        comps.hour = 14
        comps.minute = 30
        comps.second = 5
        comps.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: comps)!
    }

    static let tests: [TestCase] = [
        TestCase(name: "fileStamp matches YYYY-MM-DD_HHmmss shape") {
            let stamp = DateFormatter.fileStamp.string(from: fixedDate())
            try expectRegex(stamp, #"^\d{4}-\d{2}-\d{2}_\d{6}$"#)
        },
        TestCase(name: "monthFolder matches YYYY-MM shape") {
            let stamp = DateFormatter.monthFolder.string(from: fixedDate())
            try expectRegex(stamp, #"^\d{4}-\d{2}$"#)
        },
        TestCase(name: "fileStamp is 17 characters long") {
            let stamp = DateFormatter.fileStamp.string(from: Date())
            try expectEqual(stamp.count, 17)
        },
        TestCase(name: "monthFolder is 7 characters long") {
            let stamp = DateFormatter.monthFolder.string(from: Date())
            try expectEqual(stamp.count, 7)
        },
    ]
}
