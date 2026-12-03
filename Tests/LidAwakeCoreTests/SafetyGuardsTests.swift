import XCTest
@testable import LidAwakeCore

final class SafetyGuardsTests: XCTestCase {
    private func evaluate(
        _ snapshot: SystemSnapshot,
        floor: Int = 20,
        thermalGuard: Bool = true
    ) -> SafetyGuardResult {
        SafetyGuards.evaluate(
            snapshot: snapshot,
            batteryFloor: floor,
            thermalGuard: thermalGuard
        )
    }

    func testHealthyState() {
        XCTAssertEqual(evaluate(SystemSnapshot()), .ok)
    }

    func testUnknownBattery() {
        XCTAssertEqual(evaluate(SystemSnapshot(batteryInfoKnown: false)), .batteryUnknown)
    }

    func testBatteryPercentMissingOnBattery() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: false, batteryPercent: nil)),
            .batteryUnknown
        )
    }

    func testBatteryFloorAtExactValue() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: false, batteryPercent: 20), floor: 20),
            .batteryFloor
        )
    }

    func testChargingAtFloorIsAllowed() {
        XCTAssertEqual(
            evaluate(
                SystemSnapshot(onAC: false, batteryPercent: 20, charging: true),
                floor: 20
            ),
            .ok
        )
    }

    func testOnACIgnoresBatteryFloor() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(onAC: true, batteryPercent: 5), floor: 20),
            .ok
        )
    }

    func testThermalPressure() {
        XCTAssertEqual(evaluate(SystemSnapshot(thermalState: .serious)), .thermal)
    }

    func testThermalPressureIgnoredWhenGuardOff() {
        XCTAssertEqual(
            evaluate(SystemSnapshot(thermalState: .critical), thermalGuard: false),
            .ok
        )
    }
}
