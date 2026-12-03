import XCTest
import Foundation
@testable import LidAwakeCore

final class SessionPresentationTests: XCTestCase {
    private func make(
        active: Bool = false,
        stopping: Bool = false,
        external: Bool = false,
        externalStopping: Bool = false,
        externalFlag: Bool = false,
        error: String? = nil,
        mode: SleepMode = .clamshell,
        trip: Bool = true,
        hasSeenLidClosed: Bool = false,
        lidClosed: Bool = false,
        sleepStateKnown: Bool = true,
        causesSleepKnown: Bool = true,
        causesSleep: Bool = false,
        onAC: Bool = true,
        charging: Bool = false,
        battery: Int? = 80,
        batteryKnown: Bool = true,
        floor: Int = 20,
        thermalGuard: Bool = true,
        thermal: ProcessInfo.ThermalState = .nominal,
        watchdogHealthy: Bool = true,
        watchdogLoaded: Bool = true,
        event: DisarmEvent? = nil
    ) -> SessionPresentation {
        SessionPresentationBuilder.make(
            SessionPresentationInput(
                isActive: active,
                isStopping: stopping,
                externalSession: external,
                externalSessionStopping: externalStopping,
                externalSleepDisabled: externalFlag,
                errorMessage: error,
                mode: mode,
                tripMode: trip,
                hasSeenLidClosed: hasSeenLidClosed,
                lidClosed: lidClosed,
                sleepStateKnown: sleepStateKnown,
                clamshellCausesSleepKnown: causesSleepKnown,
                clamshellCausesSleep: causesSleep,
                onAC: onAC,
                charging: charging,
                batteryPercent: battery,
                batteryInfoKnown: batteryKnown,
                batteryFloor: floor,
                thermalGuard: thermalGuard,
                thermalState: thermal,
                watchdogHealthy: watchdogHealthy,
                watchdogLoaded: watchdogLoaded,
                lastEvent: event
            )
        )
    }

    func testOffNormalSleep() {
        let presentation = make()
        XCTAssertEqual(presentation.stateLabel, "Off")
        XCTAssertEqual(presentation.statusText, "Normal sleep")
        XCTAssertEqual(presentation.headline, "Off · Normal sleep")
        XCTAssertEqual(presentation.subtitle, "Your Mac sleeps when you close the lid.")
        XCTAssertEqual(presentation.modeShort, "Lid close")
        XCTAssertEqual(presentation.powerText, "80% · AC")
        XCTAssertEqual(presentation.thermalText, "Nominal")
        XCTAssertEqual(presentation.lidText, "Lid open")
        XCTAssertEqual(presentation.watchdogText, "Active")
        XCTAssertFalse(presentation.isWarning)
        XCTAssertNil(presentation.eventNote)
    }

    func testActiveClamshellLidOpenWithTripMode() {
        let presentation = make(active: true, trip: true, lidClosed: false)
        XCTAssertEqual(presentation.stateLabel, "On")
        XCTAssertEqual(presentation.statusText, "Close the lid to keep working")
        XCTAssertEqual(presentation.subtitle, "Close the lid once; reopening it will then stop the session.")
        XCTAssertFalse(presentation.isWarning)
    }

    func testTripModeAfterFirstClose() {
        let presentation = make(
            active: true,
            trip: true,
            hasSeenLidClosed: true,
            lidClosed: false
        )
        XCTAssertEqual(presentation.subtitle, "Opening the lid will turn it off.")
    }

    func testSystemModeWithUnknownSleepState() {
        let presentation = make(
            mode: .system,
            sleepStateKnown: false,
            watchdogHealthy: true
        )
        XCTAssertEqual(presentation.statusText, "Sleep state unavailable")
        XCTAssertEqual(presentation.subtitle, "All sleep mode can't be verified right now.")
        XCTAssertTrue(presentation.isWarning)
    }

    func testActiveSystemModeWithUnknownSleepState() {
        let presentation = make(active: true, mode: .system, sleepStateKnown: false)
        XCTAssertEqual(presentation.statusText, "Sleep state unavailable")
        XCTAssertTrue(presentation.isWarning)
    }

