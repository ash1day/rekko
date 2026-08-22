import Foundation
import TFTRecorder

enum MenuFormattingTests {
    static let tests: [TestCase] = [
        // formatElapsed
        TestCase(name: "formatElapsed renders zero seconds as 0:00") {
            try expectEqual(MenuFormatting.formatElapsed(0), "0:00")
        },
        TestCase(name: "formatElapsed pads seconds below 10 with a leading zero") {
            try expectEqual(MenuFormatting.formatElapsed(7), "0:07")
        },
        TestCase(name: "formatElapsed rolls over at 60 seconds into 1:00") {
            try expectEqual(MenuFormatting.formatElapsed(60), "1:00")
        },
        TestCase(name: "formatElapsed renders 2:05 for 125 seconds") {
            try expectEqual(MenuFormatting.formatElapsed(125), "2:05")
        },
        TestCase(name: "formatElapsed does not roll into hours past 60 minutes") {
            // Matches the existing menu behaviour — a 60+ minute recording
            // shows "60:00", not "1:00:00". Match is what's already on screen.
            try expectEqual(MenuFormatting.formatElapsed(3600), "60:00")
        },
    ]
}
