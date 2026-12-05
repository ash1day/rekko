import AppKit
import CoreGraphics
import Foundation

@MainActor
enum ScreenCapturePermission {
    // System Settings deeplink for the Screen & System Audio Recording pane;
    // falls back to the top-level Privacy pane if the anchor isn't recognised.
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!

    // Block app startup until screen recording access is granted. On first launch
    // CGRequestScreenCaptureAccess triggers the consent dialog and returns true
    // once the user approves. If the user has previously denied, that call returns
    // false without re-prompting, and we show an alert directing them to System
    // Settings. Without permission the app can't do its one job, so we terminate
    // rather than silently fail inside the auto-record retry loop.
    static func ensureGranted() {
        if CGPreflightScreenCaptureAccess() { return }
        if CGRequestScreenCaptureAccess() { return }

        let alert = NSAlert()
        alert.messageText = "Screen Recording permission required"
        alert.informativeText = """
            \(AppIdentity.name) needs permission to record the screen to capture the game.

            Turn it on in System Settings → Privacy & Security → Screen & System Audio Recording, then open \(AppIdentity.name) again.
            """
        // A menu bar app is never active on its own; without this the alert
        // opens behind whatever window has focus.
        NSApp.activate()
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Quit")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(settingsURL)
        }
        AppLogger.error("screen recording permission denied — terminating")
        NSApp.terminate(nil)
    }
}
