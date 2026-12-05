import Foundation

// Carries settings over from the app's name before the rename (a different
// bundle ID, so a different defaults domain).
enum PreferencesMigration {
    private static let doneKey = "migratedFromLegacyBundleID"

    // Once per user. Without a bundle ID (a bare `swift run` binary) the
    // defaults domain is not the app's, so there is nothing to carry.
    static func runOnce(defaults: UserDefaults = .standard) {
        guard Bundle.main.bundleIdentifier == AppIdentity.bundleID, !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)
        let old = defaults.persistentDomain(forName: AppIdentity.legacyBundleID) ?? [:]
        let new = defaults.persistentDomain(forName: AppIdentity.bundleID) ?? [:]
        let legacyFolder = FileManager.default.fileExists(atPath: legacyDefaultRecordingsRoot().path)
        let writes = writes(old: old, new: new, legacyDefaultFolderExists: legacyFolder)
        for (key, value) in writes { defaults.set(value, forKey: key) }
        if !writes.isEmpty { AppLogger.info("carried over settings: \(writes.keys.sorted())") }
    }

    static let keys: Set<String> = [
        autoRecordDefaultsKey,
        recordingsFolderDefaultsKey,
        recordingsAutoRotationEnabledKey,
        recordingsAutoRotationLimitGBKey,
    ]

    // What to write into the new domain: the app's own settings not yet set
    // there, and the old default folder when that is where recordings are.
    static func writes(old: [String: Any], new: [String: Any], legacyDefaultFolderExists: Bool) -> [String: Any] {
        var writes = old.filter { keys.contains($0.key) && new[$0.key] == nil }
        if legacyDefaultFolderExists, new[recordingsFolderDefaultsKey] == nil, writes[recordingsFolderDefaultsKey] == nil {
            writes[recordingsFolderDefaultsKey] = legacyDefaultRecordingsRoot().path
        }
        return writes
    }
}
