import AppKit
import CoreAudio
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

// Passive observers that log system events which have historically come
// right before macOS stopped a capture stream (-3821): display
// reconfiguration, audio device changes, sleep/wake, Space switches. When a
// stream dies, the nearby log lines tell what the system just did. Logging
// only; nothing here changes what is recorded.
@MainActor
final class Diagnostics {
    static let shared = Diagnostics()
    private init() {}

    private var workspaceObservers: [NSObjectProtocol] = []
    private var globalStarted = false

    func startGlobalObservers() {
        guard !globalStarted else { return }
        globalStarted = true
        registerWorkspaceObservers()
        registerDisplayCallback()
        registerAudioListener()
        AppLogger.info("diag: global observers installed")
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

    nonisolated static func snapshot(error: Error, lastVideoPTS: CMTime? = nil) -> String {
        DiagnosticsFormatter.snapshot(error: error, lastVideoPTS: lastVideoPTS, displays: displayList())
    }

    private nonisolated static func displayList() -> String {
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
