import Foundation
import Testing
@testable import TFTRecorder

// Logs and notifications show `localizedDescription`. Without LocalizedError
// a Swift error reads "The operation couldn't be completed. (… error 1.)" and
// the cause is lost; a past concat failure was logged as just that.
struct ErrorDescriptionTests {
    @Test("a concat failure says what failed") func aConcatFailureSaysWhatFailed() {
        let error: Error = ConcatenatorError.exportFailed("disk full")
        #expect(error.localizedDescription == "export failed: disk full")
    }

    @Test("a missing window says which one") func aMissingWindowSaysWhichOne() {
        let error: Error = WindowDiscoveryError.noMatchingWindow(query: "com.riotgames.league.teamfighttactics")
        #expect(error.localizedDescription == "No on-screen window matched query: com.riotgames.league.teamfighttactics")
    }
}
