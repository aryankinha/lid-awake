import XCTest
@testable import LidAwakeCore

final class ArmPreflightTests: XCTestCase {
    private func evaluate(
        _ snapshot: SystemSnapshot,
        mode: SleepMode = .clamshell,
        floor: Int = 20,
        thermalGuard: Bool = true
    ) -> ArmPreflightResult {
        ArmPreflight.evaluate(
            snapshot: snapshot,
            mode: mode,
            batteryFloor: floor,
            thermalGuard: thermalGuard
        )
    }

    func testHealthyMacIsAllowed() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: true, batteryPercent: 80)),
            .allowed
        )
    }

    func testUnknownBatteryIsBlocked() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(batteryInfoKnown: false)),
            .blocked("The battery can't be read. For safety, LidAwake won't turn on without a battery reading.")
        )
    }

    func testMissingPercentageOnBatteryIsBlocked() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: false, batteryPercent: nil)),
            .blocked("The battery percentage can't be read. For safety, LidAwake won't turn on.")
        )
    }

    func testBatteryFloorIsBlockedAtExactValue() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: false, batteryPercent: 20), floor: 20),
            .blocked("Battery is at 20%, at or below your 20% limit.")
        )
    }

    func testChargingExemptsBatteryFloor() {
        XCTAssertEqual(
            evaluate(
                SystemSnapshot(onAC: false, batteryPercent: 5, charging: true),
                floor: 20
            ),
            .allowed
        )
    }

    func testLowBatteryOnACIsAllowed() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: true, batteryPercent: 5), floor: 20),
            .allowed
        )
    }

    func testThermalPressureBlocksWhenGuardIsOn() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(thermalState: .serious)),
            .blocked("The Mac is too hot to start. Let it cool, then try again.")
        )
    }

    func testThermalPressureIsAllowedWhenGuardIsOff() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(thermalState: .critical), thermalGuard: false),
            .allowed
        )
    }

    func testSystemModeNeedsKnownSleepState() {
        XCTAssertEqual(
            evaluate(
                SystemSnapshot(sleepDisabledKnown: false),
                mode: .system
            ),
            .blocked("Sleep state is unavailable, so All sleep mode can't be verified.")
        )
    }

    func testSystemModeRefusesExternalFlag() {
        XCTAssertEqual(
            evaluate(
                SystemSnapshot(sleepDisabled: true),
                mode: .system
            ),
            .blocked("Sleep is already off outside LidAwake. Clear it before using All sleep.")
        )
    }

    func testClamshellModeIgnoresSystemSleepFlag() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(sleepDisabled: true), mode: .clamshell),
            .allowed
        )
    }
}
