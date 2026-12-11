# Lid-closed focus — macOS API research (baseline 52afc60)

Read-only: probes compiled/ran in `/tmp`, read-side APIs only; no brightness/audio mutation, install or session action. The focus implementation landed in `69f2d43` while this was written; adapter notes below apply to `LidFocusEffects.swift` as of that commit. Host: macOS 27.2.1 (26B131), arm64, Xcode 27.2; package targets macOS 13.

**Verdict.** DisplayServices is the right built-in dim API on Apple Silicon and needs no TCC; `dlopen` + `Get`/`CanChange` verified read-only (built-in ID 1, `CanChange=1`, `Get` status 0, value 0.0625). `Set` was not called, so setting is unverified here. CoreAudio is the right mute API; built-in speaker mute/volume are settable, and there is no Automation prompt. A persisted record plus watchdog/launch restore is mandatory because `applicationWillTerminate` is not called on SIGTERM.

## 1. Display brightness
Path and ABI (private, present through the macOS 27 SDK; C ABI in comments):
```swift
// /System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices
// int32_t DisplayServicesGetBrightness(CGDirectDisplayID, float *);
// int32_t DisplayServicesSetBrightness(CGDirectDisplayID, float);   // 0...1
// int32_t DisplayServicesCanChangeBrightness(CGDirectDisplayID);    // 0/1
typealias GetB = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
typealias SetB = @convention(c) (CGDirectDisplayID, Float) -> Int32
typealias CanB = @convention(c) (CGDirectDisplayID) -> Int32
let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)!
guard let g = dlsym(h, "DisplayServicesGetBrightness"),
      let s = dlsym(h, "DisplayServicesSetBrightness"),
      let c = dlsym(h, "DisplayServicesCanChangeBrightness") else { return }
let get = unsafeBitCast(g, to: GetB.self), set = unsafeBitCast(s, to: SetB.self)
let can = unsafeBitCast(c, to: CanB.self)
var n: UInt32 = 0; CGGetOnlineDisplayList(0, nil, &n)
var ids = [CGDirectDisplayID](repeating: 0, count: Int(n)); CGGetOnlineDisplayList(n, &ids, &n)
guard let d = ids.first(where: { CGDisplayIsBuiltin($0) != 0 && can($0) != 0 }) else { return }
```
- Success is `0`; any nonzero is a no-op, not a session error. No entitlement/TCC; private API is an App Store rejection and may change.
- On Apple Silicon the framework and read path work (tested); `Set` is the standard path used by brightness utilities but was not exercised here. External-only/clamshell has no built-in ID -> skip; external displays need DDC and are out of scope. `Get` reads the current slider value.
- Fallback: `IODisplaySetFloatParameter(io_service_t, IOOptionBits, CFStringRef, float)` with `kIODisplayBrightnessKey` (`"brightness"`), enumerating `IODisplayConnect`. A read-only probe found **zero** `IODisplayConnect` services on this Mac, so this is not an Apple Silicon fallback; it is Intel-era only. Avoid `CGDisplayIOServicePort` (deprecated; no reliable AS mapping).
- Capture the original **before** the panel sleeps. At 1 Hz the lid-close tick may already show `CGDisplayIsAsleep(d) != 0`; cache the last awake value. If asleep, do not mark dimmed as applied; retry after `screensDidWake`.
- Restore only after a read-back matches the original while `CGDisplayIsAsleep == 0`; a status-0 write alone can be discarded by wake. If the user changed brightness while dimmed, leave their value (compare to the forced value, tolerance ~0.03).

## 2. Audio (CoreAudio, no Automation)
Addresses: `kAudioHardwarePropertyDefaultOutputDevice` (`'dOut'`, global, main, `AudioDeviceID`); `kAudioDevicePropertyDeviceUID` (`'uid '`, global, main, `CFString`); `kAudioDevicePropertyMute` (`'mute'`, output, main, `UInt32`); `kAudioDevicePropertyVolumeScalar` (`'volm'`, output, main or 1...N, `Float32`); `kAudioDevicePropertyTransportType` (`'tran'`, global, main, `UInt32`).
```swift
var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
    mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
var m: UInt32 = 0, sz = UInt32(MemoryLayout<UInt32>.size)
guard AudioObjectHasProperty(dev, &a),
      AudioObjectGetPropertyData(dev, &a, 0, nil, &sz, &m) == noErr else { return nil }
var settable: DarwinBoolean = false
AudioObjectIsPropertySettable(dev, &a, &settable)
var v: UInt32 = 1
AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
```
- Capture UID, original mute and volume. If mute is settable, set mute only, leave volume untouched. If mute is absent/read-only, set `volm` to 0 and mark volume fallback. Restore volume first, then mute (some devices unmute on volume writes).
- Never apply an effect whose capture failed. A `nil` mute must not restore as `false` (the current `LidFocusEffects.swift:294-295` does this); a partial/corrupt record must not default volume to `1.0`. Skip that effect.
- Restore only if the current value equals the forced value; if the user changed it while closed, leave it. Restore by UID, not `AudioDeviceID` (IDs are not stable; current code stores `UInt32` at `:13,290-298`).
- Failures: no default (`kAudioObjectUnknown`), aggregate/HDMI/Bluetooth mute unsupported (`kAudioHardwareUnknownPropertyError` = `'who?'`; observed on built-in per-channels), device removed (`kAudioHardwareBadObjectError`), volume read-only. Headphones are the same built-in device, so mute covers them. A default-device switch needs a listener/`refresh()`; capture the new device before muting.
- `osascript` direct `set volume` does not prompt Automation, but it spawns a process and cannot target/restore a UID; `System Events` does prompt. Reject both.

