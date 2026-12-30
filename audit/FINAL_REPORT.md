# LidAwake Multi-Agent Audit — Final Report

Audit branch: `audit/multi-agent-review`
Period: 2026-12-03 (UTC)
Baseline: `f911828` → `49659e8`; shipped audit state: `b31efcf` + audit/docs commits
Reviewers: 11 specialist roles + orchestrator; see `audit/reports/` and
`audit/raw/`.

## Executive summary

LidAwake is a small, well-intentioned macOS safety utility with a strong basic
design: least privilege by default, a lease-before-flag arm order, an
independent watchdog, truthful IOKit state, and no network or third-party
dependencies. The audit still found a cluster of real safety failures around
**losing ownership of the sleep bit**: a missing lease made disarm report
success without clearing the clamshell override; clean shutdown could delete a
foreign recovery lease; the CLI could break a live session; and a marker fix
introduced a re-entrant file-lock deadlock.

Those are fixed, with regression tests. The project now has 169 passing tests,
CI on Apple silicon and Intel runners, a gated release workflow, a safe
verification path, ownership-safe uninstall, and documentation that no longer
claims things the code does not do. Core state-machine logic (excluding
hardware/UI adapters) is ~92.6% line-covered.

It is **not** ready to call “fully verified”: physical Intel behaviour, real
low-battery/thermal cutoffs, logout/login-window, FileVault, and the optional
admin fallback were not tested on this machine. The build is ad-hoc signed and
not notarized. AppModel and the AppKit views still have no direct tests.

## Score summary

Scores are judgments backed by the evidence in `audit/reports/`; see
`audit/scores.json` for per-agent values, averages and disagreement ranges.
A 10 means nothing left to improve; 7+ requires evidence.

| Dimension | Round 1 | Round 2 | Delta | Why |
|---|---:|---:|---:|---|
| Correctness | 4 | 7.5 | +3.5 | Missing-lease, foreign-shutdown, CLI ownership, deadlock and selector failures fixed with tests |
| Security | 5 | 7 | +2 | Least privilege kept; markers and uninstaller hardened; ad-hoc signing/URL risk remain |
| Test coverage & quality | 3.5 | 6.5 | +3 | 196 tests; core logic 92.6%; AppModel/installers still weak |
| Architecture | 4.5 | 6 | +1.5 | Pure policy extracted; AppModel/CLI still large |
| Code quality | 5 | 6.5 | +1.5 | Deadlock, dead API, duplicated guards and bad error paths reduced |
| Performance/efficiency | 4.5 | 6 | +1.5 | Healthy-path launchctl spawn removed; offscreen timer gated; no active-session A/B |
| Documentation | 4.5 | 7.5 | +3 | Rewritten README/ARCHITECTURE/SECURITY, governance and release docs |
| UX/DX | 5 | 6.5 | +1.5 | CLI help/version/doctor, safe verify, clear install/uninstall; some rough edges |
| Reliability/error handling | 4.5 | 7.5 | +3 | Restore/rollback, markers, bounded pmset, future-heartbeat fail-closed |
| Maintainability | 4.5 | 6 | +1.5 | Extracted types/tests; god object remains |
| CI/CD & release | 3 | 8 | +5 | CI matrix, lint/secret scan, gated release, checksums; signing gap |
| Dependency health | 7 | 6.5 | -0.5 | Still zero external deps; provenance/notarization unchanged |

Round 2 is the post-fix assessment. Round 1 values are the independent
specialist baseline; where reviewers differed by 3+ points the discussion is in
`audit/BOARD.md`. Round 2 still carries explicit medium residuals; no claim of
a perfect score is made.

## Round history

- `audit/rounds/round-0.md` — discovery, project map, specialist selection.
- `audit/rounds/round-1.md` — 10 specialist reports, 147 merged findings,
  cross-examination, first fix batch.
- `audit/rounds/round-2.md` — re-review, fixed/open reconciliation, score deltas.
- `audit/rounds/round-3.md` — stabilisation after round-2 findings; final state
  and exit-criteria audit.
- `audit/rounds/quit-investigation.md` — 2026-12-10 Cmd-Q root cause and 1.1.1 fix.
- `audit/BOARD.md` — 85+ messages including disputes and corrections.

## Post-audit follow-up (1.1.1, 2026-12-10)

