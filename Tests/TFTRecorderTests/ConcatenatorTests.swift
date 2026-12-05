import AVFoundation
import Foundation
import Testing
import TFTRecorder

struct ConcatenatorTests {
    @Test("concatenates two copies of a clip into a file of double duration")
    func concatenatesTwoCopiesOfAClip() async throws {
        let fixture = try #require(Bundle.module.url(forResource: "stage1", withExtension: "mp4"))

        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ConcatenatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Passthrough concat requires every part to share codec/dimensions; using two
        // copies of the same fixture guarantees both constraints without having to
        // hand-build a second video.
        let partA = tmpDir.appendingPathComponent("a.mp4")
        let partB = tmpDir.appendingPathComponent("b.mp4")
        try FileManager.default.copyItem(at: fixture, to: partA)
        try FileManager.default.copyItem(at: fixture, to: partB)
        let output = tmpDir.appendingPathComponent("joined.mp4")

        try await Concatenator.concat(parts: [partA, partB], output: output)
        let duration = try await AVURLAsset(url: output).load(.duration).seconds

        // The fixture is ~60 seconds; the join should land within a tolerant window
        // of 2× that. Passthrough can introduce sub-second jitter at segment joins.
        #expect(duration > 110)
        #expect(duration < 130)
    }

    @Test("rejects an empty parts list")
    func rejectsAnEmptyPartsList() async {
        await #expect(throws: ConcatenatorError.self) {
            try await Concatenator.concat(parts: [], output: URL(fileURLWithPath: "/tmp/never.mp4"))
        }
    }
}
