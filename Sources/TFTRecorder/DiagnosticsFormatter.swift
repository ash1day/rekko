import CoreGraphics
import CoreMedia
import Foundation

public enum DiagnosticsFormatter {
    public static func formatRect(_ r: CGRect) -> String {
        String(format: "(%.0f,%.0f %.0fx%.0f)", r.origin.x, r.origin.y, r.width, r.height)
    }

    public static func decodeDisplayFlags(_ flags: CGDisplayChangeSummaryFlags) -> String {
        var bits: [String] = []
        if flags.contains(.beginConfigurationFlag) { bits.append("begin") }
        if flags.contains(.movedFlag) { bits.append("moved") }
        if flags.contains(.setMainFlag) { bits.append("setMain") }
        if flags.contains(.setModeFlag) { bits.append("setMode") }
        if flags.contains(.addFlag) { bits.append("add") }
        if flags.contains(.removeFlag) { bits.append("remove") }
        if flags.contains(.enabledFlag) { bits.append("enabled") }
        if flags.contains(.disabledFlag) { bits.append("disabled") }
        if flags.contains(.mirrorFlag) { bits.append("mirror") }
        if flags.contains(.unMirrorFlag) { bits.append("unmirror") }
        if flags.contains(.desktopShapeChangedFlag) { bits.append("desktopShape") }
        if bits.isEmpty { bits.append(String(format: "0x%x", flags.rawValue)) }
        return bits.joined(separator: "|")
    }

    public static func snapshot(
        error: Error,
        lastVideoPTS: CMTime? = nil,
        expectedFrame: CGRect? = nil,
        displays: String
    ) -> String {
        let ns = error as NSError
        var lines: [String] = []
        lines.append("  domain=\(ns.domain) code=\(ns.code)")
        lines.append("  description=\(ns.localizedDescription)")
        for (k, v) in ns.userInfo {
            lines.append("  userInfo[\(k)]=\(v)")
        }
        if let pts = lastVideoPTS, pts.isValid, pts.isNumeric {
            lines.append(String(format: "  lastVideoPTS=%.3fs", pts.seconds))
        }
        if let f = expectedFrame {
            lines.append("  expectedFrame=\(formatRect(f))")
        }
        lines.append("  displays: \(displays)")
        return lines.joined(separator: "\n")
    }
}
