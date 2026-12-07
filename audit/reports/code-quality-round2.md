# Code Quality — Round 2 Re-review

Scope: HEAD `b31efcf` plus the worktree. Read-only: no source/test/script/doc edits, no
install/uninstall/hardware/arm/disarm/clamshell/probe/sudo. Concurrent source edits
appeared during the re-review; the count below is the current worktree: `swift test`
**168 pass** (157 core + 11 app), 0 failures. A scratch SwiftPM package in a temp dir
(not the repo) exercised store/watchdog paths; the running app and no-lease state were
untouched. The pre-renumbering CQ2-001 (re-entrant flock deadlock) and CQ2-002 (foreign
shutdown `clearAll`) are genuinely fixed; the ledger now reuses those ids for residuals
(board 14:39). Marker calls are outside every `update` closure — the deadlock is gone.
CQ3-001 was open at b31efcf and was fixed by the concurrent worktree during this pass.

## Verdict on CQ2-001…013

| ID | Verdict | Evidence |
|---|---|---|
| CQ2-001 | **Partial** | `disarm` and `reconcileOwnership` now call `caffeinate.stop()` (AppModel.swift:320-324, 901-903), but `shutdown`'s generic catch does not (497-501): after a foreign throw `active` is nil and the helper keeps its assertion — CQ3-002. |
| CQ2-002 | **Open, evidence stale** | Worktree adds a 5 s deadline + TERM/KILL (PmsetController.swift:78-91); HEAD had none. Arm/disarm still call it synchronously on the main actor and inside the lease flock, so a 5 s UI/tick stall remains. |
| CQ2-003 | **Not fixed (status wrong)** | Cleanup is still after the lock and never re-checks ownership (Watchdog.swift:217-223, SessionController.swift:192-200, ManualDisarm.swift:108-113). Repro `MARKER_RACE action=recovered newLeaseSurvives=true marker=false` — the watchdog removed the new session's marker. |
| CQ2-004 | **Not fixed (status wrong)** | `shutdown` still returns false on a corrupt lease (AppModel.swift:503-510); no confirmation/force path. The any-lease fence also blocks a dead non-stopping lease (CQ3-004). |
| CQ2-005 | **Not fixed (status wrong)** | No `.commandFailed`/`.installFailed`; copy mismatch still throws `.invalidLease` and launchctl bootstrap still throws `.pmsetFailed` (WatchdogInstaller.swift:57,74; LoginItemInstaller.swift:56). |
| CQ2-006 | **Open (correct)** | No SIGTERM handler in Sources; `stop_app_at_path` still sends TERM (scripts/lib.sh:40-49). Prior dummy-AppKit evidence stands. |
| CQ2-007 | **Not fixed (status wrong)** | `setHelperPID` (SessionController.swift:219), `isHealthy` (WatchdogInstaller.swift:102), `DisarmReason.loginItemDisabled` and `LidAwakeError.watchdogNotInstalled` still have no production caller. |
| CQ2-008 | **Open (correct)** | Deadline is still absolute wall-clock (SessionController.swift:294-300, 229); no monotonic value or clamp. |
| CQ2-009 | **Open (correct)** | `clear()` for an expired/previous-boot lease still clears pmset from `lease.ownsPmset` without the marker (Watchdog.swift:135-137, 180-204). |
| CQ2-010–013 | **N/A** | Retired in the post-fix renumbering; absent from `audit/findings.jsonl`, so there is no live claim to adjudicate. |

## New findings (`audit/raw/code-quality-round2.jsonl`)

