// What a new user must have in place before a match can be recorded. The
// setup window shows it on first launch and whenever recording is blocked.
struct SetupFacts: Equatable {
    var screenRecordingAllowed: Bool
    var tftInstalled: Bool
    var windowMode: TFTWindowMode?
    var logProblem: TFTLogProblem?
}

enum SetupChecklist {
    enum Kind: CaseIterable { case screenRecording, tftInstalled, windowMode, matchLog }
    enum State: Equatable { case done, needsAction, unknown }

    struct Item: Equatable, Identifiable {
        let kind: Kind
        let state: State
        var id: Kind { kind }
    }

    // Without screen recording nothing can be recorded at all, so the
    // checklist comes back until it is allowed.
    static func showsAtLaunch(firstLaunch: Bool, facts: SetupFacts) -> Bool {
        firstLaunch || !facts.screenRecordingAllowed
    }

    static func items(for facts: SetupFacts) -> [Item] {
        Kind.allCases.map { Item(kind: $0, state: state(of: $0, facts)) }
    }

    private static func state(of kind: Kind, _ facts: SetupFacts) -> State {
        switch kind {
        case .screenRecording: facts.screenRecordingAllowed ? .done : .needsAction
        case .tftInstalled: facts.tftInstalled ? .done : .needsAction
        case .windowMode:
            switch facts.windowMode {
            case .windowed: .done
            case .fullscreen, .borderless: .needsAction
            case nil: .unknown
            }
        case .matchLog: facts.logProblem == nil ? .done : .needsAction
        }
    }
}
