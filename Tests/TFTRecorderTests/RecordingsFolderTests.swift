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

    @Test("a folder outside /Volumes is never on a disconnected drive")
    func folderOnTheStartupDisk() {
        let folder = URL(fileURLWithPath: "/Users/me/Movies/TFT")

        #expect(!RecordingsFolder.isOnDisconnectedVolume(folder, fileExists: { _ in false }))
    }
}
