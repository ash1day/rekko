import Foundation
import TFTRecorder

enum RecordArgsTests {
    static let tests: [TestCase] = [
        TestCase(name: "empty args gives defaults") {
            let parsed = CLI.parseRecordArgs([])
            try expectEqual(parsed.seconds, 10)
            try expectEqual(parsed.output, defaultOutputURL(filename: "test.mp4"))
            try expectNil(parsed.matchQuery)
        },
        TestCase(name: "fully specified args override defaults") {
            let parsed = CLI.parseRecordArgs(["--seconds", "5", "--output", "/tmp/x.mp4", "--match", "safari"])
            try expectEqual(parsed.seconds, 5)
            try expectEqual(parsed.output.path, "/tmp/x.mp4")
            try expectEqual(parsed.matchQuery, "safari")
        },
        TestCase(name: "--output expands ~ to absolute path") {
            let parsed = CLI.parseRecordArgs(["--output", "~/foo.mp4"])
            try expectTrue(parsed.output.path.hasPrefix("/"))
            try expectEqual(parsed.output.lastPathComponent, "foo.mp4")
            try expectTrue(!parsed.output.path.contains("~"))
        },
        TestCase(name: "non-numeric --seconds falls back to default") {
            let parsed = CLI.parseRecordArgs(["--seconds", "abc"])
            try expectEqual(parsed.seconds, 10)
        },
        TestCase(name: "trailing --seconds without value keeps default") {
            let parsed = CLI.parseRecordArgs(["--seconds"])
            try expectEqual(parsed.seconds, 10)
        },
        TestCase(name: "unknown flag is ignored and does not consume next arg") {
            let parsed = CLI.parseRecordArgs(["--bogus", "--seconds", "5"])
            try expectEqual(parsed.seconds, 5)
        },
    ]
}
