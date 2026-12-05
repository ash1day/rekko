import Foundation
import Testing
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

struct TFTMatchLogTests {
    @Test("TFTLogSignal parses a browse to a game server as remoteBrowse") func tftLogSignalParsesABrowseToAGameServerAsRemoteBrowse() {
        #expect(TFTLogSignal.parse(Line.remoteBrowse) == .remoteBrowse)
    }

    @Test("TFTLogSignal parses a browse to a local map as localBrowse") func tftLogSignalParsesABrowseToALocalMapAsLocalBrowse() {
        #expect(TFTLogSignal.parse(Line.leaveMatch) == .localBrowse)
    }

    @Test("TFTLogSignal ignores the LogNet echo and other lines") func tftLogSignalIgnoresTheLogNetEchoAndOtherLines() {
        #expect(TFTLogSignal.parse(Line.netEcho) == nil)
        #expect(TFTLogSignal.parse(Line.inGame) == nil)
    }

    @Test("TFTLogSignal parses the BOM-prefixed header as logOpened") func tftLogSignalParsesTheBOMPrefixedHeaderAsLogOpened() {
        #expect(TFTLogSignal.parse(Line.logOpened) == .logOpened)
    }

    @Test("MatchTracker begins a match on a browse to a game server") func matchTrackerBeginsAMatchOnABrowseToAGameServer() {
        var tracker = MatchTracker()
        #expect(tracker.feed(Line.remoteBrowse) == .began)
        #expect(tracker.inMatch)
    }

    @Test("MatchTracker ends a match on a browse back to a local map") func matchTrackerEndsAMatchOnABrowseBackToALocalMap() {
        var tracker = MatchTracker()
        _ = tracker.feed(Line.remoteBrowse)
        #expect(tracker.feed(Line.leaveMatch) == .ended)
        #expect(!tracker.inMatch)
    }

    @Test("MatchTracker ignores local browses outside a match") func matchTrackerIgnoresLocalBrowsesOutsideAMatch() {
        // Launch goes Bootstrap -> Frontend; leaving a match goes ?closed -> Frontend.
        // Neither Frontend hop may report a second end.
        var tracker = MatchTracker()
        #expect(tracker.feed(Line.toFrontend) == nil)
        _ = tracker.feed(Line.remoteBrowse)
        _ = tracker.feed(Line.leaveMatch)
        #expect(tracker.feed(Line.toFrontend) == nil)
    }

    @Test("MatchTracker does not begin twice while already in a match") func matchTrackerDoesNotBeginTwiceWhileAlreadyInAMatch() {
        var tracker = MatchTracker()
        _ = tracker.feed(Line.remoteBrowse)
        #expect(tracker.feed(Line.remoteBrowse) == nil)
        #expect(tracker.inMatch)
    }

    @Test("MatchTracker ends a match when a new log file starts") func matchTrackerEndsAMatchWhenANewLogFileStarts() {
        // TFT crashed or was quit mid-match and has been relaunched: the old
        // match never logged its ?closed browse.
        var tracker = MatchTracker()
        _ = tracker.feed(Line.remoteBrowse)
        #expect(tracker.feed(Line.logOpened) == .ended)
        #expect(!tracker.inMatch)
    }

    @Test("LogLineBuffer holds a partial line until its newline arrives") func logLineBufferHoldsAPartialLineUntilItsNewlineArrives() {
        // The tailer reads whatever bytes TFT has flushed, which can stop mid-line.
        var buffer = LogLineBuffer()
        #expect(buffer.append(Data("first\nsec".utf8)) == ["first"])
        #expect(buffer.append(Data("ond\n".utf8)) == ["second"])
    }

    @Test("LogTail reads the appended bytes when the same file grew") func logTailReadsTheAppendedBytesWhenTheSameFileGrew() {
        let cursor = LogTail.Cursor(inode: 7, offset: 100)
        #expect(LogTail.next(cursor, inode: 7, size: 150) == .append(from: 100))
    }

    @Test("LogTail rereads from the top when TFT.log is a new file") func logTailRereadsFromTheTopWhenTFTLogIsANewFile() {
        // TFT renames the old log to TFT-backup-*.log on launch and starts a new
        // TFT.log, which may already be larger than the old offset.
        let cursor = LogTail.Cursor(inode: 7, offset: 100)
        #expect(LogTail.next(cursor, inode: 8, size: 500) == .reopen)
        #expect(LogTail.next(nil, inode: 8, size: 500) == .reopen)
    }

    @Test("LogTail rereads from the top when the same file shrank") func logTailRereadsFromTheTopWhenTheSameFileShrank() {
        let cursor = LogTail.Cursor(inode: 7, offset: 100)
        #expect(LogTail.next(cursor, inode: 7, size: 40) == .reopen)
    }

