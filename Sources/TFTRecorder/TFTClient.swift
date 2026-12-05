import AppKit
import Foundation

// The standalone TFT client. One process hosts login, lobby and match, so
// "TFT is running" is not "a match is on" — TFTMatchWatcher reads that from
// the client's log.
enum TFTClient {
    static let bundleID = "com.riotgames.league.teamfighttactics"

    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    // How long the client has been running, or nil when it is not.
    static func runningFor() -> TimeInterval? {
        let client = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }
        guard let client else { return nil }
        return client.launchDate.map { Date().timeIntervalSince($0) } ?? TFTLogHealth.grace
    }
}

// Quitting or crashing out of a match writes no ?closed browse to the log,
// so a match also ends when the client process does.
@MainActor
final class TFTClientWatcher {
    var onTerminate: (() -> Void)?

    private var terminateObserver: NSObjectProtocol?

    func start() {
        // queue: .main runs the block on OperationQueue.main. Hop explicitly onto the
        // main actor via Task — the contract between OperationQueue.main and MainActor
        // isolation is not guaranteed by Swift.
        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == TFTClient.bundleID else { return }
            Task { @MainActor in self?.onTerminate?() }
        }
    }
}

// Owns the TFT.log reader off the main actor: the first poll reads the whole
// log, which can run to tens of megabytes after a long session.
actor TFTMatchWatcher {
    // Launch with `-tftLogPath /path/to/fake.log` to drive the app from a log
    // you append to by hand, without playing a match.
    private var reader = TFTLogReader(
        url: UserDefaults.standard.string(forKey: "tftLogPath").map(URL.fromCLIPath)
            ?? TFTLogReader.defaultURL
    )

    func poll() -> (edges: [MatchTransition], inMatch: Bool, foundLog: Bool, sawBrowse: Bool) {
        let edges = reader.poll()
        return (edges, reader.inMatch, reader.foundLog, reader.sawBrowse)
    }
}
