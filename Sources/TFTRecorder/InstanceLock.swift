import Foundation

// Keeps a second copy of the app from running beside the first. Two would
// record the same match into the same file, and each would take the other's
// segment in progress for one left by a crash. An flock is let go by the
// system when the process ends, however it ends.
public final class InstanceLock {
    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    static let appURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(AppIdentity.folderName)/instance.lock")

    // The menu bar app's lock; nil, and logged, when a copy already runs.
    public static func forApp() -> InstanceLock? {
        guard let lock = acquire(at: appURL) else {
            AppLogger.error("another copy of \(AppIdentity.name) is running; this one quits")
            AppLogger.flush()
            return nil
        }
        return lock
    }

    // nil while another process (or another lock in this one) holds it.
    public static func acquire(at url: URL) -> InstanceLock? {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return InstanceLock(descriptor: descriptor)
    }
}
