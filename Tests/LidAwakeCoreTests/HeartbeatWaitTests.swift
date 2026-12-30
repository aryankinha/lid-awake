import XCTest
@testable import LidAwakeCore

final class HeartbeatWaitTests: XCTestCase {
    func testAlreadyFreshReturnsImmediately() {
        var sleeps = 0
        let fresh = HeartbeatWait.waitUntilFresh(
            timeout: 3,
            pollInterval: 0.05,
            now: { Date(timeIntervalSince1970: 100) },
            sleep: { _ in sleeps += 1 },
            isFresh: { true }
        )
        XCTAssertTrue(fresh)
        XCTAssertEqual(sleeps, 0)
    }

    func testWaitsUntilHeartbeatAppears() {
        var clock = Date(timeIntervalSince1970: 100)
        var attempts = 0
        var sleeps = 0
        let fresh = HeartbeatWait.waitUntilFresh(
            timeout: 3,
            pollInterval: 0.05,
            now: { clock },
            sleep: {
                clock = clock.addingTimeInterval($0)
                sleeps += 1
            },
            isFresh: {
                attempts += 1
                return attempts >= 3
            }
        )
        XCTAssertTrue(fresh)
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(sleeps, 2)
    }

    func testGivesUpAtTimeout() {
        var clock = Date(timeIntervalSince1970: 100)
        var sleeps = 0
        let fresh = HeartbeatWait.waitUntilFresh(
            timeout: 0.12,
            pollInterval: 0.05,
            now: { clock },
            sleep: {
                clock = clock.addingTimeInterval($0)
                sleeps += 1
            },
            isFresh: { false }
        )
        XCTAssertFalse(fresh)
        XCTAssertEqual(sleeps, 3)
    }
}
