import Foundation
import ScreenCaptureKit
import Testing
@testable import TFTRecorder

struct StreamStopTests {
    @Test("a stream stopped from the system's screen-sharing control counts as stopped by the user")
    func userStoppedIsByUser() {
        let error = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userStopped.rawValue)

        #expect(StreamStop.event(for: error) == .streamStopped(byUser: true, reason: "\(SCStreamErrorDomain) -3817"))
    }

    @Test("a stream macOS stops is not stopped by the user, so it is resumed")
    func systemStoppedIsNotByUser() {
        let error = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.systemStoppedStream.rawValue)

        #expect(StreamStop.event(for: error) == .streamStopped(byUser: false, reason: "\(SCStreamErrorDomain) -3821"))
    }
}
