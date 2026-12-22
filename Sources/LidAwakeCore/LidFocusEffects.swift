import AppKit
import CoreAudio
import CoreGraphics
import Foundation

public struct RunningAudioProcess: Equatable, Sendable {
    public var pid: Int32
    public var bundleID: String
    public var isRunningInput: Bool

    public init(pid: Int32, bundleID: String, isRunningInput: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.isRunningInput = isRunningInput
    }
}

/// Stops (SIGSTOP) processes that are actively producing output audio so
/// playback decode actually halts, and resumes (SIGCONT) them later. Muting
/// alone does not save the decode compute.
public protocol AudioProcessStopping: AnyObject {
    func runningOutputProcesses() -> [RunningAudioProcess]
    func stop(pid: Int32) -> Bool
    func resume(pid: Int32) -> Bool
    func bundleID(forPID pid: Int32) -> String?
    func isAlive(_ pid: Int32) -> Bool
}

/// Real display/audio effects for LidFocus. Original state is persisted first,
/// so a crash or a failed restore can be retried by the watchdog or the next
/// app launch. The app is the only writer; the watchdog only restores when the
/// recorded owner PID is gone.
public final class LidFocusEffects: LidFocusEffectApplying {
    private struct StoppedProcess: Codable, Equatable {
        var pid: Int32
        var bundleID: String
    }

    private struct Persisted: Codable {
        var brightness: Float?
        var audioDevice: UInt32?
        var muted: Bool?
        var volumeScalar: Float?
        var dimmed: Bool
        var mutedApplied: Bool
        var usedVolumeFallback: Bool
        var ownerPID: Int32?
        var ownerBootID: String?
        // nil on legacy (1.3.0 mute-only) records; set by the stop impl.
        var stoppedProcesses: [StoppedProcess]?
        // Bundle IDs we paused via AppleScript; restored state stays paused.
        var pausedApps: [String]?
    }

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    private let stateURL: URL
    private let stopper: AudioProcessStopping
    /// Injectable for tests; defaults to the real CoreAudio legacy unmute.
    var legacyAudioRestorer: (() -> Bool)?
    /// Injectable for tests; defaults to real CoreAudio mute.
    var muteSilencer: (() -> Bool)?
    /// Pause known media apps (Music/Spotify/VLC) before freezing them, so
    /// reopening the lid does not auto-resume playback. Injectable for tests.
    var appPauser: ([String]) -> [String] = { LidFocusEffects.pauseKnownMediaApps(bundleIDs: $0) }
    private var state: Persisted?
    private var displayHandle: UnsafeMutableRawPointer?
    private var getBrightness: GetBrightness?
    private var setBrightnessFn: SetBrightness?
    private var canChangeBrightness: CanChangeBrightness?

    public init(stateURL: URL, stopper: AudioProcessStopping = CoreAudioProcessStopper()) {
        self.stateURL = stateURL
        self.stopper = stopper
        loadDisplayServices()
        _ = recoverIfOwnerGone()
    }

    deinit {
        if let displayHandle { dlclose(displayHandle) }
    }

    public var isApplied: Bool { state != nil }

    @discardableResult
    public func recoverIfOwnerGone(force: Bool = false) -> String? {
        guard let data = try? Data(contentsOf: stateURL),
              let saved = try? JSONDecoder().decode(Persisted.self, from: data) else {
            return nil
        }
        state = saved
        if !force, let boot = saved.ownerBootID, boot == SystemInfo.bootID,
           let owner = saved.ownerPID, SystemInfo.processIsAlive(owner) {
            // Record loaded (so an explicit restore works); app is alive, so
            // it owns the effects and must not be fought.
            return nil
        }
        let error = restore()
        if let error {
            NSLog("LidAwake lid-focus restore failed: %@", error)
        }
        return error
    }

