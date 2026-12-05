import Foundation
import Testing
@testable import TFTRecorder

// planDeletions is pure — given the candidates and a byte budget, it picks
// which recordings to evict. These tests pin the invariants the IO wrapper
// relies on so a refactor can't silently invert eviction order, delete the
// only remaining recording, or touch a file the recorder did not make.

private func candidate(
    _ name: String,
    size: Int64,
    recordedAt: Date
) -> RecordingRotator.Candidate {
    RecordingRotator.Candidate(
        mp4: URL(fileURLWithPath: "/r/\(name).mp4"),
        sidecar: nil,
        sizeBytes: size,
        recordedAt: recordedAt
    )
}

struct RecordingRotatorTests {
    @Test("planDeletions returns empty for empty input") func planDeletionsReturnsEmptyForEmptyInput() {
        let plan = RecordingRotator.planDeletions(candidates: [], limitBytes: 1000)
        #expect(plan.count == 0)
    }

    @Test("planDeletions keeps the only recording regardless of limit") func planDeletionsKeepsTheOnlyRecordingRegardlessOfLimit() {
        // Safety net: if the user's single clip exceeds quota we still
        // preserve it — the alternative is a menu-bar toggle that silently
        // wipes the thing they just recorded.
        let c = candidate("only", size: 10_000_000_000, recordedAt: Date())
        let plan = RecordingRotator.planDeletions(candidates: [c], limitBytes: 1)
        #expect(plan.count == 0)
    }

    @Test("planDeletions keeps everything when under the limit") func planDeletionsKeepsEverythingWhenUnderTheLimit() {
        let now = Date()
        let cs = [
            candidate("a", size: 100, recordedAt: now),
            candidate("b", size: 100, recordedAt: now.addingTimeInterval(-10)),
            candidate("c", size: 100, recordedAt: now.addingTimeInterval(-20)),
        ]
        let plan = RecordingRotator.planDeletions(candidates: cs, limitBytes: 500)
        #expect(plan.count == 0)
    }

    @Test("planDeletions evicts oldest first") func planDeletionsEvictsOldestFirst() {
        let now = Date()
        let newest = candidate("newest", size: 200, recordedAt: now)
        let mid = candidate("mid", size: 200, recordedAt: now.addingTimeInterval(-10))
        let oldest = candidate("oldest", size: 200, recordedAt: now.addingTimeInterval(-20))
        // Budget fits 2×200 but not 3 — oldest must go.
        let plan = RecordingRotator.planDeletions(
            candidates: [mid, oldest, newest],
            limitBytes: 400
        )
        #expect(plan.map { $0.mp4.lastPathComponent } == ["oldest.mp4"])
    }

