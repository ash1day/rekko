import AppKit
import Foundation
import ServiceManagement
import SwiftUI

// The menu's view of the recorder. The recording itself is the coordinator's;
// this feeds it events (TFT.log, the client quitting, the menu) and publishes
// what it reports.
@MainActor
final class RecorderViewModel: ObservableObject {
    // How often TFT.log is checked for match edges. The browse to the game
    // server comes 17–32 s before the match itself starts (InGame), so
    // noticing it a few seconds late loses no gameplay; at the end it only
    // adds a few seconds of the end-of-game screen.
    private static let logPollInterval: Duration = .seconds(5)
    // Drives the search for the TFT window while a recording waits for it.
    private static let tickInterval: Duration = .seconds(1)

    @Published private(set) var status = RecorderStatus()
    @Published private(set) var logProblem: TFTLogProblem?
    @Published private(set) var recentRecordings: [URL] = []
    @Published var autoRecord: Bool {
        didSet {
            UserDefaults.standard.set(autoRecord, forKey: autoRecordDefaultsKey)
            coordinator.autoRecord = autoRecord
        }
    }
    @Published var launchAtLogin: Bool = false {
        didSet {
            guard !suppressLaunchAtLoginWrite else { return }
            applyLaunchAtLogin()
        }
    }
    @Published private(set) var launchAtLoginAvailable: Bool = true
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published private(set) var recordingsFolder: URL = recordingsRoot()
    @Published var autoRotationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoRotationEnabled, forKey: recordingsAutoRotationEnabledKey)
            scheduleRotationSweep()
        }
    }
    @Published var autoRotationLimitGB: Int {
        didSet {
            UserDefaults.standard.set(autoRotationLimitGB, forKey: recordingsAutoRotationLimitGBKey)
            scheduleRotationSweep()
        }
    }

    private let backend = ScreenCaptureBackend()
    private let coordinator: RecordingCoordinator
    private var suppressLaunchAtLoginWrite = false
    private let clientWatcher = TFTClientWatcher()
    private let matchWatcher = TFTMatchWatcher()
    private let launchedAt = Date()

    var isRecording: Bool { status.isRecording }
    var hasProblem: Bool { status.lastError != nil || logProblem != nil }

    init() {
        coordinator = RecordingCoordinator(backend: backend, recordingsRoot: Self.usableRecordingsRoot)
        let autoRecord = UserDefaults.standard.object(forKey: autoRecordDefaultsKey) as? Bool ?? true
        self.autoRecord = autoRecord
        self.autoRotationEnabled = UserDefaults.standard.bool(forKey: recordingsAutoRotationEnabledKey)
        self.autoRotationLimitGB = UserDefaults.standard.object(forKey: recordingsAutoRotationLimitGBKey)
            as? Int ?? recordingsAutoRotationDefaultLimitGB
        coordinator.autoRecord = autoRecord
        coordinator.onStatusChange = { [weak self] in self?.statusChanged($0) }
        initializeLaunchAtLogin()
        Notifier.requestAuthorizationIfNeeded()
        Diagnostics.shared.startGlobalObservers()
        AppLogger.info("app launched, autoRecord=\(autoRecord)")

        recoverInterruptedRecordings()
        scheduleRotationSweep()
        // Quitting or crashing out of a match writes no browse back to a local
        // map, so a match also ends when the client process does.
        clientWatcher.onTerminate = { [weak self] in
            AppLogger.info("TFT client terminated")
            self?.coordinator.send(.matchEnded)
        }
        clientWatcher.start()
        watchMatches()
        tick()
    }

    // Polls TFT.log for the life of the app. The first poll reads the log so
    // far, which catches a match that was already on when the app launched;
    // its stale edges are not replayed.
    private func watchMatches() {
        let watcher = matchWatcher
        Task { [weak self] in
            let inMatch = await watcher.poll().inMatch && TFTClient.isRunning()
            AppLogger.info("watching TFT.log, inMatch=\(inMatch)")
            if inMatch { self?.coordinator.send(.matchBegan) }
            while self != nil {
                try? await Task.sleep(for: Self.logPollInterval)
                let poll = await watcher.poll()
                for edge in poll.edges {
                    AppLogger.info("match \(edge)")
                    self?.coordinator.send(edge == .began ? .matchBegan : .matchEnded)
                }
                self?.setLogProblem(TFTLogHealth.problem(
                    clientRunningFor: TFTClient.runningFor(), foundLog: poll.foundLog, sawBrowse: poll.sawBrowse
                ))
            }
        }
    }

    private func setLogProblem(_ problem: TFTLogProblem?) {
        guard problem != logProblem else { return }
        logProblem = problem
        guard let problem else { return }
        AppLogger.error("TFT.log problem: \(problem)")
        Notifier.postFailure(title: AppIdentity.name, body: problem.message)
    }

    private func tick() {
        Task { [weak self] in
            while let coordinator = self?.coordinator {
                coordinator.send(.tick)
                try? await Task.sleep(for: Self.tickInterval)
            }
        }
    }

    private func statusChanged(_ new: RecorderStatus) {
        let old = status
        status = new
        if new.activity != old.activity {
            AppLogger.info("recorder: \(new.activity)")
        }
        if let problem = new.lastError, problem != old.lastError {
            AppLogger.error("recorder problem: \(problem)")
            Notifier.postFailure(title: AppIdentity.name, body: problem.message)
        }
        if new.lastRecording != old.lastRecording {
            refreshRecentRecordings()
            scheduleRotationSweep()
        }
    }

    func toggle() {
        coordinator.send(status.activity == .idle ? .startRequested : .stopRequested)
    }

    // Finishes the recording in progress, if any, and waits until it is saved.
    func terminate() async {
        coordinator.send(.terminate)
        await coordinator.settle()
    }

    // The chosen folder, or the default one while the drive it is on is not
    // connected.
    private static func usableRecordingsRoot() -> RecordingsRoot {
        let chosen = recordingsRoot()
        guard RecordingsFolder.isOnDisconnectedVolume(chosen) else { return RecordingsRoot(url: chosen) }
        return RecordingsRoot(url: defaultRecordingsRoot(), unavailable: chosen)
    }

    // Segments of a recording the app could not finish (a crash, a force quit,
    // a power cut) play up to their last fragment; save them now.
    private func recoverInterruptedRecordings() {
        let root = recordingsFolder
        let cutoff = launchedAt
        let backend = backend
        Task { [weak self] in
            let sessions = await Task.detached(priority: .utility) {
                InterruptedRecordings.find(in: root, modifiedBefore: cutoff)
            }.value
            for session in sessions {
                AppLogger.info("recovering an interrupted recording: \(session.originalURL.lastPathComponent)")
                if case .saved(let url) = await backend.finalize(session) {
                    Notifier.postSuccess(
                        title: AppIdentity.name,
                        body: "Saved \(url.lastPathComponent), which was interrupted before it finished."
                    )
                }
            }
            if !sessions.isEmpty { self?.refreshRecentRecordings() }
        }
    }

    // Off the main thread: the folder can hold years of recordings on a slow
    // external drive.
    func refreshRecentRecordings(limit: Int = 5) {
        let root = recordingsFolder
        Task { [weak self] in
            let recent = await Task.detached(priority: .userInitiated) {
                scanRecentRecordings(at: root, limit: limit)
            }.value
            if self?.recentRecordings != recent { self?.recentRecordings = recent }
        }
    }

    // Prompt the user for a new recordings destination. No-op if they cancel.
    // Safe to call mid-recording: the active session's output path was resolved
    // at start, so only the *next* recording lands in the new folder.
    func changeRecordingsFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Recordings Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = recordingsFolder
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: recordingsFolderDefaultsKey)
        recordingsFolder = url
        refreshRecentRecordings()
        AppLogger.info("recordings folder changed: \(url.path)")
    }

    func resetRecordingsFolder() {
        UserDefaults.standard.removeObject(forKey: recordingsFolderDefaultsKey)
        recordingsFolder = recordingsRoot()
        refreshRecentRecordings()
        AppLogger.info("recordings folder reset to default: \(recordingsFolder.path)")
    }

    // Capacity-based pruning, off the main actor so a large folder scan can't
    // stall the menu. Segments being written are .mov and never candidates.
    private func scheduleRotationSweep() {
        guard autoRotationEnabled else { return }
        let root = recordingsFolder
        let limitBytes = Int64(autoRotationLimitGB) * 1024 * 1024 * 1024
        Task { [weak self] in
            await Task.detached(priority: .utility) {
                RecordingRotator.rotate(root: root, limitBytes: limitBytes)
            }.value
            self?.refreshRecentRecordings()
        }
    }

    // SMAppService only works when the running binary is inside a .app bundle (CFBundleIdentifier
    // comes from the Info.plist, which the SwiftPM executable doesn't have). Detect that case and
    // disable the toggle gracefully when launched directly from .build/.
    private func initializeLaunchAtLogin() {
        launchAtLoginAvailable = Bundle.main.bundleIdentifier != nil
        refreshLaunchAtLogin()
    }

    // Also called when the menu opens: approval happens in System Settings.
    func refreshLaunchAtLogin() {
        guard launchAtLoginAvailable else { return }
        let state = LaunchAtLogin.state(for: SMAppService.mainApp.status)
        launchAtLoginNeedsApproval = state.needsApproval
        guard launchAtLogin != state.isOn else { return }
        suppressLaunchAtLoginWrite = true
        launchAtLogin = state.isOn
        suppressLaunchAtLoginWrite = false
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func applyLaunchAtLogin() {
        guard launchAtLoginAvailable else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            AppLogger.error("launch at login: \(error.localizedDescription)")
        }
        refreshLaunchAtLogin()
    }
}

