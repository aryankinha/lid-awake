import XCTest
@testable import LidAwakeCore

final class FakeLidFocusEffects: LidFocusEffectApplying {
    var isApplied = false
    var applyCalls: [LidFocusSettings] = []
    var restoreCalls = 0
    var applyError: String?
    var restoreError: String?
    var refreshCalls = 0

    func apply(_ settings: LidFocusSettings) -> String? {
        applyCalls.append(settings)
        isApplied = true
        return applyError
    }

    func restore() -> String? {
        restoreCalls += 1
        if restoreError == nil { isApplied = false }
        return restoreError
    }

    func refresh() -> String? {
        refreshCalls += 1
        return nil
    }
}

final class LidFocusControllerTests: XCTestCase {
    private let enabled = LidFocusSettings(
        enabled: true,
        dimDisplay: true,
        muteSpeakers: true,
        dimPercent: 10
    )

    func testSettingsDefaultsAndClamp() {
        let defaults = LidFocusSettings()
        XCTAssertTrue(defaults.enabled)
        XCTAssertTrue(defaults.dimDisplay)
        XCTAssertTrue(defaults.muteSpeakers)
        XCTAssertEqual(defaults.dimPercent, 20)
        XCTAssertEqual(LidFocusSettings(dimPercent: 5).dimPercent, 10)
        XCTAssertEqual(LidFocusSettings(dimPercent: 99).dimPercent, 50)
    }

    func testAppliesOnceWhenClosedAndEnabled() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)

        XCTAssertNil(controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true))
        XCTAssertNil(controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true))

        XCTAssertEqual(effects.applyCalls, [enabled])
        XCTAssertEqual(effects.restoreCalls, 0)
        XCTAssertTrue(controller.isApplied)
    }

    func testRestoresWhenLidOpens() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        XCTAssertNil(controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: false))
        XCTAssertEqual(effects.restoreCalls, 1)
        XCTAssertFalse(controller.isApplied)
    }

    func testUnknownLidStateHoldsAppliedState() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: false, lidClosed: false)
        XCTAssertEqual(effects.restoreCalls, 0)
        XCTAssertTrue(controller.isApplied)
    }

    func testNoSessionDoesNotApply() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)

        _ = controller.update(settings: enabled, sessionActive: false, lidStateKnown: true, lidClosed: true)
        XCTAssertTrue(effects.applyCalls.isEmpty)
    }

    func testSessionEndRestores() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        _ = controller.update(settings: enabled, sessionActive: false, lidStateKnown: true, lidClosed: true)
        XCTAssertEqual(effects.restoreCalls, 1)
        XCTAssertFalse(controller.isApplied)
    }

    func testRestoresWhenMasterToggledOff() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        var disabled = enabled
        disabled.enabled = false
        _ = controller.update(settings: disabled, sessionActive: true, lidStateKnown: true, lidClosed: true)
        XCTAssertEqual(effects.restoreCalls, 1)
    }

    func testBothSubTogglesOffDoesNotApply() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        let settings = LidFocusSettings(
            enabled: true,
            dimDisplay: false,
            muteSpeakers: false
        )

        _ = controller.update(settings: settings, sessionActive: true, lidStateKnown: true, lidClosed: true)
        XCTAssertTrue(effects.applyCalls.isEmpty)
    }

    func testChangingSubOptionsReapplies() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        var dimOnly = enabled
        dimOnly.muteSpeakers = false
        _ = controller.update(settings: dimOnly, sessionActive: true, lidStateKnown: true, lidClosed: true)
        XCTAssertEqual(effects.applyCalls.count, 2)
        XCTAssertEqual(effects.applyCalls.last, dimOnly)
    }

    func testApplyErrorIsReportedButStateIsTracked() {
        let effects = FakeLidFocusEffects()
        effects.applyError = "audio unavailable"
        let controller = LidFocusController(effects: effects)

        XCTAssertEqual(
            controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true),
            "audio unavailable"
        )
        XCTAssertTrue(controller.isApplied)
    }

    func testRestoreErrorKeepsAppliedStateForRetry() {
        let effects = FakeLidFocusEffects()
        effects.restoreError = "audio busy"
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        XCTAssertEqual(
            controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: false),
            "audio busy"
        )
        XCTAssertTrue(controller.isApplied)

        effects.restoreError = nil
        XCTAssertNil(controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: false))
        XCTAssertFalse(controller.isApplied)
    }

    func testRefreshDelegatesWhenApplied() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        XCTAssertNil(controller.refresh())
        XCTAssertEqual(effects.refreshCalls, 1)
    }

    func testRefreshDoesNothingWhenIdle() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        XCTAssertNil(controller.refresh())
        XCTAssertEqual(effects.refreshCalls, 0)
    }

    func testExplicitRestore() {
        let effects = FakeLidFocusEffects()
        let controller = LidFocusController(effects: effects)
        _ = controller.update(settings: enabled, sessionActive: true, lidStateKnown: true, lidClosed: true)

        XCTAssertNil(controller.restore())
        XCTAssertEqual(effects.restoreCalls, 1)
        XCTAssertFalse(controller.isApplied)
    }
}
