import AppKit
import CoreGraphics
import Foundation

@MainActor
enum ScreenCapturePermission {
    // System Settings deeplink for the Screen Recording pane. Stable across
    // Ventura/Sonoma/Sequoia; falls back to the top-level Privacy pane if the
    // anchor isn't recognised.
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
            TFTRecorder needs Screen Recording permission to capture the game.

            Grant it in System Settings → Privacy & Security → Screen Recording, then relaunch TFTRecorder.
            """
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