    public func apply(_ settings: LidFocusSettings) -> String? {
        var errors: [String] = []
        if state == nil {
            state = Persisted(
                brightness: nil,
                audioDevice: nil,
                muted: nil,
                volumeScalar: nil,
                dimmed: false,
                mutedApplied: false,
                usedVolumeFallback: false,
                ownerPID: getpid(),
                ownerBootID: SystemInfo.bootID,
                stoppedProcesses: nil,
                pausedApps: nil
            )
        }

        // Capture the brightness original and persist it before changing
        // hardware. A crash between the write and the set can then be restored.
        if settings.dimDisplay, state?.brightness == nil {
            state?.brightness = currentBrightness()
        }
        saveState()

        if settings.dimDisplay {
            if let original = state?.brightness, original > 0.01 {
                let target = min(Float(settings.dimPercent) / 100, original)
                state?.dimmed = true
                saveState()
                if setBrightness(to: target) {
                    if let after = currentBrightness(), after > original + 0.05 {
                        state?.dimmed = false
                        errors.append("display brightness did not decrease")
                    }
                } else {
                    state?.dimmed = false
                    errors.append("could not dim the built-in display")
                }
            } else {
                state?.brightness = nil
                state?.dimmed = false
            }
        } else if state?.dimmed == true {
            if let original = state?.brightness, setBrightness(to: original) {
                state?.dimmed = false
            } else {
                state?.dimmed = false
                errors.append("could not restore display brightness")
            }
        }

        if settings.stopAudio {
            if state?.stoppedProcesses == nil {
                let found = eligibleProcesses()
                // Write-ahead: persist the intended list before signaling, so
                // a crash during the loop can still resume every process.
                state?.stoppedProcesses = found
                state?.pausedApps = []
                saveState()
                if !found.isEmpty {
                    // Silence transitions first so freezing/resuming mid-stream
                    // does not pop through the speakers.
                    captureAudioOriginalsIfNeeded()
                    if !(muteSilencer?() ?? applyMuteSilencer()) {
                        errors.append("could not silence audio output")
                    }
                    Thread.sleep(forTimeInterval: 0.15)
                    // Pause scriptable media apps while they can still execute,
                    // so reopening the lid does not auto-resume them.
                    state?.pausedApps = appPauser(found.map(\.bundleID))
                    saveState()
                }
                var stopped: [StoppedProcess] = []
                for process in found {
                    if stopper.stop(pid: process.pid) {
                        stopped.append(process)
                    }
                }
                if stopped.isEmpty, !found.isEmpty {
                    errors.append("could not stop audio processes")
                }
                state?.stoppedProcesses = stopped
                saveState()
            }
        } else if state?.stoppedProcesses != nil || state?.mutedApplied == true {
            if let error = restoreAudioEffects() {
                errors.append(error)
            }
        }

        saveState()
        return errors.isEmpty ? nil : errors.joined(separator: "; ")
    }

    public func refresh() -> String? {
        guard state?.stoppedProcesses != nil else { return nil }

        // Drop records for processes that exited while stopped (SIGKILL).
        if var recorded = state?.stoppedProcesses {
            recorded.removeAll { !stopper.isAlive($0.pid) }
            if recorded.count != state?.stoppedProcesses?.count {
                state?.stoppedProcesses = recorded
                saveState()
            }
        }

        let known = Set((state?.stoppedProcesses ?? []).map(\.pid))
        let fresh = eligibleProcesses().filter { !known.contains($0.pid) }
        guard !fresh.isEmpty else { return nil }

        if state?.mutedApplied != true {
            captureAudioOriginalsIfNeeded()
            _ = muteSilencer?() ?? applyMuteSilencer()
            Thread.sleep(forTimeInterval: 0.15)
        }
        let paused = appPauser(fresh.map(\.bundleID))
        if !paused.isEmpty {
            let priorPaused = state?.pausedApps ?? []
            state?.pausedApps = priorPaused + paused
        }

        let existing = state?.stoppedProcesses ?? []
        state?.stoppedProcesses = existing + fresh
        saveState()

        var stopped: [StoppedProcess] = []
        for process in fresh where stopper.stop(pid: process.pid) {
            stopped.append(process)
        }
        if stopped.count != fresh.count {
            let kept = Set(stopped.map(\.pid))
            let merged = existing + fresh
            state?.stoppedProcesses = merged.filter { kept.contains($0.pid) || known.contains($0.pid) }
            saveState()
            if stopped.isEmpty {
                return "could not stop new audio processes"
            }
            return "could not stop some audio processes"
        }
        return nil
    }

