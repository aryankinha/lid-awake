# Round 2 — Fix, verify, re-score

## State reviewed

- HEAD `b31efcf` plus audit/docs (README, CI, governance, markers, SafetyGuards,
  CLI loop, installer rollback).
- 168 tests pass (157 core + 11 app); no failures.
- All linked core line coverage 73.38%; core state-machine subset ~92.6%;
  AppModel/AppKit/installers remain 0%.
- Installed `~/Applications/LidAwake.app` is 1.1.0 from the 14:53 build and
  matched its dist at install time. The final dist build (`99207851…`) was
  built/verified but **reinstall is pending** because a user session became
  active; do not disturb it.
- No hardware-mutating test was run. `test-monitor.sh` (read-only) passes.

## Fixes verified in this round

| Finding | Verification |
|---|---|
| CQ-001 missing-lease restore | Unit tests for missing file/directory, failed restore, FileLeaseStore variant |
| ARCH2-001 reconcile missing lease | `OwnershipReconciler` + tests; `attemptDisarm` path |
| CQ-002/RED2-002 CLI ownership | `ManualDisarmService` tests: refuse live owner, `--force`, changed lease, corrupt lease |
| CQ2-001 deadlock | Marker cleanup moved outside `update`; timeout-bounded system disarm test |
| CQ2-002 foreign shutdown | Foreign disarm throws; shutdown refuses any lease; helper stopped |
| SEC-001/SEC2-001 | Boot-scoped pmset marker; raw JSON fallback removed; corrupt external-flag test |
| CQ2-003 heartbeat | `HealthFreshness` past/stale/future/boundary tests |
| CQ2-004 selector | Live-owner guard on clamshell/probe; closed-lid arm read-back; mid-session tick check |
| CQ2-007 helper | Kill after verified restore; failed-clear test asserts helper survives |
| CQ-009 lib.sh | Bundled layout check in `verify.sh`; installed bundle contains lib.sh |
| CQ-014 CLI loop | Reloads lease each iteration, exits/restores on ownership change |
| QA incident | A reviewer armed a real session; it was disarmed with `--force`; the loop fence prevents a silent orphan |

## Round-2 scores

| Dimension | Round 1 | Round 2 | Delta |
|---|---:|---:|---:|
| Correctness | 4.0 | 7.5 | +3.5 |
| Security | 5.0 | 7.0 | +2.0 |
| Test coverage & quality | 3.5 | 6.5 | +3.0 |
| Architecture | 4.5 | 6.0 | +1.5 |
| Code quality | 5.0 | 6.5 | +1.5 |
| Performance/efficiency | 4.5 | 6.0 | +1.5 |
| Documentation | 4.5 | 7.5 | +3.0 |
| UX/DX | 5.0 | 6.5 | +1.5 |
| Reliability/error handling | 4.5 | 7.5 | +3.0 |
| Maintainability | 4.5 | 6.0 | +1.5 |
| CI/CD & release | 3.0 | 8.0 | +5.0 |
| Dependency health | 7.0 | 6.5 | -0.5 |

No dimension reached 8 without an explicit reason: architecture/maintainability
are capped by AppModel and installer seams; test coverage by AppModel/UI;
performance by the lack of an active-session A/B; dependency health by
ad-hoc signing/notarization; security by URL/marker/signing residuals.

## Verification evidence

```text
$ swift test
Executed 157 core + 11 app tests, 0 failures

$ ./scripts/verify.sh
VERIFY: PASS
(shellcheck clean; gitleaks no leaks; codesign strict pass; bundled uninstaller
layout pass; read-only monitor pass)

$ ~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl doctor
PASS SleepDisabled / lid / battery / watchdog heartbeat / no lease
OK (0 warnings)

$ shasum -a 256 dist/.../LidAwake ~/Applications/.../LidAwake
62fe6207bdb3b11dd31a8c2b67d224388fdaaad7d4b3ab4d159641628d5fa021  (both)
```

Performance sample after install (panel closed, no session): 0.0% CPU after
26 s, 38.8 MB RSS, 0 `waitUntilExit`, 0 `launchctl`, 0 `sizeThatFits` in a 3 s
sample. This is a no-session state, not an apples-to-apples comparison with the
round-1 active-session measurement.

## What remains open

- No open critical/high findings.
- 28 open medium findings (AppModel DI, main-actor pmset, corrupt-lease quit,
  marker generation race, installer rollback, screenshots, accessibility,
  signing/notarization, reproducibility, macOS 13 CI, installer/UI coverage).
- Hardware/admin claims are UNVERIFIED for 1.1.0; see `FINAL_REPORT.md`.

## Next priorities

1. Run the physical/admin test matrix on 1.1.0.
2. Add AppModel dependency injection and quit-guard tests.
3. Bind ownership markers to session generation; exercise installer rollback.
4. Decide on Developer ID/notarization and signed checksums.
5. Add macOS 13 deployment CI and a long soak/power measurement.
