import AVFoundation
import Foundation
import ScreenCaptureKit

// Errors raised by CLI subcommand handlers. Centralises the
// usage/IO failure paths so `CLI.run` can print a consistent message
// to stderr and exit once — instead of scattering exit(1) through
// every subcommand, which is unfriendly to testing and short-circuits
// cleanup paths (Swift doesn't run deinits across exit()).
public enum CLIError: Error, CustomStringConvertible {
    // The recording ran but could not be saved. Message is rendered verbatim.
    case recordingFailed(String)
    // Unknown subcommand. The top-level handler prints usage after.
    case unknownSubcommand

    public var description: String {
        switch self {
        case .recordingFailed(let msg): return msg
        case .unknownSubcommand: return "unknown subcommand"
        }
    }
}

public struct RecordArgs: Equatable {
    public var seconds: Double
    public var output: URL
    public var matchQuery: String?

    public init(seconds: Double, output: URL, matchQuery: String?) {
        self.seconds = seconds
        self.output = output
        self.matchQuery = matchQuery
    }

    public static func defaults() -> RecordArgs {
        RecordArgs(
            seconds: 10,
            output: defaultOutputURL(filename: "test.mp4"),
            matchQuery: nil
        )
    }
}

public enum CLI {
    // One entry per user-visible subcommand. The registry is the single
    // source of truth for dispatch (`run`), the known-names gate
    // (`knownSubcommands`), and help output (`printUsage`).
    public struct Subcommand: Sendable {
        public let name: String
        public let summary: String
        public let run: @Sendable ([String]) async throws -> Void
    }

    public static let subcommands: [Subcommand] = [
        Subcommand(
            name: "list",
            summary: "List on-screen windows.",
            run: { _ in try await runList() }
        ),
        Subcommand(
            name: "record",
            summary: "Headless one-shot recording.\n  Flags: [--seconds N] [--output PATH] [--match QUERY]\n  Defaults: --seconds 10, --output <recordings folder>/test.mp4",
            run: { try await runRecord($0) }
        ),
        Subcommand(
            name: "watch-log",
            summary: "Print the match begin/end edges the app reads from TFT.log.\n  Flags: [--once] [PATH]\n  Defaults: ~/Library/Logs/TFT/TFT.log, keeps following until Ctrl-C",
            run: { try await runWatchLog($0) }
        ),
    ]

    public static let knownSubcommands: Set<String> = {
        var names = Set(subcommands.map { $0.name })
        ["help", "--help", "-h"].forEach { names.insert($0) }
        return names
    }()

    // Whether the arguments are for the CLI rather than the menu bar app. A
    // leading dash is a defaults override for the app (`-tftLogPath …`) or
    // one macOS adds on launch; any other word is a subcommand, known or not.
    public static func handles(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        return knownSubcommands.contains(first) || !first.hasPrefix("-")
    }

