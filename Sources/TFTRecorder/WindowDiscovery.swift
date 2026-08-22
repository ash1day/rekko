import Foundation
import ScreenCaptureKit

enum WindowDiscoveryError: Error, CustomStringConvertible {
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
}

struct CaptureTarget {
    let display: SCDisplay
    let application: SCRunningApplication
    let window: SCWindow  // used for sourceRect cropping; required so we never fall back to whole-display capture
}

struct WindowDiscovery {
    // GameClient briefly registers stub windows (zero-frame placeholders) during
    // launch, before the actual game viewport is drawn. We must not pick one of
    // those — the recorder downstream would compute a 0×0 sourceRect and crash
    // AVAssetWriter. Anything smaller than 200×200 is unambiguously a stub or a
    // dock/icon window, so reject it and let auto-record poll for the real one.
    static let minWindowSide: CGFloat = 200

    static func shareableContent() async throws -> SCShareableContent {
        // onScreenWindowsOnly: false is required — TFT in fullscreen/borderless lives in
        // its own Space and is filtered out when true. Verified empirically on macOS Tahoe
        // with the GameClient (com.riotgames.LeagueofLegends.GameClient) window.
        try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
    }

    static func listWindows() async throws -> [WindowInfo] {
        let content = try await shareableContent()
        return content.windows.map(WindowInfo.init)
    }

    static func findLoLTarget() async throws -> CaptureTarget {
        let content = try await shareableContent()

        // GameClient is the in-match process. LeagueClient (launcher/lobby) is always present;
        // we specifically want GameClient.
        let bundleID = GameClientWatcher.gameClientBundleID
        guard let app = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else {
            throw WindowDiscoveryError.noMatchingApplication(query: bundleID)
        }

        let appWindows = content.windows
            .filter { $0.owningApplication?.processID == app.processID }
            .filter { $0.frame.width >= Self.minWindowSide && $0.frame.height >= Self.minWindowSide }
        guard let largestWindow = appWindows.sorted(by: { ($0.frame.width * $0.frame.height) > ($1.frame.width * $1.frame.height) }).first else {
            // GameClient process exists but has no usable window yet — either the
            // game viewport isn't drawn (typical right after launch) or only stub
            // windows are present. The auto-record path polls until this succeeds;
            // we must NOT silently fall back to a stub window or whole-display capture.
            throw WindowDiscoveryError.noMatchingWindow(query: bundleID)
        }

        guard let display = content.displays.first else {
            throw WindowDiscoveryError.noDisplayAvailable
        }

        return CaptureTarget(display: display, application: app, window: largestWindow)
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