A user reported that the app remained running after quitting. The root cause was
**Cmd-Q was never wired**: the custom accessory app had no `NSApp.mainMenu`, so
AppKit had no Quit key equivalent and `applicationShouldTerminate` never ran.
URL quit, menu-button quit and AppleEvent quit already worked and were verified
live. The fix adds a main menu Quit item (Cmd-Q -> `NSApplication.terminate`),
routes Cmd-Q from a key popover through the same guarded shutdown, and adds
`ApplicationMenuTests.testMainMenuHasCmdQQuit`.

Force Quit/SIGTERM/SIGKILL still leave `lidawake-ctl watchdog` by design; it
clears any owned sleep override and remains a safety daemon. Clean Quit removes
it. README troubleshooting and CHANGELOG now state the difference. Verification:
169 tests pass; ten consecutive clean URL quits left no processes; Cmd-Q on the
installed app removed app, watchdog, plist and support directory. Residual:
`QUIT-003` (silent refused quit), `QUIT-004` (narrow uninstall poll race),
`QUIT-005` (no hosted quit-path harness).

## Agent integration (1.2.0, 2026-12-12)

Added non-blocking, app-owned `lidawake-ctl on --minutes N` / `off`, one-line
`status --brief` JSON, `agent-help`, and `AGENT_USAGE.md`. The app owns the
lease, so an agent process can end or hit a usage limit without ending the
session; timer, battery, thermal and Trip Mode guards still stop it. `arm`
remains the blocking, process-owned variant and is cleared by the watchdog if
the caller dies. Tests cover URL construction, brief status and usage-limit
semantics; 177 tests passed at that point. The 1.2.0 dist hash at release was
`e329f6372f52d224be163cd427942ef34322b71de11c8ee2d8343d78e5b95003`.

## Lid-closed focus (1.3.0, 2026-12-12)

Added a default-on Advanced feature with a master toggle plus independent “Dim display”
and “Mute speakers” toggles and 10/20/30/50% dim levels (default 20%). It applies
only during an app-owned session with a known closed lid; lid open, session end,
feature off and quit restore the captured state. Brightness uses DisplayServices
on the built-in panel; audio uses CoreAudio default-output mute (no Automation
prompt). Original state is persisted with the owner PID; the watchdog and next
launch restore it after a crash/SIGTERM. Cosmetic failures are logged, never set
the safety error icon or block arm/disarm/quit. Residual: global mute also
silences calls/alerts while active, and external displays are not dimmed. Critic
pre-score 4/10, post-implementation 7/10, final after two fix iterations 8/10
(`audit/reports/lid-focus-final-score-round2.md`).

## Findings

`audit/findings.jsonl` contains **179** deduplicated findings:
**96 fixed, 64 open, 14 wontfix, 5 disputed**. Severity: 1 critical, 30 high,
70 medium, 66 low, 12 info. **Zero open critical/high findings.** The remaining
open items are medium/low and listed in the roadmap.

### Fixed (highest impact)

1. **Missing lease/support directory false success** (`CQ-001`, `ARCH2-001`,
   `RED2-001`, `TEST2-002`). `FileLeaseStore.update` ran no restore when the
   directory was gone; disarm abandoned the session and quit removed the
   watchdog. `update` now creates the directory and runs the closure with a nil
   lease; disarm restores and recreates a stopping lease if restore fails.
   Tests: missing lease file, missing directory, failed restore, FileLeaseStore
   variant.
2. **Ownership-blind shutdown** (`CQ2-002`, `CQ-011`). A foreign dead/stopping
   lease could be deleted by clean shutdown. `SessionController.disarm` now
   throws `.foreignSession`, `AppModel` stops its own helper and reports it, and
   shutdown refuses while any lease exists.
3. **CLI disarm race** (`CQ-002`, `RED2-002`). New `ManualDisarmService` checks
   the lease under the store lock, refuses a live foreign owner unless
   `--force`, never deletes a changed lease, and handles corrupt leases without
   dropping recovery. CLI arm now reconciles its lease every loop.
4. **Re-entrant `flock` deadlock** (`CQ2-001`, `CQ-010`). Marker cleanup called
   locking store methods from inside `update`. All cleanup now runs after the
   lock; a timeout-bounded FileLeaseStore system-disarm test covers it.
