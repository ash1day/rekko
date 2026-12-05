import ServiceManagement

// How the "Launch at Login" toggle reads SMAppService.
enum LaunchAtLogin {
    struct State: Equatable {
        let isOn: Bool
        let needsApproval: Bool
    }

    static func state(for status: SMAppService.Status) -> State {
        // A registered item can wait for the user to allow it in System
        // Settings; it is on as far as the toggle goes, but does not launch yet.
        let registered = status == .enabled || status == .requiresApproval
        return State(isOn: registered, needsApproval: status == .requiresApproval)
    }
}
