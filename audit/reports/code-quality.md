# Code Quality Review — LidAwake

Baseline `HEAD 49659e8`; the worktree was edited concurrently during the review,
so the verdict also covers fixes observed at 13:20–14:45. No source, test,
script or doc file was edited; the live session (PID 94288) was not touched.
## Tools and evidence

- `swift test` on a clean HEAD copy: **76 pass** (65 core + 11 app),
  `/tmp/lidawake-test-cov.log`. The worktree was mid-edit at review end; a 14:44
  snapshot had 138 tests with one stale expectation that was updated by its owner.
- Scratch `CQReproTests` on HEAD: 7/7 pass — two CQ-001 variants, the watchdog
  no-op, the CQ-002 store race, `testCQ2_002_foreignLeaseDisarmSilentlySucceeds`,
  the future-heartbeat test, and the clamshell-tick test. The worktree now makes
  the first three (and the clamshell/health tests) fail as expected, i.e. fixed.
- `swiftlint lint --strict` (HEAD, **no config**): 180 violations; 110 are
  generated `.build/.../test_entry_point.swift` (55 + 55), so **70 source/test**:
  identifier_name 27, line_length 12, function_body_length 8, trailing_comma 6,
  cyclomatic_complexity 6, file_length 4, type_body_length 3, inclusive_language
  3 (`make-icon.swift` "master"), implicit_optional_initialization 1. A
  `.swiftlint.yml` appeared in the worktree during the audit (not mine); with it
  the count is 22, all source, mostly complexity/length. I silenced nothing.
- `shellcheck scripts/*.sh`: HEAD **21 warnings, 0 errors** (SC2337 18, SC2034 2,
  SC2164 1); current worktree 0 after the here-string/`cd` fixes.
- Process evidence: a minimal AppKit app killed with SIGTERM exited 143 and
  never ran `applicationShouldTerminate`. A hung scratch xctest (before the
  14:38 fix) sampled as `WatchdogRunner.clear -> FileLeaseStore.update ->
  withLock -> setPmsetOwnedMarker -> withLock -> flock`.
## Verdict on CQ-001 and CQ-002

**CQ-001 — confirmed at HEAD; fixed in the worktree.** Deleting the support
directory or only `session.json` made `disarm` skip the restore and abandon the
session; the watchdog returned `.healthy` for a missing lease. The fix
(`update` ensures the directory, `disarm` restores on a nil lease, new
FileLeaseStore tests) closes the live-app path; a boot-scoped clamshell marker
now lets the watchdog clear an orphaned override. Residual: the marker is only
written for sessions, so a manual `clamshell on` remains unmarked.

**CQ-002 — confirmed at HEAD; the CLI and app paths are now fenced.** One
evidence correction: HEAD `save(nil)` was not literally unconditional, it was
gated on `failures == 0` (`main.swift:270-277`), and the corrupt-lease branch
was the false success. The load/save race was real (store-level repro). The
worktree `ManualDisarmService` refuses a live owner, re-checks equality under
the lock and needs `--force`; `SessionController.disarm` now throws
`.foreignSession` instead of silently abandoning. The old
`testRenewalDoesNotRecreateOrReplaceRecoveredLease` was updated to expect the
throw. Residual of this fix: CQ2-001 (the app's caffeinate helper is not
stopped on the foreign path).
## Fixed during this review (keep the history)

The 14:38 worktree removed the findings I had reproduced: the re-entrant flock
deadlock in `SessionController.disarm`, `ManualDisarm` and `Watchdog.clear`
(marker calls moved outside `update`); the foreign-lease silent success and
`shutdown` `clearAll` deletion (`foreignSession` throw); `probe`/`clamshell`
live-owner refusal and the `tick` clamshell re-check. `HealthFreshness` rejects
future timestamps, `status` exposes `leaseError`, logs rotate at 256 KB, and
clamshell markers were added. The deadlock deserved its high severity; it is no
longer open.
## Top open bugs, ranked
1. **CQ2-001 (medium) — foreign-lease disarm leaks the caffeinate helper.**
   `SessionController.disarm` abandons the local session then throws
   `.foreignSession`; `AppModel.disarm` only sets a message
   (`AppModel.swift:309-316`), so the helper keeps an idle-sleep assertion and
   `shutdown` refuses to quit while the foreign lease exists.
2. **CQ2-002 (medium) — system-mode pmset is synchronous on the main actor.**
   `PmsetController.run` does Process + `waitUntilExit` with no timeout
   (`PmsetController.swift:53-81`) inside `@MainActor` arm/disarm; a slow pmset
   freezes the 1 s tick and stacks behind the blocking store `flock`.