5. **Corrupt-lease external flag clear** (`SEC-001`, `SEC2-001`). A corrupt
   lease plus sudoers could clear an external `SleepDisabled`. Recovery now
   requires a boot-scoped `pmset-owned` marker; raw JSON is not trusted.
6. **Orphaned clamshell bit** (`CQ-012`, `RED2-003`). Added a boot-scoped
   `clamshell-owned` marker written before the selector; the watchdog clears an
   orphaned override only when the marker proves ownership.
7. **Closed-lid selector lies** (`CQ-008`, `CQ2-004`). Arm verifies
   `AppleClamshellCausesSleep` when the lid is already closed; a session disarms
   if the property turns true mid-session.
8. **CLI semantics** (`ARCH2-002`). CLI arm now starts the revocable caffeinate
   helper, runs the shared ArmPreflight, and refuses external sleep state.
9. **Future heartbeat** (`CQ2-005`). `HealthFreshness` rejects negative age.
10. **Uninstaller/package** (`CQ-009`, `SEC2-003`, `SEC2-005`, `SEC2-006`).
    Bundled `lib.sh`, exact process matching, explicit clamshell clear, no
    external pmset clear, checked `sudo rm`.
11. **Verification/CI** (`QA-001`, `CI-001`). Safe `verify.sh`, hardware opt-in
    and CI/lease guards, pinned-action CI, gated release with version/changelog
    checks and SHA-256.
12. **Docs/governance** (`DOC2-*`). README rewrite, CLI/URL/fallback/
    troubleshooting/support matrix, SECURITY contact/threat model, CONTRIBUTING,
    CHANGELOG, CoC, issue/PR templates.
13. **Cold-start agent arm race** (`COLD-001`). `WatchdogInstaller.install`
    returned right after `launchctl bootstrap`, before the watchdog wrote its
    first heartbeat, so the first `lidawake-ctl on` from a closed app state
    failed with "The safety check isn't running yet". Install now waits up to
    3 s for a fresh heartbeat (`HeartbeatWait`, unit-tested).

### Disputed / false positives

- `CQ-003` — withdrawn. The failing `swift -e` repro added `--`; the installer
  form passes arguments. The installer was simplified anyway.
- `SEC2-012` sudoers injection — false positive; the rule is exactly two fixed
  commands and `visudo -cf` passes.
- `SEC2-013` log/XML injection — false positive at the same-user boundary.
- `QA2-002` — same `CQ-003` correction.

### Open medium residuals

See `audit/findings.jsonl` for full evidence. The main ones:

- `ARCH-001` / `TEST-001` — 1,000-line AppModel still lacks dependency injection
  and direct tests; pure policy is extracted and covered.
- `CQ2-002` — `sudo pmset` still runs synchronously on the main actor; now
  bounded at 5 seconds.
- `CQ2-008` — a corrupt lease deliberately blocks clean quit to preserve
  recovery; there is no “quit anyway” path.
- Marker cleanup outside the lock can remove a newer session’s marker in a
  narrow generation race.
- `QA2-003` — installer rollback is implemented but the failure path is not
  exercised; backup now lives in `~/Library/Application Support/LidAwakeRollback`.
- `CQ-005` — helper replacement is staged/verified, but a bootstrap failure
  after bootout has no full rollback.
- `CI2-006` / `DEP2-002` — Mach-O builds are same-path byte-identical; ZIP mtimes
  and cross-path debug maps prevent a universal reproducibility claim.
- `CI2-007` — SwiftLint runs non-strict; 22 complexity/body-length warnings are
  tracked rather than silenced.
- `CI2-010` — no macOS 13 runner; the package declares 13.0 but CI tests 15.
- `QA2-005`, `QA2-008`, `QA2-010`, `QA2-011`, `QA2-013` — CLI token-specific
  errors, inconsistent “safety check” wording, stale screenshots, hardcoded
  `~/Applications` in uninstall, 9–13 pt helper text.
- `DEP2-001` / `DEP2-010` — ad-hoc signing, no notarization, unsigned checksum;
  a downloaded ZIP is Gatekeeper-blocked and has no publisher identity.
- `SEC2-002` — optional root boot script reads a user-owned lease; the grantee
  can already toggle the flag, but the daemon should be removed with the rule.