| ID | Sev | Finding |
|---|---|---|
| CQ3-001 | **Fixed** | No-lease watchdog branch ignored the pmset marker. At b31efcf: `PMSET_ORPHAN action=healthy pmsetCalls=[] sleepDisabled=true marker=true lease=nil`; both markers `BOTH_MARKERS action=recovered ... sleepDisabled=true`. The worktree now reads both markers, clears/verifies pmset when the grant exists, and removes the marker (Watchdog.swift:117-158); tests `testNoLeaseWithPmsetMarkerClearsOrphanedFlag` / `...Clamshell...` pass. |
| CQ3-002 | medium | `shutdown`'s foreign-session catch leaks the caffeinate helper. `SessionController.disarm` abandons (`active=nil`) then throws; the generic catch returns false without stopping the helper, and the 1 s reconcile is gated on `active != nil`. Narrow race, but the CQ2-001 fix does not cover Quit. |
| CQ3-003 | low | `doctor` bypasses `HealthFreshness`: `Date().timeIntervalSince(updatedAt) > 15` accepts a future heartbeat. Repro `HEALTH canonical=false doctorStale=false`; a clock rollback can make a dead watchdog print PASS. |
| CQ3-004 | low | `shutdown` refuses **any** lease without checking stopping/owner liveness. A dead non-stopping lease (watchdog not loaded) makes Quit return false forever with “still restoring”, while `externalSession` is false and the UI shows no session. |
| CQ3-005 | low | The new no-lease pmset branch removes the marker when the grant is missing and `sleepDisabledKnown == false`, because it tests only `snapshot.sleepDisabled`. Repro against the worktree: `UNKNOWN_PMSET action=recovered pmsetCalls=[] sleepDisabledKnown=false sleepDisabled=false marker=false`. The flag may be on; keep the marker and report unknown. |

## Round-2 scores (canonical 12; deltas from `audit/scores.json` marked)

| Dimension | Score | Evidence |
|---|---:|---|
| Correctness | 8 | Old deadlock/foreign-shutdown fixed; lease-before-bit, missing-lease restore and CLI fence tested. CQ3-001 now fixed; CQ3-005 is a narrow unknown-state residual. |
| Security | 7 | Corrupt-lease pmset fail-closed, markers, uninstaller hardening; ad-hoc signing/URL surface unchanged. |
| Test coverage & quality | 7 | 168 tests; no AppModel shutdown/foreign or marker-race test; new no-lease marker tests exist. |
| Architecture | 6 | Pure policy extracted; AppModel is still 1,091 lines and three safety-policy copies remain. |
| Code quality | **6** (was 7) | Four CQ2 items are marked fixed but the b31efcf code is unchanged (003/004/005/007); dead API and wrong error enums remain. |
| Performance/efficiency | 6 | pmset bounded at 5 s but still main-actor; 1 Hz lease/health I/O unchanged. |
| Documentation | 8 | Prior round-2 docs score stands; no doc change evaluated here. |
| UX/DX | 7 | CLI `status` corrupt label and `doctor`; dead-lease Quit copy is misleading (CQ3-004). |
| Reliability/error handling | **7** (was 8) | Foreign shutdown helper leak, corrupt/dead-lease Quit trap, unknown-state pmset marker removal (CQ3-005). |
| Maintainability | 6 | Dead API, duplicated ArmPreflight/SafetyGuards/presentation policy, large orchestration object. |
| CI/CD & release | 8 | CI/release workflows present; unchanged by this review. |
| Dependency health | 7 | Zero external deps; ad-hoc signing/provenance unchanged. |

## Board

Three messages appended to `audit/BOARD.md`: a FINDING that CQ2-003/004/005/007 are
falsely marked fixed, a DISPUTE of code-quality 7 / reliability 8 (recommend 6/7), and
an AGREE on correctness 8 plus the old deadlock/foreign-shutdown fixes, with CQ3-001…005
(CQ3-001 fixed during the re-review; CQ3-002…005 open).

## Limits

No install, uninstall, hardware, power or live-session commands were run. The AppModel
shutdown/foreign observations are code-read plus controller behaviour, not an injected
AppModel test. Physical lid/battery/thermal and the optional sudoers fallback remain
unverified.
