import Foundation
import Testing
@testable import TFTRecorder

// The rename gives the app a new bundle ID, and with it an empty defaults
// domain. Carrying the settings over keeps an upgrading user's recordings
// folder and auto-delete choice.
struct PreferencesMigrationTests {
    @Test("the settings carry over from the old app") func theSettingsCarryOverFromTheOldApp() {
        let old: [String: Any] = [recordingsFolderDefaultsKey: "/Volumes/SSD/tft", autoRecordDefaultsKey: false]
        let writes = PreferencesMigration.writes(old: old, new: [:], legacyDefaultFolderExists: false)
        #expect(writes[recordingsFolderDefaultsKey] as? String == "/Volumes/SSD/tft")
        #expect(writes[autoRecordDefaultsKey] as? Bool == false)
    }

    @Test("only the app's own settings carry over") func onlyTheAppsOwnSettingsCarryOver() {
        // The old domain also holds what macOS and SwiftUI keep there (window
        // and status item positions, the last-shown alert); those belong to
        // the old app.
        let old: [String: Any] = ["NSStatusItem Visible Item-0": true, recordingsAutoRotationLimitGBKey: 100]
        let writes = PreferencesMigration.writes(old: old, new: [:], legacyDefaultFolderExists: false)
        #expect(Set(writes.keys) == [recordingsAutoRotationLimitGBKey])
    }

    @Test("a setting already made in the new app wins") func aSettingAlreadyMadeInTheNewAppWins() {
        let old: [String: Any] = [autoRecordDefaultsKey: false]
        let new: [String: Any] = [autoRecordDefaultsKey: true]
        let writes = PreferencesMigration.writes(old: old, new: new, legacyDefaultFolderExists: false)
        #expect(writes[autoRecordDefaultsKey] == nil)
    }

    @Test("recordings in the old default folder stay where they are")
    func recordingsInTheOldDefaultFolderStayWhereTheyAre() {
        // The default folder is named after the app. Without this, new
        // recordings would start a second folder, and the menu and auto-delete
        // would lose sight of the old ones.
        let writes = PreferencesMigration.writes(old: [:], new: [:], legacyDefaultFolderExists: true)
        #expect(writes[recordingsFolderDefaultsKey] as? String == legacyDefaultRecordingsRoot().path)
    }

    @Test("a folder chosen in the old app beats the old default") func aFolderChosenInTheOldAppBeatsTheOldDefault() {
        let old: [String: Any] = [recordingsFolderDefaultsKey: "/Volumes/SSD/tft"]
        let writes = PreferencesMigration.writes(old: old, new: [:], legacyDefaultFolderExists: true)
        #expect(writes[recordingsFolderDefaultsKey] as? String == "/Volumes/SSD/tft")
    }
}