## Test report

Baseline at `f911828`: **76 tests** (65 core + 11 app), 0 failures; core line
coverage 64.60%; app target 19.55% including linked core; AppModel 0%.
Current: **196 tests** (184 core + 12 app), 0 failures, no flakes observed in
repeated runs.

Coverage (`swift test --enable-code-coverage` + `llvm-cov`):

| Scope | Line coverage |
|---|---:|
| All linked core files | 73.38% (1,871 lines; 498 missed) |
| Core logic excluding hardware/UI adapters | ~92.6% |
| App target (including core) | 26.77% |
| AppModel | 0% (1,146 lines) |
| Installers/PmsetController/ClamshellSelector | 0% (hardware/process adapters) |
| LeaseStore | 95.32% |
| SessionController | 96.88% |
| ManualDisarm | 93.71% |
| Models | 97.70% |
| SafetyGuards / URLCommand / OwnershipReconciler | 100% |

New tests added: missing lease/directory restore, failed restore recreation,
foreign disarm, system rollback, marker round-trips, orphan clamshell recovery,
future/stale heartbeat, helper kill ordering, battery/thermal guards, clamshell
ineffective, URL parser, preflight, models, and a deadlock regression with a
2-second timeout.

Hardware tests were **not** run during the audit on the host: the project
touches sleep state and the instructions require sandbox/mock testing. The
The 1.3.0 dist was built, signed and installed after cleanly quitting the old
1.1.1 session. The installed executable hash matches `dist`. `./scripts/test-monitor.sh` (read-only) passed before and after.
Installed: 1.3.2, `x86_64 arm64`, executable SHA-256
`079e53bdc382a6ec18aab4c4b85a587848fac4b930a19e21c69199a5f15784bc`.

## Security report

- Threat model and STRIDE notes: `audit/reports/security.md`.
- `gitleaks detect` over 7 commits and the working tree: **no leaks**.
- `shellcheck -x scripts/*.sh`: **clean** (0 warnings/errors).
- `swiftlint lint --quiet`: 22 warnings, no errors; tracked complexity.
- `codesign --verify --strict`: passes; `spctl` rejects (ad-hoc, no Team ID,
  no notarization).
- Default path: no root, no sudoers, no kernel extension, no network. Optional
  fallback: exact two-command NOPASSWD rule validated by `visudo`; boot daemon
  remains a documented residual.
- Verified real vs false positive: corrupt-lease external clear was real and is
  fixed; sudoers command injection and log/XML injection were false positives.
- URL scheme is unauthenticated by design; residual same-user/browser risk is
  documented in SECURITY.md.
- Marker files are user-writable; binding them to ownerID/root would require a
  privileged helper and is listed as future work.

## Performance report

Measurements from `audit/reports/performance.md` and the orchestrator's
post-install sample:

| Metric | Before | After | Notes |
|---|---:|---:|---|
| Idle CPU, panel closed | 0.6% median (active session) | 0.0–0.2% (no session) | Not an apples-to-apples state; active-session A/B unverified |
| Memory footprint | 38.3 MB | 38.8 MB RSS at 26 s | No leak trend measured; long soak pending |
| `launchctl print` spawns | 17,280/day | 0 on healthy path | 0 `waitUntilExit` samples in a 5 s sample |
| In-app `waitUntilExit` wall | 0.795% | 0 samples | Code inspection + post-install sample |
| Offscreen SwiftUI layout | 192 `sizeThatFits` / 10 s (active) | 0 in 5 s (no session) | Visibility gating added; active-session measurement pending |
| Build | 10.3 s clean arm64 / 12.7 s universal | 3.5 s warm / 12.5 s universal | Build time unchanged materially |
| Package | 3.0 MB thin / 5.3 MB universal / 2.0 MB zip | same | Version 1.3.2 |

Optimisations applied: heartbeat-first watchdog checks, timer tolerance,
TimelineView only while the popover is visible, log rotation, helper staging,
bounded pmset. No claim of a measured active-session win without an A/B.

## What could NOT be verified

- Physical lid-close and Trip Mode on the 1.2.0 build (hardware-only).
- Real low-battery cutoff and real thermal-pressure cutoff.
- Logout/login-window, fast user switching, FileVault, and reboot recovery for
  the optional pmset fallback.
