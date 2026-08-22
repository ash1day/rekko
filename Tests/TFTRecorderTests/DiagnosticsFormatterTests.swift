import CoreGraphics
import CoreMedia
import Foundation
import TFTRecorder

enum DiagnosticsFormatterTests {
    static let tests: [TestCase] = [
        // formatRect
        TestCase(name: "formatRect renders origin and size with no decimals") {
            let s = DiagnosticsFormatter.formatRect(CGRect(x: 320, y: 163, width: 1920, height: 1112))
            try expectEqual(s, "(320,163 1920x1112)")
        },
        TestCase(name: "formatRect rounds fractional coords to nearest integer") {
            // %.0f rounds half-to-even on Darwin. Pick values where the rounding
            // direction is unambiguous so the test stays portable.
            let s = DiagnosticsFormatter.formatRect(CGRect(x: 100.4, y: 200.7, width: 300.3, height: 400.9))
            try expectEqual(s, "(100,201 300x401)")
        },
        TestCase(name: "formatRect handles negative origin") {
            let s = DiagnosticsFormatter.formatRect(CGRect(x: -50, y: -50, width: 100, height: 100))
            try expectEqual(s, "(-50,-50 100x100)")
        },

        // decodeDisplayFlags
        TestCase(name: "decodeDisplayFlags returns hex when no known bits are set") {
            let s = DiagnosticsFormatter.decodeDisplayFlags(CGDisplayChangeSummaryFlags(rawValue: 0))
            try expectEqual(s, "0x0")
        },
        TestCase(name: "decodeDisplayFlags labels a single known bit") {
            let s = DiagnosticsFormatter.decodeDisplayFlags(.beginConfigurationFlag)
            try expectEqual(s, "begin")
        },
        TestCase(name: "decodeDisplayFlags joins multiple known bits with pipes in declaration order") {
            let flags: CGDisplayChangeSummaryFlags = [.movedFlag, .setMainFlag, .setModeFlag]
            let s = DiagnosticsFormatter.decodeDisplayFlags(flags)
            try expectEqual(s, "moved|setMain|setMode")
        },
        TestCase(name: "decodeDisplayFlags labels add/remove/enabled/disabled/mirror bits") {
            let flags: CGDisplayChangeSummaryFlags = [
                .addFlag, .removeFlag, .enabledFlag, .disabledFlag,
                .mirrorFlag, .unMirrorFlag, .desktopShapeChangedFlag,
            ]
            let s = DiagnosticsFormatter.decodeDisplayFlags(flags)
            try expectEqual(s, "add|remove|enabled|disabled|mirror|unmirror|desktopShape")
        },

        // snapshot
        TestCase(name: "snapshot includes domain, code, description, and displays") {
            let err = NSError(domain: "TestDomain", code: 42, userInfo: [
                NSLocalizedDescriptionKey: "boom",
            ])
            let s = DiagnosticsFormatter.snapshot(error: err, displays: "[1:1920x1080]")
            try expectRegex(s, "domain=TestDomain")
            try expectRegex(s, "code=42")
            try expectRegex(s, "description=boom")
            try expectRegex(s, #"displays: \[1:1920x1080\]"#)
        },
        TestCase(name: "snapshot dumps every userInfo entry") {
            let err = NSError(domain: "D", code: 0, userInfo: [
                "k1": "v1",
                "k2": "v2",
            ])
            let s = DiagnosticsFormatter.snapshot(error: err, displays: "")
            try expectRegex(s, #"userInfo\[k1\]=v1"#)
            try expectRegex(s, #"userInfo\[k2\]=v2"#)
        },
        TestCase(name: "snapshot includes lastVideoPTS when supplied as a valid numeric time") {
            let err = NSError(domain: "D", code: 0, userInfo: [:])
            let pts = CMTime(seconds: 12.345, preferredTimescale: 600)
            let s = DiagnosticsFormatter.snapshot(error: err, lastVideoPTS: pts, displays: "")
            try expectRegex(s, #"lastVideoPTS=12\.345s"#)
        },
        TestCase(name: "snapshot omits lastVideoPTS when the time is invalid") {
            let err = NSError(domain: "D", code: 0, userInfo: [:])
            let s = DiagnosticsFormatter.snapshot(error: err, lastVideoPTS: .invalid, displays: "")
            try expectTrue(!s.contains("lastVideoPTS"), "expected no lastVideoPTS line for invalid CMTime")
        },
        TestCase(name: "snapshot includes expectedFrame in formatRect form when supplied") {
            let err = NSError(domain: "D", code: 0, userInfo: [:])
            let frame = CGRect(x: 10, y: 20, width: 1280, height: 720)
            let s = DiagnosticsFormatter.snapshot(error: err, expectedFrame: frame, displays: "")
            try expectRegex(s, #"expectedFrame=\(10,20 1280x720\)"#)
        },
    ]
}
