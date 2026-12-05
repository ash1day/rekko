import Foundation
import Testing
@testable import TFTRecorder

struct ProcessStartTests {
    @Test("a running process's start time is read from the system")
    func readsTheStartOfARunningProcess() throws {
        let start = try #require(ProcessStart.date(pid: ProcessInfo.processInfo.processIdentifier))

        let age = Date().timeIntervalSince(start)
        #expect(age >= 0)
        #expect(age < 3600)
    }

    @Test("a process that has exited has no start time")
    func hasNoneForAnExitedProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()

        #expect(ProcessStart.date(pid: process.processIdentifier) == nil)
    }
}
