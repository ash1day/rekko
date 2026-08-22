import Foundation
import TFTRecorder

// One-shot migration sweep added 2026-04-25 to reclaim disk from the
// abandoned `.raw.mp4` backup convention (2026-04-22 → 2026-04-25). The
// function stays in the codebase indefinitely so a user upgrading from
// any older build gets the cleanup on first launch; these tests pin that
// it finds recursively, leaves non-raw files alone, and returns an
// accurate deleted-count for logging.

enum DeleteLegacyRawsTests {
    static let tests: [TestCase] = [
        TestCase(name: "deleteLegacyRaws removes every .raw.mp4 under root") {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("tft-cleanup-\(UUID().uuidString)")
            let sub = root.appendingPathComponent("2026-04")
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }

            let rawTop = root.appendingPathComponent("a.raw.mp4")
            let rawNested = sub.appendingPathComponent("b.raw.mp4")
            let deliverable = root.appendingPathComponent("a.mp4")
            let sidecar = root.appendingPathComponent("a.rounds.json")
            for url in [rawTop, rawNested, deliverable, sidecar] {
                try Data().write(to: url)
            }

            let deleted = deleteLegacyRaws(at: root)
            try expectEqual(deleted, 2)
            try expectEqual(fm.fileExists(atPath: rawTop.path), false)
            try expectEqual(fm.fileExists(atPath: rawNested.path), false)
            try expectEqual(fm.fileExists(atPath: deliverable.path), true)
            try expectEqual(fm.fileExists(atPath: sidecar.path), true)
        },

        TestCase(name: "deleteLegacyRaws is a no-op when the folder has no raws") {
            // Second-launch path: nothing to clean up. Must return 0 and
            // leave the deliverable alone so rotation's footprint math
            // stays accurate.
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("tft-cleanup-\(UUID().uuidString)")
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }

            let deliverable = root.appendingPathComponent("clip.mp4")
            try Data().write(to: deliverable)

            let deleted = deleteLegacyRaws(at: root)
            try expectEqual(deleted, 0)
            try expectEqual(fm.fileExists(atPath: deliverable.path), true)
        },

        TestCase(name: "deleteLegacyRaws returns 0 when the folder is missing") {
            // Fresh install with no recordings folder yet. Must not crash.
            let missing = FileManager.default.temporaryDirectory
                .appendingPathComponent("tft-cleanup-missing-\(UUID().uuidString)")
            let deleted = deleteLegacyRaws(at: missing)
            try expectEqual(deleted, 0)
        },
    ]
}
