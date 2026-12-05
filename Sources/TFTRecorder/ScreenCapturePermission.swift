import AppKit
import CoreGraphics
import Foundation

enum ScreenCapturePermission {
    // System Settings deeplink for the Screen & System Audio Recording pane;
    // falls back to the top-level Privacy pane if the anchor isn't recognised.
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!

    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    // Shows the system's consent prompt the first time; after a denial it
    // returns at once without one, and only System Settings can change it.
    // macOS applies a new grant after the app is reopened.
    static func request() {
        _ = CGRequestScreenCaptureAccess()
    }

    @MainActor
    static func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}