## 3. Threading, AppKit, session
- Apply/restore on one serial utility queue; the 1 Hz lid tick stays on main. `NSScreen` is main-only, so use `CGGetOnlineDisplayList`/`CGDisplayIsBuiltin`; never hold main during quit.
- DisplayServices needs a WindowServer/GUI session (`CGSessionCopyCurrentDictionary() != nil`); a per-user agent has one, a root LaunchDaemon does not. A locked screen may accept then override brightness. CoreAudio setters act on the user's HAL; same session caveat.
- Latency is at most one tick (1 s) today; add `NSWorkspace.screensDidSleep/Wake` only if too slow. Keep one writer (the app), except watchdog recovery.

## 4. Crash, quit, sleep
- Normal quit: best-effort restore in `shutdown`/`applicationWillTerminate`, bounded (~500 ms) and never cancels quit; if it fails, keep the record.
- SIGTERM (installer/`lib.sh`) does **not** reach `applicationWillTerminate`; SIGKILL/crash cannot be caught. Persist intent flags **before** each write (UID, original mute/volume, forced values, display ID, boot ID, owner PID + start time or lease ownerID); restoring an unchanged original is harmless. Restore at next launch and in the watchdog (`Watchdog.swift:81`) when the owner is dead.
- `LidFocusEffects.recoverIfOwnerGone` currently checks only `ownerPID` and has no boot ID/start time (`:355-368`): PID reuse can skip recovery forever. Add both.
- Sleep: mute is device state and is expected to survive sleep on built-in; Bluetooth may reset; macOS may restore its own brightness on wake. On `didWake`: if lid is still closed, re-apply and keep the original; if open, restore. Do not restore on sleep (it would unmute while the lid is closed).
- If the display/device is gone, keep the record and retry; after N failures clear it and log once so it cannot live forever.

## 5. Compile-only probe
`/tmp/lidawake-probe/probe2.swift` compiles with `swiftc -swift-version 5 ... -framework CoreAudio -framework IOKit -framework CoreGraphics`; it loads symbols, enumerates displays, reads brightness, checks mute/volume settability, and never calls `SetBrightness`, `SetMuted` or `SetVolume`. Observed: dlopen true; all three symbols true; built-in `1`; `CanChange=1`; `Get` status 0; `IODisplayConnect count=0`; default output `BuiltInSpeakerDevice` mute/volume settable. Read-only result, not a hardware set test.

Adapter (`LidFocusEffects.swift`, now committed): besides the UID/nil-capture issues above, `CanChangeBrightness` is typed `Bool` (`:23`) where C returns `int`; both read 0/1 correctly on arm64 (tested), but use `Int32` for a defined ABI. The `unsafeBitCast` of `dlsym` (`:190-201`) relies on null-to-nil optional bridging; a nil-pointer test yielded nil on Swift 6.x, but guard `dlsym` explicitly. The class is unsynchronized: confine it to one queue.

## 6. Risks and recommended shape
| Risk | Sev | Mitigation |
|---|---|---|
| Panel asleep on lid close: dim no-ops but is marked applied | M | Cache last awake value; clear only after awake read-back |
| Private DisplayServices changes/removed | M | dlsym guard; effect unavailable, never crash |
| Crash/SIGTERM leaves mute on | H | Record + watchdog/launch restore; default-on mute needs explicit sign-off |
| Restore targets wrong device/ID reuse | H | Persist UID; verify before write |
| Capture failed, restore writes false/1.0 | H | Skip effect; never default missing originals |
| User changes volume/brightness while closed | M | Restore only if current == forced |
| HDMI/aggregate/Bluetooth unsupported | M | Fallback volume 0 or skip; log; never fail session |
| Locked/headless GUI session | L | Check `CGSessionCopyCurrentDictionary`; no-op |
Recommended: `SystemLidFocusApplier` owns two independent adapters (`DisplayServicesBrightness`, `CoreAudioOutput`), each with `capture` returning an optional snapshot and `apply`/`restore` that verify read-back. Persist before apply; drive from the existing 1 Hz `updateLidFocus`; restore on lid open, every disarm reason, toggle-off, quit and wake. Defaults-on is the brief, but the critic's crash-silence hazard for mute is real: if mute stays default-on, add a first-run notice naming alarms/calls and a visible "Restore now".
