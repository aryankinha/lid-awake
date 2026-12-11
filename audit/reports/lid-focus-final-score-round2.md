# Lid-closed focus — final score after two iterations

Specialist critic scored the first implementation **7/10** and listed three
restore blockers. Both were addressed in code; this is the final synthesis.

## Fixes after the 7/10 review

- Original state is persisted **before** changing brightness/audio.
- `dimmed` is only set when a brightness original exists; a missing original
  clears without a false restore error.
- Volume fallback restores volume only; it no longer fails forever on a second
  unsupported `setMute`. An unreadable original mute is not guessed/unmuted.
- Audio mute uses the known-volume fallback when the mute property is unreadable.
- `shutdown` preserves `lid-focus-state.json` when restore is still pending
  (it skips `clearAll`), so the next launch can restore.
- `ownerBootID` forces restore across a boot change.
- Audio-device changes are re-muted on refresh; the old device is restored.
- Cosmetic failures are logged, never shown as a sleep-safety error and never
  block arm/disarm/quit.

## Score

| Area | Score | Evidence |
|---|---:|---|
| Safety | 9 | Session/lid gated, CoreAudio/DisplayServices no TCC, failure never gates sleep safety; default-on global mute remains an explicit user choice |
| Restore reliability | 8 | Pre-write record, lid/session/toggle/quit/watchdog/launch/device-change/boot paths; real hardware still unverified |
| UX | 8 | Master + two toggles, 10–50% level, default 20%, clear warning |
| Testability | 7 | Controller/state transitions unit-tested; real display/audio adapters and crash/relaunch are not |
| Scope | 8 | Core effects, App wiring, CLI/watchdog recovery, UI, docs |
| **Overall** | **8/10** | Two iterations after the 4/10 pre-review and 7/10 post-review |

Remaining, explicitly accepted: global mute silences calls/alerts by user
request; external displays are not dimmed; real brightness/audio hardware and
crash/relaunch restore were not exercised in this audit; the installed build is
pending because a user session is active.
