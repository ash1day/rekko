import Foundation
import TFTRecorder

// planDeletions is pure — given a bag of candidates and a byte budget, it
// picks which recordings to evict. These tests pin the invariants the IO
// wrapper relies on so a refactor of the scan/delete path can't silently
// invert eviction order or delete the only remaining recording.

private func candidate(
    _ name: String,
    size: Int64,
    mtime: Date
) -> RecordingRotator.Candidate {
    RecordingRotator.Candidate(
        mp4: URL(fileURLWithPath: "/r/\(name).mp4"),
        sidecar: nil,
        sizeBytes: size,
        mtime: mtime
    )
}

enum RecordingRotatorTests {
    static let tests: [TestCase] = [
        TestCase(name: "planDeletions returns empty for empty input") {
            let plan = RecordingRotator.planDeletions(candidates: [], limitBytes: 1000)
            try expectEqual(plan.count, 0)
        },

        TestCase(name: "planDeletions keeps the only recording regardless of limit") {
            // Safety net: if the user's single clip exceeds quota we still
            // preserve it — the alternative is a menu-bar toggle that silently
            // wipes the thing they just recorded.
            let c = candidate("only", size: 10_000_000_000, mtime: Date())
            let plan = RecordingRotator.planDeletions(candidates: [c], limitBytes: 1)
            try expectEqual(plan.count, 0)
        },

        TestCase(name: "planDeletions keeps everything when under the limit") {
            let now = Date()
            let cs = [
                candidate("a", size: 100, mtime: now),
                candidate("b", size: 100, mtime: now.addingTimeInterval(-10)),
                candidate("c", size: 100, mtime: now.addingTimeInterval(-20)),
            ]
            let plan = RecordingRotator.planDeletions(candidates: cs, limitBytes: 500)
            try expectEqual(plan.count, 0)
        },

        TestCase(name: "planDeletions evicts oldest first") {
            let now = Date()
            let newest = candidate("newest", size: 200, mtime: now)
            let mid = candidate("mid", size: 200, mtime: now.addingTimeInterval(-10))
            let oldest = candidate("oldest", size: 200, mtime: now.addingTimeInterval(-20))
            // Budget fits 2×200 but not 3 — oldest must go.
            let plan = RecordingRotator.planDeletions(
                candidates: [mid, oldest, newest],
                limitBytes: 400
            )
            try expectEqual(plan.map { $0.mp4.lastPathComponent }, ["oldest.mp4"])
        },

        TestCase(name: "planDeletions cascades when multiple files must be evicted") {
            let now = Date()
            let cs = (0..<5).map { i in
                candidate("c\(i)", size: 100, mtime: now.addingTimeInterval(Double(-i * 10)))
            }
            // Budget 150 → keep only newest (c0, 100 bytes). Eviction order is
            // the iteration order (newest-first within the evicted set); the
            // *set* is what matters for IO, but we pin the sequence to catch a
            // silent reversal of the sort direction.
            let plan = RecordingRotator.planDeletions(candidates: cs, limitBytes: 150)
            try expectEqual(plan.map { $0.mp4.lastPathComponent }, [
                "c1.mp4", "c2.mp4", "c3.mp4", "c4.mp4",
            ])
        },

        TestCase(name: "planDeletions tolerates exact-fit budget") {
            // 2×100 = limit exactly — must not evict the mid-age file.
            let now = Date()
            let newest = candidate("newest", size: 100, mtime: now)
            let mid = candidate("mid", size: 100, mtime: now.addingTimeInterval(-10))
            let plan = RecordingRotator.planDeletions(
                candidates: [newest, mid],
                limitBytes: 200
            )
            try expectEqual(plan.count, 0)
        },

        TestCase(name: "planDeletions: newest-alone over limit evicts all older regardless") {
            // When the newest clip alone busts the budget we keep it anyway
            // (safety net) — but every older file should still be culled; we
            // don't want an oversized newest to give the mid-age file a pass.
            let now = Date()
            let newest = candidate("newest", size: 500, mtime: now)
            let old = candidate("old", size: 50, mtime: now.addingTimeInterval(-10))
            let plan = RecordingRotator.planDeletions(
                candidates: [newest, old],
                limitBytes: 100
            )
            try expectEqual(plan.map { $0.mp4.lastPathComponent }, ["old.mp4"])
        },

        TestCase(name: "scanCandidates pairs mp4 with its sidecar") {
            // A fully-processed recording is deliverable mp4 + rounds.json
            // sidecar. Rotation must count both against the budget and
            // remove them together — otherwise the sidecar survives its
            // clip and points at nothing.
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("tft-rotator-\(UUID().uuidString)")
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }

            let mp4 = root.appendingPathComponent("clip.mp4")
            let sidecar = root.appendingPathComponent("clip.rounds.json")
            try Data(repeating: 0, count: 100).write(to: mp4)
            try Data(repeating: 0, count: 20).write(to: sidecar)

            let candidates = RecordingRotator.scanCandidates(at: root)
            try expectEqual(candidates.count, 1)
            let c = candidates[0]
            try expectEqual(c.mp4.lastPathComponent, "clip.mp4")
            try expectEqual(c.sidecar?.lastPathComponent, "clip.rounds.json")
            try expectEqual(c.sizeBytes, 120) // 100 + 20
        },

        TestCase(name: "scanCandidates admits mp4 without sidecar") {
            // Sidecar may be absent when analysis is in-flight or failed.
            // The deliverable still has to rotate; we just can't count
            // the missing sidecar's bytes.
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("tft-rotator-\(UUID().uuidString)")
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }

            let mp4 = root.appendingPathComponent("lonely.mp4")
            try Data(repeating: 0, count: 300).write(to: mp4)

            let candidates = RecordingRotator.scanCandidates(at: root)
            try expectEqual(candidates.count, 1)
            try expectEqual(candidates[0].mp4.lastPathComponent, "lonely.mp4")
            try expectEqual(candidates[0].sidecar, nil)
            try expectEqual(candidates[0].sizeBytes, 300)
        },

        TestCase(name: "isPartFile detects .partN.mp4 segments") {
            // Segment files belong to an active or salvage-only session;
            // rotation must never touch them. Pins the regex so a rename
            // of the part convention here triggers a test failure.
            let part = URL(fileURLWithPath: "/r/clip.part3.mp4")
            try expectEqual(RecordingPaths.isPartFile(part), true)

            let finalised = URL(fileURLWithPath: "/r/clip.mp4")
            try expectEqual(RecordingPaths.isPartFile(finalised), false)

            // Dotted stems shouldn't false-positive: "clip.v2.mp4" is a
            // plausible user-rename and must be treated as a real recording.
            let dotted = URL(fileURLWithPath: "/r/clip.v2.mp4")
            try expectEqual(RecordingPaths.isPartFile(dotted), false)
        },
    ]
}
