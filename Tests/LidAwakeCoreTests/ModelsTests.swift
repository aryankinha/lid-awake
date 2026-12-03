import XCTest
@testable import LidAwakeCore

final class ModelsTests: XCTestCase {
    func testSleepModeDisplayNames() {
        XCTAssertEqual(SleepMode.clamshell.displayName, "Lid-close + idle (no admin)")
        XCTAssertEqual(SleepMode.system.displayName, "System-wide (manual fallback)")
    }

    func testDisarmReasonDisplayNames() {
        let expected: [DisarmReason: String] = [
            .user: "Turned off",
            .timer: "Timer expired",
            .battery: "Battery floor reached",
            .thermal: "Thermal protection triggered",
            .lidOpened: "Lid opened (Trip Mode)",
            .clamshellIneffective: "Lid-close sleep was not blocked",
            .appQuit: "App quit",
            .watchdog: "Watchdog recovery",
            .error: "Safety error",
            .loginItemDisabled: "Launch at login disabled"
        ]
        for (reason, name) in expected {
            XCTAssertEqual(reason.displayName, name)
        }
    }

    func testErrorDescriptions() {
        XCTAssertEqual(
            LidAwakeError.ioKitServiceUnavailable.errorDescription,
            "IOPMrootDomain is unavailable."
        )
        XCTAssertEqual(
            LidAwakeError.clamshellIneffective.errorDescription,
            "macOS still reports lid-close sleep after the clamshell override."
        )
        XCTAssertEqual(
            LidAwakeError.foreignSession.errorDescription,
            "Another LidAwake process owns the sleep state."
        )
        XCTAssertEqual(
            LidAwakeError.pmsetPermissionMissing.errorDescription,
            "The scoped pmset permission is not installed."
        )
    }

    func testSessionConfigClampsBatteryFloorAndDuration() {
        XCTAssertEqual(SessionConfig(batteryFloor: 1).batteryFloor, 5)
        XCTAssertEqual(SessionConfig(batteryFloor: 99).batteryFloor, 50)
        XCTAssertEqual(SessionConfig(maxDuration: 1).maxDuration, 60)
    }

    func testSessionConfigDefaults() {
        let config = SessionConfig()
        XCTAssertEqual(config.mode, .clamshell)
        XCTAssertEqual(config.duration, 2 * 60 * 60)
        XCTAssertEqual(config.batteryFloor, 20)
        XCTAssertTrue(config.tripMode)
        XCTAssertTrue(config.thermalGuard)
        XCTAssertEqual(config.maxDuration, 8 * 60 * 60)
    }
}
