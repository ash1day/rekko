import AppKit
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class RecorderViewModel: ObservableObject {
    enum Status {
        case idle
        case recording(startedAt: Date, outputURL: URL)
    }

    // Auto-start polling: the TFT window normally exists long before a match
    // starts, but give it up to 60 seconds in case the client is still creating
    // it. Bail silently if the match ends first.
    private static let autoStartTimeout: Duration = .seconds(60)
    private static let autoStartPollInterval: Duration = .milliseconds(500)
    // How often TFT.log is checked for match edges. The browse to the game
    // server comes 17–32 s before the match itself starts (InGame), so
    // noticing it a few seconds late loses no gameplay; at the end it only
    // adds a few seconds of the end-of-game screen.
    private static let logPollInterval: Duration = .seconds(5)

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastError: String?
    @Published private(set) var lastRecordingURL: URL?
    @Published private(set) var recentRecordings: [URL] = []
    @Published var autoRecord: Bool {
        didSet {
            UserDefaults.standard.set(autoRecord, forKey: "autoRecord")
        }
    }
    @Published var launchAtLogin: Bool = false {
        didSet {
            guard !suppressLaunchAtLoginWrite else { return }
            applyLaunchAtLogin()
        }
    }
    @Published private(set) var launchAtLoginAvailable: Bool = true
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

    private var suppressLaunchAtLoginWrite = false
    private var recorder: Recorder?
    private var session: RecordingSession?
    // Guards handleWindowResize against re-entry while a stop+startAuto cycle is in
    // flight. Without this, a user dragging the window emits a frame change every
    // poll tick (~5s) and would queue up multiple restarts.
    private var resizeHandlingInFlight = false
    private let clientWatcher = TFTClientWatcher()
    private let matchWatcher = TFTMatchWatcher()
    // Mirrors TFT.log: true from the browse to the game server until the browse
    // back to a local map, or until the client quits.
    private var matchInProgress = false

    // A single recording session that may span multiple segment files. A segment ends
    // whenever SCStream dies with "Stream was stopped by the system" (error -3817); the
    // ViewModel immediately opens a fresh Recorder into partN+1 and keeps the session
    // alive. On final stop, all segments are passthrough-concatenated into originalURL.
    private struct RecordingSession {
        let startedAt: Date
        let originalURL: URL
        var parts: [URL]
        var dimensions: LockedDimensions
    }

    var isRecording: Bool {
        if case .recording = status { return true }
        return false
    }

    init() {
        self.autoRecord = UserDefaults.standard.object(forKey: "autoRecord") as? Bool ?? true
        self.autoRotationEnabled = UserDefaults.standard.bool(forKey: recordingsAutoRotationEnabledKey)
        self.autoRotationLimitGB = UserDefaults.standard.object(forKey: recordingsAutoRotationLimitGBKey)
            as? Int ?? recordingsAutoRotationDefaultLimitGB
        initializeLaunchAtLogin()
        Notifier.requestAuthorizationIfNeeded()
        Diagnostics.shared.startGlobalObservers()
        AppLogger.info("app launched, autoRecord=\(self.autoRecord)")
        // One-shot migration: between 2026-04-22 and 2026-04-25 we wrote a
        // pristine `.raw.mp4` alongside every deliverable as a trim-pipeline
        // safety net. Now that the pipeline is stable the raws are pure
        // disk bloat; sweep them off before the rotation sweep so the first
        // quota pass already reflects the new footprint.
        let cleanupRoot = recordingsFolder
        Task.detached(priority: .utility) {
            deleteLegacyRaws(at: cleanupRoot)
        }
        scheduleRotationSweep()
        clientWatcher.onTerminate = { [weak self] in
            guard let self else { return }
            AppLogger.info("TFT client terminated")
            self.matchInProgress = false
            guard self.isRecording else { return }
            Task { @MainActor in await self.stop() }
        }
        clientWatcher.start()
        watchMatches()

        // SCStream locks sourceRect/dimensions at start, so a window resize/move
        // — or a fullscreen↔windowed toggle that destroys and recreates the
        // NSWindow with a new windowID — leaves the rest of the file capturing
        // the wrong region (typically a smaller game framed against a large
        // field of empty desktop). When Diagnostics' poll catches either kind
        // of invalidation, finalize the current session and start a fresh one
        // — the user gets two files for that game rather than one ruined one.
        Diagnostics.shared.onPolledWindowInvalidated = { [weak self] in
            Task { @MainActor in await self?.handleWindowResize() }
        }
    }

    // Polls TFT.log for the life of the app. The first poll reads the log so
    // far, which catches a match that was already on when the app launched;
    // its stale edges are not replayed.
    private func watchMatches() {
        let watcher = matchWatcher
        Task { @MainActor [weak self] in
            let initial = await watcher.poll()
            guard let self else { return }
            self.matchInProgress = initial.inMatch && TFTClient.isRunning()
            AppLogger.info("watching TFT.log, inMatch=\(self.matchInProgress)")
            if self.matchInProgress && self.autoRecord && !self.isRecording {
                await self.startAuto()
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.logPollInterval)
                for edge in await watcher.poll().edges {
                    await self.handleMatchEdge(edge)
                }
            }
        }
    }

    private func handleMatchEdge(_ edge: MatchTransition) async {
        AppLogger.info("match \(edge)")
        switch edge {
        case .began:
            matchInProgress = true
            if autoRecord && !isRecording {
                await startAuto()
            }
        case .ended:
            matchInProgress = false
            if isRecording {
                await stop()
            }
        }
    }

    func toggle() {
        Task { @MainActor in
            switch status {
            case .idle: await start()
            case .recording: await stop()
            }
        }
    }

    private func start() async {
        do {
            let target = try await WindowDiscovery.findTFTTarget()
            try await startWith(target: target)
        } catch {
            reportError("\(error)")
        }
    }

    // Auto-record path: poll SCShareableContent until the TFT window is usable.
    private func startAuto() async {
        lastError = nil
        let deadline = ContinuousClock.now + Self.autoStartTimeout
        while ContinuousClock.now < deadline {
            if isRecording { return }
            // The match ended (or the client quit) before a window showed up:
            // nothing to record, not an error.
            if !matchInProgress {
                AppLogger.info("startAuto: match ended before the window appeared, bailing")
                return
            }
            do {
                let target = try await WindowDiscovery.findTFTTarget()
                do {
                    try await startWith(target: target)
                    return
                } catch {
                    reportError("auto start failed: \(error)")
                    return
                }
            } catch {
                // noMatchingWindow is expected during the polling window; log others.
                if !(error is WindowDiscoveryError) {
                    AppLogger.info("startAuto: probe error: \(error.localizedDescription)")
                }
            }
            try? await Task.sleep(for: Self.autoStartPollInterval)
        }
        reportError("TFT window never appeared after \(Self.autoStartTimeout)")
    }

    private func startWith(target: CaptureTarget) async throws {
        let originalURL = nextOutputURL()
        let part1URL = Self.partURL(for: originalURL, index: 1)
        let r = Recorder(target: target, outputURL: part1URL)
        r.onStreamError = { [weak self] error in
            Task { @MainActor [weak self] in
                await self?.handleStreamFailure(error)
            }
        }
        try await r.start()

        // capturedDimensions is populated by Recorder.start() — if nil something is
        // very wrong with the writer setup, so bail rather than ship a session with
        // unusable restart config.
        guard let dims = r.capturedDimensions else {
            try? await r.stop()
            throw RecorderError.writerSetupFailed("Recorder started without capturedDimensions")
        }

        self.recorder = r
        self.session = RecordingSession(
            startedAt: Date(),
            originalURL: originalURL,
            parts: [part1URL],
            dimensions: dims
        )
        self.status = .recording(startedAt: Date(), outputURL: originalURL)
        self.lastError = nil
        AppLogger.info("recording started: \(part1URL.path) → \(originalURL.lastPathComponent) (dims=\(dims.width)x\(dims.height))")
        Diagnostics.shared.startRecordingProbes(
            initialFrame: target.window.frame,
            windowID: target.window.windowID
        )
    }

    // SCStream posted didStopWithError. If the match is still on, finalize the current
    // part, find the window again, and restart into part N+1 with the original
    // segment's dimensions so the pieces can later be passthrough-concatenated. Only fall through to a full stop when the
    // game has genuinely ended or restart itself fails.
    private func handleStreamFailure(_ error: Error) async {
        let snapshot = Diagnostics.snapshot(
            error: error,
            lastVideoPTS: recorder?.lastVideoPTS
        )
        AppLogger.error("stream stopped with error:\n\(snapshot)")

        guard matchInProgress,
              var session = session,
              let currentRecorder = recorder else {
            reportError("stream failed: \(error.localizedDescription)")
            await stop()
            return
        }

        do {
            try await currentRecorder.stop()
        } catch {
            // Current part couldn't be finalized cleanly — don't try to restart on top
            // of that, just give up this session.
            AppLogger.error("segment finalize failed: \(error.localizedDescription)")
            reportError("stream failed: \(error.localizedDescription)")
            await stop()
            return
        }
        self.recorder = nil

        let nextIndex = session.parts.count + 1
        let nextURL = Self.partURL(for: session.originalURL, index: nextIndex)

        do {
            let target = try await WindowDiscovery.findTFTTarget()
            let r = Recorder(
                target: target,
                outputURL: nextURL,
                lockedDimensions: session.dimensions
            )
            r.onStreamError = { [weak self] error in
                Task { @MainActor [weak self] in
                    await self?.handleStreamFailure(error)
                }
            }
            try await r.start()

            // Race guard: between the awaits above, a match-end edge or the client's
            // terminate notification could have torn the session down via stop().
            // Writing back a stale session would resurrect a recording that's already
            // been finalized, so detect it by seeing status flip to .idle and abandon
            // the new recorder.
            if case .idle = self.status {
                AppLogger.info("restart abandoned: session already finalized during restart")
                try? await r.stop()
                try? FileManager.default.removeItem(at: nextURL)
                return
            }

            session.parts.append(nextURL)
            self.session = session
            self.recorder = r
            self.lastError = "stream interrupted at segment \(session.parts.count - 1), resumed as segment \(nextIndex)"
            AppLogger.info("recording resumed (segment \(nextIndex)): \(nextURL.path)")
        } catch {
            AppLogger.error("segment \(nextIndex) restart failed: \(error.localizedDescription)")
            // Same race as above — if the match end already finalized the session, don't
            // trigger a second finalize attempt (parts would be missing from disk).
            if case .idle = self.status {
                return
            }
            reportError("stream failed, restart failed: \(error.localizedDescription)")
            self.session = session
            await stop()
        }
    }

    // Diagnostics observed the polled window's frame change. Treat it as
    // "this session is done, start a new one" — passthrough concat across
    // segments requires identical dimensions, so we can't keep one logical
    // session across a resize. The user ends up with two recordings for that
    // game; auto-trim/upload runs on each independently.
    private func handleWindowResize() async {
        guard isRecording else { return }
        guard !resizeHandlingInFlight else { return }
        resizeHandlingInFlight = true
        defer { resizeHandlingInFlight = false }

        AppLogger.info("window frame change detected; finalizing session and starting fresh")
        await stop()
        // The match may have ended during stop's await chain (e.g., the user
        // quit instead of just resizing); don't kick off a new auto-start then.
        guard matchInProgress else { return }
        await startAuto()
    }

    private func stop() async {
        Diagnostics.shared.stopRecordingProbes()
        let finishingSession = session
        if let r = recorder {
            do {
                try await r.stop()
            } catch {
                reportError("\(error)")
            }
        }
        recorder = nil
        session = nil
        status = .idle

        if let s = finishingSession {
            await finalizeSession(s)
        }

        scheduleRotationSweep()
    }

    // Resolve the session's parts into the recording's final URL. Auto-trim
    // then rewrites that same URL in place — the intermediate is held in a
    // `.trimming.mp4` temp file so consumers never observe a truncated clip.
    // Single-part sessions are a simple rename; multi-part ones go through
    // passthrough concat. On concat failure, leave the parts on disk untouched
    // so the user doesn't lose footage — they can recover manually.
    private func finalizeSession(_ session: RecordingSession) async {
        let parts = session.parts.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !parts.isEmpty else {
            AppLogger.error("session ended with no parts on disk: \(session.originalURL.lastPathComponent)")
            return
        }
        let finalURL = session.originalURL

        if parts.count == 1 {
            do {
                if FileManager.default.fileExists(atPath: finalURL.path) {
                    try FileManager.default.removeItem(at: finalURL)
                }
                try FileManager.default.moveItem(at: parts[0], to: finalURL)
                AppLogger.info("recording finalized: \(finalURL.path)")
                self.lastRecordingURL = finalURL
            } catch {
                reportError("rename part failed: \(error.localizedDescription)")
                self.lastRecordingURL = parts[0]
            }
            return
        }

        AppLogger.info("concatenating \(parts.count) parts → \(finalURL.lastPathComponent)")
        do {
            try await Concatenator.concat(parts: parts, output: finalURL)
            for part in parts {
                try? FileManager.default.removeItem(at: part)
            }
            AppLogger.info("recording finalized: \(finalURL.path) (\(parts.count) parts joined)")
            self.lastRecordingURL = finalURL
        } catch {
            // Concat failure: list full paths for every surviving part so the
            // user can find and salvage them. reportError surfaces a UI
            // notification; the log is where recovery-minded users look for
            // the actual file paths.
            let partPaths = parts.map { "  - \($0.path)" }.joined(separator: "\n")
            AppLogger.error(
                "concat failed: \(error.localizedDescription) — segments preserved:\n\(partPaths)"
            )
            reportError("concat failed: \(error.localizedDescription) — \(parts.count) segment(s) preserved; see log for paths")
            self.lastRecordingURL = parts[0]
        }
    }

    private static func partURL(for base: URL, index: Int) -> URL {
        RecordingPaths.partURL(for: base, index: index)
    }

    private func reportError(_ message: String) {
        lastError = message
        AppLogger.error(message)
        Notifier.postFailure(title: "TFT Recorder", body: message)
    }

    private func nextOutputURL() -> URL {
        RecordingPaths.nextOutputURL(in: recordingsRoot(), at: Date())
    }

    func refreshRecentRecordings(limit: Int = 5) {
        recentRecordings = scanRecentRecordings(at: recordingsRoot(), limit: limit)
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
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: recordingsFolderDefaultsKey)
        recordingsFolder = url
        refreshRecentRecordings()
        AppLogger.info("recordings folder changed: \(url.path)")
    }

    // Revert to the default ~/Movies/TFTRecorder destination.
    func resetRecordingsFolder() {
        UserDefaults.standard.removeObject(forKey: recordingsFolderDefaultsKey)
        recordingsFolder = recordingsRoot()
        refreshRecentRecordings()
        AppLogger.info("recordings folder reset to default: \(recordingsFolder.path)")
    }

    // Capacity-based pruning. Runs off the main actor so a large folder scan
    // can't stall the menu. Excludes the active session's output + in-flight
    // part files so we never delete what the writer is still appending to.
    private func scheduleRotationSweep() {
        guard autoRotationEnabled else { return }
        let root = recordingsFolder
        let limitBytes = Int64(autoRotationLimitGB) * 1024 * 1024 * 1024
        var excluded: Set<URL> = []
        if case let .recording(_, outputURL) = status {
            excluded.insert(outputURL)
        }
        session?.parts.forEach { excluded.insert($0) }
        Task.detached(priority: .utility) { [excluded] in
            _ = RecordingRotator.rotate(root: root, limitBytes: limitBytes, excluding: excluded)
            await MainActor.run { [weak self] in
                self?.refreshRecentRecordings()
            }
        }
    }

    // SMAppService only works when the running binary is inside a .app bundle (CFBundleIdentifier
    // comes from the Info.plist, which the SwiftPM executable doesn't have). Detect that case and
    // disable the toggle gracefully when launched directly from .build/.
    private func initializeLaunchAtLogin() {
        let hasBundleID = Bundle.main.bundleIdentifier != nil
        launchAtLoginAvailable = hasBundleID
        suppressLaunchAtLoginWrite = true
        defer { suppressLaunchAtLoginWrite = false }
        launchAtLogin = hasBundleID && SMAppService.mainApp.status == .enabled
    }

    private func applyLaunchAtLogin() {
        guard launchAtLoginAvailable else { return }
        do {
            switch (launchAtLogin, SMAppService.mainApp.status) {
            case (true, .notRegistered), (true, .notFound):
                try SMAppService.mainApp.register()
            case (false, .enabled):
                try SMAppService.mainApp.unregister()
            default:
                break
            }
        } catch {
            reportError("launch at login: \(error.localizedDescription)")
            suppressLaunchAtLoginWrite = true
            launchAtLogin = SMAppService.mainApp.status == .enabled
            suppressLaunchAtLoginWrite = false
        }
    }
}

