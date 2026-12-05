import ServiceManagement
import Testing
@testable import TFTRecorder

struct LaunchAtLoginTests {
    @Test("a login item waiting for approval shows as on and asks for the approval")
    func aLoginItemWaitingForApprovalShowsAsOnAndAsksForTheApproval() {
        // macOS can hold a registered login item until the user allows it in
        // System Settings; until then it does not launch at login.
        #expect(LaunchAtLogin.state(for: .requiresApproval) == .init(isOn: true, needsApproval: true))
    }

    @Test("an enabled login item shows as on") func anEnabledLoginItemShowsAsOn() {
        #expect(LaunchAtLogin.state(for: .enabled) == .init(isOn: true, needsApproval: false))
    }

    @Test("an unregistered login item shows as off") func anUnregisteredLoginItemShowsAsOff() {
        #expect(LaunchAtLogin.state(for: .notRegistered) == .init(isOn: false, needsApproval: false))
        #expect(LaunchAtLogin.state(for: .notFound) == .init(isOn: false, needsApproval: false))
    }
}
