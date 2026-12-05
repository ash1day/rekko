import Foundation
import Testing
import TFTRecorder

struct PathsTests {
    @Test("recordingsRoot ends in Movies/TFTRecorder") func recordingsRootEndsInMoviesTFTRecorder() {
        let root = recordingsRoot()
        #expect(root.lastPathComponent == "TFTRecorder")
        #expect(root.deletingLastPathComponent().lastPathComponent == "Movies")
    }

    @Test("defaultOutputURL appends filename to recordingsRoot") func defaultOutputURLAppendsFilenameToRecordingsRoot() {
        let url = defaultOutputURL(filename: "foo.mp4")
        #expect(url.lastPathComponent == "foo.mp4")
        #expect(url.deletingLastPathComponent() == recordingsRoot())
    }

    @Test("Array.safe returns nil when out of bounds") func arraySafeReturnsNilWhenOutOfBounds() {
        let arr = [1, 2, 3]
        #expect(arr[safe: 5] == nil)
        #expect(arr[safe: -1] == nil)
    }

    @Test("Array.safe returns element when in bounds") func arraySafeReturnsElementWhenInBounds() {
        let arr = [1, 2, 3]
        #expect(arr[safe: 0] == 1)
        #expect(arr[safe: 1] == 2)
        #expect(arr[safe: 2] == 3)
    }
}