final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Not in RecorderViewModel.init: SwiftUI builds the @StateObject in the
        // middle of a view-graph update, and the permission alert's modal run
        // loop re-enters that update and trips an AttributeGraph precondition.
        ScreenCapturePermission.ensureGranted()
    }
}

public struct MenuBarApp: App {
    @NSApplicationDelegateAdaptor(MenuBarAppDelegate.self) var delegate
    @StateObject private var viewModel = RecorderViewModel()

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            MenuContent(viewModel: viewModel)
        } label: {
            // SF Symbols: dot.circle.and.cursorarrow / record.circle.fill / video
            Image(systemName: viewModel.isRecording ? "record.circle.fill" : "video")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuContent: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        RefreshTrigger(viewModel: viewModel)
        statusLine

        Button(viewModel.isRecording ? "Stop Recording" : "Start Recording") {
            viewModel.toggle()
        }
        .keyboardShortcut("r")

        Toggle("Auto Record TFT Matches", isOn: $viewModel.autoRecord)

        if viewModel.launchAtLoginAvailable {
            Toggle("Launch at Login", isOn: $viewModel.launchAtLogin)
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
            Toggle("Auto-delete Old Recordings", isOn: $viewModel.autoRotationEnabled)
            Picker("Keep Under", selection: $viewModel.autoRotationLimitGB) {
                Text("20 GB").tag(20)
                Text("50 GB").tag(50)
                Text("100 GB").tag(100)
                Text("200 GB").tag(200)
            }
            .disabled(!viewModel.autoRotationEnabled)
        }

        if let err = viewModel.lastError {
            Divider()
            Text("Error: \(err)")
        }

        Divider()

        Button("Quit") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder
    private var statusLine: some View {
        switch viewModel.status {
        case .idle:
            Text("Idle")
        case let .recording(startedAt, _):
            // Computed when the menu is built, which happens each time it opens.
            // No live ticking: republishing every second rebuilds the open menu
            // and closes whatever submenu the pointer is in.
            Text("Recording \(formatElapsed(Int(Date().timeIntervalSince(startedAt))))")
        }
    }

    private var currentOrLastURL: URL? {
        if case let .recording(_, outputURL) = viewModel.status {
            return outputURL
        }
        return viewModel.lastRecordingURL
    }

    private func formatElapsed(_ seconds: Int) -> String {
        MenuFormatting.formatElapsed(seconds)
    }

}

// A zero-height view that reloads the recent-recordings list each time the menu opens.
// SwiftUI's MenuBarExtra has no open callback, but views are rebuilt on open so onAppear
// fires reliably.
private struct RefreshTrigger: View {
    @ObservedObject var viewModel: RecorderViewModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { viewModel.refreshRecentRecordings() }
    }
}
