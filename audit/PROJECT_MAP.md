# LidAwake — Project Map (Phase 0)

Audit branch: `audit/multi-agent-review`
Audit start: 2026-12-03 (UTC)
Auditor environment: macOS 27.2.1 (26B131), Apple M3 (arm64), Swift 6.4.2, Xcode 27.2

## 1. What it is and who it is for

LidAwake is a local macOS menu-bar utility that keeps a MacBook awake with the
lid closed. The stated use cases are downloads, builds and other long-running
background work. It is a personal project by Aryan Kinha, MIT licensed.

- Primary README pitch: `README.md:1-3`
- Target users: MacBook owners, developers, people running long background jobs
  (`README.md:3`, `README.md:34-38`)
- Not for: desktops without a battery (`README.md:10`), App Store distribution,
  kernel extensions, SIP changes (`ARCHITECTURE.md:172-177`)
- Distribution: build from source; no GitHub Release or notarized download
  (`README.md:12-28`, `README.md:64`)

## 2. Install and run

| Path | What happens | Evidence |
|---|---|---|
| `./scripts/install.sh` | Builds release, verifies signature, stages, quits running copy, backs up old app, moves to `~/Applications/LidAwake.app`, installs watchdog, opens app, verifies hashes/process | `scripts/install.sh:1-91` |
| `~/Applications/LidAwake.app/Contents/Resources/uninstall.sh` | Stops app, disarms, uninstalls watchdog, removes optional fallback, app, support files and prefs | `scripts/uninstall.sh:1-82` |
| `scripts/install-pmset-fallback.sh` | Optional root setup: scoped sudoers rule + boot reset daemon | `scripts/install-pmset-fallback.sh:1-93` |
| `swift test` | XCTest suite | `Package.swift:27-35` |
| `./scripts/build.sh` | Release build + app bundle + ad-hoc sign | `scripts/build.sh:1-66` |
| `./scripts/build.sh --universal` | arm64 + x86_64 app and `dist/LidAwake-universal.zip` | `scripts/build.sh:18-38`, `scripts/build.sh:61-65` |
| `lidawake-ctl` | Status, probe, arm, disarm, watchdog, login item commands | `Sources/LidAwakeCtl/main.swift:76-100` |
| `lidawake://` URL | on/off/toggle/status/quit/render automation | `Sources/LidAwakeApp/AppModel.swift:431-491` |

## 3. Language, build and platform

