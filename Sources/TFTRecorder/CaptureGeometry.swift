import CoreGraphics

// Where in the display to capture and at what size. All rects are in points
// with a top-left origin, as ScreenCaptureKit reports them.
enum CaptureGeometry {
    static let defaultTitleBarHeight: CGFloat = 32

    // A macOS title bar is 28–32 pt depending on the window style.
    private static let plausibleTitleBar: ClosedRange<CGFloat> = 20...40

    // The title bar of TFT's window: whatever sits above a 16:9 game area.
    // A window that is 16:9 itself (Borderless, Fullscreen) has none. Another
    // aspect ratio (TFT offers 16:10 resolutions) gives an implausible height,
    // and the usual 32 pt stands in.
    static func titleBarHeight(windowSize: CGSize) -> CGFloat {
        let above16By9 = windowSize.height - windowSize.width * 9 / 16
        if abs(above16By9) < 2 { return 0 }
        return plausibleTitleBar.contains(above16By9) ? above16By9 : defaultTitleBarHeight
    }

    // The game area of `window` (its frame minus the title bar), relative to
    // the display it is on: SCStreamConfiguration.sourceRect is in the
    // display's own coordinates, not the global ones window frames use.
    // A window covering its whole display (Fullscreen, Borderless) has no
    // title bar, whatever its shape.
    static func sourceRect(window: CGRect, display: CGRect) -> CGRect {
        let titleBar = window.contains(display) ? 0 : titleBarHeight(windowSize: window.size)
        return CGRect(
            x: window.minX - display.minX,
            y: window.minY - display.minY + titleBar,
            width: window.width,
            height: max(2, window.height - titleBar)
        )
    }

    // A capture covers one display, so a window straddling two is recorded on
    // the one holding most of it. nil when it is on none.
    static func displayIndex(for window: CGRect, among displays: [CGRect]) -> Int? {
        let areas = displays.map { display -> CGFloat in
            let overlap = display.intersection(window)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    // The game area at the display's backing scale, scaled down to fit
    // `maxHeight` when given. H.264 needs even dimensions.
    static func outputSize(sourceRect: CGRect, scale: CGFloat, maxHeight: Int? = nil) -> LockedDimensions {
        var factor = scale
        if let maxHeight, sourceRect.height * scale > CGFloat(maxHeight) {
            factor = CGFloat(maxHeight) / sourceRect.height
        }
        return LockedDimensions(
            width: Int((sourceRect.width * factor).rounded()) & ~1,
            height: Int((sourceRect.height * factor).rounded()) & ~1
        )
    }
}