    public static func run(_ args: [String]) async {
        do {
            let first = args.first
            let tail = Array(args.dropFirst())
            if let cmd = first, let match = subcommands.first(where: { $0.name == cmd }) {
                try await match.run(tail)
            } else if first == "help" || first == "--help" || first == "-h" {
                printUsage()
            } else {
                throw CLIError.unknownSubcommand
            }
        } catch let err as CLIError {
            // CLI-shaped failures print just the message (no stack dump).
            // Usage errors have already printed any context-specific help
            // string at their throw site; here we just surface the message.
            if case .unknownSubcommand = err { printUsage() }
            if !err.description.isEmpty {
                FileHandle.standardError.write("error: \(err.description)\n".data(using: .utf8)!)
            }
            exit(1)
        } catch {
            FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    // Pretty-print the help page from the registry.
    static func printUsage() {
        var lines: [String] = [
            AppIdentity.name,
            "",
            "USAGE:",
            "  tft-recorder",
            "      Launch the menu bar app (default).",
            "",
        ]
        for cmd in subcommands {
            lines.append("  tft-recorder \(cmd.name)")
            for line in cmd.summary.split(separator: "\n") {
                lines.append("      \(line)")
            }
            lines.append("")
        }
        lines.append("  tft-recorder help")
        lines.append("      Show this message.")
        print(lines.joined(separator: "\n"))
    }

    static func runList() async throws {
        let windows = try await WindowDiscovery.listWindows()
        for w in windows {
            let size = String(format: "%.0fx%.0f", w.frame.width, w.frame.height)
            print("[\(w.windowID)] \(w.appName) — \(w.title.isEmpty ? "(no title)" : w.title) (\(size)) <\(w.bundleID)>")
        }
    }

    static func runWatchLog(_ args: [String]) async throws {
        let once = args.contains("--once")
        let path = args.first { !$0.hasPrefix("--") }
        var reader = TFTLogReader(url: path.map(URL.fromCLIPath) ?? TFTLogReader.defaultURL)
        print("reading \(reader.url.path)")
        while true {
            // The time TFT logged the edge (shown in local time); the first poll
            // reads the log so far, so its edges are from the past.
            for edge in reader.pollLogged() {
                print("\(DateFormatter.fileStamp.string(from: edge.loggedAt ?? Date())) \(edge.transition)")
            }
            if once { break }
            try await Task.sleep(for: .seconds(1))
        }
        print("in match: \(reader.inMatch)")
    }

    public static func parseRecordArgs(_ args: [String]) -> RecordArgs {
        var parsed = RecordArgs.defaults()
        var i = 0
        while i < args.count {
            let a = args[i]
            switch a {
            case "--seconds":
                i += 1
                if let v = args[safe: i], let d = Double(v), d > 0 {
                    parsed.seconds = d
                } else {
                    FileHandle.standardError.write("warning: --seconds expects a positive number\n".data(using: .utf8)!)
                }
            case "--output":
                i += 1
                if let v = args[safe: i] {
                    parsed.output = URL.fromCLIPath(v)
                } else {
                    FileHandle.standardError.write("warning: --output expects a path\n".data(using: .utf8)!)
                }
            case "--match":
                i += 1
                parsed.matchQuery = args[safe: i]
            default:
                FileHandle.standardError.write("warning: ignoring unknown argument: \(a)\n".data(using: .utf8)!)
            }
            i += 1
        }
        return parsed
    }

    static func runRecord(_ args: [String]) async throws {
        let parsed = parseRecordArgs(args)

        let target: CaptureTarget
        if let q = parsed.matchQuery {
            let window = try await WindowDiscovery.findWindow(matching: q)
            guard let app = window.owningApplication else {
                throw WindowDiscoveryError.noMatchingApplication(query: q)
            }
            let displays = try await WindowDiscovery.shareableContent().displays
            guard let index = CaptureGeometry.displayIndex(for: window.frame, among: displays.map(\.frame)) else {
                throw WindowDiscoveryError.noDisplayAvailable
            }
            target = CaptureTarget(display: displays[index], application: app, window: window)
        } else {
            target = try await WindowDiscovery.findTFTTarget()
        }

        AppLogger.consoleInfo("capturing: \(target.application.applicationName) on display \(target.display.width)x\(target.display.height)")
        AppLogger.consoleInfo("output:    \(parsed.output.path)")
        AppLogger.consoleInfo("duration:  \(parsed.seconds)s")

        // Same path as the app: a fragmented segment, then remuxed into the mp4.
        let part = RecordingPaths.partURL(for: parsed.output, index: 1)
        let recorder = Recorder(target: target, outputURL: part)
        try await recorder.start()

        try await Task.sleep(nanoseconds: UInt64(parsed.seconds * 1_000_000_000))

        try await recorder.stop()
        switch await SessionFinalizer.finalize(FinishedSession(originalURL: parsed.output, parts: [part])) {
        case .saved: AppLogger.consoleInfo("done.")
        case .failed(let message): throw CLIError.recordingFailed(message)
        case .nothingRecorded: throw CLIError.recordingFailed("no frame arrived from the window")
        }
    }
}

extension Array {
    public subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
