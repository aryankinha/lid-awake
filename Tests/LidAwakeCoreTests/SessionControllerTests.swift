import XCTest
import Foundation
@testable import LidAwakeCore

final class FakeSystem: SystemControlling {
    var state: SystemSnapshot
    var clamshellCalls: [Bool] = []
    var pmsetCalls: [Bool] = []
    var clamshellError: Error?
    var pmsetError: Error?
    var clamshellFailOnEnable = false
    var clamshellFailOnDisable = false
    var pmsetFailOnEnable = false
    var pmsetFailOnDisable = false
    var pmsetWriteIgnored = false
    var pmsetThrowAfterEnable = false
    var onSetClamshell: ((Bool) -> Void)?
    var onSetPmset: ((Bool) -> Void)?

    init(state: SystemSnapshot = SystemSnapshot()) {
        self.state = state
    }

    func snapshot() -> SystemSnapshot { state }

    func setClamshellOverride(_ enabled: Bool) throws {
        if let clamshellError { throw clamshellError }
        if enabled, clamshellFailOnEnable {
            throw LidAwakeError.clamshellSelectorFailed(-10)
        }
        if !enabled, clamshellFailOnDisable {
            throw LidAwakeError.clamshellSelectorFailed(-11)
        }
        onSetClamshell?(enabled)
        clamshellCalls.append(enabled)
    }

    func setSystemSleepDisabled(_ enabled: Bool) throws {
        if let pmsetError { throw pmsetError }
        if enabled, pmsetFailOnEnable {
            throw LidAwakeError.pmsetFailed(-10, "enable failed")
        }
        if !enabled, pmsetFailOnDisable {
            throw LidAwakeError.pmsetFailed(-11, "disable failed")
        }
        onSetPmset?(enabled)
        pmsetCalls.append(enabled)
        if !pmsetWriteIgnored {
            state.sleepDisabled = enabled
        }
        if enabled, pmsetThrowAfterEnable {
            throw LidAwakeError.pmsetFailed(-12, "enable threw after write")
        }
    }
}

final class MemoryLeaseStore: LeaseStoring {
    var lease: SessionLease?
    var health: WatchdogHealth?
    var log: [String] = []
    var pmsetOwned = false
    var clamshellOwned = false

    func load() throws -> SessionLease? { lease }
    func save(_ lease: SessionLease?) throws { self.lease = lease }
    func saveHealth(_ health: WatchdogHealth) throws { self.health = health }
    func loadHealth() throws -> WatchdogHealth? { health }
    func appendLog(_ line: String) { log.append(line) }
    func setPmsetOwnedMarker(_ owned: Bool) throws { pmsetOwned = owned }
    func hasPmsetOwnedMarker() -> Bool { pmsetOwned }
    func setClamshellOwnedMarker(_ owned: Bool) throws { clamshellOwned = owned }
    func hasClamshellOwnedMarker() -> Bool { clamshellOwned }
}

final class ThrowingLeaseStore: LeaseStoring {
    var pmsetOwned = false
    var clamshellOwned = false

    func load() throws -> SessionLease? { throw LidAwakeError.invalidLease("corrupt") }
    func save(_ lease: SessionLease?) throws {}
    func saveHealth(_ health: WatchdogHealth) throws {}
    func loadHealth() throws -> WatchdogHealth? { nil }
    func appendLog(_ line: String) {}
    func setPmsetOwnedMarker(_ owned: Bool) throws { pmsetOwned = owned }
    func hasPmsetOwnedMarker() -> Bool { pmsetOwned }
    func setClamshellOwnedMarker(_ owned: Bool) throws { clamshellOwned = owned }
    func hasClamshellOwnedMarker() -> Bool { clamshellOwned }
}

