import Foundation
import ScreenCaptureKit

enum StreamStop {
    // SCStreamErrorUserStopped (-3817) is the user ending the capture from the
    // system's screen-sharing control; SCStreamErrorSystemStoppedStream (-3821)
    // is macOS killing it, which is what interrupts recordings mid-match.
    static func event(for error: Error) -> SegmentEvent {
        let ns = error as NSError
        let byUser = ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.Code.userStopped.rawValue
        return .streamStopped(byUser: byUser, reason: "\(ns.domain) \(ns.code)")
    }
}
