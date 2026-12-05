import Foundation

// Minimal assertion harness. Lives in the executable target because macOS Command Line
// Tools ships neither XCTest nor a usable Swift Testing interface.

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: Int
    var description: String { "\(file):\(line) — \(message)" }
}

func expectEqual<T: Equatable>(
    _ actual: T, _ expected: T,
    _ note: String = "",
    file: String = #fileID, line: Int = #line
) throws {
    if actual != expected {
        let suffix = note.isEmpty ? "" : " (\(note))"
        throw TestFailure(message: "expected \(expected), got \(actual)\(suffix)", file: file, line: line)
    }
}

func expectTrue(
    _ condition: Bool, _ note: String = "",
    file: String = #fileID, line: Int = #line
) throws {
    if !condition {
        throw TestFailure(message: "expected true \(note)".trimmingCharacters(in: .whitespaces), file: file, line: line)
    }
}

func expectNil<T>(
    _ value: T?, _ note: String = "",
    file: String = #fileID, line: Int = #line
) throws {
    if value != nil {
        throw TestFailure(message: "expected nil, got \(String(describing: value)) \(note)".trimmingCharacters(in: .whitespaces), file: file, line: line)
    }
}

func expectRegex(
    _ value: String, _ pattern: String,
    file: String = #fileID, line: Int = #line
) throws {
    if value.range(of: pattern, options: .regularExpression) == nil {
        throw TestFailure(message: "\"\(value)\" does not match /\(pattern)/", file: file, line: line)
    }
}

// Asserts that `expression` throws an error equal to `expected`. Use for
// errors that are themselves Equatable so we can pin the case + payload
// (not just "any throw"). Failure modes: expression returns normally,
// or throws something that doesn't compare equal.
func expectThrows<E: Error & Equatable>(
    _ expression: @autoclosure () throws -> some Any,
    expected: E,
    file: String = #fileID, line: Int = #line
) throws {
    do {
        _ = try expression()
        throw TestFailure(message: "expected throw \(expected), got no throw", file: file, line: line)
    } catch let actual as E where actual == expected {
        return
    } catch let actual as TestFailure {
        throw actual
    } catch {
        throw TestFailure(message: "expected throw \(expected), got \(error)", file: file, line: line)
    }
}

// Looser variant: only asserts the error description contains a marker
// substring (e.g. the case name). Use when the underlying error wraps a
// runtime detail (a system error string) that we don't want to pin.
func expectThrowsKind(
    _ expression: @autoclosure () throws -> some Any,
    _ kindMarker: String,
    file: String = #fileID, line: Int = #line
) throws {
    do {
        _ = try expression()
        throw TestFailure(message: "expected throw containing \"\(kindMarker)\", got no throw", file: file, line: line)
    } catch let actual as TestFailure {
        throw actual
    } catch {
        let rendered = "\(error)"
        if !rendered.localizedCaseInsensitiveContains(kindMarker) {
            throw TestFailure(
                message: "expected throw containing \"\(kindMarker)\", got \(rendered)",
                file: file, line: line
            )
        }
    }
}

// Generic sync-bridge so synchronous TestCase bodies can drive async
// production code without going through @main / per-test boilerplate.
// Mirrors the box+semaphore dance from RoundsAnalyzerIntegrationTests
// at a level any test can reuse.
private final class AsyncBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<T, Error>?
    func set(_ v: Result<T, Error>) { lock.lock(); defer { lock.unlock() }; value = v }
    func get() -> Result<T, Error>? { lock.lock(); defer { lock.unlock() }; return value }
}

func runAsync<T: Sendable>(
    _ work: @escaping @Sendable () async throws -> T,
    file: String = #fileID, line: Int = #line
) throws -> T {
    let box = AsyncBox<T>()
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        do { box.set(.success(try await work())) }
        catch { box.set(.failure(error)) }
        sem.signal()
    }
    sem.wait()
    switch box.get() {
    case .some(.success(let v)): return v
    case .some(.failure(let e)): throw e
    case .none: throw TestFailure(message: "async task never completed", file: file, line: line)
    }
}

struct TestCase: Sendable {
    let name: String
    let run: @Sendable () throws -> Void
}

@main
struct TestRunner {
    static func main() {
        let allTests: [TestCase] =
            PathsTests.tests
            + DateFormatterTests.tests
            + RecordArgsTests.tests
            + ScanRecentRecordingsTests.tests
            + ConcatenatorTests.tests
            + RecordingPathsTests.tests
            + RecordingRotatorTests.tests
            + DeleteLegacyRawsTests.tests
            + CLISubcommandsTests.tests
            + URLFromCLIPathTests.tests
            + DiagnosticsFormatterTests.tests
            + MenuFormattingTests.tests
            + TFTMatchLogTests.tests
            + TFTLogReaderTests.tests

        // Optional substring filter for iterating on a single test. Usage:
        //   swift run TFTRecorderTests rotation
        //   swift run TFTRecorderTests "recordings folder"
        let args = CommandLine.arguments.dropFirst()
        let filter = args.joined(separator: " ")
        let tests = filter.isEmpty
            ? allTests
            : allTests.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        if tests.isEmpty {
            print("no tests matched filter \"\(filter)\"")
            exit(1)
        }

        var passed = 0
        var failed: [(String, Error)] = []

        for test in tests {
            do {
                try test.run()
                passed += 1
                print("  ok — \(test.name)")
            } catch {
                failed.append((test.name, error))
                print("  FAIL — \(test.name)")
                print("    \(error)")
            }
        }

        let summary = "\n\(passed) passed, \(failed.count) failed, \(tests.count) total"
        print(summary)
        if !failed.isEmpty {
            exit(1)
        }
    }
}
