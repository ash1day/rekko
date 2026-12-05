import Foundation
import Testing
import TFTRecorder

struct ScanRecentRecordingsTests {
    @Test("returns empty when root directory does not exist") func returnsEmptyWhenRootDirectoryDoesNotExist() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("tft-recorder-tests-missing-\(UUID().uuidString)")
        let result = scanRecentRecordings(at: missing, limit: 5)
        #expect(result.isEmpty)
    }

    @Test("finds mp4 files sorted newest first and respects limit") func findsMp4FilesSortedNewestFirstAndRespectsLimit() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tft-recorder-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let a = root.appendingPathComponent("a.mp4")
        let b = root.appendingPathComponent("b.mp4")
        let c = root.appendingPathComponent("c.mp4")
        let txt = root.appendingPathComponent("notes.txt")

        try Data().write(to: a)
        try Data().write(to: b)
        try Data().write(to: c)
        try Data().write(to: txt)

        let now = Date()
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: a.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-150)], ofItemAtPath: b.path)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: c.path)

        let all = scanRecentRecordings(at: root, limit: 5)
        #expect(all.count == 3)
        #expect(all.map { $0.lastPathComponent } == ["c.mp4", "b.mp4", "a.mp4"])

        let top1 = scanRecentRecordings(at: root, limit: 1)
        #expect(top1.map { $0.lastPathComponent } == ["c.mp4"])
    }

    @Test("recordings from several folders are listed together, newest first")
    func mergesSeveralFolders() throws {
        let fm = FileManager.default
        let chosen = fm.temporaryDirectory.appendingPathComponent("tft-recorder-tests-\(UUID().uuidString)")
        let fallback = fm.temporaryDirectory.appendingPathComponent("tft-recorder-tests-\(UUID().uuidString)")
        for dir in [chosen, fallback] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { for dir in [chosen, fallback] { try? fm.removeItem(at: dir) } }
        let now = Date()
        for (dir, name, age) in [(chosen, "old.mp4", 300.0), (fallback, "mid.mp4", 150.0), (chosen, "new.mp4", 0.0)] {
            let url = dir.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }

        let recent = scanRecentRecordings(in: [chosen, fallback], limit: 5)

        #expect(recent.map(\.lastPathComponent) == ["new.mp4", "mid.mp4", "old.mp4"])
    }

    @Test("excludes part mp4 segments from the recent list") func excludesPartMp4SegmentsFromTheRecentList() throws {
        // Transient `<stem>.partN.mp4` segments belong to an active or
        // concat-failed session; surfacing them in "Recent Recordings"
        // would invite the user to open mid-stream footage.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tft-recorder-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let deliverable = root.appendingPathComponent("clip.mp4")
        let part = root.appendingPathComponent("clip.part1.mp4")
        try Data().write(to: deliverable)
        try Data().write(to: part)

        let result = scanRecentRecordings(at: root, limit: 5)
        #expect(result.map { $0.lastPathComponent } == ["clip.mp4"])
    }

    @Test("finds mp4 files nested in monthly subdirectories") func findsMp4FilesNestedInMonthlySubdirectories() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tft-recorder-tests-\(UUID().uuidString)")
        let month1 = root.appendingPathComponent("2026-03")
        let month2 = root.appendingPathComponent("2026-04")
        try fm.createDirectory(at: month1, withIntermediateDirectories: true)
        try fm.createDirectory(at: month2, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let older = month1.appendingPathComponent("old.mp4")
        let newer = month2.appendingPathComponent("new.mp4")
        try Data().write(to: older)
        try Data().write(to: newer)

        let now = Date()
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-1000)], ofItemAtPath: older.path)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: newer.path)

        let result = scanRecentRecordings(at: root, limit: 5)
        #expect(result.count == 2)
        #expect(result[0].lastPathComponent == "new.mp4")
        #expect(result[1].lastPathComponent == "old.mp4")
    }
}
