# Lid-closed focus — round 2 adversarial review

Read-only review of the tree that became `d0c78dd` (parent 52afc60); the working tree was committed
while this review ran. No install, hardware, brightness, audio or power action; line numbers are from
`d0c78dd`. A separate round-7 review reports 8/10 and "no release blockers"; I disagree — see the
dispute at the end.

**Verdict: 6/10. The architecture is now right; restore terminality is not. Not ready to call
default-on safe until the P0 items below are fixed.**

## What improved since round 1

- Effects are gated on an app-owned session and a known-closed lid; lid-open, session-end,
  master-off and quit call restore (`LidFocus.swift:46-91`, `AppModel.swift:945-966`).
- CoreAudio default-device mute, no `osascript`/Automation; DisplayServices brightness;
  default 20%, floor 10%; errors are logged instead of driving the safety attention icon.
- Originals are captured and persisted before the first hardware set (`LidFocusEffects.swift:62-75`),
  owner PID and boot ID are recorded, the watchdog and launch recover after a crash, the
  uninstaller calls `recover`, and a failed quit restore preserves the record
  (`AppModel.swift:582-601`). Volume fallback no longer requires the unsupported mute
  (`LidFocusEffects.swift:323-337`).
- 14 pure controller tests; the suite is reported at 191 passing (not run in this read-only review).

## Scores

| Axis | Score | Basis |
|---|---|---|
| Safety | 6/10 | default-on mute residual; null dlsym crash; zero/asleep brightness; crash window |
| Restore reliability | 5/10 | good happy paths; unknown lid, hung app, intent flags, stale device ID, refresh re-mute |
| UX | 7/10 | clear settings; no applied indicator/first-run notice; absolute dim can brighten; "all speakers" |
| Testability | 6/10 | controller is well tested; effects/watchdog/AppModel are not |
| Scope | 7/10 | contained, but Core now imports AppKit/CoreAudio and the watchdog gained display/audio I/O |

**Overall 6/10.** The remaining items are restore failures, not polish.

## P0 — release blockers

1. **Crash window is only half closed.** Originals are saved at `LidFocusEffects.swift:75` with
   `dimmed=false`/`mutedApplied=false`; the flags are set after the setters and saved only at `:146`.
   SIGKILL between `setBrightness`/`setMuted` and `:146` leaves a record that claims "not applied",
   so `restore()` skips and deletes it (`:180-213`). Set the intent flags before each set, save, then
   set; revert on failure. `saveState` (`:413-429`) swallows errors: if the record cannot be written,
   do not apply at all (fail closed).
2. **Unknown lid blocks required restores.** `if !lidStateKnown { return nil }`
   (`LidFocus.swift:53-55`) runs before the session/master check. Turn the session off, let the timer
   expire or toggle the master off while the lid sensor is unknown, and the display stays dim and
   audio muted; the watchdog skips it because the owner is alive. Compute `engaged` first and restore
   whenever `!enabled || !sessionActive || both sub-toggles off`; hold only for a known-active session.
   Add `testUnknownLidSessionEndAndMasterOffRestore`.
3. **The watchdog can clear sleep yet leave effects applied.** `recoverLidFocus` runs before the
   lease is read (`Watchdog.swift:81-84`) and `recoverIfOwnerGone` only checks the PID
   (`LidFocusEffects.swift:394-411`). A hung app is still alive: the lease expires, the watchdog clears
   the clamshell bit, and the dim/mute remain with no process left to restore them. Call recovery when
   the watchdog is about to clear an expired/stopping/corrupt lease or has no lease, not on every
   healthy tick; pass the lease/ownerID. The record also needs a PID start time or lease ownerID: the
   boot ID only fixes reboot reuse, not same-boot PID reuse. Test with a live PID and an expired lease.
4. **A failed lid-open restore can be undone by refresh.** `AppModel.renew` calls
   `lidFocus.refresh()` unconditionally (`AppModel.swift:908`); if restore failed because the saved
   audio device disappeared, `appliedSettings` stays set and `LidFocusEffects.refresh`
   (`:150-178`) ignores the restore failure, captures the new default device and mutes it — after the
   lid opened. Make refresh take `settings/session/lid` and only re-check while engaged; on a failed
   restore, retry restore, never mute a new device.
5. **Failed applies are never retried.** `LidFocusController.update` sets `appliedSettings` before
   `effects.apply` (`LidFocus.swift:61-64`); a transient audio/display failure means no effect for the
   whole session, and `testApplyErrorIsReportedButStateIsTracked` codifies it. Mark applied only on
   success, or retry on a bounded cadence; a partial apply still needs restore tracking.
6. **Display safety.** `dlsym` results are bit-cast without nil checks (`:217-235`); a missing private
   symbol makes `guard let getBrightness` pass around a null function pointer, and the app or watchdog
   crashes on the next lid-close/recovery. Guard each symbol. `currentBrightness` accepts 0 (`:251-255`);
   restoring 0 is a black screen. `setBrightness` sets an absolute percent (`:265-267`), so default 20%
   *brightens* a user already at 6.25% (the API probe measured 0.0625); use `min(current, target)` or
   label it target brightness. No `CGDisplayIsAsleep`/read-back (`:184-195`): restoring while the panel
   sleeps can appear to succeed and wake at the dim value. Fix all four and test with a fake display.