final class SessionControllerTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeController(
        system: FakeSystem,
        leaseStore: MemoryLeaseStore = MemoryLeaseStore()
    ) -> SessionController {
        SessionController(
            system: system,
            leaseStore: leaseStore,
            now: { self.now },
            bootID: "boot-1",
            pid: 4242
        )
    }

    func testArmClamshellWritesLeaseBeforeSettingFlag() throws {
        let system = FakeSystem(state: SystemSnapshot(lidClosed: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        let session = try controller.arm(config: SessionConfig(mode: .clamshell, duration: 3600))

        XCTAssertEqual(system.clamshellCalls, [true])
        XCTAssertTrue(system.pmsetCalls.isEmpty)
        XCTAssertEqual(store.lease?.mode, .clamshell)
        XCTAssertEqual(store.lease?.pid, 4242)
        XCTAssertEqual(store.lease?.bootID, "boot-1")
        XCTAssertEqual(session.deadline, now.addingTimeInterval(3600))
        XCTAssertTrue(controller.active != nil)
    }

    func testArmWritesLeaseBeforeSettingClamshellFlag() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        system.onSetClamshell = { enabled in
            if enabled {
                XCTAssertNotNil(store.lease, "lease must exist before the kernel bit is set")
            }
        }

        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        XCTAssertTrue(store.clamshellOwned)
    }

    func testArmWritesLeaseBeforeSettingPmsetFlag() throws {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        system.onSetPmset = { enabled in
            if enabled {
                XCTAssertNotNil(store.lease, "lease must exist before pmset is set")
            }
        }

        try controller.arm(config: SessionConfig(mode: .system, duration: 60))
        XCTAssertTrue(store.pmsetOwned)
    }

    func testSystemArmThrowsWhenFlagStaysOff() {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        system.pmsetWriteIgnored = true
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .system)))
        XCTAssertNil(controller.active)
        XCTAssertNil(store.lease)
        XCTAssertFalse(store.pmsetOwned)
        XCTAssertEqual(system.pmsetCalls, [true, false])
    }

    func testSystemArmRollbackFailureKeepsStoppingLease() {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        system.pmsetThrowAfterEnable = true
        system.pmsetFailOnDisable = true
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .system)))
        XCTAssertNil(controller.active)
        XCTAssertTrue(store.lease?.stopping ?? false)
        XCTAssertTrue(store.pmsetOwned)
    }

    func testClamshellArmFailureClearsLeaseAndMarkerWhenRollbackSucceeds() {
        let system = FakeSystem()
        system.clamshellFailOnEnable = true
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .clamshell)))
        XCTAssertNil(controller.active)
        XCTAssertNil(store.lease)
        XCTAssertFalse(store.clamshellOwned)
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testArmSystemModeVerifiesFlag() throws {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        try controller.arm(config: SessionConfig(mode: .system, duration: 60))

        XCTAssertEqual(system.pmsetCalls, [true])
        XCTAssertEqual(store.lease?.mode, .system)
        XCTAssertTrue(store.lease?.ownsPmset ?? false)
    }

    func testDisarmThrowsOnForeignLease() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        var foreign = try XCTUnwrap(store.lease)
        foreign.pid = 9999
        store.lease = foreign

        XCTAssertThrowsError(try controller.disarm(reason: .user)) { error in
            XCTAssertEqual(error as? LidAwakeError, .foreignSession)
        }
        XCTAssertNil(controller.active)
        XCTAssertEqual(system.clamshellCalls, [true])
        XCTAssertEqual(store.lease, foreign)
    }

    func testClamshellIneffectiveMidSessionDisarms() throws {
        let system = FakeSystem(state: SystemSnapshot(lidClosed: false))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600))

        system.state.lidClosed = true
        system.state.clamshellCausesSleep = true

        XCTAssertEqual(controller.tick(now: now), .clamshellIneffective)
    }

    func testClamshellModeTracksOwnershipMarker() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        XCTAssertTrue(store.clamshellOwned)

        try controller.disarm(reason: .user)
        XCTAssertFalse(store.clamshellOwned)
    }

    func testSystemModeTracksPmsetOwnershipMarker() throws {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        try controller.arm(config: SessionConfig(mode: .system, duration: 60))
        XCTAssertTrue(store.pmsetOwned)

        try controller.disarm(reason: .user)
        XCTAssertFalse(store.pmsetOwned)
    }

    func testFailedSystemDisarmKeepsMarkerForWatchdog() throws {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .system, duration: 60))
        system.pmsetError = LidAwakeError.pmsetFailed(-1, "denied")

        XCTAssertThrowsError(try controller.disarm(reason: .user))
        XCTAssertTrue(store.pmsetOwned)
        XCTAssertTrue(store.lease?.stopping ?? false)
    }

    func testSystemModeDetectsLostFlag() throws {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        try controller.arm(config: SessionConfig(mode: .system, duration: 3600))
        XCTAssertEqual(controller.tick(now: now.addingTimeInterval(1)), nil)

        system.state.sleepDisabled = false
        XCTAssertEqual(controller.tick(now: now.addingTimeInterval(2)), .error)
    }

    func testArmRejectsClosedLidWhenClamshellStillCausesSleep() {
        let system = FakeSystem(state: SystemSnapshot(
            lidClosed: true,
            clamshellCausesSleep: true
        ))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .clamshell)))
        XCTAssertNil(controller.active)
        XCTAssertNil(store.lease)
        XCTAssertEqual(system.clamshellCalls, [true, false])
    }

    func testArmFailureKeepsStoppingLeaseWhenRollbackFails() {
        let system = FakeSystem()
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-1)
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .clamshell)))
        XCTAssertNil(controller.active)
        XCTAssertTrue(store.lease?.stopping ?? false)
    }

    func testNewSessionCannotReplacePendingRecovery() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let original = makeController(system: system, leaseStore: store)
        let config = SessionConfig(mode: .clamshell)
        try original.arm(config: config)
        var recovering = try XCTUnwrap(store.lease)
        recovering.stopping = true
        store.lease = recovering

        let replacement = makeController(system: system, leaseStore: store)
        XCTAssertThrowsError(try replacement.arm(config: config))
        XCTAssertEqual(store.lease, recovering)
        XCTAssertEqual(system.clamshellCalls, [true])
    }

    func testArmDoesNotOverwriteUnreadableLease() {
        let system = FakeSystem()
        let controller = SessionController(system: system, leaseStore: ThrowingLeaseStore())
        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .clamshell)))
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }

    func testDisarmRestoresAndClearsLease() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))

        try controller.disarm(reason: .user)

        XCTAssertEqual(system.clamshellCalls, [true, false])
        XCTAssertNil(store.lease)
        XCTAssertNil(controller.active)
    }

    func testDisarmRestoresWhenLeaseFileDisappeared() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))

        // Simulate manual deletion of the ownership record while the kernel
        // flag is still set. Disarm must not report success without clearing it.
        store.lease = nil
        try controller.disarm(reason: .user)

        XCTAssertEqual(system.clamshellCalls, [true, false])
        XCTAssertNil(controller.active)
        XCTAssertNil(store.lease)
    }

    func testDisarmFailureRecreatesStoppingLeaseWhenLeaseFileDisappeared() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        store.lease = nil
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-4)

        XCTAssertThrowsError(try controller.disarm(reason: .user))
        let recovered = try XCTUnwrap(store.lease)
        XCTAssertTrue(recovered.stopping)
        XCTAssertTrue(controller.owns(recovered))
        XCTAssertNotNil(controller.active)
    }

    func testDisarmFailureKeepsLeaseForWatchdog() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-2)

        XCTAssertThrowsError(try controller.disarm(reason: .user))
        XCTAssertNotNil(store.lease)
        XCTAssertNotNil(controller.active)
        XCTAssertTrue(store.lease?.stopping ?? false)
    }

    func testFailedDisarmDoesNotRenewAsLive() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60), helperPID: 999)
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-2)

        XCTAssertThrowsError(try controller.disarm(reason: .battery))
        XCTAssertTrue(store.lease?.stopping ?? false)
        XCTAssertEqual(store.lease?.helperPID, 999)
        XCTAssertTrue(controller.stopping)

        now = now.addingTimeInterval(5)
        controller.renewLease()
        XCTAssertTrue(store.lease?.stopping ?? false)
    }

    func testSystemModeRefusesExternalFlag() {
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)

        XCTAssertThrowsError(try controller.arm(config: SessionConfig(mode: .system)))
        XCTAssertNil(controller.active)
        XCTAssertNil(store.lease)
    }

    func testTimerExpires() throws {
        let system = FakeSystem()
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))

        XCTAssertNil(controller.tick(now: now.addingTimeInterval(59)))
        XCTAssertEqual(controller.tick(now: now.addingTimeInterval(61)), .timer)
    }

    func testBatteryFloorTriggersOnBatteryButNotWhileCharging() throws {
        let system = FakeSystem(state: SystemSnapshot(onAC: false, batteryPercent: 19, charging: false))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, batteryFloor: 20))

        XCTAssertEqual(controller.tick(now: now), .battery)
        system.state.charging = true
        XCTAssertNil(controller.tick(now: now))
    }

    func testBatteryFloorTriggersAtExactFloor() throws {
        let system = FakeSystem(state: SystemSnapshot(onAC: false, batteryPercent: 20))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, batteryFloor: 20))

        XCTAssertEqual(controller.tick(now: now), .battery)
    }

    func testBatteryFloorDoesNotTriggerOnAC() throws {
        let system = FakeSystem(state: SystemSnapshot(onAC: true, batteryPercent: 5))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, batteryFloor: 20))

        XCTAssertNil(controller.tick(now: now))
    }

    func testUnreadableBatteryFailsSafe() throws {
        let system = FakeSystem(state: SystemSnapshot(
            onAC: false,
            batteryPercent: nil,
            batteryInfoKnown: false
        ))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600))

        XCTAssertEqual(controller.tick(now: now), .error)
    }

    func testThermalProtection() throws {
        let system = FakeSystem(state: SystemSnapshot(thermalState: .serious))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, thermalGuard: true))

        XCTAssertEqual(controller.tick(now: now), .thermal)

        let critical = FakeSystem(state: SystemSnapshot(thermalState: .critical))
        let controller2 = makeController(system: critical)
        try controller2.arm(config: SessionConfig(mode: .clamshell, duration: 600, thermalGuard: true))
        XCTAssertEqual(controller2.tick(now: now), .thermal)

        let disabled = FakeSystem(state: SystemSnapshot(thermalState: .critical))
        let controller3 = makeController(system: disabled)
        try controller3.arm(config: SessionConfig(mode: .clamshell, duration: 600, thermalGuard: false))
        XCTAssertNil(controller3.tick(now: now))
    }

    func testTripModeWaitsForCloseThenDisarmsOnOpen() throws {
        let system = FakeSystem(state: SystemSnapshot(lidClosed: false))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, tripMode: true))

        XCTAssertNil(controller.tick(now: now))
        system.state.lidClosed = true
        XCTAssertNil(controller.tick(now: now))
        system.state.lidClosed = false
        XCTAssertEqual(controller.tick(now: now), .lidOpened)
    }

    func testTripModeIgnoresAnUnavailableLidReading() throws {
        let system = FakeSystem(state: SystemSnapshot(lidClosed: true))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(duration: 600, tripMode: true))

        XCTAssertNil(controller.tick(now: now, snapshot: SystemSnapshot(lidStateKnown: false)))
        XCTAssertEqual(controller.tick(now: now, snapshot: SystemSnapshot(lidClosed: false)), .lidOpened)
    }

    func testTripModeDoesNotDisarmIfLidNeverClosed() throws {
        let system = FakeSystem(state: SystemSnapshot(lidClosed: false))
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600, tripMode: true))

        XCTAssertNil(controller.tick(now: now))
    }

    func testNoTimerStillHasEightHourSafetyCap() throws {
        let system = FakeSystem()
        let controller = makeController(system: system)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: nil))

        XCTAssertNil(controller.tick(now: now.addingTimeInterval(7 * 3600)))
        XCTAssertEqual(controller.tick(now: now.addingTimeInterval(8 * 3600 + 1)), .timer)
    }

    func testMaxDurationCapsLongTimer() throws {
        let system = FakeSystem()
        let controller = makeController(system: system)
        let session = try controller.arm(
            config: SessionConfig(
                mode: .clamshell,
                duration: 48 * 3600,
                maxDuration: 8 * 3600
            )
        )

        XCTAssertEqual(session.deadline, now.addingTimeInterval(8 * 3600))
    }

    func testRenewLeaseUpdatesTimestamp() throws {
        let system = FakeSystem()
        let store = MemoryLeaseStore()
        let controller = makeController(system: system, leaseStore: store)
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 600))
        let first = store.lease?.updatedAt
        now = now.addingTimeInterval(5)

        controller.renewLease()

        XCTAssertNotEqual(first, store.lease?.updatedAt)
        XCTAssertEqual(store.lease?.updatedAt, now)
    }
}

