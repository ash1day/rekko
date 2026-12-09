import Foundation
import Testing
@testable import TFTRecorder

// The name lives in AppIdentity, Resources/Info.plist and the Makefile; a
// rename that misses one leaves the app logging, migrating or asking for
// permission under the wrong name.
struct AppIdentityTests {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("Info.plist names the app as AppIdentity does") func infoPlistNamesTheAppAsAppIdentityDoes() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
        #expect(plist["CFBundleName"] as? String == AppIdentity.name)
        #expect(plist["CFBundleDisplayName"] as? String == AppIdentity.name)
    }

    @Test("the Makefile builds the app under AppIdentity's name") func theMakefileBuildsTheAppUnderAppIdentitysName() throws {
        let makefile = try String(contentsOf: Self.repo.appendingPathComponent("Makefile"), encoding: .utf8)
        #expect(makefile.contains("APP_NAME := \(AppIdentity.name)\n"))
    }

    @Test("the app bundle runs the executable the Makefile copies into it")
    func theAppBundleRunsTheExecutableTheMakefileCopiesIntoIt() throws {
        // A mismatch builds an app that macOS refuses to open.
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let executable = try #require(plist["CFBundleExecutable"] as? String)
        let makefile = try String(contentsOf: Self.repo.appendingPathComponent("Makefile"), encoding: .utf8)
        #expect(makefile.contains("BUNDLE_EXECUTABLE := \(executable)\n"))
    }
}
