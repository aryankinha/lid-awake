import XCTest
@testable import LidAwakeCore

final class HealthFreshnessTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testFreshPastHeartbeat() {
        XCTAssertTrue(HealthFreshness.isFresh(
            now: now,
            updatedAt: now.addingTimeInterval(-10),
            maxAge: 15
        ))
    }

    func testStalePastHeartbeat() {
        XCTAssertFalse(HealthFreshness.isFresh(
            now: now,
            updatedAt: now.addingTimeInterval(-16),
            maxAge: 15
        ))
    }

    func testFutureHeartbeatIsNotFresh() {
        XCTAssertFalse(HealthFreshness.isFresh(
            now: now,
            updatedAt: now.addingTimeInterval(5),
            maxAge: 15
        ))
    }

    func testBoundaryIsFresh() {
        XCTAssertTrue(HealthFreshness.isFresh(
            now: now,
            updatedAt: now.addingTimeInterval(-15),
            maxAge: 15
        ))
    }
}