    @Test("LogTail does nothing when the file has not grown") func logTailDoesNothingWhenTheFileHasNotGrown() {
        let cursor = LogTail.Cursor(inode: 7, offset: 100)
        #expect(LogTail.next(cursor, inode: 7, size: 100) == nil)
    }
}

struct TFTLogTimeTests {
    @Test("TFTLogTime reads a line's time, which TFT logs in UTC") func tftLogTimeReadsALinesTimeWhichTFTLogsInUTC() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let expected = utc.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10, minute: 32, second: 41, nanosecond: 574_000_000))!
        let parsed = TFTLogTime.parse(Line.remoteBrowse)
        #expect(parsed.map { abs($0.timeIntervalSince(expected)) < 0.001 } == true)
    }
}

struct TFTLogReaderTests {
    @Test("TFTLogReader reports a match that began in the log") func tftLogReaderReportsAMatchThatBeganInTheLog() throws {
        let log = try TempLog()
        try log.write(Line.logOpened, Line.toFrontend, Line.remoteBrowse)
        var reader = TFTLogReader(url: log.url)
        #expect(reader.poll() == [.began])
    }

    @Test("TFTLogReader reads only what was appended since the last poll") func tftLogReaderReadsOnlyWhatWasAppendedSinceTheLastPoll() throws {
        let log = try TempLog()
        try log.write(Line.logOpened, Line.remoteBrowse)
        var reader = TFTLogReader(url: log.url)
        _ = reader.poll()
        try log.append(Line.netEcho, Line.leaveMatch)
        #expect(reader.poll() == [.ended])
    }

    @Test("TFTLogReader ends the match when TFT relaunches into a new log") func tftLogReaderEndsTheMatchWhenTFTRelaunchesIntoANewLog() throws {
        let log = try TempLog()
        try log.write(Line.logOpened, Line.remoteBrowse)
        var reader = TFTLogReader(url: log.url)
        _ = reader.poll()
        try log.rotate()
        // Longer than the old file, so only the inode tells them apart. The filler
        // is not a browse line, so reading it from the old offset reports nothing.
        try log.write(Line.logOpened, Line.inGame, Line.inGame, Line.inGame)
        #expect(reader.poll() == [.ended])
    }

    @Test("TFTLogReader tells when each edge was logged") func tftLogReaderTellsWhenEachEdgeWasLogged() throws {
        // `watch-log` reads the log so far on its first poll; those edges
        // happened then, not now.
        let log = try TempLog()
        try log.write(Line.logOpened, Line.remoteBrowse)
        var reader = TFTLogReader(url: log.url)
        let logged = reader.pollLogged()
        #expect(logged.map(\.transition) == [.began])
        #expect(logged.map(\.loggedAt) == [TFTLogTime.parse(Line.remoteBrowse)])
    }

    @Test("TFTLogReader tells whether the log has a browse line, the only line it understands")
    func tftLogReaderTellsWhetherTheLogHasABrowseLine() throws {
        // TFT browses to a local map within seconds of launch. A log that
        // never shows one has changed format, and no match would be noticed.
        let log = try TempLog()
        try log.write(Line.logOpened, Line.inGame)
        var reader = TFTLogReader(url: log.url)
        _ = reader.poll()
        #expect(!reader.sawBrowse)

        try log.append(Line.toFrontend)
        _ = reader.poll()
        #expect(reader.sawBrowse)
    }

    @Test("TFTLogReader tells whether the log is there") func tftLogReaderTellsWhetherTheLogIsThere() throws {
        let log = try TempLog()
        var reader = TFTLogReader(url: log.url)
        _ = reader.poll()
        #expect(!reader.foundLog)

        try log.write(Line.logOpened)
        _ = reader.poll()
        #expect(reader.foundLog)
    }

    @Test("TFTLogReader judges each new log on its own") func tftLogReaderJudgesEachNewLogOnItsOwn() throws {
        // An update that changes the format arrives with a relaunch, and so
        // with a new log.
        let log = try TempLog()
        try log.write(Line.logOpened, Line.toFrontend)
        var reader = TFTLogReader(url: log.url)
        _ = reader.poll()
        try log.rotate()
        try log.write(Line.logOpened, Line.inGame)
        _ = reader.poll()
        #expect(!reader.sawBrowse)
    }
}

// A TFT.log in its own temporary folder, removed with the folder (backups
// included) when the test lets go of it.
private final class TempLog {
    let url: URL
    private let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TFTLogReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("TFT.log")
    }

    deinit {
        try? FileManager.default.removeItem(at: dir)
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
