import Foundation
import Testing
@testable import TFTRecorder

struct TFTClientTests {
    // The Riot Client starts TFT, so macOS has no launch date for it.
    @Test("a client without a launch date is timed from its process start")
    func timesFromProcessStartWithoutLaunchDate() {
        let now = Date()

        let running = TFTClient.runningFor(launchDate: nil, processStart: now.addingTimeInterval(-1), now: now)

        #expect(running == 1)
    }

    @Test("a client that exits while being checked counts as not running")
    func notRunningWithoutAnyStart() {
        #expect(TFTClient.runningFor(launchDate: nil, processStart: nil, now: Date()) == nil)
    }
}
