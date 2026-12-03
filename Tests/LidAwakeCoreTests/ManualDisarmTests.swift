import XCTest
import Foundation
@testable import LidAwakeCore

final class RacingLeaseStore: LeaseStoring {
    var lease: SessionLease?
    var replacement: SessionLease?

    func load() throws -> SessionLease? { lease }

    func save(_ lease: SessionLease?) throws { self.lease = lease }

    func update(_ change: (inout SessionLease?) throws -> Void) throws {
        // Simulate a newer session that claimed the lease before this update
        // acquired the store lock.
        lease = replacement
        var current = replacement
        try change(&current)
        lease = current
    }

    func saveHealth(_ health: WatchdogHealth) throws {}
    func loadHealth() throws -> WatchdogHealth? { nil }
    func appendLog(_ line: String) {}
}

final class ManualDisarmTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeLease(
        pid: Int32 = 1234,
        mode: SleepMode = .clamshell,
        ownsPmset: Bool = false,
        stopping: Bool = false,
        helperPID: Int32? = nil
    ) -> SessionLease {
        SessionLease(
            pid: pid,
            bootID: "boot-1",
            mode: mode,
            startedAt: now.addingTimeInterval(-60),
            updatedAt: now,
            deadline: now.addingTimeInterval(600),
            tripMode: false,
            batteryFloor: 20,
            thermalGuard: true,
            ownsPmset: ownsPmset,
            stopping: stopping,
            helperPID: helperPID
        )
    }

    private func makeService(
        store: LeaseStoring,
        system: FakeSystem,
        processAlive: @escaping (Int32) -> Bool = { _ in true },
        isHelperProcess: @escaping (Int32) -> Bool = { _ in true },
        killHelper: @escaping (Int32) -> Void = { _ in }
    ) -> ManualDisarmService {
        ManualDisarmService(
            store: store,
            system: system,
            bootID: "boot-1",
            pid: 999,
            now: { self.now },
            processAlive: processAlive,
            isHelperProcess: isHelperProcess,
            killHelper: killHelper
        )
    }

    func testNoLeaseWithoutForceDoesNotTouchState() throws {
        let store = MemoryLeaseStore()
        let system = FakeSystem()

        let outcome = try makeService(store: store, system: system).run()

        XCTAssertEqual(outcome, .noSession)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertTrue(system.pmsetCalls.isEmpty)
    }

    func testForceWithNoLeaseClearsOnlyClamshell() throws {
        let store = MemoryLeaseStore()
        store.clamshellOwned = true
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))

        let outcome = try makeService(store: store, system: system).run(force: true)

        XCTAssertEqual(outcome, .disarmed(forced: true))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertTrue(system.pmsetCalls.isEmpty)
        XCTAssertFalse(store.clamshellOwned)
    }

    func testRefusesLiveForeignOwner() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease()
        let system = FakeSystem()

        let outcome = try makeService(store: store, system: system).run()

        XCTAssertEqual(outcome, .refusedLiveOwner(pid: 1234))
        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertNotNil(store.lease)
    }

    func testForceBreaksLiveForeignOwner() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease()
        let system = FakeSystem()

        let outcome = try makeService(store: store, system: system).run(force: true)

        XCTAssertEqual(outcome, .disarmed(forced: true))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testStaleOwnerDoesNotRequireForce() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease()
        let system = FakeSystem()

        let outcome = try makeService(
            store: store,
            system: system,
            processAlive: { _ in false }
        ).run()

        XCTAssertEqual(outcome, .disarmed(forced: false))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testSystemLeaseClearsPmsetAndNotClamshell() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease(mode: .system, ownsPmset: true)
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))

        let outcome = try makeService(
            store: store,
            system: system,
            processAlive: { _ in false }
        ).run()

        XCTAssertEqual(outcome, .disarmed(forced: false))
        XCTAssertEqual(system.pmsetCalls, [false])
        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertNil(store.lease)
    }

    func testExternalSystemLeaseDoesNotClearPmset() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease(mode: .system, ownsPmset: false)
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))

        let outcome = try makeService(
            store: store,
            system: system,
            processAlive: { _ in false }
        ).run()

        XCTAssertEqual(outcome, .disarmed(forced: false))
        XCTAssertTrue(system.pmsetCalls.isEmpty)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertNil(store.lease)
    }

    func testRestoreFailureKeepsStoppingLease() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease()
        let system = FakeSystem()
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-2)

        XCTAssertThrowsError(try makeService(
            store: store,
            system: system,
            processAlive: { _ in false }
        ).run())

        let retained = try XCTUnwrap(store.lease)
        XCTAssertTrue(retained.stopping)
        XCTAssertEqual(retained.updatedAt, now)
    }

    func testHelperIsKilledAfterRestore() throws {
        let store = MemoryLeaseStore()
        store.lease = makeLease(helperPID: 77)
        let system = FakeSystem()
        var killed: [Int32] = []

        let outcome = try makeService(
            store: store,
            system: system,
            processAlive: { _ in false },
            killHelper: { killed.append($0) }
        ).run()

        XCTAssertEqual(outcome, .disarmed(forced: false))
        XCTAssertEqual(killed, [77])
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testChangedLeaseIsNotCleared() throws {
        let store = RacingLeaseStore()
        let original = makeLease()
        let replacement = makeLease(pid: 4321)
        store.lease = original
        store.replacement = replacement
        let system = FakeSystem()

        XCTAssertThrowsError(try makeService(
            store: store,
            system: system,
            processAlive: { _ in false }
        ).run())

        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertEqual(store.lease, replacement)
    }

    func testCorruptLeaseIsNotDeleted() throws {
        let system = FakeSystem()
        let service = ManualDisarmService(
            store: ThrowingLeaseStore(),
            system: system,
            bootID: "boot-1",
            pid: 999
        )

        XCTAssertThrowsError(try service.run())
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }
}
