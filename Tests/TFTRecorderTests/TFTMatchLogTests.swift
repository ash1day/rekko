import Foundation
import TFTRecorder

// Lines copied from ~/Library/Logs/TFT/TFT.log (standalone TFT client, 2026-12).
// PlayerKey is replaced with a dummy value.
private enum Line {
    static let remoteBrowse = #"[2026.12.04-10.32.41:574][189]LogGlobalStatus: Browse Started Browse: "151.106.247.19:7134/Mode_Bootstrap/Bootstrap?PlayerKey="dummy==""#
    static let leaveMatch = #"[2026.12.04-10.56.57:116][223]LogGlobalStatus: Browse Started Browse: "/Mode_Bootstrap/Bootstrap?closed""#
    static let toFrontend = #"[2026.12.04-10.29.19:633][168]LogGlobalStatus: Browse Started Browse: "/Game/Maps/Empty?GameModeName=Frontend19""#
    // Every "Browse Started" line is followed by this LogNet echo of the same URL.
    static let netEcho = #"[2026.12.04-10.32.41:574][189]LogNet: Browse: 151.106.247.19:7134/Mode_Bootstrap/Bootstrap?PlayerKey="dummy==""#
    static let inGame = "[2026.12.04-10.33.03:863][402]TFT: [Client] TFTLobbySubsystem_2147482222: Entering LobbyState[ETFTLobbyState::InGame]"
    // First line of every TFT.log; the file starts with a UTF-8 BOM.
    static let logOpened = "\u{FEFF}Log file open, 12/05/26 13:47:19"
}

enum TFTMatchLogTests {
    static let tests: [TestCase] = [
        TestCase(name: "TFTLogSignal parses a browse to a game server as remoteBrowse") {
            try expectEqual(TFTLogSignal.parse(Line.remoteBrowse), .remoteBrowse)
        },
        TestCase(name: "TFTLogSignal parses a browse to a local map as localBrowse") {
            try expectEqual(TFTLogSignal.parse(Line.leaveMatch), .localBrowse)
        },
        TestCase(name: "TFTLogSignal ignores the LogNet echo and other lines") {
            try expectNil(TFTLogSignal.parse(Line.netEcho))
            try expectNil(TFTLogSignal.parse(Line.inGame))
        },
        TestCase(name: "TFTLogSignal parses the BOM-prefixed header as logOpened") {
            try expectEqual(TFTLogSignal.parse(Line.logOpened), .logOpened)
        },

        TestCase(name: "MatchTracker begins a match on a browse to a game server") {
            var tracker = MatchTracker()
            try expectEqual(tracker.feed(Line.remoteBrowse), .began)
            try expectTrue(tracker.inMatch)
        },
        TestCase(name: "MatchTracker ends a match on a browse back to a local map") {
            var tracker = MatchTracker()
            _ = tracker.feed(Line.remoteBrowse)
            try expectEqual(tracker.feed(Line.leaveMatch), .ended)
            try expectTrue(!tracker.inMatch)
        },
        TestCase(name: "MatchTracker ignores local browses outside a match") {
            // Launch goes Bootstrap -> Frontend; leaving a match goes ?closed -> Frontend.
            // Neither Frontend hop may report a second end.
            var tracker = MatchTracker()
            try expectNil(tracker.feed(Line.toFrontend))
            _ = tracker.feed(Line.remoteBrowse)
            _ = tracker.feed(Line.leaveMatch)
            try expectNil(tracker.feed(Line.toFrontend))
        },
        TestCase(name: "MatchTracker does not begin twice while already in a match") {
            var tracker = MatchTracker()
            _ = tracker.feed(Line.remoteBrowse)
            try expectNil(tracker.feed(Line.remoteBrowse))
            try expectTrue(tracker.inMatch)
        },
        TestCase(name: "MatchTracker ends a match when a new log file starts") {
            // TFT crashed or was quit mid-match and has been relaunched: the old
            // match never logged its ?closed browse.
            var tracker = MatchTracker()
            _ = tracker.feed(Line.remoteBrowse)
            try expectEqual(tracker.feed(Line.logOpened), .ended)
            try expectTrue(!tracker.inMatch)
        },

        TestCase(name: "LogLineBuffer holds a partial line until its newline arrives") {
            // The tailer reads whatever bytes TFT has flushed, which can stop mid-line.
            var buffer = LogLineBuffer()
            try expectEqual(buffer.append(Data("first\nsec".utf8)), ["first"])
            try expectEqual(buffer.append(Data("ond\n".utf8)), ["second"])
        },

        TestCase(name: "LogTail reads the appended bytes when the same file grew") {
            let cursor = LogTail.Cursor(inode: 7, offset: 100)
            try expectEqual(LogTail.next(cursor, inode: 7, size: 150), .append(from: 100))
        },
        TestCase(name: "LogTail rereads from the top when TFT.log is a new file") {
            // TFT renames the old log to TFT-backup-*.log on launch and starts a new
            // TFT.log, which may already be larger than the old offset.
            let cursor = LogTail.Cursor(inode: 7, offset: 100)
            try expectEqual(LogTail.next(cursor, inode: 8, size: 500), .reopen)
            try expectEqual(LogTail.next(nil, inode: 8, size: 500), .reopen)
        },
        TestCase(name: "LogTail rereads from the top when the same file shrank") {
            let cursor = LogTail.Cursor(inode: 7, offset: 100)
            try expectEqual(LogTail.next(cursor, inode: 7, size: 40), .reopen)
        },
        TestCase(name: "LogTail does nothing when the file has not grown") {
            let cursor = LogTail.Cursor(inode: 7, offset: 100)
            try expectNil(LogTail.next(cursor, inode: 7, size: 100))
        },
    ]
}

enum TFTLogReaderTests {
    static let tests: [TestCase] = [
        TestCase(name: "TFTLogReader reports a match that began in the log") {
            let log = try TempLog()
            try log.write(Line.logOpened, Line.toFrontend, Line.remoteBrowse)
            var reader = TFTLogReader(url: log.url)
            try expectEqual(reader.poll(), [.began])
        },
        TestCase(name: "TFTLogReader reads only what was appended since the last poll") {
            let log = try TempLog()
            try log.write(Line.logOpened, Line.remoteBrowse)
            var reader = TFTLogReader(url: log.url)
            _ = reader.poll()
            try log.append(Line.netEcho, Line.leaveMatch)
            try expectEqual(reader.poll(), [.ended])
        },
        TestCase(name: "TFTLogReader ends the match when TFT relaunches into a new log") {
            let log = try TempLog()
            try log.write(Line.logOpened, Line.remoteBrowse)
            var reader = TFTLogReader(url: log.url)
            _ = reader.poll()
            try log.rotate()
            // Longer than the old file, so only the inode tells them apart. The filler
            // is not a browse line, so reading it from the old offset reports nothing.
            try log.write(Line.logOpened, Line.inGame, Line.inGame, Line.inGame)
            try expectEqual(reader.poll(), [.ended])
        },
    ]
}

private struct TempLog {
    let url: URL

    init() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TFTLogReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("TFT.log")
    }

    func write(_ lines: String...) throws {
        try Self.bytes(lines).write(to: url)
    }

    func append(_ lines: String...) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Self.bytes(lines))
    }

    // What TFT does on launch: move the current log aside, then start a new one.
    func rotate() throws {
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("TFT-backup-\(UUID().uuidString).log")
        try FileManager.default.moveItem(at: url, to: backup)
    }

    private static func bytes(_ lines: [String]) -> Data {
        Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}
