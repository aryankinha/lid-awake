# Lid-closed focus — adversarial review

Proposal at 52afc60: default-on master toggle; dim the built-in display (5/10/20/30%, default 10) and mute speakers
while a session is active and the lid is closed; restore on lid open, toggle off, session end or quit.
**Verdict: 4/10 as proposed; dim-only opt-in is shippable. Do not ship the mute.** Static review only.

## 1. Session-scoped, not app-lifetime

Only the session has an owner, an off switch, a lease and a recovery path (`SessionController.swift:43-139`,
`AppModel.swift:301-333`). App-lifetime effects have no lease and no undo after a crash.
- Lid close with no session: nothing happens, correctly — the Mac sleeps (panel off) or the user chose clamshell; label the toggle "during a LidAwake session" and show whether it is applied.
- Never apply for `externalSession` (`AppModel.swift:712-717`); the uncommitted `AppModel.swift:939` updates from every
  `refresh()` with no session gate, so gate on `controller.active` and key state to `ownerID`, not `isActive`.

## 2. Restore matrix — maybe half covered

- Lid open: up to 1 s via the tick (`AppModel.swift:173-179,785-832`); add `didWakeNotification` (`:189-200`) and a
  display-reconfiguration observer.
- Trip Mode (`SessionController.swift:266-276`) reaches `AppModel.disarm`; restore there and on
  `.foreignSession`/`abandonLocalSession` (`:185-217`), where `active` goes nil without a normal disarm.
- Timer/battery/thermal/watchdog funnel through `disarm`; `attemptDisarm`'s 5 s throttle (`:926-935`) can swallow a
  retry, so keep effect restore outside it.
- Quit: `shutdown(clean:)` disarms first (`:485-546`); a cancelled quit after disarm leaves the session off, so restoring is still correct.
- Crash/SIGKILL: the watchdog only clears kernel sleep state (`Watchdog.swift:215-265`). Without a launch-time reaper
  (uncommitted code has one), dim and mute persist; the mute silences the notification that would explain it. **Blocker.**
- Update/uninstall: `scripts/lib.sh:40-49` sends SIGTERM, which never reaches `applicationShouldTerminate`
  (`AppDelegate.swift:23-38`); `uninstall.sh:30-57` then deletes watchdog, support and app, so `lidawake-ctl` must restore effects first.
- Re-apply after wake or display reconfiguration only for an owned session with the lid still closed; never fight a
  user pressing brightness keys. Mute is unstable across default-device switches and can unmute a device the user
  had muted; needs per-device state.

## 3. Muting all output is too blunt

No public per-app mute exists without an audio tap (TCC) or a driver, so "media only" needs a prompt. Default-
device mute via `AudioObjectSetPropertyData(kAudioDevicePropertyMute)` works on some devices; HDMI/DisplayPort,
aggregate and some Bluetooth reject it or use volume. It silences alarms, calls and ringers, VoiceOver and spoken
alerts, and the app's own notification — an accessibility and safety regression, invisible until it matters. If it
ships: opt-in, off by default, copy naming calls and alarms, restore only the exact device+mute value it set.

## 4. Brightness

Percentages are driver floats, not nits; 5% on one panel is not 5% on another and reads as broken in daylight.
Floor 10%, default 20%. IOKit/DisplayServices on the built-in panel only — never gamma tables, which wash color,
break color-managed apps and survive a crash invisibly. External displays: skip explicitly. HDR dimming changes
tone mapping. Measure first: in ordinary clamshell use macOS may already power the panel off, making the dim a
no-op; if the panel stays lit it saves battery. That measurement decides whether the feature exists.

## 5. Failure handling and permissions

Cosmetic failures must never block arm/disarm/quit, set `errorMessage`/the attention icon (`AppModel.swift:66-70`,
`672-677`), or leave a session armed but unprotected. Read failure: do not apply. Apply failure: continue silently.
Restore failure: retry and offer "Restore display now", never trap quit. IOKit and CoreAudio mute need no TCC,
Accessibility or Automation — keep `osascript`, System Events and process taps out; a first-run prompt would be a product failure.

## 6. Scores and minimum version

**Safety 5, restore 3, UX 4, testability 5, scope 3 → overall 4/10.** Safety: dim is reversible, but default-on
mute plus a crash is an alarm/accessibility hazard. Restore: no crash/update path, device switching, foreign
abandon. UX: likely invisible, default-on surprise, mute hides its own explanation. Testability: policy is easy to
fake; adapters and crash matrix are undesigned. Scope: effects state, watchdog, installer, UI, docs.

To reach 8+: ship dim-only opt-in with that restore matrix; restore effects from `lidawake-ctl` before uninstall and
at next launch; make default-on a later change justified by measured panel-on time; keep mute in its own release.

**Minimum acceptable:** default-off master; dim only; 20% default, 10/20/30 options, 10% floor; one-shot on
"owned session + lid closed", user brightness wins; restore on lid open, every disarm reason, foreign takeover, quit
and before watchdog uninstall; stale-effects restore at launch; "Restore display now" action; best-effort failures;
pure `LidFocusPolicy` tests over session×lid×setting×external-display×failure plus fake backends and a crash/relaunch
test, no hardware in CI. Defer mute, per-device audio, external-display brightness, watchdog brightness restore,
default-on, CLI/URL control, HDR tuning.