final class WatchdogRunnerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func lease(
        boot: String = "boot-1",
        pid: Int32 = 1234,
        updated: Date? = nil,
        deadline: Date? = nil,
        mode: SleepMode = .clamshell,
        stopping: Bool = false,
        helperPID: Int32? = nil,
        ownsPmset: Bool? = nil
    ) -> SessionLease {
        SessionLease(
            pid: pid,
            bootID: boot,
            mode: mode,
            startedAt: now.addingTimeInterval(-60),
            updatedAt: updated ?? now,
            deadline: deadline ?? now.addingTimeInterval(600),
            tripMode: true,
            batteryFloor: 20,
            thermalGuard: true,
            ownsPmset: ownsPmset ?? (mode == .system),
            stopping: stopping,
            helperPID: helperPID
        )
    }

    func testFreshLeaseIsHealthy() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            leaseTTL: 20,
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .healthy)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }

    func testExpiredLeaseClearsClamshell() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30))
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            leaseTTL: 20,
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testDeadProcessClearsClamshell() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            leaseTTL: 20,
            processAlive: { _ in false }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "owning process 1234 is gone"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testOldBootLeaseClears() {
        let store = MemoryLeaseStore()
        store.lease = lease(boot: "old-boot")
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "new-boot",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease is from a previous boot"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testSystemLeaseClearsPmset() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30), mode: .system)
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertEqual(system.pmsetCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testOnBatteryWithoutPercentageFailsClosed() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem(state: SystemSnapshot(
            onAC: false,
            batteryPercent: nil,
            batteryInfoKnown: true
        ))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "battery state is unknown"))
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testStoredDeadlineIsEnforced() {
        let store = MemoryLeaseStore()
        store.lease = lease(deadline: now.addingTimeInterval(-1))
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "stored deadline expired"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testNoLeaseWithClamshellMarkerClearsOrphanedOverride() {
        let store = MemoryLeaseStore()
        store.clamshellOwned = true
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "orphaned ownership marker"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertFalse(store.clamshellOwned)
    }

    func testNoLeaseWithPmsetMarkerClearsOrphanedFlag() {
        let store = MemoryLeaseStore()
        store.pmsetOwned = true
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true },
            pmsetGrantInstalled: { true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "orphaned ownership marker"))
        XCTAssertEqual(system.pmsetCalls, [false])
        XCTAssertFalse(store.pmsetOwned)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }

    func testNoLeaseNeverClearsExternalState() {
        let store = MemoryLeaseStore()
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .healthy)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
        XCTAssertTrue(system.pmsetCalls.isEmpty)
    }

    func testCorruptLeaseFailsSafe() {
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: ThrowingLeaseStore(),
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "corrupt lease"))
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testCorruptLeaseLeavesExternalPmsetFlagAlone() {
        let store = ThrowingLeaseStore()
        store.pmsetOwned = false
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(
            runner.runOnce(),
            .externalStateRetained(reason: "corrupt lease; external SleepDisabled retained")
        )
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertTrue(system.pmsetCalls.isEmpty)
    }

    func testCorruptOwnedLeaseClearsPmsetFlag() {
        let store = ThrowingLeaseStore()
        store.pmsetOwned = true
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true },
            pmsetGrantInstalled: { true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "corrupt lease"))
        XCTAssertEqual(system.pmsetCalls, [false])
        XCTAssertFalse(store.pmsetOwned)
    }

    func testStoppingLeaseClears() {
        let store = MemoryLeaseStore()
        store.lease = lease(stopping: true)
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "session is stopping"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testBatteryFloorClears() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem(state: SystemSnapshot(
            onAC: false, batteryPercent: 19, charging: false
        ))
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "stored battery floor reached"))
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testBatteryFloorWhileChargingIsHealthy() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem(state: SystemSnapshot(
            onAC: false, batteryPercent: 19, charging: true
        ))
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .healthy)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }

    func testThermalGuardClears() {
        let store = MemoryLeaseStore()
        store.lease = lease()
        let system = FakeSystem(state: SystemSnapshot(thermalState: .serious))
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "thermal protection triggered"))
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testThermalGuardOffIsHealthy() {
        let store = MemoryLeaseStore()
        var current = lease()
        current.thermalGuard = false
        store.lease = current
        let system = FakeSystem(state: SystemSnapshot(thermalState: .critical))
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .healthy)
        XCTAssertTrue(system.clamshellCalls.isEmpty)
    }

    func testClockMovedBackwardsClears() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(60))
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "clock moved backwards"))
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testSystemLeaseWithoutPmsetOwnershipDoesNotClearFlag() {
        let store = MemoryLeaseStore()
        store.lease = lease(
            updated: now.addingTimeInterval(-30),
            mode: .system,
            ownsPmset: false
        )
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: true))
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertTrue(system.pmsetCalls.isEmpty)
        XCTAssertNil(store.lease)
    }

    func testHelperIsNotKilledWhenClearFails() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30), helperPID: 77)
        let system = FakeSystem()
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-3)
        var killed: [Int32] = []
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true },
            isHelperProcess: { _ in true },
            killHelper: { killed.append($0) }
        )

        guard case .clearFailed = runner.runOnce() else {
            return XCTFail("expected clearFailed")
        }
        XCTAssertTrue(killed.isEmpty)
        XCTAssertNotNil(store.lease)
    }

    func testHelperIsKilledAfterRestore() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30), helperPID: 77)
        let system = FakeSystem()
        var killed: [Int32] = []
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true },
            isHelperProcess: { _ in true },
            killHelper: { killed.append($0) }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertEqual(killed, [77])
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testNonCaffeinateHelperIsNotKilled() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30), helperPID: 77)
        let system = FakeSystem()
        var killed: [Int32] = []
        let runner = WatchdogRunner(
            leaseStore: store, system: system, now: { self.now },
            bootID: "boot-1", processAlive: { _ in true },
            isHelperProcess: { _ in false },
            killHelper: { killed.append($0) }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertTrue(killed.isEmpty)
        XCTAssertEqual(system.clamshellCalls, [false])
    }

    func testLeaseFileDisappearingStillClearsClamshell() {
        let store = VanishingLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30))
        let system = FakeSystem()
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        XCTAssertEqual(runner.runOnce(), .recovered(reason: "lease expired"))
        XCTAssertEqual(system.clamshellCalls, [false])
        XCTAssertNil(store.lease)
    }

    func testClearFailureKeepsLease() {
        let store = MemoryLeaseStore()
        store.lease = lease(updated: now.addingTimeInterval(-30))
        let system = FakeSystem()
        system.clamshellError = LidAwakeError.clamshellSelectorFailed(-3)
        let runner = WatchdogRunner(
            leaseStore: store,
            system: system,
            now: { self.now },
            bootID: "boot-1",
            processAlive: { _ in true }
        )

        guard case .clearFailed = runner.runOnce() else {
            return XCTFail("expected clearFailed")
        }
        XCTAssertNotNil(store.lease)
    }
}

