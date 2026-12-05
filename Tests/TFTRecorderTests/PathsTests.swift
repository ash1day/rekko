import Foundation
import Testing
@testable import TFTRecorder

struct PathsTests {
    @Test("the default recordings folder is in Movies, named after the app") func theDefaultRecordingsFolderIsInMoviesNamedAfterTheApp() {
        let root = recordingsRoot()
        #expect(root.lastPathComponent == AppIdentity.name)
        #expect(root.deletingLastPathComponent().lastPathComponent == "Movies")
    }

    @Test("defaultOutputURL appends filename to recordingsRoot") func defaultOutputURLAppendsFilenameToRecordingsRoot() {
        let url = defaultOutputURL(filename: "foo.mp4")
        #expect(url.lastPathComponent == "foo.mp4")
        // Paths, not URLs: appendingPathComponent adds a trailing slash only
        // when the folder exists on disk.
        #expect(url.deletingLastPathComponent().path == recordingsRoot().path)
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