    public func restore() -> String? {
        guard var current = state else { return nil }
        var errors: [String] = []

        if current.dimmed {
            if let original = current.brightness {
                if setBrightness(to: original) {
                    current.dimmed = false
                } else {
                    errors.append("could not restore display brightness")
                }
            } else {
                // No captured original means dimming never succeeded.
                current.dimmed = false
            }
        }

        if let error = restoreAudioEffects() {
            errors.append(error)
            if let snapshot = state {
                current.stoppedProcesses = snapshot.stoppedProcesses
                current.mutedApplied = snapshot.mutedApplied
                current.pausedApps = snapshot.pausedApps
            }
        } else {
            current.stoppedProcesses = []
            current.mutedApplied = false
            current.pausedApps = []
        }

        if errors.isEmpty {
            state = nil
            try? FileManager.default.removeItem(at: stateURL)
            return nil
        }
        state = current
        saveState()
        return errors.joined(separator: "; ")
    }

    // MARK: - Display

    private func loadDisplayServices() {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY
        ) else { return }
        displayHandle = handle
        if let symbol = dlsym(handle, "DisplayServicesGetBrightness") {
            getBrightness = unsafeBitCast(symbol, to: GetBrightness.self)
        }
        if let symbol = dlsym(handle, "DisplayServicesSetBrightness") {
            setBrightnessFn = unsafeBitCast(symbol, to: SetBrightness.self)
        }
        if let symbol = dlsym(handle, "DisplayServicesCanChangeBrightness") {
            canChangeBrightness = unsafeBitCast(symbol, to: CanChangeBrightness.self)
        }
    }

    private func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            return nil
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else {
            return nil
        }
        return displays.prefix(Int(count)).first {
            CGDisplayIsBuiltin($0) != 0 && canChangeBrightness?($0) == true
        }
    }

    private func currentBrightness() -> Float? {
        guard let display = builtInDisplay(), let getBrightness else { return nil }
        var value: Float = 0
        guard getBrightness(display, &value) == 0,
              value.isFinite,
              value > 0.01 else { return nil }
        return value
    }

    /// Value is either 0...1 or a percentage, depending on the call site.
    private func setBrightness(to value: Float) -> Bool {
        guard let display = builtInDisplay(), let setBrightnessFn else { return false }
        let clamped = min(max(value, 0), 1)
        return setBrightnessFn(display, clamped) == 0
    }

    // MARK: - Audio (CoreAudio; no Automation prompt, no subprocess)

    private func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &device
        )
        return status == noErr && device != 0 ? device : nil
    }

    private func readAudio(device: AudioDeviceID) -> (muted: Bool?, volume: Float?) {
        let mute = getUInt32(
            device: device,
            selector: kAudioDevicePropertyMute
        ).map { $0 != 0 }
        let volume = getFloat(
            device: device,
            selector: kAudioDevicePropertyVolumeScalar
        )
        guard mute != nil || volume != nil else { return (nil, nil) }
        return (mute, volume)
    }

    private func setMuted(_ muted: Bool, device: AudioDeviceID) -> Bool {
        var value: UInt32 = muted ? 1 : 0
        return setProperty(
            device: device,
            selector: kAudioDevicePropertyMute,
            size: UInt32(MemoryLayout<UInt32>.size),
            value: &value
        )
    }

    private func setVolume(_ volume: Float, device: AudioDeviceID) -> Bool {
        var value = min(max(volume, 0), 1)
        return setProperty(
            device: device,
            selector: kAudioDevicePropertyVolumeScalar,
            size: UInt32(MemoryLayout<Float>.size),
            value: &value
        )
    }

    private func restoreAudio() -> Bool {
        guard let current = state, let device = current.audioDevice else { return true }
        let audioDevice = AudioDeviceID(device)
        if current.usedVolumeFallback {
            // Mute was unsupported, so restoring volume is the only verifiable
            // operation; do not fail forever on a second unsupported setMute.
            guard let volume = current.volumeScalar else { return true }
            return setVolume(volume, device: audioDevice)
        }
        guard let muted = current.muted else {
            // The original mute state was unreadable; do not guess and unmute.
            return true
        }
        return setMuted(muted, device: audioDevice)
    }

    private func getUInt32(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> UInt32? {
        var address = audioAddress(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func getFloat(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> Float? {
        var address = audioAddress(selector)
        var value: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func setProperty<T>(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        size: UInt32,
        value: inout T
    ) -> Bool {
        var address = audioAddress(selector)
        let status = withUnsafePointer(to: &value) { pointer in
            AudioObjectSetPropertyData(
                device,
                &address,
                0,
                nil,
                size,
                pointer
            )
        }
        return status == noErr
    }

    private func audioAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    // MARK: - Mute silencer + scriptable-app pause

    private func captureAudioOriginalsIfNeeded() {
        if state?.audioDevice == nil {
            state?.audioDevice = defaultOutputDevice()
        }
        guard let device = state?.audioDevice else { return }
        if state?.muted == nil || state?.volumeScalar == nil {
            let audio = readAudio(device: AudioDeviceID(device))
            if state?.muted == nil { state?.muted = audio.muted }
            if state?.volumeScalar == nil { state?.volumeScalar = audio.volume }
        }
    }

    /// Mutes the output so freezing/resuming mid-stream does not pop. The
    /// intent is persisted before the setter so a crash cannot skip restore.
    private func applyMuteSilencer() -> Bool {
        guard let device = state?.audioDevice else { return false }
        let audioDevice = AudioDeviceID(device)
        if state?.muted == nil, let volume = state?.volumeScalar {
            state?.mutedApplied = true
            state?.usedVolumeFallback = true
            saveState()
            if setVolume(0, device: audioDevice) {
                _ = volume
                return true
            }
            state?.mutedApplied = false
            state?.usedVolumeFallback = false
            saveState()
            return false
        }
        state?.mutedApplied = true
        state?.usedVolumeFallback = false
        saveState()
        if setMuted(true, device: audioDevice) {
            return true
        }
        state?.usedVolumeFallback = true
        saveState()
        if let volume = state?.volumeScalar, setVolume(0, device: audioDevice) {
            _ = volume
            return true
        }
        state?.mutedApplied = false
        state?.usedVolumeFallback = false
        saveState()
        return false
    }

    /// Resumes frozen processes and unmutes — but never sends Play. Apps we
    /// paused via AppleScript stay paused for the user to press play.
    private func restoreAudioEffects() -> String? {
        var errors: [String] = []
        let hadStopped = !(state?.stoppedProcesses?.isEmpty ?? true)
        if hadStopped {
            if let error = resumeRecordedProcesses() {
                errors.append(error)
            } else {
                state?.stoppedProcesses = []
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        if state?.mutedApplied == true {
            if legacyAudioRestorer?() ?? restoreAudio() {
                state?.mutedApplied = false
            } else {
                errors.append("could not restore audio")
            }
        }
        if errors.isEmpty {
            state?.pausedApps = []
        }
        return errors.isEmpty ? nil : errors.joined(separator: "; ")
    }

    /// Best-effort pause for scriptable media apps. Only pauses apps whose
    /// player state reads "playing", so a manually paused player is untouched.
    static func pauseKnownMediaApps(bundleIDs: [String]) -> [String] {
        let known: [String: String] = [
            "com.apple.Music": "Music",
            "com.spotify.client": "Spotify",
            "org.videolan.vlc": "VLC"
        ]
        var paused: [String] = []
        for bundleID in bundleIDs {
            guard let name = known[bundleID] else { continue }
            guard let playerState = runScript(
                "tell application \"\(name)\" to get player state"
            ), playerState == "playing" else { continue }
            if runScript("tell application \"\(name)\" to pause") != nil {
                paused.append(bundleID)
            }
        }
        return paused
    }

    private static func runScript(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.1)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Audio process stopping

    private static let excludedBundleIDs: Set<String> = [
        "com.aryankinha.LidAwake",
        "com.apple.WindowServer",
        "com.apple.loginwindow",
        "com.apple.coreaudiod",
        "com.apple.audiomxd",
        "com.apple.mediaremoted",
        "com.apple.controlcenter"
    ]

    /// Processes currently producing output audio that are safe to freeze:
    /// same-user processes without running input (calls/meetings keep working).
    private func eligibleProcesses() -> [StoppedProcess] {
        stopper.runningOutputProcesses()
            .filter { process in
                process.pid > 1 &&
                    process.pid != getpid() &&
                    !process.isRunningInput &&
                    !Self.excludedBundleIDs.contains(process.bundleID) &&
                    !process.bundleID.hasPrefix("com.apple.accessibility")
            }
            .map { StoppedProcess(pid: $0.pid, bundleID: $0.bundleID) }
    }

    /// SIGCONTs recorded processes, skipping any whose identity changed
    /// (PID reuse) or that already exited. Returns nil when fully resumed.
    private func resumeRecordedProcesses() -> String? {
        guard let list = state?.stoppedProcesses else { return nil }
        var remaining: [StoppedProcess] = []
        var errors: [String] = []
        for process in list {
            if !stopper.isAlive(process.pid) {
                continue
            }
            if !process.bundleID.isEmpty,
               let current = stopper.bundleID(forPID: process.pid),
               current != process.bundleID {
                continue
            }
            if stopper.resume(pid: process.pid) {
                continue
            }
            remaining.append(process)
            errors.append("could not resume \(process.bundleID) (\(process.pid))")
        }
        state?.stoppedProcesses = remaining
        return errors.isEmpty ? nil : errors.joined(separator: "; ")
    }

    // MARK: - Crash recovery



    private func saveState() {
        guard let state else { return }
        do {
            try FileManager.default.createDirectory(
                at: stateURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(state)
            try data.write(to: stateURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: stateURL.path
            )
        } catch {
            NSLog("LidAwake could not persist lid-focus state: %@", error.localizedDescription)
        }
    }
}

/// HAL-backed discovery + signals. SIGSTOP halts decode compute in the audio
/// process itself (e.g. Chrome's audio service); SIGCONT resumes it.
public final class CoreAudioProcessStopper: AudioProcessStopping {
    public init() {}

    public func runningOutputProcesses() -> [RunningAudioProcess] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size
        ) == noErr, size > 0 else { return [] }

        let count = Int(size / UInt32(MemoryLayout<AudioObjectID>.size))
        let objects = UnsafeMutablePointer<AudioObjectID>.allocate(capacity: count)
        defer { objects.deallocate() }
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, objects
        ) == noErr else { return [] }

        return (0..<count).compactMap { index in
            let object = objects[index]
            guard let pid: pid_t = value(object, selector: kAudioProcessPropertyPID),
                  let output: UInt32 = value(object, selector: kAudioProcessPropertyIsRunningOutput),
                  output != 0 else { return nil }
            let input: UInt32 = value(object, selector: kAudioProcessPropertyIsRunningInput) ?? 0
            return RunningAudioProcess(
                pid: pid,
                bundleID: bundleID(of: object) ?? "",
                isRunningInput: input != 0
            )
        }
    }

    public func stop(pid: Int32) -> Bool {
        kill(pid, SIGSTOP) == 0
    }

    public func resume(pid: Int32) -> Bool {
        if kill(pid, SIGCONT) == 0 { return true }
        return errno == ESRCH
    }

    public func bundleID(forPID pid: Int32) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var qualifier = pid
        let status = withUnsafePointer(to: &qualifier) { pointer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                UInt32(MemoryLayout<pid_t>.size),
                pointer,
                &size,
                &object
            )
        }
        guard status == noErr, object != kAudioObjectUnknown else { return nil }
        return bundleID(of: object)
    }

    public func isAlive(_ pid: Int32) -> Bool {
        SystemInfo.processIsAlive(pid)
    }

    private func bundleID(of object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var string: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &string)
        guard status == noErr, let string else { return nil }
        return string as String
    }

    private func value<T>(
        _ object: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> T? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let buffer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        memset(buffer, 0, MemoryLayout<T>.size)
        defer { buffer.deallocate() }
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer)
        return status == noErr ? buffer.pointee : nil
    }
}
