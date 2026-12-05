import Testing
@testable import TFTRecorder

private let ready = SetupFacts(screenRecordingAllowed: true, tftInstalled: true, windowMode: .windowed, logProblem: nil)

// What a new user must have in place before a match gets recorded, shown on
// first launch and whenever something is missing.
struct SetupChecklistTests {
    @Test("with everything in place, every item is done") func withEverythingInPlaceEveryItemIsDone() {
        #expect(SetupChecklist.items(for: ready).allSatisfy { $0.state == .done })
    }

    @Test("each missing piece asks for action") func eachMissingPieceAsksForAction() {
        var facts = ready
        facts.screenRecordingAllowed = false
        facts.tftInstalled = false
        facts.windowMode = .borderless
        facts.logProblem = .unrecognized
        #expect(SetupChecklist.items(for: facts).allSatisfy { $0.state == .needsAction })
    }

    @Test("a window mode TFT has not written yet is unknown, not wrong")
    func aWindowModeTFTHasNotWrittenYetIsUnknown() {
        // The settings file appears once TFT has run.
        var facts = ready
        facts.windowMode = nil
        #expect(SetupChecklist.items(for: facts).first { $0.kind == .windowMode }?.state == .unknown)
    }

    @Test("a log TFT has not written yet is unknown, not fine")
    func aLogTFTHasNotWrittenYetIsUnknown() {
        // Without a log nothing says matches will be noticed.
        var facts = ready
        facts.logFound = false
        #expect(SetupChecklist.items(for: facts).first { $0.kind == .matchLog }?.state == .unknown)
    }

    @Test("the checklist opens on first launch and whenever recording is not allowed")
    func theChecklistOpensOnFirstLaunchAndWheneverRecordingIsNotAllowed() {
        var blocked = ready
        blocked.screenRecordingAllowed = false
        #expect(SetupChecklist.showsAtLaunch(firstLaunch: true, facts: ready))
        #expect(SetupChecklist.showsAtLaunch(firstLaunch: false, facts: blocked))
        #expect(!SetupChecklist.showsAtLaunch(firstLaunch: false, facts: ready))
    }
}
