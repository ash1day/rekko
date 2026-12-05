import Foundation
import Testing
import TFTRecorder

struct URLFromCLIPathTests {
    @Test("fromCLIPath expands leading tilde to home directory") func fromCLIPathExpandsLeadingTildeToHomeDirectory() {
        let url = URL.fromCLIPath("~/foo/bar.mp4")
        let expected = (("~/foo/bar.mp4") as NSString).expandingTildeInPath
        #expect(url.path == expected)
        #expect(url.isFileURL)
        #expect(url.path.hasPrefix(NSHomeDirectory()))
    }

    @Test("fromCLIPath leaves absolute paths untouched") func fromCLIPathLeavesAbsolutePathsUntouched() {
        let url = URL.fromCLIPath("/tmp/recording.mp4")
        #expect(url.path == "/tmp/recording.mp4")
        #expect(url.isFileURL)
    }

    @Test("fromCLIPath returns file URL for relative paths") func fromCLIPathReturnsFileURLForRelativePaths() {
        let url = URL.fromCLIPath("relative/path.mp4")
        #expect(url.isFileURL)
        #expect(url.lastPathComponent == "path.mp4")
    }

    @Test("fromCLIPath only expands a leading tilde") func fromCLIPathOnlyExpandsALeadingTilde() {
        // `~` mid-string is not a home reference — NSString matches
        // shell behaviour and leaves it alone.
        let url = URL.fromCLIPath("/tmp/has~tilde.mp4")
        #expect(url.path == "/tmp/has~tilde.mp4")
    }

    @Test("fromCLIPath handles empty string as file URL") func fromCLIPathHandlesEmptyStringAsFileURL() {
        // Mirrors the prior `(raw as NSString).expandingTildeInPath`
        // behaviour: empty in, empty out, wrapped as a file URL.
        let url = URL.fromCLIPath("")
        #expect(url.isFileURL)
    }
}
