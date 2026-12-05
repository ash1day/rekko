import Foundation
import Testing
@testable import TFTRecorder

struct InstanceLockTests {
    @Test("a second instance cannot take the lock while the first holds it")
    func refusesASecondHolder() throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("instance.lock")
        let first = InstanceLock.acquire(at: url)

        let second = InstanceLock.acquire(at: url)

        #expect(first != nil)
        #expect(second == nil)
    }

    @Test("the lock is free again once its holder lets go")
    func isFreeAfterRelease() throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("instance.lock")
        var first = InstanceLock.acquire(at: url)
        #expect(first != nil)

        first = nil

        #expect(InstanceLock.acquire(at: url) != nil)
    }
}