    func testActiveClamshellLidOpenWithoutTripMode() {
        let presentation = make(active: true, trip: false, lidClosed: false)
        XCTAssertEqual(presentation.statusText, "Lid-close sleep is blocked")
        XCTAssertEqual(presentation.subtitle, "It turns off when the timer ends.")
    }

    func testActiveClamshellLidClosed() {
        let presentation = make(active: true, lidClosed: true, causesSleep: false)
        XCTAssertEqual(presentation.statusText, "Running with the lid closed")
        XCTAssertEqual(presentation.subtitle, "Lid-close sleep is blocked. Keep the Mac ventilated.")
        XCTAssertFalse(presentation.isClamshellWarning)
    }

    func testActiveClamshellStillCausesSleep() {
        let presentation = make(active: true, lidClosed: true, causesSleep: true)
        XCTAssertEqual(presentation.statusText, "Lid-close sleep may not be blocked")
        XCTAssertEqual(presentation.subtitle, "macOS still reports lid-close sleep.")
        XCTAssertTrue(presentation.isClamshellWarning)
        XCTAssertTrue(presentation.isWarning)
    }

    func testSystemModeWinsOverTripMode() {
        let presentation = make(active: true, mode: .system, trip: true, lidClosed: false)
        XCTAssertEqual(presentation.statusText, "All sleep is blocked")
        XCTAssertEqual(presentation.subtitle, "Idle and lid-close sleep are blocked.")
        XCTAssertEqual(presentation.modeShort, "All sleep")
    }

    func testExternalSession() {
        let presentation = make(external: true)
        XCTAssertEqual(presentation.stateLabel, "Other")
        XCTAssertEqual(presentation.statusText, "Another session is active")
        XCTAssertEqual(presentation.subtitle, "Turn it off there before using this one.")
        XCTAssertTrue(presentation.isWarning)
    }

    func testExternalStoppingSession() {
        let presentation = make(external: true, externalStopping: true)
        XCTAssertEqual(presentation.stateLabel, "Ending")
        XCTAssertEqual(presentation.statusText, "A previous session is restoring sleep")
        XCTAssertEqual(presentation.subtitle, "LidAwake is waiting for the safety check to finish.")
        XCTAssertTrue(presentation.isWarning)
    }

    func testRestoringNormalSleep() {
        let presentation = make(active: true, stopping: true)
        XCTAssertEqual(presentation.stateLabel, "Ending")
        XCTAssertEqual(presentation.statusText, "Restoring normal sleep")
        XCTAssertEqual(presentation.subtitle, "The safety check is restoring normal sleep.")
    }

    func testLowBatteryOnBatteryPower() {
        let presentation = make(onAC: false, battery: 15, floor: 20)
        XCTAssertEqual(presentation.statusText, "Battery is below your limit")
        XCTAssertEqual(presentation.subtitle, "Charge above 20% or lower the limit.")
        XCTAssertEqual(presentation.powerText, "15% · Battery")
        XCTAssertTrue(presentation.isLowBattery)
        XCTAssertTrue(presentation.isWarning)
    }

    func testBatteryAtFloorWhileChargingIsNotLow() {
        let presentation = make(onAC: false, charging: true, battery: 15, floor: 20)
        XCTAssertFalse(presentation.isLowBattery)
        XCTAssertEqual(presentation.powerText, "15% · Charging")
    }

    func testThermalPressure() {
        let presentation = make(thermal: .serious)
        XCTAssertEqual(presentation.statusText, "The Mac is too hot to start")
        XCTAssertEqual(presentation.subtitle, "Let it cool, then try again.")
        XCTAssertEqual(presentation.thermalText, "Hot")
        XCTAssertTrue(presentation.isThermallyConstrained)
        XCTAssertTrue(presentation.isWarning)
    }

    func testUnknownBattery() {
        let presentation = make(battery: nil, batteryKnown: false)
        XCTAssertEqual(presentation.statusText, "Battery state unavailable")
        XCTAssertEqual(presentation.powerText, "Battery unknown")
        XCTAssertTrue(presentation.isWarning)
    }

