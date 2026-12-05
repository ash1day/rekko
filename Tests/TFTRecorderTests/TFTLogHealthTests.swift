import Foundation
import Testing
import TFTRecorder

// Matches are noticed only through TFT.log. When it is missing or no longer
// reads as expected, recording stops without a word unless this speaks up.
struct TFTLogHealthTests {
    @Test("a client running for a while without a log is a problem")
    func aClientRunningForAWhileWithoutALogIsAProblem() {
        let problem = TFTLogHealth.problem(clientRunningFor: 300, foundLog: false, sawBrowse: false)
        #expect(problem == .missing)
    }

    @Test("a log without a single browse line is a problem")
    func aLogWithoutASingleBrowseLineIsAProblem() {
        let problem = TFTLogHealth.problem(clientRunningFor: 300, foundLog: true, sawBrowse: false)
        #expect(problem == .unrecognized)
    }

    @Test("a log with a browse line is fine") func aLogWithABrowseLineIsFine() {
        #expect(TFTLogHealth.problem(clientRunningFor: 300, foundLog: true, sawBrowse: true) == nil)
    }

    @Test("a client that just launched gets time to write its log")
    func aClientThatJustLaunchedGetsTimeToWriteItsLog() {
        let justLaunched = TFTLogHealth.grace - 1
        #expect(TFTLogHealth.problem(clientRunningFor: justLaunched, foundLog: false, sawBrowse: false) == nil)
    }

    @Test("no log is expected while TFT is not running") func noLogIsExpectedWhileTFTIsNotRunning() {
        #expect(TFTLogHealth.problem(clientRunningFor: nil, foundLog: false, sawBrowse: false) == nil)
    }
}
