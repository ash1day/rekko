import Foundation

// The standalone TFT client (com.riotgames.league.teamfighttactics) is one
// long-lived process that hosts the lobby and the match in the same window,
// so its lifetime says nothing about whether a match is on. Its Unreal log
// (~/Library/Logs/TFT/TFT.log) does: joining a match is a browse to the game
// server, leaving it is a browse back to a local map.
//
//   Browse Started Browse: "151.106.247.19:7134/Mode_Bootstrap/Bootstrap?PlayerKey=…"  join
//   Browse Started Browse: "/Mode_Bootstrap/Bootstrap?closed"                           leave
//   Browse Started Browse: "/Game/Maps/Empty?GameModeName=Frontend19"                   lobby
public enum TFTLogSignal: Equatable, Sendable {
    case remoteBrowse
    case localBrowse
    // Header of a fresh TFT.log. TFT renames the previous log to
    // TFT-backup-<time>.log on every launch.
    case logOpened

    public static func parse(_ line: String) -> TFTLogSignal? {
        let unmarked = line.hasPrefix("\u{FEFF}") ? line.dropFirst() : Substring(line)
        if unmarked.hasPrefix("Log file open") { return .logOpened }
        guard let marker = line.range(of: "Browse Started Browse: \"") else { return nil }
        return line[marker.upperBound...].hasPrefix("/") ? .localBrowse : .remoteBrowse
    }
}

// Lines start with their time in UTC: `[2026.12.04-10.32.41:574][189]…`.
// (The file's first line, "Log file open, 12/05/26 13:47:19", is local time.)
public enum TFTLogTime {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy.MM.dd-HH.mm.ss:SSS"
        return f
    }()

    public static func parse(_ line: String) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        return formatter.date(from: String(line[line.index(after: line.startIndex)..<end]))
    }
}

public enum MatchTransition: Equatable, Sendable {
    case began
    case ended
}

public struct LoggedTransition: Equatable, Sendable {
    public let transition: MatchTransition
    public let loggedAt: Date?
}

// Turns TFT.log lines into match begin/end edges. Reports only changes, so the
// lobby browses that bracket every match never produce a second edge.
public struct MatchTracker: Sendable {
    public private(set) var inMatch = false

    public init() {}

    public mutating func feed(_ line: String) -> MatchTransition? {
        switch TFTLogSignal.parse(line) {
        case .remoteBrowse:
            guard !inMatch else { return nil }
            inMatch = true
            return .began
        case .localBrowse, .logOpened:
            // A new log mid-match means TFT was relaunched; the old match never
            // logged its ?closed browse.
            guard inMatch else { return nil }
            inMatch = false
            return .ended
        case nil:
            return nil
        }
    }
}

// Splits the bytes appended to TFT.log into lines. A read can end mid-line
// when TFT has only flushed part of it, so the tail waits for the next read.
public struct LogLineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        var lineStart = pending.startIndex
        // Advance a cursor and drop the consumed prefix once at the end: removing
        // each line as it is found re-copies the whole tail per line, which is
        // quadratic on the first read of a 40 MB log.
        while let newline = pending[lineStart...].firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: pending[lineStart..<newline], as: UTF8.self))
            lineStart = pending.index(after: newline)
        }
        pending = Data(pending[lineStart...])
        return lines
    }
}

// Decides how to read TFT.log on each poll from its inode and size. TFT never
// rewrites a log in place; a launch moves the old one aside, so a new inode
// (or, defensively, a shorter file) means a new log to read from the top.
public enum LogTail {
    public struct Cursor: Equatable, Sendable {
        public var inode: UInt64
        public var offset: UInt64

        public init(inode: UInt64, offset: UInt64) {
            self.inode = inode
            self.offset = offset
        }
    }

    public enum Action: Equatable, Sendable {
        case append(from: UInt64)
        case reopen
    }

    // nil: nothing new to read.

    public static func next(_ cursor: Cursor?, inode: UInt64, size: UInt64) -> Action? {
        guard let cursor, cursor.inode == inode, size >= cursor.offset else { return .reopen }
        return size > cursor.offset ? .append(from: cursor.offset) : nil
    }
}

// Incremental reader over TFT.log: each poll reads what was appended since the
// last one and returns the match edges it contains, in order. The first poll
// reads the whole file, so `inMatch` afterwards says whether a match was
// already on when we started watching.
public struct TFTLogReader: Sendable {
    public static let defaultURL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/TFT/TFT.log")

    public let url: URL
    private var cursor: LogTail.Cursor?
    private var buffer = LogLineBuffer()
    private var tracker = MatchTracker()

    public var inMatch: Bool { tracker.inMatch }
    // Whether the log has shown a browse line, the only kind this reads.
    public private(set) var sawBrowse = false
    // Whether the last poll found the log; TFT creates it on launch.
    public private(set) var foundLog = false

    public init(url: URL = TFTLogReader.defaultURL) {
        self.url = url
    }

    public mutating func poll() -> [MatchTransition] {
        pollLogged().map(\.transition)
    }

    // A missing or unreadable log reports nothing; TFT creates it on launch.
    public mutating func pollLogged() -> [LoggedTransition] {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            foundLog = false
            return []
        }
        defer { try? handle.close() }
        foundLog = true

        // fstat the handle rather than stat the path: if TFT rotates the log
        // between the two, the inode and the bytes would come from different files.
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { return [] }
        let inode = UInt64(info.st_ino)
        let size = UInt64(info.st_size)

        let from: UInt64
        switch LogTail.next(cursor, inode: inode, size: size) {
        case nil:
            return []
        case .append(let offset):
            from = offset
        case .reopen:
            from = 0
            buffer = LogLineBuffer()
            sawBrowse = false
        }

        guard (try? handle.seek(toOffset: from)) != nil,
              let data = try? handle.readToEnd()
        else { return [] }
        cursor = LogTail.Cursor(inode: inode, offset: from + UInt64(data.count))
        let lines = buffer.append(data)
        if !sawBrowse {
            sawBrowse = lines.contains { [.remoteBrowse, .localBrowse].contains(TFTLogSignal.parse($0)) }
        }
        return lines.compactMap { line in
            tracker.feed(line).map { LoggedTransition(transition: $0, loggedAt: TFTLogTime.parse(line)) }
        }
    }
}

public enum TFTLogProblem: Equatable, Sendable {
    // TFT is running but its log is not where it should be.
    case missing
    // The log has no browse line: its format has changed, and no match will
    // be noticed until the reader is updated.
    case unrecognized
}

// Matches are noticed only through TFT.log, so a log that is missing or no
// longer reads as expected must be reported rather than leave recording off
// without a word.
public enum TFTLogHealth {
    // TFT creates its log and browses to a local map within seconds of
    // launch; this leaves room for a slow start.
    public static let grace: TimeInterval = 120

    // `clientRunningFor` is nil when the client is not running.

    public static func problem(clientRunningFor: TimeInterval?, foundLog: Bool, sawBrowse: Bool) -> TFTLogProblem? {
        guard let running = clientRunningFor, running >= grace, !sawBrowse else { return nil }
        return foundLog ? .unrecognized : .missing
    }
}