    func testBatteryPercentageMissingOnBattery() {
        let presentation = make(onAC: false, battery: nil, batteryKnown: true)
        XCTAssertEqual(presentation.statusText, "Battery state unavailable")
        XCTAssertEqual(presentation.powerText, "Battery unknown")
        XCTAssertTrue(presentation.isWarning)
    }

    func testPowerTextOnACWithoutBatteryReading() {
        let presentation = make(onAC: true, battery: nil, batteryKnown: true)
        XCTAssertEqual(presentation.powerText, "AC power")
        XCTAssertEqual(presentation.statusText, "Normal sleep")
        XCTAssertFalse(presentation.isWarning)
    }

    func testThermalPressureWithGuardOff() {
        let presentation = make(thermalGuard: false, thermal: .serious)
        XCTAssertEqual(presentation.statusText, "Normal sleep")
        XCTAssertTrue(presentation.isThermallyConstrained)
        XCTAssertFalse(presentation.isWarning)
    }

    func testExternalSleepFlag() {
        let presentation = make(externalFlag: true)
        XCTAssertEqual(presentation.statusText, "Sleep is already off")
        XCTAssertEqual(presentation.subtitle, "Sleep was disabled outside LidAwake.")
        XCTAssertTrue(presentation.isWarning)
    }

    func testActiveBatteryRiskNote() {
        let presentation = make(active: true, onAC: false, battery: 23, floor: 20)
        XCTAssertEqual(presentation.riskNote, "Battery at 23%; this session stops at 20%.")
        XCTAssertTrue(presentation.isWarning)
        XCTAssertFalse(presentation.isLowBattery)
    }

    func testActiveThermalRiskNote() {
        let presentation = make(active: true, thermalGuard: true, thermal: .serious)
        XCTAssertEqual(presentation.riskNote, "The Mac is warm; this session may stop.")
        XCTAssertTrue(presentation.isWarning)
    }

    func testActiveThermalRiskSuppressedWhenGuardOff() {
        let presentation = make(active: true, thermalGuard: false, thermal: .serious)
        XCTAssertNil(presentation.riskNote)
        XCTAssertFalse(presentation.isWarning)
    }

    func testWatchdogStates() {
        XCTAssertEqual(make(watchdogHealthy: true).watchdogText, "Active")
        XCTAssertEqual(make(watchdogHealthy: false, watchdogLoaded: true).watchdogText, "Not responding")
        XCTAssertEqual(make(watchdogHealthy: false, watchdogLoaded: false).watchdogText, "Not installed")
        XCTAssertTrue(make(watchdogHealthy: false).isWarning)
    }

    func testLastStopPersistsUntilNextArm() {
        let event = DisarmEvent(
            reason: .battery,
            date: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let presentation = make(event: event)
        XCTAssertEqual(presentation.eventNote, "Last session ended at the battery limit.")
    }

    func testLastStopReasons() {
        let now = Date()
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .timer, date: now)).eventNote,
            "Last session ended when the timer finished."
        )
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .thermal, date: now)).eventNote,
            "Last session ended because the Mac got hot."
        )
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .lidOpened, date: now)).eventNote,
            "Last session ended when the lid opened."
        )
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .clamshellIneffective, date: now)).eventNote,
            "Last session ended because lid-close sleep was not blocked."
        )
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .watchdog, date: now)).eventNote,
            "Last session ended by the safety check."
        )
        XCTAssertEqual(
            make(event: DisarmEvent(reason: .error, date: now)).eventNote,
            "Last session ended after a safety check failed."
        )
        XCTAssertNil(make(event: DisarmEvent(reason: .user, date: now)).eventNote)
        XCTAssertNil(make(event: DisarmEvent(reason: .appQuit, date: now)).eventNote)
    }

    func testLastStopHiddenWhileActive() {
        let event = DisarmEvent(reason: .battery)
        XCTAssertNil(make(active: true, event: event).eventNote)
    }
}