- Swift 5.9 package manifest, SwiftUI + AppKit, no third-party dependencies
  (`Package.swift:1-37`; `swift package show-dependencies` → "No external
  dependencies found").
- Minimum macOS 13 (`Package.swift:6`, `Resources/Info.plist:21-22`).
- Menu-bar-only app: `LSUIElement` true (`Resources/Info.plist:23-24`), single
  instance (`Resources/Info.plist:25-26`).
- Bundle id `com.aryankinha.LidAwake`, version 1.0.0 (build 1)
  (`Resources/Info.plist:9-20`).
- Builds are ad-hoc signed only (`scripts/build.sh:55-58`). No Developer ID,
  hardened runtime or notarization.
- Universal ZIP is committed nowhere; `dist/` is ignored (`.gitignore:4`), but
  a build exists on this machine.

## 4. Repository inventory

60 tracked files. Relevant groups:

- `Sources/LidAwakeCore/` — sleep/lease/watchdog logic (10 files, ~1,350 lines)
- `Sources/LidAwakeApp/` — menu bar UI and app model (12 files, ~3,500 lines)
- `Sources/LidAwakeCtl/` — CLI (1 file, 320 lines)
- `Tests/LidAwakeCoreTests/` — 3 files, 65 tests
- `Tests/LidAwakeAppTests/` — 2 files, 11 tests
- `scripts/` — build/install/uninstall/verify + 8 hardware integration tests
- docs — README, ARCHITECTURE, SECURITY, TEST_RESULTS, CHECKLIST,
  FINAL_STATUS, CRITIC_REVIEWS, 3 dark UI screenshots
- No `.github/`, no CI, no issue/PR templates, no CONTRIBUTING/CHANGELOG/CoC
  (`find .github -type f` → nothing).

Current suite: **76 tests pass** (65 core + 11 app). Documentation says 68
(`README.md:62`, `CHECKLIST.md:39`, `TEST_RESULTS.md:52`) — stale.

Coverage measured with `swift test --enable-code-coverage` + `llvm-cov`:

| Target | Line coverage |
|---|---:|
| LidAwakeCore (core test binary) | 64.60% (1356 lines; 480 missed) |
| LidAwakeApp (app test binary, app files) | 19.55% (4803 lines; 3864 missed) |
| AppModel.swift | 0% (not linked into the test binary) |

## 5. Architecture

```
LidAwake.app (SwiftUI MenuBarExtra-like NSStatusItem + NSPopover)
  AppModel (ObservableObject, @MainActor)             AppModel.swift
    SessionController                                 SessionController.swift
      SystemControlling -> IOKitSystemMonitor          SystemMonitor.swift
        ClamshellSelector (private selector 12)        ClamshellSelector.swift
        PmsetController (optional sudo fallback)       PmsetController.swift
      FileLeaseStore (session.json, health, lock)      LeaseStore.swift
    WatchdogInstaller / LoginItemInstaller             WatchdogInstaller.swift,
                                                       LoginItemInstaller.swift
    CaffeinateHelper (/usr/bin/caffeinate -i -w pid)   CaffeinateHelper.swift
    NotificationService, Diagnostics window            ...
  User LaunchAgent com.aryankinha.LidAwake.watchdog
    lidawake-ctl watchdog -> WatchdogRunner            Watchdog.swift
```

Lifecycle: OFF → ARM (lease written, then kernel bit, caffeinate started) →
ACTIVE → disarm on user/timer/battery/thermal/lid-open/quit; watchdog clears a
stale/stopping/dead-owner/old-boot/corrupt lease (`ARCHITECTURE.md:60-127`).

Two mechanisms:
1. Default: private `IOPMrootDomain` selector 12, no root
   (`ClamshellSelector.swift:1-54`). Blocks lid-close sleep only; `caffeinate`
   holds idle-sleep assertion while armed.
2. Optional fallback: `pmset -a disablesleep` via a two-command passwordless
   sudoers rule (`PmsetController.swift:1-83`,
   `scripts/install-pmset-fallback.sh:20-38`). Blocks all sleep.

Truth source: IOKit `SleepDisabled`, `AppleClamshellState`,
`AppleClamshellCausesSleep`, IOPS battery, `ProcessInfo` thermal
(`SystemMonitor.swift:18-40`). No localized `pmset` text parsing.

## 6. Control and data flow

1. `AppModel.start()` installs/loads watchdog, recovers stale session, starts
   two timers: UI tick 1 s, lease renewal 5 s (`AppModel.swift:156-194`).
2. Arm: preflight battery/thermal/watchdog/external state
   (`AppModel.swift:226-305`), starts caffeinate, `SessionController.arm`
   writes lease then sets kernel bit (`SessionController.swift:43-114`).
3. Every second `tick()` snapshots the system, reconciles lease ownership,
   enforces deadline, stops if watchdog heartbeat is stale
   (`AppModel.swift:787-834`).
4. Every five seconds `renew()` renews lease, probes watchdog loaded state,
   reads health, refreshes (`AppModel.swift:836-845`).
5. Disarm: restore kernel bit under lease lock, clear lease; on failure keep a
   `stopping` lease for watchdog retry (`SessionController.swift:118-157`).
6. Watchdog every 5 s writes heartbeat, reads lease, enforces boot ID, TTL,
   PID liveness, deadline, battery floor, thermal guard; clears owned state
   (`Watchdog.swift:55-183`).

## 7. Trust boundaries and privileges

| Boundary | Input | Privilege / validation |
|---|---|---|
| Local user → app | UI controls, `lidawake://` URLs | Same user; URL params validated (`AppModel.swift:431-491`) |
| Local user → CLI | command/args | Same user; arg ranges validated (`main.swift:175-209`) |
| App/CLI → kernel | IOKit private selector | Same user; private API, no entitlement check |
| App → `/usr/bin/pmset` via sudo | fixed arguments only | NOPASSWD two-command rule; `PmsetController.swift:17-46` |
| Watchdog LaunchAgent | copied helper in user-writable support dir | Same user, no root (`WatchdogInstaller.swift:25-48`) |
| Optional boot daemon | root shell script + user-owned lease JSON | Root, but only reads `ownsPmset` and clears `pmset` (`install-pmset-fallback.sh:41-66`) |
| `lidawake://` from other apps/web | unauthenticated URL scheme | Registered in Info.plist; can arm/quit; same-user impact |
| Docs/install | `curl`/download not used | Build from source; no auto-update / signature chain |

The default path is deliberately unprivileged. The optional fallback grants the
user the ability to toggle the global sleep flag. There is no network code,
telemetry, account, or file reading beyond power state and its own support
directory (`SECURITY.md:36-41`).

## 8. Dependencies and licences

- Runtime: macOS frameworks only (Foundation, AppKit, SwiftUI, Combine, IOKit,
  IOKit.ps, Darwin).
- Build: Swift Package Manager, Xcode toolchain.
- No package dependencies; no lockfile needed.
- Project licence: MIT (`LICENSE:1-3`); bundled `LICENSE` copied into app
  (`scripts/build.sh:49`).
- Icons/screenshots: project-generated assets.

## 9. Existing tests, CI and release process

- Unit tests: 76 passing. Core tests cover arm/disarm, lease, watchdog,
  battery/thermal, Trip Mode, timer, presentation copy.
- Integration scripts: monitor vs ioreg/pmset, CLI toggle, timer, app/CLI
  crash, clean quit, physical lid, Trip Mode. Several mutate real sleep state
  and are not CI-safe (`scripts/test-cli.sh:21-24`,
  `scripts/test-app-crash.sh:32`, `scripts/test-clean-quit.sh:13-20`).
- `scripts/verify.sh` runs `swift test`, build, `plutil`, `bash -n`,
  `codesign`, then **`test-cli.sh` which toggles the real clamshell bit**
  (`scripts/verify.sh:14-23`). It is unsafe with an active session or in CI.
- No CI pipeline, no automated security scan, no release automation, no
  version tags observed in the local history.
- Release process is manual: `scripts/build.sh --universal`, ad-hoc sign, zip
  (`README.md:64`).

## 10. Docs and claimed evidence

- README: install/use/troubleshooting; no CLI reference, no support matrix for
  fallback/admin path, no developer setup beyond `swift test`.
- `ARCHITECTURE.md`: strong design rationale and failure table; one factual
  contradiction — "No polling of shell commands" (`ARCHITECTURE.md:153`) while
  `AppModel.renew()` runs `launchctl print` every 5 s
  (`AppModel.swift:840`).
- `TEST_RESULTS.md`: detailed historical evidence, but test count, binary size
  and some commands are stale.
- `CRITIC_REVIEWS.md` / `FINAL_STATUS.md`: historical self-review with scores;
  not independent and not a substitute for this audit.
- `SECURITY.md`: good residual-risk notes, but says "If you publish it, include
  a security contact" instead of providing one (`SECURITY.md:50-53`).

## 11. Surprises / open questions

1. **A live session is active during this audit**: PID 94288, lease present,
   clamshell mode, on battery 60%, deadline 2026-12-03T09:25:22Z, helper PID
   99604. This blocks safe installation/uninstallation and any hardware test
   that toggles sleep. Recorded, not disturbed.
2. `scripts/install.sh` calls `swift -e ... "$DIST" "$DEST"` to quit the app
   (`scripts/install.sh:42-53`). Direct test shows Swift treats the paths as
   input files (`error opening input file 'alpha'`), so the update path is
   broken. QUESTION for QA/DevOps: has any update-with-running-app install
   succeeded since this snippet was added?
3. The app's advertised idle cost is "no polling of shell commands", but
   `renew()` spawns `launchctl print` every 5 s and `refresh()` reads the lease
   file every 1 s while off. Measured installed app CPU average was 2.8% over
   36 min (with an active session and possibly open panel). QUESTION for
   Performance: what is steady-state idle CPU with the panel closed?
4. 76 tests exist, docs claim 68; `AppModel` (1,088 lines) is not linked into
   the app test binary and has 0% coverage. QUESTION for Test: which AppModel
   paths can be extracted and tested without AppKit?
5. `lidawake-ctl disarm` unconditionally clears the clamshell bit and deletes
   the lease (`main.swift:242-277`), including when another live owner holds
   it, and on a corrupt lease it may leave a system-wide flag set. QUESTION for
   Code Quality/Security: intended emergency semantics or ownership bug?
6. `session.json` is the only ownership record. If it disappears while the
   clamshell bit is set, `FileLeaseStore.update` returns without running the
   restore closure (`LeaseStore.swift:74-76`), and `disarm` reports success
   without clearing the bit. QUESTION for Red Team: reproduce with a missing
   lease and confirm.
7. The `lidawake://` scheme is globally registered. Any local process (or a
   browser after its external-protocol prompt) can arm/quit. Is that acceptable
   residual risk, or should arm require confirmation when not invoked by CLI?
8. No CI means the "Intel build passed automated tests under Rosetta" claim
   (`README.md:8`) has no reproducible artifact in the repo.

## 12. Baseline commands run (evidence)

```text
$ swift test
Executed 65 tests, with 0 failures (core)
Executed 11 tests, with 0 failures (app)

$ ./scripts/build.sh
Build complete; codesign --verify --strict passes
dist/LidAwake.app = 3.0 MB; executable = 1.6 MB; Mach-O thin arm64

$ ~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl status
sleepDisabled false; lidClosed false; clamshellCausesSleep false
power Battery 60%; lease present; watchdogLoaded true
lease.deadline 2026-12-03T09:25:22Z; updatedAt 2026-12-03T07:36:34Z

$ ./scripts/test-monitor.sh
SleepDisabled vs ioreg: OK (false)
lidClosed vs ioreg: OK (false)
onAC vs pmset: OK (false)
batteryPercent vs pmset: OK (60)
RESULT: PASS

$ gitleaks detect --source .
6 commits scanned; no leaks found

$ shellcheck scripts/*.sh
17 warnings (SC2034, SC2337 x16); no errors

$ swiftlint lint --strict
source/test style violations, plus generated .build files (no config/exclusions)
```

## 13. What this map does NOT establish

- Physical lid-close behaviour on this machine today (the historical
  TEST_RESULTS claims are not re-run during this audit; the current session is
  live but the lid is open).
- Real low-battery cutoff, real thermal cutoff, logout/login-window, FileVault,
  or optional admin fallback installation.
- Intel hardware behaviour. The universal slice can be built on this arm64
  machine but cannot be executed on real Intel hardware here.
- Notarization/Gatekeeper behaviour of a distributed artifact.
