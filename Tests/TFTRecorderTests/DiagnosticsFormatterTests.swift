import CoreGraphics
import CoreMedia
import Foundation
import Testing
import TFTRecorder

struct DiagnosticsFormatterTests {
    // formatRect
    @Test("formatRect renders origin and size with no decimals") func formatRectRendersOriginAndSizeWithNoDecimals() {
        let s = DiagnosticsFormatter.formatRect(CGRect(x: 320, y: 163, width: 1920, height: 1112))
        #expect(s == "(320,163 1920x1112)")
    }

    @Test("formatRect rounds fractional coords to nearest integer") func formatRectRoundsFractionalCoordsToNearestInteger() {
        // %.0f rounds half-to-even on Darwin. Pick values where the rounding
        // direction is unambiguous so the test stays portable.
        let s = DiagnosticsFormatter.formatRect(CGRect(x: 100.4, y: 200.7, width: 300.3, height: 400.9))
        #expect(s == "(100,201 300x401)")
    }

    @Test("formatRect handles negative origin") func formatRectHandlesNegativeOrigin() {
        let s = DiagnosticsFormatter.formatRect(CGRect(x: -50, y: -50, width: 100, height: 100))
        #expect(s == "(-50,-50 100x100)")
    }

    // decodeDisplayFlags
    @Test("decodeDisplayFlags returns hex when no known bits are set") func decodeDisplayFlagsReturnsHexWhenNoKnownBitsAreSet() {
        let s = DiagnosticsFormatter.decodeDisplayFlags(CGDisplayChangeSummaryFlags(rawValue: 0))
        #expect(s == "0x0")
    }

    @Test("decodeDisplayFlags labels a single known bit") func decodeDisplayFlagsLabelsASingleKnownBit() {
        let s = DiagnosticsFormatter.decodeDisplayFlags(.beginConfigurationFlag)
        #expect(s == "begin")
    }

    @Test("decodeDisplayFlags joins multiple known bits with pipes in declaration order") func decodeDisplayFlagsJoinsMultipleKnownBitsWithPipesInDeclarationOrder() {
        let flags: CGDisplayChangeSummaryFlags = [.movedFlag, .setMainFlag, .setModeFlag]
        let s = DiagnosticsFormatter.decodeDisplayFlags(flags)
        #expect(s == "moved|setMain|setMode")
    }

    @Test("decodeDisplayFlags labels add/remove/enabled/disabled/mirror bits") func decodeDisplayFlagsLabelsAddRemoveEnabledDisabledMirrorBits() {
        let flags: CGDisplayChangeSummaryFlags = [
            .addFlag, .removeFlag, .enabledFlag, .disabledFlag,
            .mirrorFlag, .unMirrorFlag, .desktopShapeChangedFlag,
        ]
        let s = DiagnosticsFormatter.decodeDisplayFlags(flags)
        #expect(s == "add|remove|enabled|disabled|mirror|unmirror|desktopShape")
    }

    // snapshot
    @Test("snapshot includes domain, code, description, and displays") func snapshotIncludesDomainCodeDescriptionAndDisplays() {
        let err = NSError(domain: "TestDomain", code: 42, userInfo: [
            NSLocalizedDescriptionKey: "boom",
        ])
        let s = DiagnosticsFormatter.snapshot(error: err, displays: "[1:1920x1080]")
        #expect(s.range(of: "domain=TestDomain", options: .regularExpression) != nil)
        #expect(s.range(of: "code=42", options: .regularExpression) != nil)
        #expect(s.range(of: "description=boom", options: .regularExpression) != nil)
        #expect(s.range(of: #"displays: \[1:1920x1080\]"#, options: .regularExpression) != nil)
    }

    @Test("snapshot dumps every userInfo entry") func snapshotDumpsEveryUserInfoEntry() {
        let err = NSError(domain: "D", code: 0, userInfo: [
            "k1": "v1",
            "k2": "v2",
        ])
        let s = DiagnosticsFormatter.snapshot(error: err, displays: "")
        #expect(s.range(of: #"userInfo\[k1\]=v1"#, options: .regularExpression) != nil)
        #expect(s.range(of: #"userInfo\[k2\]=v2"#, options: .regularExpression) != nil)
    }

    @Test("snapshot includes lastVideoPTS when supplied as a valid numeric time") func snapshotIncludesLastVideoPTSWhenSuppliedAsAValidNumericTime() {
        let err = NSError(domain: "D", code: 0, userInfo: [:])
        let pts = CMTime(seconds: 12.345, preferredTimescale: 600)
        let s = DiagnosticsFormatter.snapshot(error: err, lastVideoPTS: pts, displays: "")
        #expect(s.range(of: #"lastVideoPTS=12\.345s"#, options: .regularExpression) != nil)
    }

    @Test("snapshot omits lastVideoPTS when the time is invalid") func snapshotOmitsLastVideoPTSWhenTheTimeIsInvalid() {
        let err = NSError(domain: "D", code: 0, userInfo: [:])
        let s = DiagnosticsFormatter.snapshot(error: err, lastVideoPTS: .invalid, displays: "")
        #expect(!s.contains("lastVideoPTS"), "expected no lastVideoPTS line for invalid CMTime")
    }

    @Test("snapshot includes expectedFrame in formatRect form when supplied") func snapshotIncludesExpectedFrameInFormatRectFormWhenSupplied() {
        let err = NSError(domain: "D", code: 0, userInfo: [:])
        let frame = CGRect(x: 10, y: 20, width: 1280, height: 720)
        let s = DiagnosticsFormatter.snapshot(error: err, expectedFrame: frame, displays: "")
        #expect(s.range(of: #"expectedFrame=\(10,20 1280x720\)"#, options: .regularExpression) != nil)
    }
}
