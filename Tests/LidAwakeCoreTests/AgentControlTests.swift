import XCTest
@testable import LidAwakeCore

final class AgentControlTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func lease(
        mode: SleepMode = .clamshell,
        stopping: Bool = false,
        deadline: Date? = nil
    ) -> SessionLease {
        SessionLease(
            pid: 1234,
            bootID: SystemInfo.bootID,
            mode: mode,
            startedAt: now.addingTimeInterval(-60),
            updatedAt: now,
            deadline: deadline ?? now.addingTimeInterval(600),
            tripMode: true,
            batteryFloor: 20,
            thermalGuard: true,
            ownsPmset: mode == .system,
            stopping: stopping
        )
    }

    func testOnURLRoundTripsThroughParser() throws {
        let url = AgentControlURL.on(minutes: 90, mode: .system, tripMode: false)
        XCTAssertEqual(url.absoluteString, "lidawake://on?minutes=90&mode=system&trip=0")
        XCTAssertEqual(
            LidAwakeURLParser.parse(url),
            .arm(ArmURLRequest(
                duration: .minutes(90),
                mode: .system,
                tripMode: false
            ))
        )
    }

    func testOnURLCapsMinutes() {
        let url = AgentControlURL.on(minutes: 9999, mode: .clamshell, tripMode: true)
        XCTAssertTrue(url.absoluteString.contains("minutes=480"))
    }

    func testBriefInactiveStatus() throws {
        let status = BriefStatus(
            snapshot: SystemSnapshot(
                lidClosed: false,
                onAC: false,
                batteryPercent: 62,
                charging: false
            ),
            lease: nil,
            health: nil,
            now: now
        )

        XCTAssertFalse(status.active)
        XCTAssertNil(status.mode)
        XCTAssertNil(status.remaining)
        XCTAssertEqual(status.lid, "open")
        XCTAssertFalse(status.sleepBlocked)
        XCTAssertEqual(status.battery, 62)
        XCTAssertEqual(status.power, "battery")
        XCTAssertEqual(status.watchdog, "missing")
    }

    func testBriefActiveClosedLidProtected() throws {
        let status = BriefStatus(
            snapshot: SystemSnapshot(
                lidClosed: true,
                clamshellCausesSleep: false,
                onAC: true,
                batteryPercent: 80
            ),
            lease: lease(),
            health: WatchdogHealth(pid: 9, bootID: SystemInfo.bootID, updatedAt: now),
            now: now
        )

        XCTAssertTrue(status.active)
        XCTAssertEqual(status.mode, "clamshell")
        XCTAssertEqual(status.remaining, 600)
        XCTAssertEqual(status.lid, "closed")
        XCTAssertTrue(status.sleepBlocked)
        XCTAssertEqual(status.power, "ac")
        XCTAssertEqual(status.watchdog, "ok")
    }

    func testBriefSystemModeBlocked() {
        let status = BriefStatus(
            snapshot: SystemSnapshot(sleepDisabled: true),
            lease: lease(mode: .system),
            health: nil,
            now: now
        )
        XCTAssertTrue(status.sleepBlocked)
    }

    func testBriefExpiredRemainingClampsToZero() {
        let status = BriefStatus(
            snapshot: SystemSnapshot(),
            lease: lease(deadline: now.addingTimeInterval(-10)),
            health: nil,
            now: now
        )
        XCTAssertEqual(status.remaining, 0)
    }

    func testBriefStaleAndFutureHeartbeatAreNotOK() {
        let stale = BriefStatus(
            snapshot: SystemSnapshot(),
            lease: nil,
            health: WatchdogHealth(
                pid: 9,
                bootID: SystemInfo.bootID,
                updatedAt: now.addingTimeInterval(-20)
            ),
            now: now
        )
        XCTAssertEqual(stale.watchdog, "stale")

        let future = BriefStatus(
            snapshot: SystemSnapshot(),
            lease: nil,
            health: WatchdogHealth(
                pid: 9,
                bootID: SystemInfo.bootID,
                updatedAt: now.addingTimeInterval(20)
            ),
            now: now
        )
        XCTAssertEqual(future.watchdog, "stale")
    }

    func testBriefIdleSecondsExplicitAndClamped() {
        let status = BriefStatus(
            snapshot: SystemSnapshot(),
            lease: nil,
            health: nil,
            now: now,
            idleSeconds: 42
        )
        XCTAssertEqual(status.idleSeconds, 42)

        let clamped = BriefStatus(
            snapshot: SystemSnapshot(),
            lease: nil,
            health: nil,
            now: now,
            idleSeconds: -5
        )
        XCTAssertEqual(clamped.idleSeconds, 0)
    }

    func testCurrentIdleSecondsIsNonNegative() {
        XCTAssertGreaterThanOrEqual(BriefStatus.currentIdleSeconds(), 0)
    }

    func testBriefJSONUsesStableShortKeys() throws {
        let status = BriefStatus(
            snapshot: SystemSnapshot(lidClosed: true),
            lease: lease(),
            health: nil,
            now: now
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(status)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"sleep_blocked\""))
        XCTAssertTrue(text.contains("\"idle_seconds\""))
        XCTAssertTrue(text.contains("\"remaining\""))
        XCTAssertFalse(text.contains("\n"))
    }
}
