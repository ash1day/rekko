import AppKit
import Foundation
import ServiceManagement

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
    // Set when a match starts with TFT in Fullscreen or Borderless mode.
    @Published private(set) var unrecordableWindowMode: TFTWindowMode?
    @Published private(set) var recentRecordings: [URL] = []
    // When the menu last opened: the elapsed time shown there is counted to
    // it. Not a live clock: republishing every second rebuilds the open menu
    // and closes whatever submenu the pointer is in.
    @Published private(set) var menuOpenedAt = Date()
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
            rotationSettingsChanged(wasOn: oldValue, oldLimitGB: autoRotationLimitGB) { [weak self] in
                self?.autoRotationEnabled = false
            }
        }
    }
    @Published var autoRotationLimitGB: Int {
        didSet {
            UserDefaults.standard.set(autoRotationLimitGB, forKey: recordingsAutoRotationLimitGBKey)
            let previous = oldValue
            rotationSettingsChanged(wasOn: autoRotationEnabled, oldLimitGB: previous) { [weak self] in
                self?.autoRotationLimitGB = previous
            }
        }
    }
    // Read by each recording as it starts (RecordingSettings.load).
    @Published var videoQuality: RecordingSettings.Quality {
        didSet { UserDefaults.standard.set(videoQuality.rawValue, forKey: videoQualityDefaultsKey) }
    }
    @Published var videoResolution: RecordingSettings.Resolution {
        didSet { UserDefaults.standard.set(videoResolution.rawValue, forKey: videoResolutionDefaultsKey) }
    }

    private let backend = ScreenCaptureBackend()
    private let coordinator: RecordingCoordinator
    private var suppressLaunchAtLoginWrite = false
    private let clientWatcher = TFTClientWatcher()
    private let matchWatcher = TFTMatchWatcher()
    // Whether the last poll found TFT's log, for the setup checklist.
    private var logFound = false
    private let launchedAt = Date()
    private var menuObserver: NSObjectProtocol?

    var isRecording: Bool { status.isRecording }
    var hasProblem: Bool { status.lastError != nil || logProblem != nil || unrecordableWindowMode != nil }

    init() {
        coordinator = RecordingCoordinator(backend: backend, recordingsRoot: Self.usableRecordingsRoot)
        let autoRecord = UserDefaults.standard.object(forKey: autoRecordDefaultsKey) as? Bool ?? true
        self.autoRecord = autoRecord
        self.autoRotationEnabled = UserDefaults.standard.bool(forKey: recordingsAutoRotationEnabledKey)
        self.autoRotationLimitGB = UserDefaults.standard.object(forKey: recordingsAutoRotationLimitGBKey)
            as? Int ?? recordingsAutoRotationDefaultLimitGB
        let settings = RecordingSettings.load()
        self.videoQuality = settings.quality
        self.videoResolution = settings.resolution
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
        watchMenu()
    }

    // MenuBarExtra has no open callback, and its view is not rebuilt when the
    // menu opens. The app has no menu bar of its own, so a menu that starts
    // tracking is the status menu.
    private func watchMenu() {
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.menuOpened() }
        }
    }

    // Polls TFT.log for the life of the app. The first poll reads the log so
    // far, which catches a match that was already on when the app launched;
    // its stale edges are not replayed.
    private func watchMatches() {
        let watcher = matchWatcher
        Task { [weak self] in
            let first = await watcher.poll()
            self?.logFound = first.foundLog
            let inMatch = first.inMatch && TFTClient.isRunning()
            AppLogger.info("watching TFT.log, inMatch=\(inMatch)")
            if inMatch {
                self?.checkWindowMode()
                self?.coordinator.send(.matchBegan)
            }
            while self != nil {
                try? await Task.sleep(for: Self.logPollInterval)
                let poll = await watcher.poll()
                for edge in poll.edges {
                    AppLogger.info("match \(edge)")
                    if edge == .began { self?.checkWindowMode() }
                    self?.coordinator.send(edge == .began ? .matchBegan : .matchEnded)
                }
                self?.logFound = poll.foundLog
                self?.setLogProblem(TFTLogHealth.problem(
                    clientRunningFor: TFTClient.runningFor(), foundLog: poll.foundLog, sawBrowse: poll.sawBrowse
                ))
            }
        }
    }

    // Fullscreen and Borderless put TFT in a Space of its own, and the capture
    // stalls whenever another Space is shown; say so when it matters.
    private func checkWindowMode() {
        let mode = Self.currentWindowMode()
        let unrecordable = mode == .fullscreen || mode == .borderless ? mode : nil
        guard unrecordable != unrecordableWindowMode else { return }
        unrecordableWindowMode = unrecordable
        guard unrecordable != nil else { return }
        AppLogger.error("TFT window mode: \(String(describing: mode))")
        Notifier.postFailure(title: AppIdentity.name, body: String(localized: "TFT is not in Windowed mode, so the recording stops whenever you switch away. In TFT: Settings → Video → Window Mode → Windowed."))
    }

    private static func currentWindowMode() -> TFTWindowMode? {
        (try? String(contentsOf: TFTWindowMode.settingsURL, encoding: .utf8)).flatMap(TFTWindowMode.parse)
    }

    func setupFacts() -> SetupFacts {
        SetupFacts(
            screenRecordingAllowed: ScreenCapturePermission.isGranted,
            tftInstalled: NSWorkspace.shared.urlForApplication(withBundleIdentifier: TFTClient.bundleID) != nil,
            windowMode: Self.currentWindowMode(),
            logProblem: logProblem,
            logFound: logFound
        )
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
    // connected or the folder cannot be written to.
    private static func usableRecordingsRoot() -> RecordingsRoot {
        let chosen = recordingsRoot()
        if !RecordingsFolder.isOnDisconnectedVolume(chosen), RecordingsFolder.isWritable(chosen) {
            return RecordingsRoot(url: chosen)
        }
        return RecordingsRoot(url: defaultRecordingsRoot(), unavailable: chosen)
    }

    // Recordings go to the default folder while the chosen one is unusable,
    // so both are looked in.
    private var foldersToScan: [URL] {
        RecordingsFolder.foldersToScan(chosen: recordingsFolder, fallback: defaultRecordingsRoot())
    }

    // Segments of a recording the app could not finish (a crash, a force quit,
    // a power cut) play up to their last fragment; save them now.
    private func recoverInterruptedRecordings() {
        let roots = foldersToScan
        let cutoff = launchedAt
        let backend = backend
        Task { [weak self] in
            let sessions = await Task.detached(priority: .utility) {
                roots.flatMap { InterruptedRecordings.find(in: $0, modifiedBefore: cutoff) }
            }.value
            for session in sessions {
                AppLogger.info("recovering an interrupted recording: \(session.originalURL.lastPathComponent)")
                if case .saved(let url) = await backend.finalize(session) {
                    Notifier.postSuccess(
                        title: AppIdentity.name,
                        body: String(localized: "Saved \(url.lastPathComponent), which was interrupted before it finished.")
                    )
                }
            }
            if !sessions.isEmpty { self?.refreshRecentRecordings() }
        }
    }

    func menuOpened() {
        menuOpenedAt = Date()
        refreshRecentRecordings()
        refreshLaunchAtLogin()
    }

    // Off the main thread: the folder can hold years of recordings on a slow
    // external drive.
    func refreshRecentRecordings(limit: Int = 5) {
        let roots = foldersToScan
        Task { [weak self] in
            let recent = await Task.detached(priority: .userInitiated) {
                scanRecentRecordings(in: roots, limit: limit)
            }.value
            if self?.recentRecordings != recent { self?.recentRecordings = recent }
        }
    }

    // Prompt the user for a new recordings destination. No-op if they cancel.
    // Safe to call mid-recording: the active session's output path was resolved
    // at start, so only the *next* recording lands in the new folder.
    func changeRecordingsFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Recordings Folder")
        panel.prompt = String(localized: "Choose")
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

    func openRecordingsFolder() {
        try? FileManager.default.createDirectory(at: recordingsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(recordingsFolder)
    }

    // Set by the app delegate, which owns the setup window.
    var onShowSetup: (() -> Void)?

    func showSetup() {
        onShowSetup?()
    }

    func resetRecordingsFolder() {
        UserDefaults.standard.removeObject(forKey: recordingsFolderDefaultsKey)
        recordingsFolder = recordingsRoot()
        refreshRecentRecordings()
        AppLogger.info("recordings folder reset to default: \(recordingsFolder.path)")
    }

    // Capacity-based pruning, off the main actor so a large folder scan can't
    // stall the menu. Segments being written are .mov and never candidates.
    // Turning rotation on, or lowering its limit, may move many recordings
    // at once; say how many and ask first. `undo` puts the setting back.
    private func rotationSettingsChanged(wasOn: Bool, oldLimitGB: Int, undo: @escaping () -> Void) {
        guard RecordingRotator.settingsChangeMovesRecordings(
            wasOn: wasOn, isOn: autoRotationEnabled, oldLimitGB: oldLimitGB, newLimitGB: autoRotationLimitGB
        ) else { return }
        let root = recordingsFolder
        let limitBytes = Int64(autoRotationLimitGB) * 1024 * 1024 * 1024
        Task { [weak self] in
            let plan = await Task.detached(priority: .userInitiated) {
                RecordingRotator.planDeletions(candidates: RecordingRotator.scanCandidates(at: root), limitBytes: limitBytes)
            }.value
            guard let self, !plan.isEmpty else { return }
            let bytes = plan.reduce(Int64(0)) { $0 + $1.sizeBytes }
            if RotationConfirmation.ask(count: plan.count, bytes: bytes) {
                self.scheduleRotationSweep()
            } else {
                undo()
            }
        }
    }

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
            return String(localized: "TFT is running but its log (~/Library/Logs/TFT/TFT.log) is missing, so matches cannot be noticed.")
        case .unrecognized:
            return String(localized: "TFT's log no longer reads as expected (a TFT update?), so matches cannot be noticed. Record by hand from the menu for now.")
        }
    }
}

extension RecorderProblem {
    var message: String {
        switch self {
        case .windowNeverAppeared:
            return String(localized: "The TFT window never appeared, so the match was not recorded.")
        case .startFailed(let detail):
            return String(localized: "Recording could not start: \(detail)")
        case .writerFailed(let detail):
            return String(localized: "Writing the recording failed; it continues in a new file. \(detail)")
        case .stalled:
            return String(localized: "No frames have come from TFT for a while. Is its window minimized?")
        case .saveFailed(let detail):
            return String(localized: "The recording could not be saved; its parts were kept. \(detail)")
        case .recordingsFolderUnavailable(let path):
            return String(localized: "\(path) is not available (is the drive connected?), so this recording went to the default folder.")
        }
    }
}
