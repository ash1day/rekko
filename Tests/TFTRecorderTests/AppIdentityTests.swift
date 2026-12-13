import Foundation
import Testing
@testable import TFTRecorder

// The name lives in AppIdentity, Resources/Info.plist and the Makefile; a
// rename that misses one leaves the app logging, migrating or asking for
// permission under the wrong name.
struct AppIdentityTests {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: repo.appendingPathComponent("Resources/Info.plist"))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private static func makefile() throws -> String {
        try String(contentsOf: repo.appendingPathComponent("Makefile"), encoding: .utf8)
    }

    @Test("Info.plist names the app as AppIdentity does") func infoPlistNamesTheAppAsAppIdentityDoes() throws {
        let plist = try Self.infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
        #expect(plist["CFBundleName"] as? String == AppIdentity.name)
        #expect(plist["CFBundleDisplayName"] as? String == AppIdentity.name)
    }

    @Test("the Makefile builds the app under AppIdentity's name") func theMakefileBuildsTheAppUnderAppIdentitysName() throws {
        #expect(try Self.makefile().contains("APP_NAME := \(AppIdentity.name)\n"))
    }

    @Test("the app bundle runs the executable the Makefile copies into it")
    func theAppBundleRunsTheExecutableTheMakefileCopiesIntoIt() throws {
        // A mismatch builds an app that macOS refuses to open.
        let executable = try #require(try Self.infoPlist()["CFBundleExecutable"] as? String)
        #expect(try Self.makefile().contains("BUNDLE_EXECUTABLE := \(executable)\n"))
    }

    @Test("the app bundle carries the icon Info.plist names") func theAppBundleCarriesTheIconInfoPlistNames() throws {
        // Without it the Dock, Finder and notifications show a blank icon.
        let icon = try #require(try Self.infoPlist()["CFBundleIconFile"] as? String)
        #expect(FileManager.default.fileExists(atPath: Self.repo.appendingPathComponent("Resources/\(icon).icns").path))
        #expect(try Self.makefile().contains("Resources/\(icon).icns"))
    }
}
