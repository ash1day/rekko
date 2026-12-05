import Foundation
import os

public enum AppLogger {
    static let defaultFileURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/\(AppIdentity.folderName)/recorder.log")

    // nil until the executable turns file logging on, so the test process never
    // appends to the user's log.
    private static let fileState = OSAllocatedUnfairLock<URL?>(initialState: nil)
    static var fileURL: URL? { fileState.withLock { $0 } }

    public static func enableFileLogging() {
        try? FileManager.default.createDirectory(
            at: defaultFileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        fileState.withLock { $0 = defaultFileURL }
    }

    private static let queue = DispatchQueue(label: "tft.recorder.logger")
    private static let system = Logger(subsystem: AppIdentity.bundleID, category: "app")
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func info(_ message: String) {
        write(level: "INFO", message: message)
        system.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        write(level: "ERROR", message: message)
        system.error("\(message, privacy: .public)")
    }

    // For CLI subcommands: print to stdout (so the user sees it in the
    // terminal and piping behaves as expected) AND mirror to the log
    // file so a postmortem has the same timeline the user saw. Use this
    // for status lines ("capturing…", "done.") but keep raw print()
    // for data output (tables, pipeable lists) that shouldn't get a
    // prefix or timestamp.
    static func consoleInfo(_ message: String) {
        print(message)
        write(level: "INFO", message: message)
        system.info("\(message, privacy: .public)")
    }

    // Waits for the lines written so far to reach the file; for a process
    // about to exit.
    static func flush() {
        queue.sync {}
    }

    private static func write(level: String, message: String) {
        guard let file = fileURL else { return }
        let line = "[\(dateFormatter.string(from: Date()))] \(level) \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: file.path) {
                if let handle = try? FileHandle(forWritingTo: file) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: file)
            }
        }
    }
}
