import Foundation
import Testing
@testable import TFTRecorder

struct AppLoggerTests {
    @Test("AppLogger writes no log file until the app turns file logging on")
    func writesNoLogFileUntilEnabled() {
        #expect(AppLogger.fileURL == nil)
    }
}
