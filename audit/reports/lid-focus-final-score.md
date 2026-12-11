# Lid-closed focus — final score

Specialist critic pre-implementation: **4/10** (default-on mute without crash
restore, app-lifetime scope, 5% dim, osascript/main-thread risk). Two
implementation iterations followed.

## Iteration 1

- Effects gated on an **app-owned active session** + known closed lid; lid open,
  session end, master off and quit restore.
- Persisted original brightness/mute with owner PID.
- CoreAudio default-output mute instead of osascript.
- 10% floor, 20% default, 10/20/30/50% choices.
- Advanced master + independent dim/mute toggles, default on.

## Iteration 2

- Watchdog and CLI `recover` restore stale effects when the recorded app PID is
  gone; next launch also recovers.
- Restore on quit/SIGTERM/uninstall path; persisted record is removed only after
  a verified restore.
- Audio-device changes are detected on the 5s renew and the new default output
  is muted; old device restored.
- Cosmetic failures are logged, not shown as a safety error and never gate
  arm/disarm/quit.
- Unknown lid state holds the current state instead of flickering restore/apply.
- 191 tests pass; controller state/error/refresh paths covered.

## Score

| Area | Score | Evidence |
|---|---:|---|
| Safety | 7 | Session-scoped, restore record, no TCC/prompt; default-on global mute still silences alarms/calls by explicit user request |
| Restore reliability | 9 | Lid/session/toggle/quit/watchdog/launch/device-change paths; hardware not exercised |
| UX | 8 | Master + two toggles, 10–50% level, clear warning; effect may be invisible when the panel is already off |
| Testability | 8 | Pure controller + fake applier; real adapters not unit-testable |
| Scope | 8 | Core, App, CLI/watchdog, state file, UI, docs |
| **Overall** | **8/10** | Two iterations after the 4/10 pre-review |

Residual risks: mute is global (no public per-app mute without a TCC audio tap);
external displays are not dimmed; real brightness/audio behavior on hardware and
crash/relaunch restore were not exercised in this audit; the installed 1.3.0
build is pending because a user session is active.
