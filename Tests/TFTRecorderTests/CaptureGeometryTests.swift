import CoreGraphics
import Testing
@testable import TFTRecorder

struct CaptureGeometryTests {
    @Test("the title bar is what sits above a 16:9 game area", arguments: [
        CGSize(width: 1920, height: 1112),
        CGSize(width: 1280, height: 752),
    ])
    func titleBarAboveA16By9GameArea(window: CGSize) {
        #expect(CaptureGeometry.titleBarHeight(windowSize: window) == 32)
    }

    @Test("a window that is all 16:9 game area has no title bar to cut")
    func noTitleBarOnAWindowThatIsAllGame() {
        // Borderless or fullscreen at 1920×1080: cutting 32 pt would lose
        // the top of the game.
        #expect(CaptureGeometry.titleBarHeight(windowSize: CGSize(width: 1920, height: 1080)) == 0)
    }

    @Test("a game area that is not 16:9 falls back to the usual title bar")
    func fallsBackForOtherAspectRatios() {
        // 1680×1050 (16:10) under a 32 pt title bar.
        #expect(CaptureGeometry.titleBarHeight(windowSize: CGSize(width: 1680, height: 1082)) == CaptureGeometry.defaultTitleBarHeight)
    }

    @Test("the captured area is the game area in the coordinates of its display")
    func sourceRectOnASecondDisplay() {
        let display = CGRect(x: 2560, y: 0, width: 2560, height: 1440)
        let window = CGRect(x: 2660, y: 50, width: 1920, height: 1112)

        let rect = CaptureGeometry.sourceRect(window: window, display: display)

        #expect(rect == CGRect(x: 100, y: 82, width: 1920, height: 1080))
    }

    @Test("a window that covers its whole display is captured whole")
    func windowCoveringTheDisplay() {
        // Fullscreen or Borderless on a 16:10 MacBook display: no title bar,
        // though the shape is not 16:9.
        let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        let rect = CaptureGeometry.sourceRect(window: display, display: display)

        #expect(rect == CGRect(x: 0, y: 0, width: 1728, height: 1117))
    }

    @Test("the display a window is on is the one holding most of it")
    func displayHoldingMostOfTheWindow() {
        let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let side = CGRect(x: 2560, y: 0, width: 1920, height: 1080)
        let window = CGRect(x: 2000, y: 100, width: 1920, height: 1112)

        #expect(CaptureGeometry.displayIndex(for: window, among: [main, side]) == 1)
    }

    @Test("the output is the game area at the display's pixel scale, in even pixels")
    func outputSizeInEvenPixels() {
        let size = CaptureGeometry.outputSize(sourceRect: CGRect(x: 0, y: 0, width: 1001, height: 563), scale: 1.5)

        #expect(size == LockedDimensions(width: 1502, height: 844))
    }

    @Test("a height cap scales a Retina capture down to it, keeping the shape")
    func aHeightCapScalesARetinaCaptureDown() {
        // A 1920x1080 window on a 2x display is 4K at native resolution.
        let size = CaptureGeometry.outputSize(
            sourceRect: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2, maxHeight: 1080
        )
        #expect(size == LockedDimensions(width: 1920, height: 1080))
    }

    @Test("a height cap never scales up") func aHeightCapNeverScalesUp() {
        let size = CaptureGeometry.outputSize(
            sourceRect: CGRect(x: 0, y: 0, width: 1280, height: 720), scale: 1, maxHeight: 1080
        )
        #expect(size == LockedDimensions(width: 1280, height: 720))
    }
}
