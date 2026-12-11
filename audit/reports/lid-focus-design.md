# Lid-closed focus — state and UI design (HEAD 52afc60)

Read-only: only this file and `audit/BOARD.md` were written. No power, display or audio command was run.
Gate: effects only when master **and** session active **and** lid closed; lid open → nothing, ever.

## Ownership

Settings → `AppModel` `@Published` + `UserDefaults` (`tripMode` shape, `AppModel.swift:89-91`). Engagement state,
per-effect flags and captured originals → new `LidFocusController` (Core, pure, no I/O). Crash record `lidfocus.json` →
`LidFocusRecordStore` beside the lease. Brightness/mute I/O → `SystemLidFocusApplier` (in-flight: `LidFocusEffects`) behind `LidFocusEffectApplying`.
Not in `SessionConfig`/`SessionLease` (`Models.swift:97-177`): the toggles change mid-session, and new fields bump
its `currentVersion` under the watchdog decoder, so the separate record keeps the lease format frozen.

## Insertion points
- `AppModel.swift:92-97` four `@Published` settings with `didSet`; `:122-128` four `Keys`; `:148-150` load behind
  `object(forKey:) != nil`, level normalized; `:105-107` `lidFocus` = controller + applier + record store.
- `:787`/`refresh` drive the controller right after `monitor.snapshot()`, before the `controller.active` branch and every
  early return at 791-830, so lid-open, deadline and stop paths restore; `:312` `endSession()` after `isActive = false`.
- `:196-199` wake → `noteWake()`; `:533` best-effort restore in `shutdown`, return untouched; `:956-976` launch recovery;
  `:1015-1016,1093` diagnostics; `MenuBarView.swift:610-625` new group; `DesignSystem.swift:110-123` optional `indent`.

## Transitions

| Event | Action | Next |
|---|---|---|
| launch, master on, idle / lid open / no session / master off | nothing, and no restore call | ARMED / OFF |
| lid closes, master ∧ session ∧ lid known | capture → write record → dim/mute | ENGAGED |
| lid opens (incl. trip disarm `.lidOpened`) | restore, clear; independent of the disarm result | ARMED |
| auto-stop any reason (timer, battery, thermal, watchdog, error, ineffective, user, takeover) | restore, clear | ARMED |
| master → off, mid-session | restore all, clear | OFF |
| `dim` / `mute` sub-toggle off | restore that effect only, the other stays | ENGAGED |
| clean quit / crash / SIGTERM / Force Quit | quit: restore once, never cancels; crash: nothing in-process | — / stale record |
| next launch or watchdog with record pid dead | restore from record, clear | ARMED |
| sleep / wake | lid closed: keep, re-apply level, original preserved. Lid open: restore | ENGAGED / ARMED |
| lid unknown | hold, no apply/restore (as `SessionController.swift:266-276`) | unchanged |
| apply throws | retry ≤3 ticks, then disable that effect for the session + notice | ARMED |
| restore throws | retry each tick and before quit; never blocks | restorePending |

## Settings
`lidFocusEnabled` Bool, `lidFocusDim` Bool, `lidFocusMute` Bool, `lidFocusBrightness` Int, in `AppModel.Keys`. Defaults
true/true/true/10; read only when `object(forKey:) != nil` (`:142-150`), so explicit `false` is never "unset".
UI offers {5,10,20,30}, clamp 5–50 on read. No migration; upgraders get all-on at 10% (R3).

## UI (Advanced, always editable — not `sessionSettingsLocked`)

`Lid-closed focus [ON]` — "Dims and mutes while the lid is closed during a session." Indented sub-rows
`Dim display to [10% ▾] [ON]` and `Mute speakers [ON]`; both `disabled` when the master is off, the level menu also
when dim is off. Reuses `SettingsToggleRow`/`SettingsMenuRow` at 38 pt (`DesignSystem.swift:196-217`); Advanced grows
~120 pt, `PopoverLayout.scrollLimit` still fits, and the engaged caption beside `MenuBarView.swift:168-172` reads
"Focus on · 10% · muted"; hint "Applies only while the lid is closed".

## Restore policy

Snapshot once on engage; never re-snapshot while engaged, or a wake re-apply adopts 10% as the original. Write the
record before applying (mirrors lease-before-flag, `SessionController.swift:68-100`), mark engaged only after success,
then restore the captured values — not 0.5/unmute; a partial apply restores only what succeeded.
**Quit is never blocked on focus restore.** Sleep restore stays blocking (`AppModel.swift:491-505`): brightness is
cosmetic, so a deterministic API failure (no display/device) must not wedge Quit. On failure keep the record, show one
notice, retry at `applicationWillTerminate` and next launch.

## Tests
Seam `LidFocusEffectApplying` (`capture`, `apply`/`restore` brightness and mute) plus pure `LidFocusSettings.normalize`;
the fake applier records calls/errors. No hardware, `UserDefaults` or `AppModel`. `LidFocusControllerTests` cover:
gate requires all three, lid-open restore, master-off mid-session, session-end while lid closed, trip-disarm restore
even if disarm throws, idempotent restore, unknown lid holds, original captured once across re-apply, partial apply
restores only applied, apply failure retries then disables, record written before apply, restore never blocks quit;
plus settings defaults/false/level and record-store round trip/corrupt/dead pid. Untestable (ARCH-001): AppModel, applier.

## Risks and minimal plan
R1 product: the built-in panel is likely already off in clamshell, so "dim" may be a no-op, and external brightness has
no public API. Measure panel-on time first; scope dim to the built-in display only, never gamma tables.
R2 impl: brightness needs private DisplayServices/CoreDisplay; if absent `capture()` returns nil and dim silently no-ops.
R3 mute is blunt: it silences alarms, calls, VoiceOver and the app's own notice, and no public per-app mute exists
without a TCC audio tap. Ship dim first and mute opt-in, with copy naming calls and alarms, restoring only the device
actually muted (the default output can change mid-session).
R4 crash or update leaves effects applied — the watchdog only clears sleep state, so a record plus launch recovery and
a `lidawake-ctl` restore before uninstall are required.
Plan: (1) measure panel-on in clamshell; (2) Core types + tests; (3) `SystemLidFocusApplier`; (4) AppModel keys, drive,
endSession, quit hook, launch recovery; (5) four Advanced rows + caption, then `swift test`, build, manual lid cycle.
