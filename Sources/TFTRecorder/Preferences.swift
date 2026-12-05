import Foundation

// Settings kept in UserDefaults. The menu bar app writes them; the CLI reads
// the recordings folder so both put recordings in the same place.

public let autoRecordDefaultsKey = "autoRecord"

// Launch with `-tftLogPath /path/to/fake.log` to drive the app from a log you
// append to by hand, without playing a match.
public let tftLogPathDefaultsKey = "tftLogPath"

// Recording quality, set in Settings (see RecordingSettings).
public let videoQualityDefaultsKey = "videoQuality"
public let videoResolutionDefaultsKey = "videoResolution"

// A user-picked recordings folder.
public let recordingsFolderDefaultsKey = "recordingsFolderPath"

// Capacity-based auto-rotation. Off by default so fresh installs never delete
// anything unprompted. Limit is stored in whole gigabytes for menu UI clarity.
public let recordingsAutoRotationEnabledKey = "autoRotationEnabled"
public let recordingsAutoRotationLimitGBKey = "autoRotationLimitGB"
public let recordingsAutoRotationDefaultLimitGB: Int = 50

public func recordingsRoot() -> URL {
    if let custom = UserDefaults.standard.string(forKey: recordingsFolderDefaultsKey),
       !custom.isEmpty {
        return URL(fileURLWithPath: custom)
    }
    return defaultRecordingsRoot()
}

public func defaultRecordingsRoot() -> URL {
    moviesFolder().appendingPathComponent(AppIdentity.folderName)
}

func legacyDefaultRecordingsRoot() -> URL {
    moviesFolder().appendingPathComponent(AppIdentity.legacyFolderName)
}

private func moviesFolder() -> URL {
    FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
}

public func defaultOutputURL(filename: String) -> URL {
    recordingsRoot().appendingPathComponent(filename)
}
