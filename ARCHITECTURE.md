# LidAwake Architecture

## Goals

- Keep a MacBook awake with the lid closed without changing unrelated power settings.
- Make the menu bar status reflect the real system state.
- Never leave sleep permanently disabled after a crash, force-quit, timer or uninstall.
- Use the least privilege possible: no admin access on the default path.

## Components

```text
┌─────────────────────────────────────────────────────────────┐
│ LidAwake.app (NSStatusItem + NSPopover, LSUIElement)         │
│                                                             │
│  AppModel (ObservableObject)                                │
│    ├─ OwnershipReconciler / ArmPreflight / URLCommand       │
│    ├─ SessionController                                     │
│    │    ├─ ClamshellSelector (IOKit selector 12)            │
│    │    └─ PmsetController (optional fallback)              │
│    ├─ IOKitSystemMonitor (truthful state)                   │
│    ├─ LidFocusController (dim/mute while lid closed)        │
│    │    └─ LidFocusEffects (DisplayServices + CoreAudio)    │
│    ├─ FileLeaseStore (lease, health, ownership markers)     │
│    ├─ WatchdogInstaller (user LaunchAgent)                  │
│    ├─ LoginItemInstaller (user LaunchAgent)                 │
│    └─ NotificationService                                   │
│                                                             │
│  caffeinate -i -w <app pid> (revocable helper)              │
│    └─ prevents idle sleep; watchdog can kill it by PID      │
└─────────────────────────────────────────────────────────────┘
                         │ lease file
                         ▼
┌─────────────────────────────────────────────────────────────┐
│ lidawake-ctl watchdog (user LaunchAgent, KeepAlive)         │
│  every 5 s:                                                 │
│    - write heartbeat                                        │
│    - read lease                                             │
│    - clear ONLY owned state if PID/deadline/stale/boot bad  │
│    - never enables sleep prevention                         │
└─────────────────────────────────────────────────────────────┘
```

## Why two mechanisms?

| | Clamshell selector (default) | `pmset disablesleep` (fallback) |
|---|---|---|
| Root needed | No | Yes, one scoped sudo rule |
| Scope | Lid-close only | All sleep |
| Idle sleep | Revocable `caffeinate` helper while armed | Blocked |
| Low battery/thermal sleep | Still works | Blocked before OS safeguards |
| Persists across reboot | No (kernel bit resets) | Yes (persistent preference) |
| Boot cleanup | Not needed | Required |
| Private/undocumented | Yes | Yes (not in `man pmset`) |

The private selector is the safer default. It only sets
`kClamshellSleepDisablePowerd`; the OS remains free to sleep for low-battery or
thermal reasons. While a session is armed, a separate revocable `caffeinate -i`
helper prevents idle sleep. The helper is recorded in the lease and killed by the
watchdog on recovery, so a hung GUI cannot hold an unreleasable assertion. The
fallback is available for machines where the selector is unavailable or ineffective.

## Session lifecycle

```text
OFF
 │ user arms / lidawake://on
 ▼
ARMED (lease written, selector set, caffeinate helper launched)
 │
 │ lid closes
 ▼
ACTIVE (clamshell sleep blocked)
 │
 ├─ user turns off ───────────────► OFF
 ├─ timer/deadline ──────────────► OFF
 ├─ battery <= floor ────────────► OFF
 ├─ thermal .serious/.critical ──► OFF
 ├─ Trip Mode: lid reopens ──────► OFF
 ├─ app quit/crash/forced quit ──► watchdog clears
 └─ fallback pmset failure ──────► error; watchdog retries
```

The lease is written **before** the kernel flag is set, so the watchdog always has
an ownership record. If arming fails, the mechanism is rolled back and the lease is
cleared. If rollback itself fails, a `stopping: true` lease is retained so the
watchdog can retry rather than leaving an anonymous awake state.

## Truthful status

`IOKitSystemMonitor` reads:

- `IOPMrootDomain.SleepDisabled` — global pmset flag.
- `IOPMrootDomain.AppleClamshellState` — lid state.
- `IOPMrootDomain.AppleClamshellCausesSleep` — whether clamshell close would sleep.
- `IOPSCopyPowerSourcesInfo` — AC/battery, percentage, charging.
- `ProcessInfo.thermalState` / `isLowPowerModeEnabled`.

No localized `pmset` text is parsed. If `AppleClamshellCausesSleep` is `Yes` while a
clamshell-only session is active and the lid is closed, the UI shows a warning
instead of claiming success.

## Lease and watchdog protocol

`session.json`:

