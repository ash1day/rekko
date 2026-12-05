import AppKit
import SwiftUI

// The setup checklist, shown on first launch and whenever recording is
// blocked. It re-checks every couple of seconds, so an item turns green as
// soon as the user has fixed it.
struct SetupView: View {
    @ObservedObject var viewModel: RecorderViewModel
    // Not @State: that is a macro in this SDK, and the Command Line Tools
    // ship no SwiftUI macro plugin.
    @ObservedObject var checks: SetupChecks

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set Up \(AppIdentity.name)")
                .font(.title2.bold())
            Text("The app records your Teamfight Tactics matches by itself. It needs these in place:")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let facts = checks.facts {
                ForEach(SetupChecklist.items(for: facts)) { item in
                    SetupRow(item: item, facts: facts, viewModel: viewModel)
                }
            }

            Divider()
            if viewModel.launchAtLoginAvailable {
                Toggle("Launch at login, so no match is missed", isOn: $viewModel.launchAtLogin)
            }
            Text("Notifications tell you when a recording could not be made or saved; allow them when macOS asks.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 520)
        .task {
            while !Task.isCancelled {
                checks.facts = viewModel.setupFacts()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct SetupRow: View {
    let item: SetupChecklist.Item
    let facts: SetupFacts
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.title3)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if item.state != .done, let action {
                    Button(action.label, action: action.run)
                }
            }
        }
    }

    private var symbol: String {
        switch item.state {
        case .done: "checkmark.circle.fill"
        case .needsAction: "exclamationmark.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch item.state {
        case .done: .green
        case .needsAction: .orange
        case .unknown: .secondary
        }
    }

    private var title: String {
        switch item.kind {
        case .screenRecording: String(localized: "Screen recording")
        case .tftInstalled: String(localized: "Teamfight Tactics")
        case .windowMode: String(localized: "TFT in Windowed mode")
        case .matchLog: String(localized: "TFT's log")
        }
    }

    private var detail: String {
        switch (item.kind, item.state) {
        case (.screenRecording, .done):
            String(localized: "Allowed.")
        case (.screenRecording, _):
            String(localized: "Allow \(AppIdentity.name) in System Settings → Privacy & Security → Screen & System Audio Recording. macOS then asks to reopen the app.")
        case (.tftInstalled, .done):
            String(localized: "Installed.")
        case (.tftInstalled, _):
            String(localized: "The standalone Teamfight Tactics app is not installed. TFT played from the League of Legends client is not detected.")
        case (.windowMode, .done):
            String(localized: "TFT runs in a window, which can be recorded continuously.")
        case (.windowMode, .unknown):
            String(localized: "Open TFT once; then this shows its window mode.")
        case (.windowMode, _):
            String(localized: "Fullscreen and Borderless stop the recording whenever you switch away. In TFT: Settings → Video → Window Mode → Windowed.")
        case (.matchLog, .done):
            String(localized: "Matches are noticed from TFT's log (~/Library/Logs/TFT/TFT.log). Only the lines where a match starts and ends are used; nothing leaves your Mac.")
        case (.matchLog, .unknown):
            String(localized: "Open TFT once; then this shows whether its log can be read.")
        case (.matchLog, _):
            String(localized: "TFT's log is missing or no longer reads as expected, so matches are not noticed. You can still record from the menu.")
        }
    }

    private var action: (label: String, run: () -> Void)? {
        switch item.kind {
        case .screenRecording:
            (String(localized: "Open System Settings"), {
                ScreenCapturePermission.request()
                ScreenCapturePermission.openSettings()
            })
        case .tftInstalled:
            (String(localized: "Get Teamfight Tactics"), {
                NSWorkspace.shared.open(URL(string: "https://teamfighttactics.leagueoflegends.com/")!)
            })
        case .windowMode, .matchLog:
            nil
        }
    }
}

@MainActor
final class SetupChecks: ObservableObject {
    @Published var facts: SetupFacts?
}

// Owns the setup window. A menu bar app has no window of its own, so it is
// built here and brought to the front.
@MainActor
final class SetupWindowController {
    private var window: NSWindow?
    private let viewModel: RecorderViewModel

    init(viewModel: RecorderViewModel) {
        self.viewModel = viewModel
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(viewModel: viewModel, checks: SetupChecks())))
            window.title = String(localized: "Setup")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        // activate() is only a request since macOS 14, and the frontmost app
        // keeps the front; a menu bar app's window must still be seen.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}
