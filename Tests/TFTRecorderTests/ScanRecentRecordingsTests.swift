import Foundation
import TFTRecorder

enum ScanRecentRecordingsTests {
    static let tests: [TestCase] = [
        TestCase(name: "returns empty when root directory does not exist") {
            let missing = FileManager.default.temporaryDirectory
                .appendingPathComponent("tft-recorder-tests-missing-\(UUID().uuidString)")
            let result = scanRecentRecordings(at: missing, limit: 5)
            try expectTrue(result.isEmpty)
        },
        TestCase(name: "finds mp4 files sorted newest first and respects limit") {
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
            try expectEqual(all.count, 3)
            try expectEqual(all.map { $0.lastPathComponent }, ["c.mp4", "b.mp4", "a.mp4"])

            let top1 = scanRecentRecordings(at: root, limit: 1)
            try expectEqual(top1.map { $0.lastPathComponent }, ["c.mp4"])
        },
        TestCase(name: "excludes part mp4 segments from the recent list") {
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
            try expectEqual(result.map { $0.lastPathComponent }, ["clip.mp4"])
        },

        TestCase(name: "finds mp4 files nested in monthly subdirectories") {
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
            try expectEqual(result.count, 2)
            try expectEqual(result[0].lastPathComponent, "new.mp4")
            try expectEqual(result[1].lastPathComponent, "old.mp4")
        },
    ]
}
