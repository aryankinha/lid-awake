# LidAwake security round-2 re-review

Scope: HEAD `b31efcf` + working tree at 2026-12-03T09:22Z; the tree also has uncommitted `PmsetController.swift`, `main.swift`, `install.sh` and `install-pmset-fallback.sh` edits beyond audit/docs, reviewed as current. Read-only: `swift test`, `shellcheck`, `gitleaks`, one temp-package probe. No install/uninstall/hardware/arm/disarm/clamshell/probe/sudo/power mutation; the live app (no lease) was only read.
Evidence: 167 tests pass (156 core + 11 app); `shellcheck -x scripts/*.sh` exit 0; `gitleaks detect` 11 commits, no leaks.
**SEC-001 verified:** corrupt-lease recovery now gates `SleepDisabled` on `hasPmsetOwnedMarker()` and the raw `"ownsPmset":true` JSON fallback is gone (`Watchdog.swift:87-107`, `LeaseStore.swift:156-192`). Residual: the 0600 bootID marker is user-forgeable (accepted SEC2-001, no new privilege boundary); the comment at `Watchdog.swift:88` still says "or raw ownership field".

## SEC2 verdicts

| ID | Verdict | Evidence |
|---|---|---|
| SEC2-001 | Partial (accepted low) | Raw JSON fallback removed; `hasPmsetOwnedMarker` reads only the bootID marker. Marker is user-forgeable; corrupt-lease clamshell clear remains unconditional. |
| SEC2-002 | Accepted (wontfix) | Boot daemon still greps the user lease for `ownsPmset` and runs pmset as root (`install-pmset-fallback.sh:56-57`); no marker/owner/symlink check. Clears only, no code exec. |
| SEC2-003 | Partial | `uninstall.sh:40-57` now disarms, forces `clamshell off`, and aborts on failure. `ManualDisarm` still returns `.noSession` with no restore (`ManualDisarm.swift:48-56`); `AppModel.shutdown` still clears support without a marker check (SEC3-002). |
| SEC2-004 | Accepted (wontfix) | Parser enforces finite minutes/480 cap, mode enum and trip 0/1 (`URLCommand.swift:38-91`); `handle` arms/quits with no caller auth or prompt (`AppModel.swift:432-466`). |
| SEC2-005 | Fixed | `uninstall.sh:72-75` checks `sudo rm`; `:94-104` reports an external `SleepDisabled` instead of clearing it. Sibling fallback remover is SEC3-003. |
| SEC2-006 | Fixed | `build.sh:50-53` copies lib.sh; `uninstall.sh:4-8` sources `SCRIPT_DIR/lib.sh`; `verify.sh:71-78` checks the bundle; `scripts/lib.sh` is tracked. |
| SEC2-007 | Accepted/open | Ad-hoc signature, no Team ID/hardened runtime/notarization; `spctl` rejects. Unchanged. |
| SEC2-008 | Accepted | `umask 077` added; PATH/REAL_USER/XML hardening still absent (`install-pmset-fallback.sh:1-38`). |
| SEC2-009 | Accepted | Lease/health/helper remain user-writable control input; same-user boundary. |
| SEC2-010 | Accepted | `readLease` follows symlinks/FIFO; lock lacks O_NOFOLLOW/O_CLOEXEC (`LeaseStore.swift:118-126,230-243`). |
| SEC2-011 | Accepted/open | Per-user LaunchAgent only; no logout/fast-user-switch cleanup. |
| SEC2-012 | Disputed FP | Rule is exactly two `/usr/bin/pmset -a disablesleep` commands; `visudo` validates. |
| SEC2-013 | Disputed FP | Callers pass fixed strings/enums; log rotation now caps growth (`LeaseStore.swift:215-223`). |
| SEC2-014 | Accepted | Selector 12 is global and unentitled; impact is power state only. |

## New findings (SEC3)

