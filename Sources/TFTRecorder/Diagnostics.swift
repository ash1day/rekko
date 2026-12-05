import AppKit
import CoreAudio
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

// Passive observers that log system events which have historically caused SCStream to
// abort with "Stream was stopped by the system" (-3817): display reconfiguration,
// audio device changes, sleep/wake, Space switches, target-window frame changes.
// Purpose is correlation — when an abort happens, the nearby log lines tell us what
// the system just did. No behavioral effect beyond logging.
@MainActor
final class Diagnostics {
    static let shared = Diagnostics()
    private init() {}

    private var workspaceObservers: [NSObjectProtocol] = []
    private var globalStarted = false
    private var pollTimer: Timer?
    private var polledWindowID: CGWindowID?
    private var lastKnownFrame: CGRect?
    // Suppress repeat fires of `onPolledWindowInvalidated` for the "window gone"
    // branch. Without this, a destroyed-and-not-recreated window would fire the
    // callback every poll tick (every 5 s) for the rest of the session. Reset on
    // each call to `startRecordingProbes` so a new probe target gets one fresh
    // chance to fire.
    private var invalidatedFiredForCurrentProbe = false

    // Fires when the polled TFT window's capture state is invalidated — either
    // its frame moved/resized OR the underlying NSWindow was destroyed and the
    // windowID disappeared from SCShareableContent. Both happen on a
    // fullscreen↔windowed toggle in the game: the client recreates the window
    // with a new windowID, so the old one is "gone" rather than "moved". The
    // view model wires this to a stop+startAuto cycle that re-discovers the
    // current window via WindowDiscovery.
    var onPolledWindowInvalidated: (() -> Void)?

    func startGlobalObservers() {
        guard !globalStarted else { return }
        globalStarted = true
        registerWorkspaceObservers()
        registerDisplayCallback()
        registerAudioListener()
        AppLogger.info("diag: global observers installed")
    }

    // Called once a recording session begins — tracks the TFT window's frame at 5s
    // cadence so a frame change logged just before a stream abort is visible.
    func startRecordingProbes(initialFrame: CGRect, windowID: CGWindowID) {
        polledWindowID = windowID
        lastKnownFrame = initialFrame
        invalidatedFiredForCurrentProbe = false
        AppLogger.info("diag: probes started windowID=\(windowID) frame=\(DiagnosticsFormatter.formatRect(initialFrame))")
        pollTimer?.invalidate()
        let t = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pollWindow() }
        }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    func stopRecordingProbes() {
        pollTimer?.invalidate()
        pollTimer = nil
        polledWindowID = nil
        lastKnownFrame = nil
    }

    private func pollWindow() async {
        guard let id = polledWindowID else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: false
            )
            guard let w = content.windows.first(where: { $0.windowID == id }) else {
                AppLogger.info("diag: poll — window \(id) no longer in shareable content")
                fireInvalidatedOnce()
                return
            }
            if let last = lastKnownFrame, w.frame != last {
                AppLogger.info("diag: window frame changed \(DiagnosticsFormatter.formatRect(last)) -> \(DiagnosticsFormatter.formatRect(w.frame))")
                lastKnownFrame = w.frame
                fireInvalidatedOnce()
            }
        } catch {
            AppLogger.info("diag: poll failed: \(error.localizedDescription)")
        }
    }

    // Fire-once gate per probe target. The view model's resize handler calls
    // stopRecordingProbes() (clearing polledWindowID and the timer) before
    // starting a new session; the new startRecordingProbes() call resets the
    // gate so the next session has its own fresh chance to fire.
    private func fireInvalidatedOnce() {
        guard !invalidatedFiredForCurrentProbe else { return }
        invalidatedFiredForCurrentProbe = true
        onPolledWindowInvalidated?()
    }

    private func registerWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in names {
            // Capture the raw name ourselves — Notification is not Sendable, so letting
            // the closure read note.name from inside the @MainActor hop trips Swift 6's
            // strict-concurrency check. The name is what we care about anyway.
            let raw = name.rawValue
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in AppLogger.info("diag: workspace \(raw)") }
            }
            workspaceObservers.append(obs)
        }
    }

    private func registerDisplayCallback() {
        // C callback — no captures allowed. Decode common flags and enqueue a log hop
        // onto the main actor.
        let callback: CGDisplayReconfigurationCallBack = { id, flags, _ in
            let decoded = DiagnosticsFormatter.decodeDisplayFlags(flags)
            let msg = "diag: display reconfig id=\(id) flags=[\(decoded)]"
            Task { @MainActor in AppLogger.info(msg) }
        }
        let status = CGDisplayRegisterReconfigurationCallback(callback, nil)
        if status != .success {
            AppLogger.error("diag: CGDisplayRegisterReconfigurationCallback failed rc=\(status.rawValue)")
        }
    }

    private func registerAudioListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            Task { @MainActor in AppLogger.info("diag: audio device list changed") }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            listener
        )
        if status != noErr {
            AppLogger.error("diag: AudioObjectAddPropertyListenerBlock failed status=\(status)")
        }
    }

    static func snapshot(
        error: Error,
        lastVideoPTS: CMTime? = nil,
        expectedFrame: CGRect? = nil
    ) -> String {
        DiagnosticsFormatter.snapshot(
            error: error,
            lastVideoPTS: lastVideoPTS,
            expectedFrame: expectedFrame,
            displays: displayList()
        )
    }

    private static func displayList() -> String {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            return "?"
        }
        return ids.prefix(Int(count)).map { id in
            "[\(id):\(CGDisplayPixelsWide(id))x\(CGDisplayPixelsHigh(id))]"
        }.joined(separator: " ")
    }
}
