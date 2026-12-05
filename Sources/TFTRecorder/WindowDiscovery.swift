import Foundation
import ScreenCaptureKit

enum WindowDiscoveryError: LocalizedError, CustomStringConvertible {
    case noMatchingWindow(query: String)
    case noMatchingApplication(query: String)
    case noDisplayAvailable

    var description: String {
        switch self {
        case .noMatchingWindow(let q):
            return "No on-screen window matched query: \(q)"
        case .noMatchingApplication(let q):
            return "No running application matched query: \(q)"
        case .noDisplayAvailable:
            return "No SCDisplay available"
        }
    }

    var errorDescription: String? { description }
}

struct CaptureTarget {
    let display: SCDisplay
    let application: SCRunningApplication
    let window: SCWindow  // used for sourceRect cropping; required so we never fall back to whole-display capture
}

struct WindowDiscovery {
    // Besides its game window, TFT owns several full-width 30 pt strips with no
    // title (menu-bar-like stubs), and a window can be zero-sized for a moment
    // while it is created. Picking one would give AVAssetWriter a degenerate
    // size, so anything under 200×200 is skipped.
    static let minWindowSide: CGFloat = 200

    static func shareableContent() async throws -> SCShareableContent {
        // onScreenWindowsOnly: false keeps a window that lives in another Space
        // (fullscreen) or is momentarily off screen in the list.
        try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
    }

    static func listWindows() async throws -> [WindowInfo] {
        let content = try await shareableContent()
        return content.windows.map(WindowInfo.init)
    }

    static func findTFTTarget() async throws -> CaptureTarget {
        let content = try await shareableContent()

        let bundleID = TFTClient.bundleID
        guard let app = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else {
            throw WindowDiscoveryError.noMatchingApplication(query: bundleID)
        }

        let appWindows = content.windows
            .filter { $0.owningApplication?.processID == app.processID }
            .filter { $0.frame.width >= Self.minWindowSide && $0.frame.height >= Self.minWindowSide }
        guard let largestWindow = appWindows.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }) else {
            // Never fall back to a stub or to whole-display capture; the auto-record
            // path polls until a real window shows up.
            throw WindowDiscoveryError.noMatchingWindow(query: bundleID)
        }

        guard let displayIndex = CaptureGeometry.displayIndex(
            for: largestWindow.frame, among: content.displays.map(\.frame)
        ) else {
            throw WindowDiscoveryError.noDisplayAvailable
        }

        return CaptureTarget(display: content.displays[displayIndex], application: app, window: largestWindow)
    }

    static func findWindow(matching query: String) async throws -> SCWindow {
        let content = try await shareableContent()
        let lowered = query.lowercased()
        let match = content.windows.first { window in
            let title = (window.title ?? "").lowercased()
            let app = window.owningApplication?.applicationName.lowercased() ?? ""
            return title.contains(lowered) || app.contains(lowered)
        }
        guard let match else {
            throw WindowDiscoveryError.noMatchingWindow(query: query)
        }
        return match
    }
}

struct WindowInfo {
    let windowID: CGWindowID
    let title: String
    let appName: String
    let bundleID: String
    let frame: CGRect

    init(_ window: SCWindow) {
        self.windowID = window.windowID
        self.title = window.title ?? ""
        self.appName = window.owningApplication?.applicationName ?? "(unknown)"
        self.bundleID = window.owningApplication?.bundleIdentifier ?? "(unknown)"
        self.frame = window.frame
    }
}
