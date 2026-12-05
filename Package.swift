// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TFTRecorder",
    platforms: [
        .macOS(.v26)
    ],
    targets: [
        // Library containing all the production logic. Split from the executable so tests
        // can link against it — Swift executable targets cannot be dependencies of other
        // targets, so we make the executable a thin wrapper over this library.
        .target(
            name: "TFTRecorder",
            path: "Sources/TFTRecorder"
        ),
        // The actual binary. Only contains @main Entry.swift, which delegates to CLI or
        // MenuBarApp from the library.
        .executableTarget(
            name: "TFTRecorderApp",
            dependencies: ["TFTRecorder"],
            path: "Sources/TFTRecorderApp"
        ),
        .testTarget(
            name: "TFTRecorderTests",
            dependencies: ["TFTRecorder"],
            path: "Tests/TFTRecorderTests",
            resources: [
                // The only fixture this repo needs: ConcatenatorTests joins two
                // copies of this clip and asserts the result is double the
                // duration. Passthrough concat requires every part to share
                // codec + dimensions, so reusing one real clip is cheaper than
                // hand-building a second video.
                .copy("Fixtures/stage1.mp4"),
            ]
        ),
    ]
)