7. **Audio identity and terminality.** The record stores a numeric `AudioDeviceID` (`:13`), which is
   not stable across replug/reboot and can be reused; restoring a stale ID can mute the wrong device.
   Persist `kAudioDevicePropertyDeviceUID` and verify it before every set. On a device change,
   `_ = restoreAudio()` is ignored and the old record is overwritten (`:97-111`, `:150-176`); if the
   old restore fails, keep a pending record or mark the absent device resolved, do not silently drop it.
   If the UID is gone, treat that effect as restored and stop the 1 s/5 s retry+log loop.
8. **Orphaned recovery state.** `LidFocusEffects` can recover a record at launch, fail to restore it,
   and hold `state != nil`; `LidFocusController.restore` guards on its own `appliedSettings`
   (`LidFocus.swift:75-82`), so it no-ops. `isApplied` on the effects (`:44`) still has no production
   caller, and `shutdown`'s `focusPending` uses the controller (`AppModel.swift:587`), so this orphan
   is deleted by `clearAll`. Use a combined `hasPendingRestore` (`appliedSettings != nil ||
   effects.isApplied`) for restore/quit.
9. **Quit still has no background retry.** The record is preserved when `focusPending` is true, good,
   but the watchdog is uninstalled and the app exits; recovery is next-launch only. Retry the restore
   a few times before uninstalling, or keep the record and a one-shot recovery path; document that a
   user who never relaunches may need the brightness/volume keys.

## P1 — UX, docs, performance

- **Discoverability:** default-on mute is invisible until the lid closes; add a one-time notice and an
  applied-state line ("Dimmed 20%, default output muted"), plus a one-click "Unmute"/"Restore display
  now" action. This is the practical mitigation for alarms, calls and VoiceOver.
- **Absolute vs relative:** "Dim level 50%" is not dim; "20%" can brighten a darker screen. Rename to
  "Target brightness" or apply a relative reduction. Document the 10% floor.
- **README/AGENT_USAGE:** `README.md:81-85` says state is restored on quit and points to AGENT_USAGE
  for "agent status fields", but `AGENT_USAGE.md:33-40`, `status --brief` and `AppModel.diagnosticsText`
  expose no lid-focus fields. Add `lid_focus` (enabled/applied/dimmed/muted/device/error) or remove the
  pointer; qualify "restored on quit" as "retried on quit and at next launch".
- **CHANGELOG:** 1.3.0 is accurate about mute scope, calls/alerts and the private framework; qualify
  the crash-restore claim (owner-gone/next-launch, not every crash) and note the 10% floor.
- **"All speakers":** the UI subtitle (`MenuBarView.swift:519-527`) says all speakers; the code mutes
  only the default output. Say so, and note that HDMI/DisplayPort, aggregate and some Bluetooth
  devices may not support mute.
- **CLI/agent sessions:** `lidawake-ctl on` sessions are not app-owned and get no effects; say that in
  AGENT_USAGE/README or implement the same path there.
- **External-display clamshell:** the built-in is not dimmed, but the default output may be the
  external monitor's speakers; default-on mute can surprise a desk user. Document or offer a skip.
- **Panel-on measurement:** `builtInDisplay()` requires the online list (`:237-249`); if the panel is
  already offline at lid close, the dim is a silent no-op (`:77-79`). Measure before claiming dim;
  if it is a no-op, capture brightness while the lid is open or ship mute as the real feature.
- **I/O placement:** DisplayServices/CoreAudio calls run on the main actor in `refresh()` and in the
  watchdog loop. A wedged HAL can delay lease renewal/heartbeat; a bounded/off-main adapter would keep
  the safety tick independent. Log effect errors on transition, not every 1 s/5 s.
- **ABI:** `CanChangeBrightness` is declared `Bool` (`:25`); the private C symbol is safer as `Int32`
  with `!= 0`.
- **Architecture:** update ARCHITECTURE's watchdog description — it now performs restore-only display
  and audio I/O and links AppKit/CoreAudio; Core is no longer GUI-free.

## Tests to add before 8

- Controller: unknown lid + session end/master off; apply failure retry; restore failure + refresh
  must not re-mute; explicit restore when only the effects object has a pending record.
- Effects (extract `LidFocusRecordStoring`, `LidFocusDisplayControlling`, `LidFocusAudioControlling`):
  intent-before-set, save failure, boot change, zero/nil brightness, user brightness change, dlsym
  missing, volume fallback, absent/replaced device (UID), restore terminality, quit preservation.
- Watchdog: closure invoked; live-owner skip; hung owner + expired lease restores; error logged once.
- AppModel wiring is still 0% covered; at least a pure policy test for `sessionActive`/lid/settings.

## Residual risks that remain even after the fixes

Default-on mute silences alarms, calls, ringers, VoiceOver and spoken alerts, and only the default
output is affected; non-default/aggregate/HDMI/Bluetooth devices may not mute or restore. A device
swap leaks up to the 5 s poll interval. Brightness is a private framework on the built-in panel only;
HDR tone mapping changes, 10% may be unreadable in daylight, and the panel may already be off. A
SIGKILL between the intent save and the setter is harmless (recovery restores the original); the
unrecoverable case is a failed record write, which must fail closed. A hung app is covered only by
the watchdog fix. The user requires default-on mute; a notice, an in-app unmute action and honest
docs are the mitigations, not a reason to ignore the risks.

## 8+ gate

Fix P0 1–9, add the effects/watchdog/AppModel tests, and complete the UX/docs items. Then re-score:
the happy paths are already good; the 8 is about proving the failure paths. I would not call this
"no release blockers" at 8/10 while a crash between a setter and the flag save leaves the record
saying "not applied", a hung app can keep the Mac muted, and a failed refresh can re-mute after the
lid opens.
