import Foundation
import os

enum AppLogger {
    static let file: URL = {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs")
            .appendingPathComponent("TFTRecorder")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("recorder.log")
    }()

    private static let queue = DispatchQueue(label: "tft.recorder.logger")
    private static let system = Logger(subsystem: "com.ash1day.tftrecorder", category: "app")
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
    // for status lines ("analyzing…", "wrote X") but keep raw print()
    // for data output (tables, pipeable lists) that shouldn't get a
    // prefix or timestamp.
    static func consoleInfo(_ message: String) {
        print(message)
        write(level: "INFO", message: message)
        system.info("\(message, privacy: .public)")
    }

    private static func write(level: String, message: String) {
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
