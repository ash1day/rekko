import Foundation
import Testing
@testable import TFTRecorder

struct RecordingSettingsTests {
    private let defaults: UserDefaults
    private let suite = "RecordingSettingsTests-\(UUID().uuidString)"

    init() {
        defaults = UserDefaults(suiteName: suite)!
    }

    @Test("without a choice, recordings are 16 Mbps at up to 1080p")
    func withoutAChoiceRecordingsAre16MbpsAtUpTo1080p() {
        // 16 Mbps was tuned on TFT at 1080p60; a Retina display would
        // otherwise record 4K at the same bitrate.
        defaults.removePersistentDomain(forName: suite)
        let settings = RecordingSettings.load(from: defaults)
        #expect(settings == RecordingSettings(quality: .high, resolution: .p1080))
        #expect(settings.bitrate == 16_000_000)
        #expect(settings.maxHeight == 1080)
    }

    @Test("a choice made in Settings is what gets recorded") func aChoiceMadeInSettingsIsWhatGetsRecorded() {
        defaults.set("maximum", forKey: videoQualityDefaultsKey)
        defaults.set(0, forKey: videoResolutionDefaultsKey)
        let settings = RecordingSettings.load(from: defaults)
        #expect(settings == RecordingSettings(quality: .maximum, resolution: .native))
        #expect(settings.bitrate == 30_000_000)
        #expect(settings.maxHeight == nil)
        defaults.removePersistentDomain(forName: suite)
    }
}
