import AVFoundation
import Foundation
import Testing
import TFTRecorder

struct ConcatenatorTests {
    @Test("concatenates two clips into one file as long as both")
    func concatenatesTwoClipsIntoOneFile() async throws {
        let dir = try TempDir()
        // Passthrough concat needs every part in the same codec and size, which is
        // what the recorder guarantees for the segments of one session.
        let partA = dir.url.appendingPathComponent("a.mp4")
        let partB = dir.url.appendingPathComponent("b.mp4")
        try await SyntheticMedia.writeClip(to: partA, seconds: 2)
        try await SyntheticMedia.writeClip(to: partB, seconds: 2)
        let output = dir.url.appendingPathComponent("joined.mp4")

        try await Concatenator.concat(parts: [partA, partB], output: output)

        let duration = try await AVURLAsset(url: output).load(.duration).seconds
        #expect(abs(duration - 4) < 0.3)
    }

    @Test("rejects an empty parts list")
    func rejectsAnEmptyPartsList() async {
        await #expect(throws: ConcatenatorError.self) {
            try await Concatenator.concat(parts: [], output: URL(fileURLWithPath: "/tmp/never.mp4"))
        }
    }
}
