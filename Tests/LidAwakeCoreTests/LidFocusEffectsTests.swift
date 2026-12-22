import XCTest
@testable import LidAwakeCore

final class FakeAudioStopper: AudioProcessStopping {
    var processes: [RunningAudioProcess] = []
    var stopped: [Int32] = []
    var resumed: [Int32] = []
    var alive: Set<Int32> = []
    var bundles: [Int32: String] = [:]
    var failStopPIDs: Set<Int32> = []
    var failResumePIDs: Set<Int32> = []
    var onStop: ((Int32) -> Void)?

    func runningOutputProcesses() -> [RunningAudioProcess] { processes }

    func stop(pid: Int32) -> Bool {
        onStop?(pid)
        if failStopPIDs.contains(pid) { return false }
        stopped.append(pid)
        alive.insert(pid)
        return true
    }

    func resume(pid: Int32) -> Bool {
        if failResumePIDs.contains(pid) { return false }
        resumed.append(pid)
        return true
    }

    func bundleID(forPID pid: Int32) -> String? { bundles[pid] }

    func isAlive(_ pid: Int32) -> Bool { alive.contains(pid) }
}

final class LidFocusEffectsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LidFocusTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var stateURL: URL { directory.appendingPathComponent("lid-focus-state.json") }

    private func stopOnly() -> LidFocusSettings {
        LidFocusSettings(enabled: true, dimDisplay: false, stopAudio: true)
    }

    func testApplyStopsOnlyEligibleProcessesAfterWritingRecord() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false),
            RunningAudioProcess(pid: 102, bundleID: "com.example.call", isRunningInput: true),
            RunningAudioProcess(pid: 103, bundleID: "com.aryankinha.LidAwake", isRunningInput: false),
            RunningAudioProcess(pid: 104, bundleID: "com.apple.WindowServer", isRunningInput: false),
            RunningAudioProcess(pid: 105, bundleID: "com.apple.accessibility.heard", isRunningInput: false)
        ]
        stopper.alive = [101, 102, 103, 104, 105]
        stopper.bundles = [101: "com.example.player"]
        let url = stateURL
        var recordExistedAtStop = false
        stopper.onStop = { _ in
            recordExistedAtStop = FileManager.default.fileExists(atPath: url.path) &&
                ((try? String(contentsOf: url, encoding: .utf8))?.contains("\"pid\":101") ?? false)
        }
        let effects = LidFocusEffects(stateURL: url, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }

        XCTAssertNil(effects.apply(stopOnly()))
        XCTAssertEqual(stopper.stopped, [101])
        XCTAssertTrue(recordExistedAtStop, "record must be persisted before signaling")
    }

    func testRestoreResumesStoppedProcessesAndClearsRecord() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }

        XCTAssertNil(effects.apply(stopOnly()))
        XCTAssertNil(effects.restore())

        XCTAssertEqual(stopper.resumed, [101])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testRestoreSkipsReusedPID() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }
        XCTAssertNil(effects.apply(stopOnly()))

        stopper.bundles[101] = "com.other.app"
        XCTAssertNil(effects.restore())
        XCTAssertTrue(stopper.resumed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testRestoreDropsDeadProcess() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }
        XCTAssertNil(effects.apply(stopOnly()))

        stopper.alive.remove(101)
        XCTAssertNil(effects.restore())
        XCTAssertTrue(stopper.resumed.isEmpty)
    }

    func testResumeFailureKeepsRecord() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        stopper.failResumePIDs = [101]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }
        XCTAssertNil(effects.apply(stopOnly()))

        XCTAssertNotNil(effects.restore())
        XCTAssertTrue(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testRefreshStopsNewlyPlayingProcess() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }
        XCTAssertNil(effects.apply(stopOnly()))

        stopper.processes.append(
            RunningAudioProcess(pid: 106, bundleID: "com.example.music", isRunningInput: false)
        )
        stopper.alive.insert(106)
        stopper.bundles[106] = "com.example.music"

        XCTAssertNil(effects.refresh())
        XCTAssertEqual(Set(stopper.stopped), [101, 106])
    }

    func testApplyWithNothingPlayingIsQuietSuccess() throws {
        let stopper = FakeAudioStopper()
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }

        XCTAssertNil(effects.apply(stopOnly()))
        XCTAssertTrue(stopper.stopped.isEmpty)
        XCTAssertNil(effects.restore())
    }

    func testLegacyMuteRecordRestoresViaLegacyPath() throws {
        let legacy: [String: Any] = [
            "audioDevice": 71,
            "muted": false,
            "volumeScalar": 0.8,
            "dimmed": false,
            "mutedApplied": true,
            "usedVolumeFallback": false,
            "ownerPID": Int(getpid()),
            "ownerBootID": SystemInfo.bootID
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        try data.write(to: stateURL)

        let stopper = FakeAudioStopper()
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { true }
        effects.appPauser = { _ in [] }
        var legacyCalls = 0
        effects.legacyAudioRestorer = {
            legacyCalls += 1
            return true
        }

        XCTAssertNil(effects.restore())
        XCTAssertEqual(legacyCalls, 1)
        XCTAssertTrue(stopper.resumed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testSilencerRunsBeforeStopAndPausedAppsPersist() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 201, bundleID: "com.apple.Music", isRunningInput: false)
        ]
        stopper.alive = [201]
        stopper.bundles = [201: "com.apple.Music"]
        var order: [String] = []
        stopper.onStop = { _ in order.append("stop") }
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { order.append("mute"); return true }
        effects.appPauser = { bundleIDs in
            order.append("pause")
            return bundleIDs.contains("com.apple.Music") ? ["com.apple.Music"] : []
        }

        XCTAssertNil(effects.apply(stopOnly()))
        XCTAssertEqual(order, ["mute", "pause", "stop"])

        let record = try String(contentsOf: stateURL, encoding: .utf8)
        XCTAssertTrue(record.contains("com.apple.Music"))

        // Restore resumes the process but never sends a play command: the
        // paused app stays paused for the user to press play manually.
        XCTAssertNil(effects.restore())
        XCTAssertEqual(stopper.resumed, [201])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }

    func testSilencerFailureAbortsStops() throws {
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper)
        effects.muteSilencer = { false }
        effects.appPauser = { _ in [] }

        XCTAssertNotNil(effects.apply(stopOnly()))
        XCTAssertTrue(stopper.stopped.isEmpty, "must never SIGSTOP while unmuted")
    }

    func testRefreshSilencerFailureBacksOff() throws {
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let stopper = FakeAudioStopper()
        stopper.processes = [
            RunningAudioProcess(pid: 101, bundleID: "com.example.player", isRunningInput: false)
        ]
        stopper.alive = [101]
        stopper.bundles = [101: "com.example.player"]
        let effects = LidFocusEffects(stateURL: stateURL, stopper: stopper, now: { clock })
        var silencerCalls = 0
        effects.muteSilencer = { silencerCalls += 1; return false }
        effects.appPauser = { _ in [] }

        XCTAssertNotNil(effects.apply(stopOnly())) // silencer call 1 (apply)
        XCTAssertEqual(silencerCalls, 1)
        XCTAssertTrue(stopper.stopped.isEmpty)

        _ = effects.refresh() // silencer call 2 (refresh) -> backoff starts
        XCTAssertEqual(silencerCalls, 2)
        _ = effects.refresh() // within 30s: no new attempt, no clicks
        XCTAssertEqual(silencerCalls, 2)

        clock = clock.addingTimeInterval(31)
        _ = effects.refresh() // backoff expired: retries once
        XCTAssertEqual(silencerCalls, 3)
    }

    func testRealDiscoveryDoesNotCrash() {
        let stopper = CoreAudioProcessStopper()
        _ = stopper.runningOutputProcesses()
        _ = stopper.bundleID(forPID: getpid())
    }
}
