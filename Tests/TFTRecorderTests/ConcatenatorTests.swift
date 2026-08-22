import AVFoundation
import Foundation
import TFTRecorder

private final class ConcatBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<Double, Error>?
    func set(_ v: Result<Double, Error>) {
        lock.lock(); defer { lock.unlock() }
        value = v
    }
    func get() -> Result<Double, Error>? {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

// Bridge an async work block into the synchronous test runner and return its
// produced duration (seconds). Parallels analyzeFixture in the rounds tests.
private func runConcat(_ work: @Sendable @escaping () async throws -> Double) throws -> Double {
    let box = ConcatBox()
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        do { box.set(.success(try await work())) }
        catch { box.set(.failure(error)) }
        sem.signal()
    }
    sem.wait()
    switch box.get() {
    case .some(.success(let d)): return d
    case .some(.failure(let e)):
        throw TestFailure(message: "concat failed: \(e)", file: #fileID, line: #line)
    case .none:
        throw TestFailure(message: "concat never completed", file: #fileID, line: #line)
    }
}

enum ConcatenatorTests {
    static let tests: [TestCase] = [
        TestCase(name: "concatenates two copies of a clip into a file of double duration") {
            guard let fixture = Bundle.module.url(forResource: "stage1", withExtension: "mp4") else {
                throw TestFailure(message: "fixture stage1.mp4 not found", file: #fileID, line: #line)
            }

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

            let duration = try runConcat {
                try await Concatenator.concat(parts: [partA, partB], output: output)
                let asset = AVURLAsset(url: output)
                let d = try await asset.load(.duration)
                return d.seconds
            }

            // The fixture is ~60 seconds; the join should land within a tolerant window
            // of 2× that. Passthrough can introduce sub-second jitter at segment joins.
            try expectTrue(duration > 110, "expected joined duration > 110s, got \(duration)")
            try expectTrue(duration < 130, "expected joined duration < 130s, got \(duration)")
            try expectTrue(
                FileManager.default.fileExists(atPath: output.path),
                "output \(output.path) should exist"
            )
        },

        TestCase(name: "rejects an empty parts list") {
            // runConcat wraps any thrown error in TestFailure, so we can't use a generic
            // `catch is TestFailure` — it would also catch the assertion we'd throw if
            // the call unexpectedly succeeded. Track the success/throw outcome explicitly.
            var threw = false
            do {
                _ = try runConcat {
                    try await Concatenator.concat(
                        parts: [],
                        output: URL(fileURLWithPath: "/tmp/never.mp4")
                    )
                    return 0
                }
            } catch {
                threw = true
            }
            try expectTrue(threw, "expected Concatenator to throw for empty parts list")
        },
    ]
}