extension TFTLogProblem {
    var message: String {
        switch self {
        case .missing:
            return "TFT is running but its log (~/Library/Logs/TFT/TFT.log) is missing, so matches cannot be noticed."
        case .unrecognized:
            return "TFT's log no longer reads as expected (a TFT update?), so matches cannot be noticed. Record by hand from the menu for now."
        }
    }
}

extension RecorderProblem {
    var message: String {
        switch self {
        case .windowNeverAppeared:
            return "The TFT window never appeared, so the match was not recorded."
        case .startFailed(let detail):
            return "Recording could not start: \(detail)"
        case .writerFailed(let detail):
            return "Writing the recording failed; it continues in a new file. \(detail)"
        case .stalled:
            return "No frames have come from TFT for a while. Is its window minimized?"
        case .saveFailed(let detail):
            return "The recording could not be saved; its parts were kept. \(detail)"
        case .recordingsFolderUnavailable(let path):
            return "\(path) is not available (is the drive connected?), so this recording went to the default folder."
        }
    }
}

@MainActor
final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
    let viewModel: RecorderViewModel
    private var signalSource: DispatchSourceSignal?

    override init() {
        // Before the view model reads the recordings folder.
        PreferencesMigration.runOnce()
        viewModel = RecorderViewModel()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        quitOnSIGTERM()
        // Not in RecorderViewModel.init: the permission alert's modal run loop
        // must not run inside SwiftUI's view-graph update.
        ScreenCapturePermission.ensureGranted()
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

    // `kill` and launchd send SIGTERM, which would otherwise end the process
    // on the spot; route it through the same orderly quit.
    private func quitOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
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

    var body: some View {
        RefreshTrigger(viewModel: viewModel)
        statusLine

        Button(viewModel.status.activity == .idle ? "Start Recording" : "Stop Recording") {
            viewModel.toggle()
        }
        .keyboardShortcut("r")

        Toggle("Auto Record TFT Matches", isOn: $viewModel.autoRecord)

        if viewModel.launchAtLoginAvailable {
            Toggle("Launch at Login", isOn: $viewModel.launchAtLogin)
            if viewModel.launchAtLoginNeedsApproval {
                Button("Allow Launch at Login in System Settings…") {
                    viewModel.openLoginItemsSettings()
                }
            }
        }

        Divider()

        if let url = currentOrLastURL {
            Text(url.lastPathComponent)
            Button("Reveal in Finder") {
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

        Menu("Recordings Folder") {
            Text(viewModel.recordingsFolder.path)
            Button("Open") {
                let folder = viewModel.recordingsFolder
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(folder)
            }
            Button("Change...") {
                viewModel.changeRecordingsFolder()
            }
            Button("Reset to Default") {
                viewModel.resetRecordingsFolder()
            }
        }

        Menu("Storage") {
            Toggle("Move Old Recordings to Trash", isOn: $viewModel.autoRotationEnabled)
            Picker("Keep Under", selection: $viewModel.autoRotationLimitGB) {
                Text("20 GB").tag(20)
                Text("50 GB").tag(50)
                Text("100 GB").tag(100)
                Text("200 GB").tag(200)
            }
            .disabled(!viewModel.autoRotationEnabled)
        }

        if viewModel.hasProblem {
            Divider()
            if let problem = viewModel.logProblem { Text(problem.message) }
            if let problem = viewModel.status.lastError { Text(problem.message) }
        }

        Divider()

        Button("Quit") {
            NSApp.terminate(nil)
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
            Text("Recording \(MenuFormatting.formatElapsed(Int(Date().timeIntervalSince(startedAt))))")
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
