import AppKit
import CoreAudio
import CoreGraphics
import Foundation

/// Real display/audio effects for LidFocus. Original state is persisted first,
/// so a crash or a failed restore can be retried by the watchdog or the next
/// app launch. The app is the only writer; the watchdog only restores when the
/// recorded owner PID is gone.
public final class LidFocusEffects: LidFocusEffectApplying {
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
    }

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    private let stateURL: URL
    private var state: Persisted?
    private var displayHandle: UnsafeMutableRawPointer?
    private var getBrightness: GetBrightness?
    private var setBrightnessFn: SetBrightness?
    private var canChangeBrightness: CanChangeBrightness?

    public init(stateURL: URL) {
        self.stateURL = stateURL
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
        if !force, let boot = saved.ownerBootID, boot == SystemInfo.bootID,
           let owner = saved.ownerPID, SystemInfo.processIsAlive(owner) {
            return nil
        }
        state = saved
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
                ownerBootID: SystemInfo.bootID
            )
        }

        // Capture both originals and persist them before changing hardware.
        // A crash between the write and the set can then be restored.
        if settings.dimDisplay, state?.brightness == nil {
            state?.brightness = currentBrightness()
        }
        if settings.muteSpeakers, state?.audioDevice == nil {
            state?.audioDevice = defaultOutputDevice()
            if let device = state?.audioDevice {
                let audio = readAudio(device: AudioDeviceID(device))
                state?.muted = audio.muted
                state?.volumeScalar = audio.volume
            }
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

        if settings.muteSpeakers {
            let currentDevice = defaultOutputDevice()
            if let saved = state?.audioDevice,
               let currentDevice,
               saved != currentDevice,
               state?.mutedApplied == true {
                // The default output changed (headphones, dock, display).
                // Restore the old device before muting the new one.
                _ = restoreAudio()
                state?.mutedApplied = false
                state?.audioDevice = currentDevice
                state?.muted = nil
                state?.volumeScalar = nil
                let audio = readAudio(device: currentDevice)
                state?.muted = audio.muted
                state?.volumeScalar = audio.volume
                saveState()
            }
            if state?.muted == nil, state?.volumeScalar == nil,
               state?.mutedApplied == false {
                errors.append("could not read the current audio output")
            } else if state?.mutedApplied == false, let device = state?.audioDevice {
                if state?.muted == nil, let volume = state?.volumeScalar {
                    // We cannot verify the original mute state; use the known
                    // volume so restore has a verifiable value. Persist the
                    // intent before the setter so a crash cannot skip restore.
                    state?.mutedApplied = true
                    state?.usedVolumeFallback = true
                    saveState()
                    if !setVolume(0, device: AudioDeviceID(device)) {
                        state?.mutedApplied = false
                        state?.usedVolumeFallback = false
                        saveState()
                        errors.append("could not mute the current audio output")
                    }
                    _ = volume
                } else {
                    state?.mutedApplied = true
                    state?.usedVolumeFallback = false
                    saveState()
                    if !setMuted(true, device: AudioDeviceID(device)) {
                        state?.usedVolumeFallback = true
                        saveState()
                        if let volume = state?.volumeScalar,
                           setVolume(0, device: AudioDeviceID(device)) {
                            _ = volume
                        } else {
                            state?.mutedApplied = false
                            state?.usedVolumeFallback = false
                            saveState()
                            errors.append("could not mute the current audio output")
                        }
                    }
                }
            }
        } else if state?.mutedApplied == true {
            if restoreAudio() {
                state?.mutedApplied = false
            } else {
                errors.append("could not restore audio")
            }
        }

        saveState()
        return errors.isEmpty ? nil : errors.joined(separator: "; ")
    }

    public func refresh() -> String? {
        guard state?.mutedApplied == true,
              let current = defaultOutputDevice() else { return nil }
        guard state?.audioDevice != current else { return nil }

        _ = restoreAudio()
        state?.audioDevice = current
        state?.muted = nil
        state?.volumeScalar = nil
        let audio = readAudio(device: current)
        state?.muted = audio.muted
        state?.volumeScalar = audio.volume

        var error: String?
        if state?.muted == nil, let volume = state?.volumeScalar,
           setVolume(0, device: current) {
            state?.usedVolumeFallback = true
            _ = volume
        } else if setMuted(true, device: current) {
            state?.usedVolumeFallback = false
        } else if let volume = state?.volumeScalar, setVolume(0, device: current) {
            state?.usedVolumeFallback = true
            _ = volume
        } else {
            error = "could not mute the new audio output"
        }
        saveState()
        return error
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

        if current.mutedApplied {
            if restoreAudio() {
                current.mutedApplied = false
            } else {
                errors.append("could not restore audio")
            }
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

    private func setBrightness(to percent: Int) -> Bool {
        setBrightness(to: Float(min(max(percent, 10), 50)) / 100)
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
