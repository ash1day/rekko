import Foundation

// How recordings are encoded, as chosen in Settings. Read when a recording
// starts; a change applies from the next one.
struct RecordingSettings: Equatable {
    enum Quality: String, CaseIterable {
        case standard, high, maximum

        // Tuned on TFT gameplay: 16 Mbps noticeably sharpened 1080p60 over
        // lower rates; don't drop the default below ~12 Mbps without re-testing.
        var bitrate: Int {
            switch self {
            case .standard: 10_000_000
            case .high: 16_000_000
            case .maximum: 30_000_000
            }
        }
    }

    // The tallest output; native records the window at the display's pixel
    // scale (4K for a 1080p window on a Retina display).
    enum Resolution: Int, CaseIterable {
        case native = 0
        case p1080 = 1080
        case p1440 = 1440
    }

    static let standard = RecordingSettings(quality: .high, resolution: .p1080)

    var quality: Quality
    var resolution: Resolution

    var bitrate: Int { quality.bitrate }
    var maxHeight: Int? { resolution == .native ? nil : resolution.rawValue }

    static func load(from defaults: UserDefaults = .standard) -> RecordingSettings {
        RecordingSettings(
            quality: defaults.string(forKey: videoQualityDefaultsKey).flatMap(Quality.init) ?? standard.quality,
            resolution: (defaults.object(forKey: videoResolutionDefaultsKey) as? Int).flatMap(Resolution.init)
                ?? standard.resolution
        )
    }
}
