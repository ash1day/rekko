import AppKit
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
    private static let setupShownKey = "setupShown"

    let viewModel: RecorderViewModel
    private let setupWindow: SetupWindowController
    private var signalSource: DispatchSourceSignal?

    override init() {
        // Before the view model reads the recordings folder.
        PreferencesMigration.runOnce()
        viewModel = RecorderViewModel()
        setupWindow = SetupWindowController(viewModel: viewModel)
        super.init()
        viewModel.onShowSetup = { [setupWindow] in setupWindow.show() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        quitOnSIGTERM()
        // Without screen recording the app runs but cannot record; the setup
        // window says what to do instead of an alert that quits the app.
        let firstLaunch = !UserDefaults.standard.bool(forKey: Self.setupShownKey)
        let facts = viewModel.setupFacts()
        if !facts.screenRecordingAllowed {
            AppLogger.error("screen recording is not allowed")
            ScreenCapturePermission.request()
        }
        if SetupChecklist.showsAtLaunch(firstLaunch: firstLaunch, facts: facts) {
            UserDefaults.standard.set(true, forKey: Self.setupShownKey)
            setupWindow.show()
        }
    }

    // Quit, log out, restart and shut down all come through here. The
    // recording in progress is finished and saved before the app goes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppLogger.info("terminating")
        Task {
            await viewModel.terminate()
            AppLogger.info("ready to terminate")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // Our own way to quit. terminate() waits in a nested run loop for the reply
    // that a main-actor task sends once the recording is saved. Called while
    // the main queue is draining (a dispatch source, a task, a SwiftUI action
    // delivered through the queue), that task could never run: the app would
    // hang with the recording unsaved. From the run loop's own block list the
    // main queue keeps draining.
    static func quit() {
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    // `kill` and launchd send SIGTERM, which would otherwise end the process
    // on the spot; route it through the same orderly quit.
    private func quitOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { Self.quit() }
        source.resume()
        signalSource = source
    }
}

public struct MenuBarApp: App {
    @NSApplicationDelegateAdaptor(MenuBarAppDelegate.self) var delegate

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            MenuContent(viewModel: delegate.viewModel)
        } label: {
            MenuBarIcon(viewModel: delegate.viewModel)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(viewModel: delegate.viewModel)
        }
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        // A problem stays visible even when notifications are turned off.
        let symbol = viewModel.isRecording ? "record.circle.fill"
            : viewModel.hasProblem ? "exclamationmark.triangle" : "video"
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
    }
}

struct MenuContent: View {
    @ObservedObject var viewModel: RecorderViewModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        RefreshTrigger(viewModel: viewModel)
        statusLine

        if viewModel.status.activity == .idle {
            Button("Start Recording") { viewModel.toggle() }
                .keyboardShortcut("r")
        } else {
            Button("Stop Recording") { viewModel.toggle() }
                .keyboardShortcut("r")
        }

        Toggle("Record TFT Matches Automatically", isOn: $viewModel.autoRecord)

        Divider()

        if let url = currentOrLastURL {
            Button("Show \(url.lastPathComponent) in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }

        if !viewModel.recentRecordings.isEmpty {
            // Clicking a file reveals it in Finder.
            Menu("Recent Recordings") {
                ForEach(viewModel.recentRecordings, id: \.self) { url in
                    Button(url.lastPathComponent) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
        }

        Button("Open Recordings Folder") {
            viewModel.openRecordingsFolder()
        }

        if viewModel.hasProblem {
            Divider()
            if let problem = viewModel.logProblem { Text(problem.message) }
            if viewModel.unrecordableWindowMode != nil { Text("TFT is not in Windowed mode, so the recording stops whenever you switch away.") }
            if let problem = viewModel.status.lastError { Text(problem.message) }
            Button("Show Setup Checklist…") { viewModel.showSetup() }
        }

        Divider()

        Button("Settings…") {
            // A menu bar app is not active on its own, and its windows would
            // open behind the frontmost app's.
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")

        Button("About \(AppIdentity.name)") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(options: [.credits: AboutCredits.text])
        }

        Button("Quit") {
            MenuBarAppDelegate.quit()
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder
    private var statusLine: some View {
        switch viewModel.status.activity {
        case .idle:
            Text("Idle")
        case .waitingForWindow:
            Text("Waiting for the TFT window…")
        case let .recording(startedAt, _):
            // Computed when the menu is built, which happens each time it opens.
            // No live ticking: republishing every second rebuilds the open menu
            // and closes whatever submenu the pointer is in.
            let elapsed = MenuFormatting.formatElapsed(Int(Date().timeIntervalSince(startedAt)))
            Text("Recording \(elapsed)")
        }
    }

    private var currentOrLastURL: URL? {
        if case let .recording(_, url) = viewModel.status.activity {
            return url
        }
        return viewModel.status.lastRecording
    }
}

// A zero-height view that reloads the recent-recordings list (and the login
// item's state) each time the menu opens.
// SwiftUI's MenuBarExtra has no open callback, but views are rebuilt on open so onAppear
// fires reliably.
private struct RefreshTrigger: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                viewModel.refreshRecentRecordings()
                viewModel.refreshLaunchAtLogin()
            }
    }
}
