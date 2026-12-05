import Foundation
import Testing
@testable import TFTRecorder

struct RecordingsFolderTests {
    @Test("a folder on a drive that is not connected is reported as such")
    func folderOnADisconnectedDrive() {
        let folder = URL(fileURLWithPath: "/Volumes/Crucial X9/movies/tft")

        let disconnected = RecordingsFolder.isOnDisconnectedVolume(folder, fileExists: { _ in false })

        #expect(disconnected)
    }

    @Test("a folder on a connected drive is usable")
    func folderOnAConnectedDrive() {
        let folder = URL(fileURLWithPath: "/Volumes/Crucial X9/movies/tft")

        let disconnected = RecordingsFolder.isOnDisconnectedVolume(folder, fileExists: { $0 == "/Volumes/Crucial X9" })

        #expect(!disconnected)
    }

    @Test("a folder inside one the app cannot write to is not writable")
    func folderInsideAReadOnlyFolder() throws {
        let dir = try TempDir()
        let locked = dir.url.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        #expect(!RecordingsFolder.isWritable(locked.appendingPathComponent("movies/tft")))
    }

    @Test("a folder not made yet, inside one the app can write to, is writable")
    func folderNotMadeYet() throws {
        let dir = try TempDir()

        #expect(RecordingsFolder.isWritable(dir.url.appendingPathComponent("movies/tft")))
    }

    @Test("a folder outside /Volumes is never on a disconnected drive")
    func folderOnTheStartupDisk() {
        let folder = URL(fileURLWithPath: "/Users/me/Movies/TFT")

        #expect(!RecordingsFolder.isOnDisconnectedVolume(folder, fileExists: { _ in false }))
    }
}
