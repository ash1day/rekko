import Foundation
import TFTRecorder

enum URLFromCLIPathTests {
    static let tests: [TestCase] = [
        TestCase(name: "fromCLIPath expands leading tilde to home directory") {
            let url = URL.fromCLIPath("~/foo/bar.mp4")
            let expected = (("~/foo/bar.mp4") as NSString).expandingTildeInPath
            try expectEqual(url.path, expected)
            try expectTrue(url.isFileURL)
            try expectTrue(url.path.hasPrefix(NSHomeDirectory()))
        },
        TestCase(name: "fromCLIPath leaves absolute paths untouched") {
            let url = URL.fromCLIPath("/tmp/recording.mp4")
            try expectEqual(url.path, "/tmp/recording.mp4")
            try expectTrue(url.isFileURL)
        },
        TestCase(name: "fromCLIPath returns file URL for relative paths") {
            let url = URL.fromCLIPath("relative/path.mp4")
            try expectTrue(url.isFileURL)
            try expectEqual(url.lastPathComponent, "path.mp4")
        },
        TestCase(name: "fromCLIPath only expands a leading tilde") {
            // `~` mid-string is not a home reference — NSString matches
            // shell behaviour and leaves it alone.
            let url = URL.fromCLIPath("/tmp/has~tilde.mp4")
            try expectEqual(url.path, "/tmp/has~tilde.mp4")
        },
        TestCase(name: "fromCLIPath handles empty string as file URL") {
            // Mirrors the prior `(raw as NSString).expandingTildeInPath`
            // behaviour: empty in, empty out, wrapped as a file URL.
            let url = URL.fromCLIPath("")
            try expectTrue(url.isFileURL)
        },
    ]
}