final class VanishingLeaseStore: LeaseStoring {
    var lease: SessionLease?

    func load() throws -> SessionLease? {
        defer { lease = nil }
        return lease
    }

    func save(_ lease: SessionLease?) throws { self.lease = lease }
    func saveHealth(_ health: WatchdogHealth) throws {}
    func loadHealth() throws -> WatchdogHealth? { nil }
    func appendLog(_ line: String) {}
}

final class FileLeaseStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LidAwakeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSaveLoadAndClear() throws {
        let store = FileLeaseStore(directory: directory)
        let lease = SessionLease(
            pid: 123,
            bootID: "boot",
            mode: .clamshell,
            startedAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 200),
            deadline: Date(timeIntervalSince1970: 300),
            tripMode: true,
            batteryFloor: 20,
            thermalGuard: true,
            ownsPmset: false
        )

        try store.save(lease)
        XCTAssertEqual(try store.load(), lease)
        try store.save(nil)
        XCTAssertNil(try store.load())
    }

    func testRenewalDoesNotRecreateOrReplaceRecoveredLease() throws {
        let store = FileLeaseStore(directory: directory)
        let system = FakeSystem()
        let controller = SessionController(system: system, leaseStore: store, bootID: "boot", pid: 123)
        let config = SessionConfig(mode: .clamshell, duration: 60)
        try controller.arm(config: config)
        let original = try XCTUnwrap(store.load())

        let watchdog = WatchdogRunner(
            leaseStore: store, system: system, bootID: "boot", processAlive: { _ in false }
        )
        guard case .recovered = watchdog.runOnce() else {
            return XCTFail("Watchdog did not recover the old session")
        }
        controller.renewLease()
        XCTAssertNil(try store.load())

        let next = SessionController(system: system, leaseStore: store, bootID: "boot", pid: 123)
        try next.arm(config: config)
        let replacement = try XCTUnwrap(store.load())
        XCTAssertNotEqual(replacement.ownerID, original.ownerID)
        controller.renewLease()
        XCTAssertEqual(try store.load(), replacement)

        XCTAssertThrowsError(try controller.disarm(reason: .user)) { error in
            XCTAssertEqual(error as? LidAwakeError, .foreignSession)
        }
        XCTAssertNil(controller.active)
        XCTAssertEqual(try store.load(), replacement)
        // arm, watchdog recovery clear, replacement arm; the original must not
        // add another clear for the replacement's bit.
        XCTAssertEqual(system.clamshellCalls, [true, false, true])
    }

    func testUpdateCreatesMissingSupportDirectory() throws {
        let missing = directory.appendingPathComponent("missing", isDirectory: true)
        let store = FileLeaseStore(directory: missing)
        let lease = SessionLease(
            pid: 42,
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

        try store.update { current in
            XCTAssertNil(current)
            current = lease
        }

        XCTAssertEqual(try store.load(), lease)
    }

    func testDisarmRestoresAfterSupportDirectoryRemoved() throws {
        let store = FileLeaseStore(directory: directory)
        let system = FakeSystem()
        let controller = SessionController(
            system: system,
            leaseStore: store,
            bootID: "boot",
            pid: 123
        )
        try controller.arm(config: SessionConfig(mode: .clamshell, duration: 60))
        try FileManager.default.removeItem(at: directory)

        try controller.disarm(reason: .user)

        XCTAssertEqual(system.clamshellCalls, [true, false])
        XCTAssertNil(controller.active)
        XCTAssertNil(try store.load())
    }

    func testSystemDisarmWithFileStoreDoesNotDeadlock() throws {
        let store = FileLeaseStore(directory: directory)
        let system = FakeSystem(state: SystemSnapshot(sleepDisabled: false))
        let controller = SessionController(
            system: system,
            leaseStore: store,
            bootID: "boot",
            pid: 123
        )
        try controller.arm(config: SessionConfig(mode: .system, duration: 60))

        let finished = expectation(description: "disarm returns")
        DispatchQueue.global().async {
            try? controller.disarm(reason: .user)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)

        XCTAssertEqual(system.pmsetCalls, [true, false])
        XCTAssertNil(try store.load())
        XCTAssertFalse(store.hasPmsetOwnedMarker())
    }

    func testLogRotatesAtSizeLimit() throws {
        let store = FileLeaseStore(directory: directory)
        let line = String(repeating: "x", count: 1024)
        for _ in 0..<300 {
            store.appendLog(line)
        }

        let rotated = store.logURL.appendingPathExtension("1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rotated.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: store.logURL.path)
        let size = try XCTUnwrap(attributes[.size] as? NSNumber).intValue
        XCTAssertLessThan(size, 256 * 1024)
    }

    func testPmsetOwnershipMarkerRoundTrip() throws {
        let store = FileLeaseStore(directory: directory)
        XCTAssertFalse(store.hasPmsetOwnedMarker())

        try store.setPmsetOwnedMarker(true)
        XCTAssertTrue(store.hasPmsetOwnedMarker())

        try store.setPmsetOwnedMarker(false)
        XCTAssertFalse(store.hasPmsetOwnedMarker())
    }

    func testClamshellOwnershipMarkerRoundTrip() throws {
        let store = FileLeaseStore(directory: directory)
        XCTAssertFalse(store.hasClamshellOwnedMarker())

        try store.setClamshellOwnedMarker(true)
        XCTAssertTrue(store.hasClamshellOwnedMarker())

        try store.setClamshellOwnedMarker(false)
        XCTAssertFalse(store.hasClamshellOwnedMarker())
    }

    func testHealthRoundTrip() throws {
        let store = FileLeaseStore(directory: directory)
        let health = WatchdogHealth(pid: 9, bootID: "boot", updatedAt: Date(timeIntervalSince1970: 500))
        try store.saveHealth(health)
        XCTAssertEqual(try store.loadHealth(), health)
    }
}
