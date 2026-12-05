import Foundation
import Testing
import TFTRecorder

struct DateFormatterTests {
    private func fixedDate() -> Date {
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

    @Test("fileStamp matches YYYY-MM-DD_HHmmss shape") func fileStampMatchesYYYYMMDDHHmmssShape() {
        let stamp = DateFormatter.fileStamp.string(from: fixedDate())
        #expect(stamp.range(of: #"^\d{4}-\d{2}-\d{2}_\d{6}$"#, options: .regularExpression) != nil)
    }

    @Test("monthFolder matches YYYY-MM shape") func monthFolderMatchesYYYYMMShape() {
        let stamp = DateFormatter.monthFolder.string(from: fixedDate())
        #expect(stamp.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil)
    }

    @Test("fileStamp is 17 characters long") func fileStampIs17CharactersLong() {
        let stamp = DateFormatter.fileStamp.string(from: Date())
        #expect(stamp.count == 17)
    }

    @Test("monthFolder is 7 characters long") func monthFolderIs7CharactersLong() {
        let stamp = DateFormatter.monthFolder.string(from: Date())
        #expect(stamp.count == 7)
    }

    @Test("file names use the Gregorian calendar whatever the user's settings")
    func fileNamesUseTheGregorianCalendarWhateverTheUsersSettings() {
        // With the Japanese calendar set in System Settings, a formatter that
        // follows the user would name the folder after the era year (0008-12).
        for formatter in [DateFormatter.fileStamp, .monthFolder] {
            #expect(formatter.calendar.identifier == .gregorian)
            #expect(formatter.locale.identifier == "en_US_POSIX")
        }
    }
}