- **SEC3-001 (medium).** No-lease watchdog ignores the pmset marker. Probe against current `LidAwakeCore`: `action=healthy pmsetCalls=[] sleepDisabledAfter=true markerAfter=true`. System arm writes the marker before the flag (`SessionController.swift:94-95`); deleting `session.json` leaves `SleepDisabled 1`. Only the clamshell marker is checked (`Watchdog.swift:117-133`); no pmset-orphan test.
- **SEC3-002 (low).** Clean quit with no lease discards both markers: `shutdown` uninstalls the watchdog and calls `clearAll()` (`AppModel.swift:521-532`) without checking `hasClamshellOwnedMarker`/`hasPmsetOwnedMarker`.
- **SEC3-003 (low).** `uninstall-pmset-fallback.sh:16-26` ignores `rm` failure and unconditionally clears `SleepDisabled`, unlike the fixed `uninstall.sh`.

## Residual risks

- Same-user malware can forge markers/lease, call selector 12, kill the watchdog, or use the scoped root pmset grant; no privilege escalation found.
- Optional root fallback is not installed here (code-verified only); AppModel has 0% runtime coverage, so SEC3-002 is code-inspection only; logout/fast-switch and physical cutoffs remain UNVERIFIED.

## Canonical 12 scores (audit/scores.json schema)

| Dimension | Score | Evidence |
|---|---:|---|
| Correctness | 7.5 | SEC3-001/002 orphan recovery gaps; other disarm/reconcile paths verified. |
| Security | 7.0 | Raw fallback removed; no new privilege boundary; URL/root/marker residuals accepted. Held at round-2. |
| Test coverage/quality | 7.0 | 167 pass; pmset-orphan and AppModel shutdown paths untested. |
| Architecture | 6.0 | Marker policy split across SessionController/Watchdog/ManualDisarm/AppModel. |
| Code quality | 7.0 | shellcheck 0, gitleaks clean; stale `Watchdog.swift:88` comment and duplicated shutdown policy. |
| Performance/efficiency | 6.0 | Uncommitted 5 s pmset bound; no active-session A/B in this review. |
| Documentation | 7.5 | SECURITY.md documents URL/markers/reporting; `:41` overstates marker recovery for pmset. |
| UX/DX | 7.0 | Live-owner guard on clamshell/probe; no-lease `disarm` still says "no active session". |
| Reliability/error handling | 7.5 | SEC3-001/002; recovery depends on a live watchdog; installer rollback improved. |
| Maintainability | 6.0 | Marker lifecycle and shutdown policy duplicated across layers. |
| CI/CD/release | 8.0 | Pinned CI + gated release exist; not re-run here beyond local tests/lint/secret scan. |
| Dependency health | 7.0 | Zero external packages; ad-hoc signing/notarization unchanged. |

Overall: **7.0/10** (mean 6.96). vs round-2: correctness -0.5, documentation -0.5, reliability -0.5; security held at 7.0.

## Board messages (also appended to audit/BOARD.md)

- `[round 2][security -> orchestrator][type: FINDING]` SEC-001/2-001 raw fallback removed; SEC2-005/006 fixed and verified in the bundle; SEC2-003 only partial. New SEC3-001: no-lease watchdog ignores the pmset marker (`action=healthy`, `sleepDisabledAfter=true`). Raw + report written.
- `[round 2][security -> orchestrator][type: DISPUTE]` Do not mark SEC2-003 fully fixed: `ManualDisarm` no-lease still returns `.noSession`, and `AppModel.shutdown` still `clearAll()` without a marker check. The uninstaller's `clamshell off` covers one caller, not the quit path.
- `[round 2][security -> orchestrator][type: AGREE]` Agree with the accepted `wontfix` set (SEC2-001/002/004/007-011): same-user marker/selector forgeability and the optional root grant stay inside the documented power-state boundary.

Limits: no sudo/root, install/uninstall, hardware or power mutation was run; uncommitted working-tree edits were reviewed but not attributed to a commit.
