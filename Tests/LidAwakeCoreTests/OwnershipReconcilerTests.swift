import XCTest
@testable import LidAwakeCore

final class OwnershipReconcilerTests: XCTestCase {
    private func lease(pid: Int32 = 1234) -> SessionLease {
        SessionLease(
            pid: pid,
            bootID: "boot",
            mode: .clamshell,
            startedAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 200),
            deadline: nil,
            tripMode: false,
            batteryFloor: 20,
            thermalGuard: true,
            ownsPmset: false
        )
    }

    func testMissingLeaseNeedsRestore() {
        XCTAssertEqual(
            OwnershipReconciler.evaluate(lease: nil, loadFailed: false, owns: { _ in true }),
            .missing
        )
    }

    func testCorruptLeaseNeedsRestore() {
        XCTAssertEqual(
            OwnershipReconciler.evaluate(lease: nil, loadFailed: true, owns: { _ in true }),
            .corrupt
        )
    }

    func testOwnedLeaseIsCurrent() {
        let owned = lease()
        XCTAssertEqual(
            OwnershipReconciler.evaluate(lease: owned, loadFailed: false, owns: { $0 == owned }),
            .current
        )
    }

    func testOtherOwnerIsForeign() {
        let other = lease(pid: 999)
        XCTAssertEqual(
            OwnershipReconciler.evaluate(lease: other, loadFailed: false, owns: { _ in false }),
            .foreign
        )
    }
}