- Admin fallback install/removal and boot reset daemon across reboot.
- Physical Intel Mac behaviour; only the x86_64 slice build was verified.
- Gatekeeper/notarization of a downloaded release.
- Installer rollback failure path (success path was exercised).
- Active-session performance A/B and multi-hour soak/leak test.
- AppModel/AppKit direct coverage; UI visual/accessibility verification beyond
  code inspection and historical captures.

All are labeled **UNVERIFIED** here and in `TEST_RESULTS.md`; none are claimed
as passing for 1.3.0.

## Prioritised roadmap

### P0 — before calling 1.3.0 production-ready

1. Run the full hardware matrix on 1.3.0: lid-close, Trip Mode, timer, CLI,
   app SIGKILL, clean quit, uninstall while armed.
2. Test low-battery and thermal cutoffs, plus logout/login-window and FileVault.
3. Install/remove the optional admin fallback and verify boot reset.
4. Exercise installer rollback by forcing a post-move failure.
5. Decide whether to keep the root boot daemon; if kept, use a root-owned
   ownership marker or remove it.

### P1 — next engineering pass

1. Split AppModel into an injectable `SessionCoordinator` + UI adapter; add
   quit-guard, URL, arm/disarm and installer tests.
2. Bind markers to `ownerID`/session generation to close the cleanup race.
3. Move pmset/launchctl subprocess work off the main actor or make every path
   async with a timeout.
4. Add a corrupt-lease “quit anyway” path with explicit risk copy.
5. CLI token-specific errors; unify “safety check/watchdog” wording; refresh
   screenshots; support `/Applications` in the uninstaller; raise 9–11 pt text.
6. Add a packaged-uninstaller smoke test and a hardware-test harness that cannot
   run in CI.

### P2 — distribution and governance

1. Developer ID signing, hardened runtime, notarization, signed/attested
   SHA-256 and a documented Gatekeeper path.
2. Reproducible ZIP (normalize mtimes; fixed build root) and per-artifact
   hashes/CDHash.
3. macOS 13 compile/deployment CI, Dependabot/Renovate policy, branch
   protection, release checklist, man page/completions.
4. Long soak, wakeup/power measurement with `powermetrics` on a test Mac.

## PR description (ready to paste)

```markdown
## LidAwake 1.3.0 — multi-agent safety and release hardening

This PR closes the audit’s critical/high findings and adds the missing
verification, CI and documentation around a local sleep-control utility.

### Safety fixes
- Restore sleep when the lease/support directory disappears; recreate a
  stopping lease if restore fails.
- Fence CLI disarm on ownerID/updatedAt; refuse a live foreign owner unless
  `--force`; never delete a changed lease.
- Refuse clean shutdown while any lease exists; stop our caffeinate helper on a
  foreign session.
- Add boot-scoped clamshell/pmset ownership markers; recover orphaned state
  without clearing external flags.
- Verify `AppleClamshellCausesSleep` at arm and mid-session; disarm if the
  selector stops working.
- Fix a re-entrant `flock` deadlock in marker cleanup.
- Reject future-dated heartbeats; revoke the helper only after a verified
  restore; stage/verify watchdog helper copies; rotate logs.

### CLI / install / CI
- CLI arm now has the same caffeinate helper, preflight and ownership
  reconciliation as the app.
- `doctor`, `version`, correct help exit code, guarded `clamshell`/`probe`.
- Safe `verify.sh` (hardware opt-in, CI/lease guards); bundled uninstaller
  includes `lib.sh`; uninstaller no longer clears an external pmset flag.
- CI on macOS 15 arm64 + Intel, ShellCheck/SwiftLint/gitleaks, universal build,
  gated tagged release with changelog/version checks and SHA-256.

### Tests / docs
- 196 tests (184 core + 12 app); core logic ~92.6% covered; deadlock,
  missing-lease and foreign-shutdown regressions included.
- README/ARCHITECTURE/SECURITY/CHANGELOG/CONTRIBUTING/CoC + issue/PR templates.
- Hardware-only claims are explicitly UNVERIFIED for 1.3.0.

### Not verified
Physical lid/Intel, real battery/thermal cutoff, logout/FileVault, admin
fallback/reboot, notarization, installer rollback failure path. See
`audit/FINAL_REPORT.md`.
```
