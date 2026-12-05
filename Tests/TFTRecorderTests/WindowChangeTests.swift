import CoreGraphics
import Testing
@testable import TFTRecorder

struct WindowChangeTests {
    private let frame = CGRect(x: 320, y: 163, width: 1920, height: 1112)

    @Test("a window at a new position with the same size has moved")
    func moved() {
        let new = frame.offsetBy(dx: 40, dy: 0)

        #expect(WindowChange.between(frame, new) == .moved(new))
    }

    @Test("a window with a new size has been resized")
    func resized() {
        let new = CGRect(x: 320, y: 163, width: 1280, height: 752)

        #expect(WindowChange.between(frame, new) == .resized(new))
    }

    @Test("a window that no longer exists is gone")
    func gone() {
        #expect(WindowChange.between(frame, nil) == .gone)
    }

    @Test("a window where it was is unchanged")
    func unchanged() {
        #expect(WindowChange.between(frame, frame) == nil)
    }
}