```json
{
  "version": 1,
  "ownerID": "…",
  "pid": 1234,
  "bootID": "…",
  "mode": "clamshell",
  "startedAt": "…",
  "updatedAt": "…",
  "deadline": "…",
  "tripMode": true,
  "batteryFloor": 20,
  "thermalGuard": true,
  "ownsPmset": false,
  "stopping": false,
  "helperPID": 4567
}
```

- App renews every 5 s.
- Watchdog TTL is 20 s; it checks every 5 s.
- If `pid` is gone, the lease is older than TTL, `stopping` is true, the boot ID
  differs, or the JSON is corrupt, the watchdog clears the owned state.
- If the lease file or support directory disappears, an active disarm recreates
  a stopping lease when restore fails, so recovery is not lost.
- `clamshell-owned` and `pmset-owned` markers record the boot ID that armed
  each mechanism. If a lease disappears, the watchdog can clear an orphaned
  clamshell bit only when the marker proves LidAwake set it. Corrupt-lease
  recovery clears the global flag only with the pmset marker; otherwise it
  leaves an external flag alone.
- The watchdog does not clear an external `SleepDisabled` flag when no lease exists.
- The watchdog itself is relaunched by launchd (`KeepAlive`).

## Privilege model

### Default

None. The app opens `IOPMrootDomain` and calls selector 12. The user LaunchAgent runs
as the user. There is no `sudo`, no `sudoers` file, no root daemon and no boot job.

### Optional fallback

`scripts/install-pmset-fallback.sh` runs as root once and writes:

```sudoers
<user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

It also installs a boot-time reset script that retries until the kernel flag is
clear. The grant cannot be widened to other `pmset` arguments. The script is
idempotent and prints exactly what it installs.

## Timers and energy

- IOKit reads are event/interval-based; the UI refresh is 1 s, lease renewal 5 s.
- The watchdog is a tiny Swift process sleeping 5 s between checks.
- The healthy path does not spawn shell commands. A fresh watchdog heartbeat is
  written only by the watchdog and proves the LaunchAgent is running; the app
  probes `launchctl` only when the heartbeat is missing/stale, on repair, or at
  startup. (Version 1.0 polled `launchctl print` every 5 s.)
- A separate `caffeinate -i -w <app pid>` helper prevents idle sleep/App Nap while
  active. It exits automatically if the app dies and is killed by the watchdog if
  the app hangs.
- The CLI starts the same caffeinate helper and applies the same battery/thermal
  preflight as the app.

## Failure behavior

| Failure | Behavior |
|---|---|
| App crash/force-quit | Watchdog clears within ~20 s |
| Lease/support directory disappears | Active disarm restores sleep; on failure it recreates a stopping lease |
| Corrupt lease + external `SleepDisabled` | Leaves the external flag alone; reports it in the UI |
| Lid focus apply/restore failure | Best effort; never blocks arm/disarm/quit; original state remains persisted for retry |
| App crash with lid-closed focus active | Watchdog restores when the recorded owner PID is gone; next launch also retries |
| Watchdog crash | launchd restarts; heartbeat updates |
| Corrupt lease | Watchdog clears selector |
| Battery unreadable on battery | App disarms (fail safe) |
| Thermal serious/critical | App disarms |
| External `SleepDisabled 1` | UI warns; app does not claim ownership |
| Selector ineffective | UI warns; user can switch to fallback |
| `pmset` permission missing | Arm fails with a clear error; no lease |
| Uninstall while ON | Uninstaller clears first; then removes files |
| Reboot | Selector resets; fallback boot-reset daemon retries clear |

## Verification

- `swift test` covers the session state machine, lease/watchdog recovery,
  ownership reconciliation, URL parsing, arm preflight and disarm fencing with
  injected fakes.
- `scripts/verify.sh` is safe by default: tests, release build, signature,
  plist, ShellCheck, SwiftLint, secret scan and a read-only monitor comparison.
- Hardware-mutating scripts require `--hardware` / explicit invocation, refuse
  when a lease exists, and refuse when `CI=true`.
- CI runs on `macos-15` and `macos-15-intel`; it never changes sleep state.
- Physical lid, real low-battery/thermal, logout/login-window, FileVault and
  admin fallback remain hardware/admin tests and are tracked as UNVERIFIED in
  `audit/FINAL_REPORT.md`.

## Non-goals

- App Store distribution (root/private power control).
- Kernel extensions, SIP changes, hibernation changes.
- Web dashboard or network telemetry.
- Making a closed Mac in a bag thermally safe; the app can only guard and warn.