    @Test("planDeletions cascades when multiple files must be evicted") func planDeletionsCascadesWhenMultipleFilesMustBeEvicted() {
        let now = Date()
        let cs = (0..<5).map { i in
            candidate("c\(i)", size: 100, recordedAt: now.addingTimeInterval(Double(-i * 10)))
        }
        // Budget 150 → keep only newest (c0, 100 bytes). Eviction order is
        // the iteration order (newest-first within the evicted set); the
        // *set* is what matters for IO, but we pin the sequence to catch a
        // silent reversal of the sort direction.
        let plan = RecordingRotator.planDeletions(candidates: cs, limitBytes: 150)
        #expect(plan.map { $0.mp4.lastPathComponent } == [
            "c1.mp4", "c2.mp4", "c3.mp4", "c4.mp4",
        ])
    }

    @Test("planDeletions tolerates exact-fit budget") func planDeletionsToleratesExactFitBudget() {
        // 2×100 = limit exactly — must not evict the mid-age file.
        let now = Date()
        let newest = candidate("newest", size: 100, recordedAt: now)
        let mid = candidate("mid", size: 100, recordedAt: now.addingTimeInterval(-10))
        let plan = RecordingRotator.planDeletions(
            candidates: [newest, mid],
            limitBytes: 200
        )
        #expect(plan.count == 0)
    }

    @Test("planDeletions: newest-alone over limit evicts all older regardless") func planDeletionsNewestAloneOverLimitEvictsAllOlderRegardless() {
        // When the newest clip alone busts the budget we keep it anyway
        // (safety net) — but every older file should still be culled; we
        // don't want an oversized newest to give the mid-age file a pass.
        let now = Date()
        let newest = candidate("newest", size: 500, recordedAt: now)
        let old = candidate("old", size: 50, recordedAt: now.addingTimeInterval(-10))
        let plan = RecordingRotator.planDeletions(
            candidates: [newest, old],
            limitBytes: 100
        )
        #expect(plan.map { $0.mp4.lastPathComponent } == ["old.mp4"])
    }

    @Test("planDeletions never keeps an older recording in place of a newer one") func planDeletionsNeverKeepsAnOlderRecordingInPlaceOfANewerOne() {
        // mid does not fit beside newest. Skipping it and keeping the small,
        // older one would delete a newer match to save an older one.
        let now = Date()
        let newest = candidate("newest", size: 100, recordedAt: now)
        let mid = candidate("mid", size: 350, recordedAt: now.addingTimeInterval(-10))
        let old = candidate("old", size: 50, recordedAt: now.addingTimeInterval(-20))
        let plan = RecordingRotator.planDeletions(candidates: [newest, mid, old], limitBytes: 400)
        #expect(plan.map { $0.mp4.lastPathComponent } == ["mid.mp4", "old.mp4"])
    }

    @Test("scanCandidates pairs mp4 with its sidecar") func scanCandidatesPairsMp4WithItsSidecar() throws {
        // A fully-processed recording is deliverable mp4 + rounds.json
        // sidecar. Rotation must count both against the budget and
        // remove them together — otherwise the sidecar survives its
        // clip and points at nothing.
        let dir = try TempDir()
        let root = dir.url

        let mp4 = root.appendingPathComponent("2026-04-19_122043_TFT.mp4")
        let sidecar = root.appendingPathComponent("2026-04-19_122043_TFT.rounds.json")
        try Data(repeating: 0, count: 100).write(to: mp4)
        try Data(repeating: 0, count: 20).write(to: sidecar)

        let candidates = RecordingRotator.scanCandidates(at: root)
        #expect(candidates.count == 1)
        let c = candidates[0]
        #expect(c.mp4.lastPathComponent == "2026-04-19_122043_TFT.mp4")
        #expect(c.sidecar?.lastPathComponent == "2026-04-19_122043_TFT.rounds.json")
        #expect(c.sizeBytes == 120) // 100 + 20
    }

    @Test("scanCandidates admits mp4 without sidecar") func scanCandidatesAdmitsMp4WithoutSidecar() throws {
        // Sidecar may be absent when analysis is in-flight or failed.
        // The deliverable still has to rotate; we just can't count
        // the missing sidecar's bytes.
        let dir = try TempDir()
        let root = dir.url

        let mp4 = root.appendingPathComponent("2026-04-19_122043_TFT.mp4")
        try Data(repeating: 0, count: 300).write(to: mp4)

        let candidates = RecordingRotator.scanCandidates(at: root)
        #expect(candidates.count == 1)
        #expect(candidates[0].mp4.lastPathComponent == "2026-04-19_122043_TFT.mp4")
        #expect(candidates[0].sidecar == nil)
        #expect(candidates[0].sizeBytes == 300)
    }

    @Test("scanCandidates leaves alone files the recorder did not name") func scanCandidatesLeavesAloneFilesTheRecorderDidNotName() throws {
        // The folder is the user's: an edited highlight or a clip from
        // another app saved next to the recordings must never be deleted.
        let dir = try TempDir()
        try Data(repeating: 0, count: 100).write(to: dir.url.appendingPathComponent("2026-04-19_122043_TFT.mp4"))
        try Data(repeating: 0, count: 100).write(to: dir.url.appendingPathComponent("my highlight.mp4"))

        let names = RecordingRotator.scanCandidates(at: dir.url).map(\.mp4.lastPathComponent)
        #expect(names == ["2026-04-19_122043_TFT.mp4"])
    }

    @Test("scanCandidates dates a recording by its name, not its modification time") func scanCandidatesDatesARecordingByItsNameNotItsModificationTime() throws {
        // Copying the folder to another drive, or remuxing an old recording,
        // makes it look new by mtime; the name keeps when it was recorded.
        let dir = try TempDir()
        let mp4 = dir.url.appendingPathComponent("2026-04-19_122043_TFT.mp4")
        try Data(repeating: 0, count: 100).write(to: mp4)

        let candidates = RecordingRotator.scanCandidates(at: dir.url)
        #expect(candidates.map(\.recordedAt) == [DateFormatter.fileStamp.date(from: "2026-04-19_122043")])
    }

    @Test("rotate removes the evicted recording together with its sidecar") func rotateRemovesTheEvictedRecordingTogetherWithItsSidecar() throws {
        let dir = try TempDir()
        let old = dir.url.appendingPathComponent("2026-04-18_100000_TFT.mp4")
        let new = dir.url.appendingPathComponent("2026-04-19_100000_TFT.mp4")
        try Data(repeating: 0, count: 100).write(to: old)
        try Data(repeating: 0, count: 10).write(to: RecordingPaths.sidecarURL(for: old))
        try Data(repeating: 0, count: 100).write(to: new)

        var removed: [String] = []
        RecordingRotator.rotate(root: dir.url, limitBytes: 150) { removed.append($0.lastPathComponent) }
        #expect(removed == ["2026-04-18_100000_TFT.mp4", "2026-04-18_100000_TFT.rounds.json"])
    }

    @Test("turning rotation on may move recordings at once, so it is confirmed first")
    func turningRotationOnIsConfirmed() {
        #expect(RecordingRotator.settingsChangeMovesRecordings(wasOn: false, isOn: true, oldLimitGB: 50, newLimitGB: 50))
    }

    @Test("lowering the limit while rotation is on is confirmed; raising it is not")
    func loweringTheLimitIsConfirmed() {
        #expect(RecordingRotator.settingsChangeMovesRecordings(wasOn: true, isOn: true, oldLimitGB: 200, newLimitGB: 50))
        #expect(!RecordingRotator.settingsChangeMovesRecordings(wasOn: true, isOn: true, oldLimitGB: 50, newLimitGB: 200))
    }

    @Test("isPartFile detects .partN.mp4 segments") func isPartFileDetectsPartNMp4Segments() {
        // Segments from older versions were .partN.mp4 and are kept out of
        // the recent list.
        let part = URL(fileURLWithPath: "/r/clip.part3.mp4")
        #expect(RecordingPaths.isPartFile(part) == true)

        let finalised = URL(fileURLWithPath: "/r/clip.mp4")
        #expect(RecordingPaths.isPartFile(finalised) == false)

        // Dotted stems shouldn't false-positive: "clip.v2.mp4" is a
        // plausible user-rename and must be treated as a real recording.
        let dotted = URL(fileURLWithPath: "/r/clip.v2.mp4")
        #expect(RecordingPaths.isPartFile(dotted) == false)
    }
}