3. **CQ2-003 (low) — marker cleanup is outside the lease lock.**
   `Watchdog.clear` deletes the lease, releases the lock, then removes the
   marker (`Watchdog.swift:218-224`); a new session can arm in the gap and lose
   its ownership evidence. Same in `SessionController`/`ManualDisarm`.
4. **CQ2-004 (low) — corrupt lease traps quit.** `shutdown` returns false on a
   `store.load()` error (`AppModel.swift:489-495`); force-quit leaves the flag.
5. **CQ2-009 (low) — stale-lease pmset clear.** SEC-001 is fixed for corrupt
   leases, but `clear()` still clears pmset from `lease.ownsPmset` for a
   previous-boot/expired lease without consulting the marker.
6. Lows: SIGTERM skips app cleanup (CQ2-006, verified with a dummy AppKit app);
   launchctl/copy failures use `pmsetFailed`/`invalidLease` (CQ2-005); dead API
   (`isHealthy`, `setHelperPID`, `loginItemDisabled`, `watchdogNotInstalled`,
   `shutdown(clean:)` param) remains (CQ2-007); deadlines are wall-clock and a
   clock rollback extends a timer session (CQ2-008).
## Existing findings touched

| Finding | Verdict |
|---|---|
| CQ-001 | Confirmed at HEAD; fixed in worktree (live-app path); manual `clamshell on` remains unmarked. |
| CQ-002 | Confirmed with `save(nil)` correction; CLI/app fencing fixed; CQ2-001 residual. |
| CQ-003 | Fixed: exact `ps` matching + TERM + bounded wait replaces `swift -e`. |
| CQ-004 | **Refined, not "always arms"**: action was nil when `isArmBlocked \|\| isActive`; the real trigger was a login-item error while idle. Worktree removed the action. |
| CQ-005 | Partially fixed: helper is staged and hash-compared; bootstrap failure after bootout still has no rollback. |
| CQ-006 | Fixed exact-path matching; SIGTERM semantics remain CQ2-006. |
| CQ-007 | Fixed: 256 KB rotation; concurrent app/watchdog appends are still unlocked. |
| CQ-008 | Fixed: arm now reads back when the lid is closed; tick now checks mid-session loss. |
| SEC-001 | Fixed for corrupt leases (same-boot marker); stale-lease residual CQ2-009. |
| ARCH-003 | Confirmed and extended; CQ2-007. |
| QA-001 | Fixed: `verify.sh` is safe by default, `--hardware` opts in. |
| PERF-001 | Partially fixed: `renew()` trusts a fresh heartbeat; launch/arm still probe launchctl. |
| TEST-001 | Improved (138 tests, new pure units); `AppModel` is still unlinked and 0%. |
## Dimension scores (0–10)

| Dimension | Score | Evidence |
|---|---:|---|
| Lifecycle correctness | 8 | Lease-before-bit, rollback/stopping design and foreign fence are solid; helper leak on foreign path. |
| Safety invariants | 7 | Markers now cover pmset and clamshell; manual `clamshell on` is unmarked; stale-lease pmset residual. |
| Concurrency / locking | 6 | Deadlock fixed; marker cleanup outside the lock and blocking `LOCK_EX` readers remain. |
| Error handling / recovery | 6 | Corrupt-lease quit trap and wrong error enums; clear-retry design is good. |
| Resource management | 7 | Rotation added, processes closed, timers invalidated; caffeinate leak (CQ2-001). |
| Clock / time correctness | 5 | Future heartbeats rejected; deadlines are wall-clock and extend on rollback. |
| CLI / process integration | 7 | Live-owner fences and `--force` work; SIGTERM skips app cleanup. |
| Readability / structure | 5 | URL/ArmPreflight/Ownership extracted, but 22 complexity/length violations and ~890-line AppModel. |
| Consistency / idioms | 6 | Mostly idiomatic; dead API, misleading error cases, unused enum cases. |
| Testability / tests | 8 | 138 tests and new pure units; AppModel 0%, one stale test was updated during review. |
| Observability / diagnostics | 6 | `leaseError`, `doctor`, rotated logs; health proves liveness, not recovery. |
| Portability assumptions | 7 | macOS-only by design; IOKit/proc/flock/launchctl documented; `ps` width and Intel untested. |
## Limits
No install/uninstall, hardware, sleep-flag or sudo changes were run. Real lid,
battery/thermal cutoff, FileVault, Intel and launchd under load are unverified.
`AppModel` has no test linkage, so app-side findings are code-read plus
controller/store repros. Cross-confirmed red-team's uninstall `.noSession` path;
see `audit/reports/red-team.md`. Re-check line numbers and re-run the suite.
