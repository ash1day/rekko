import AppKit
import Foundation

@MainActor
final class GameClientWatcher {
    nonisolated static let gameClientBundleID = "com.riotgames.LeagueofLegends.GameClient"

    var onLaunch: (() -> Void)?
    var onTerminate: (() -> Void)?

    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        // queue: .main runs the block on OperationQueue.main. Hop explicitly onto the
        // main actor via Task — MainActor.assumeIsolated worked empirically but the
        // contract between OperationQueue.main and MainActor isolation is not guaranteed
        // by Swift, and a future runtime check could abort the process.
        launchObserver = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.gameClientBundleID else { return }
            Task { @MainActor in self?.onLaunch?() }
        }
        terminateObserver = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.gameClientBundleID else { return }
            Task { @MainActor in self?.onTerminate?() }
        }
    }

    func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        if let launchObserver { nc.removeObserver(launchObserver) }
        if let terminateObserver { nc.removeObserver(terminateObserver) }
        launchObserver = nil
        terminateObserver = nil
    }

    static func isCurrentlyRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == gameClientBundleID
        }
    }
}
