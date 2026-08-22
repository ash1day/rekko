import Foundation
import TFTRecorder

enum PathsTests {
    static let tests: [TestCase] = [
        TestCase(name: "recordingsRoot ends in Movies/TFTRecorder") {
            let root = recordingsRoot()
            try expectEqual(root.lastPathComponent, "TFTRecorder")
            try expectEqual(root.deletingLastPathComponent().lastPathComponent, "Movies")
        },
        TestCase(name: "defaultOutputURL appends filename to recordingsRoot") {
            let url = defaultOutputURL(filename: "foo.mp4")
            try expectEqual(url.lastPathComponent, "foo.mp4")
            try expectEqual(url.deletingLastPathComponent(), recordingsRoot())
        },
        TestCase(name: "Array.safe returns nil when out of bounds") {
            let arr = [1, 2, 3]
            try expectNil(arr[safe: 5])
            try expectNil(arr[safe: -1])
        },
        TestCase(name: "Array.safe returns element when in bounds") {
            let arr = [1, 2, 3]
            try expectEqual(arr[safe: 0], 1)
            try expectEqual(arr[safe: 1], 2)
            try expectEqual(arr[safe: 2], 3)
        },
    ]
}
