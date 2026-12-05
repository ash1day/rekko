import Foundation
import Testing
import TFTRecorder

struct RecordArgsTests {
    @Test("empty args gives defaults") func emptyArgsGivesDefaults() {
        let parsed = CLI.parseRecordArgs([])
        #expect(parsed.seconds == 10)
        #expect(parsed.output == defaultOutputURL(filename: "test.mp4"))
        #expect(parsed.matchQuery == nil)
    }

    @Test("fully specified args override defaults") func fullySpecifiedArgsOverrideDefaults() {
        let parsed = CLI.parseRecordArgs(["--seconds", "5", "--output", "/tmp/x.mp4", "--match", "safari"])
        #expect(parsed.seconds == 5)
        #expect(parsed.output.path == "/tmp/x.mp4")
        #expect(parsed.matchQuery == "safari")
    }

    @Test("--output expands ~ to absolute path") func outputExpandsToAbsolutePath() {
        let parsed = CLI.parseRecordArgs(["--output", "~/foo.mp4"])
        #expect(parsed.output.path.hasPrefix("/"))
        #expect(parsed.output.lastPathComponent == "foo.mp4")
        #expect(!parsed.output.path.contains("~"))
    }

    @Test("non-numeric --seconds falls back to default") func nonNumericSecondsFallsBackToDefault() {
        let parsed = CLI.parseRecordArgs(["--seconds", "abc"])
        #expect(parsed.seconds == 10)
    }

    @Test("--seconds that is not positive falls back to default") func secondsThatIsNotPositiveFallsBackToDefault() {
        // Task.sleep traps on a negative duration.
        #expect(CLI.parseRecordArgs(["--seconds", "-5"]).seconds == 10)
        #expect(CLI.parseRecordArgs(["--seconds", "0"]).seconds == 10)
    }

    @Test("trailing --seconds without value keeps default") func trailingSecondsWithoutValueKeepsDefault() {
        let parsed = CLI.parseRecordArgs(["--seconds"])
        #expect(parsed.seconds == 10)
    }

    @Test("unknown flag is ignored and does not consume next arg") func unknownFlagIsIgnoredAndDoesNotConsumeNextArg() {
        let parsed = CLI.parseRecordArgs(["--bogus", "--seconds", "5"])
        #expect(parsed.seconds == 5)
    }
}
