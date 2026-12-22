# Changelog

All notable changes to LidAwake are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [1.4.2] - 2026-12-22

### Fixed

- Lid-close/open transitions no longer bump through the speakers: the silencer
  now ramps volume to zero (no mute-relay click) before freezing and ramps back
  after resuming, and freezing is aborted entirely if silencing cannot be
  verified. Silencer failures back off for 30s instead of clicking every 5s.
- Music/Spotify/VLC pauses are verified (player state re-read after pause) and
  de-duplicated; VLC toggle-back is prevented. Automation permission is
  preflighted at arm time (lid open) so first use does not prompt behind a
  closed lid. The OFF notification is silent while lid focus is applied.
- Every apply/restore now logs stopped PIDs and paused apps to `lidawake.log`
  (LIDFOCUS lines) for diagnosis.

## [1.4.1] - 2026-12-22

### Fixed

- Freezing/resuming audio processes no longer pops through the speakers:
  output is muted before freezing and restored after unfrozen processes settle.
- Lid-closed focus no longer auto-resumes playback. Music, Spotify and VLC are
  paused (only when actually playing) before their processes are frozen, and
  restore never sends a play command — press play in the app yourself.
  Browser playback still resumes when unfrozen (no reliable pause API is
  available to this app; MediaRemote is denied by `mediaremoted`).

## [1.4.0] - 2026-12-22

### Changed

- Lid-closed focus no longer just mutes audio. “Stop audio playback” (default
  on) freezes same-user processes with running output audio (SIGSTOP) while the
  lid is closed, so playback decode actually stops and battery is saved.
  Processes also using the microphone (calls/meetings) and system processes are
  excluded. Stopped processes resume on lid open, session end, toggle off or
  quit; identity is re-validated before signaling so a reused PID is never
  resumed by mistake.
- The previous 1.3.0 preference key is migrated automatically.

### Notes

- MediaRemote pause was evaluated and rejected: `mediaremoted` answers
  “Operation not permitted” to this app on macOS 27, and its info APIs are not
  usable from an ad-hoc signed third-party process.

## [1.3.0] - 2026-12-12

### Added

- Lid-closed focus in Advanced Settings: master toggle plus independent
  “Dim display” and “Mute speakers” toggles, all on by default. Dim level is
  selectable at 10/20/30/50% (default 20%).
- While an app-owned session is active and the lid is closed, LidAwake dims the
  built-in display and mutes the current default audio output. It restores the
  captured brightness/mute when the lid opens, the session ends, the feature is
  toggled off, or the app quits.
- Original brightness/audio state is persisted with the owning PID. The
  watchdog and the next app launch restore it if the app crashes or is killed.

### Notes

- “Mute speakers” mutes the current default output, including media, calls and
  system alert sounds. Use the separate toggles if you only want dimming.
- Brightness uses the private DisplayServices framework on the built-in panel;
  external displays are not dimmed. The app does not prompt for Automation or
  Accessibility access for audio.

## [1.2.0] - 2026-12-12

### Added

- Agent-facing `lidawake-ctl on --minutes N` and `off`: non-blocking, app-owned
  sessions that survive the calling agent process ending or hitting a usage
  limit. Timer, battery, thermal and Trip Mode guards still apply.
- `status --brief`: one compact JSON line for agents, with `active`, `remaining`,
  `lid`, `sleep_blocked`, `battery`, `power`, `thermal`, `watchdog` and
  `stopping`.
- `agent-help` and `AGENT_USAGE.md` with a minimal loop, JSON schema, exit codes
  and usage-limit guidance.
- `BriefStatus`/`AgentControlURL` core types with tests.

## [1.1.1] - 2026-12-10

### Fixed

- Cmd-Q now works. The custom accessory app had no main menu, so the standard
  Quit key equivalent was never installed; the app stayed running after Cmd-Q.
  A main menu Quit item routes through the existing clean-shutdown path, and
  the popover key handler also handles Cmd-Q.
- Quit help/docs now state that a clean Quit removes the watchdog, while a
  Force Quit or crash deliberately leaves `lidawake-ctl` running for recovery.
- Added a regression test asserting the Cmd-Q menu item and action.

## [1.1.0] - 2026-12-03

Safety and audit release. No hardware behaviour is claimed beyond the
previously recorded physical tests; see `TEST_RESULTS.md` and `audit/`.

### Fixed

- Disarm now restores sleep when `session.json` or the support directory
  disappears, instead of reporting success while the clamshell bit remains set
  (`CQ-001`).
- Ownership reconciliation now disarms a missing/corrupt lease rather than
  abandoning an active local session (`ARCH2-001`).
- `lidawake-ctl disarm` is ownership-fenced, refuses a live foreign session
  unless `--force`, and no longer deletes a lease that changed underneath it
  (`CQ-002`).
- Corrupt-lease recovery no longer clears an external system-wide
  `SleepDisabled` flag; a boot-scoped ownership marker is required
  (`SEC-001`).
- System-mode arming writes ownership evidence before the global flag and
  removes it after a verified restore.
- Clamshell arming with the lid already closed verifies
  `AppleClamshellCausesSleep` and rolls back if macOS still reports sleep
  (`CQ-008`).
- CLI `arm` starts the same revocable `caffeinate` helper as the app and runs
  the shared battery/thermal/sleep-state preflight.
- The uninstaller clears the private clamshell bit explicitly, removes its
  bundled `lib.sh` dependency correctly, reports failed removal of root
  fallback files, and never clears an external `SleepDisabled` flag.
- The generic error notice no longer offers a "Try Again" action that starts a
  session for unrelated failures (`CQ-004`).
- Watchdog helper installation stages and verifies the new binary before
  replacing the running one (`CQ-005`).
- Logs rotate at 256 KB instead of growing without bound (`CQ-007`).
- The installer quits a running copy with exact process matching and a bounded
  wait instead of a Swift snippet.
- The watchdog is no longer probed with `launchctl` every five seconds when a
  fresh heartbeat already proves it is running (`PERF-001`).

### Added

- `lidawake-ctl doctor`: read-only install/session/watchdog diagnostics.
- Pure, tested `LidAwakeURLParser`, `ArmPreflight`, `OwnershipReconciler`,
  `ManualDisarmService` and `WatchdogRunner` injection points.
- Hardware-test guards that refuse when a session is active or `CI=true`.
- Safe-by-default `scripts/verify.sh`; hardware tests require `--hardware`.
- GitHub Actions CI on `macos-15` and `macos-15-intel`, plus a tagged release
  workflow with version/changelog validation and SHA-256 checksums.
- CONTRIBUTING, CODE_OF_CONDUCT, issue/PR templates, SECURITY reporting
  details, and this changelog.
- Multi-agent audit workspace and final report under `audit/`.

### Changed

- `README.md` rewritten with CLI, URL, fallback, troubleshooting, support
  matrix and verification instructions.
- `ARCHITECTURE.md` corrected (NSStatusItem/NSPopover, heartbeat-first
  watchdog checks, ownership marker).
- Version bumped to 1.1.0.

### Known limitations

- Physical Intel lid behaviour, real low-battery/thermal cutoffs,
  logout/login-window, FileVault and the optional admin fallback remain
  hardware/admin-only and **UNVERIFIED** as of this release.
- The build is ad-hoc signed, not notarized. A release ZIP may require a manual
  Open and should be verified against its published SHA-256.

## [1.0.0] - 2026-11-23

- Initial public source release: menu bar app, clamshell selector, optional
  `pmset` fallback, lease/watchdog recovery, Trip Mode, timer, battery and
  thermal guards, CLI, installer/uninstaller and tests.
