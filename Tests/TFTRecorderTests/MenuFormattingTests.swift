import Foundation
import Testing
import TFTRecorder

struct MenuFormattingTests {
    // formatElapsed
    @Test("formatElapsed renders zero seconds as 0:00") func formatElapsedRendersZeroSecondsAs000() {
        #expect(MenuFormatting.formatElapsed(0) == "0:00")
    }

    @Test("formatElapsed pads seconds below 10 with a leading zero") func formatElapsedPadsSecondsBelow10WithALeadingZero() {
        #expect(MenuFormatting.formatElapsed(7) == "0:07")
    }

    @Test("formatElapsed rolls over at 60 seconds into 1:00") func formatElapsedRollsOverAt60SecondsInto100() {
        #expect(MenuFormatting.formatElapsed(60) == "1:00")
    }

    @Test("formatElapsed renders 2:05 for 125 seconds") func formatElapsedRenders205For125Seconds() {
        #expect(MenuFormatting.formatElapsed(125) == "2:05")
    }

    @Test("formatElapsed does not roll into hours past 60 minutes") func formatElapsedDoesNotRollIntoHoursPast60Minutes() {
        // Matches the existing menu behaviour — a 60+ minute recording
        // shows "60:00", not "1:00:00". Match is what's already on screen.
        #expect(MenuFormatting.formatElapsed(3600) == "60:00")
    }
}
