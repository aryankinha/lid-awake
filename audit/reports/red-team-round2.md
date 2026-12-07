# LidAwake Red Team — Round 2 Re-review

Scope: HEAD `b31efcf` (target files hashed; `Watchdog.swift` `7a56cd02…`, `LeaseStore.swift` `c7f219e7…`, `ManualDisarm.swift` `dfd18d25…`, `SessionController.swift` `11bebdd9…`, `uninstall.sh` `d506e3e8…`), plus the concurrent uncommitted `main.swift` warning and `install.sh` rollback. 16 scratch XCTests in a temp copy: 172 core + 11 app pass, 0 failures. No install/uninstall, hardware toggle, probe/clamshell, sudo, or power change.
## Verdict table
| ID | Sev | Claim | Current verdict |
|---|---|---|---|
| RED2-001 | high | Missing dir/lease makes `disarm` false-succeed | **FIXED.** Missing lease and missing directory both restore (`calls=[true,false]`, lease nil); a failed restore recreates a `stopping` lease (3/3 pass). |
| RED2-002 | high | CLI disarm breaks a live owner / deletes a newer lease | **FIXED at service level.** Live owner refused, `--force` restores, changed lease throws and is retained, corrupt lease retained (4/4 pass); CLI adapter still has no committed test. |
| RED2-003 | high | Missing lease makes the watchdog blind; bit stays set | **PARTIAL.** Clamshell marker recovers (`recovered("orphaned clamshell marker")`, bit off); the pmset marker is written but never consumed on a nil lease → RED3-001. |
| RED2-004 | high | `probe`/`clamshell off` silently break a live session | **FIXED for the live-owner case.** `refuseLiveForeignOwner` at `main.swift:132-145` gates both commands (`:287`, `:301`); residual TOCTOU and an unmarked bare `clamshell on`. |
| RED2-005 | med | Corrupt-lease CLI disarm drops recovery, leaves pmset | **FIXED.** `ManualDisarmService.run` throws on an unreadable lease, leaves the file and makes no selector call (1/1 pass); watchdog corrupt path still differs → RED3-002. |
| RED2-007 | med | Uninstaller leaves an orphaned bit when no lease exists | **PARTIAL.** `uninstall.sh:50` now forces `clamshell off`, so a clamshell orphan is cleared (scratch `noSession` + code). A system-mode pmset orphan is still deleted with the support dir, and the unconditional clear also removes external overrides → RED3-001/RED3-004. |
## New RED3 findings (all reproduced at b31efcf unless noted)
- **RED3-001 (high): system-mode lease loss is still terminal.** Arm `.system` (`sleepDisabled=true`, `pmset-owned` marker written), delete only `session.json`, `runOnce(processAlive:false, grant:true)` → `.healthy`, `pmsetCalls=[true]`, `sleepDisabled=true`, marker true. `Watchdog.swift:121` checks only `hasClamshellOwnedMarker()`; the nil-lease branch never reads the pmset marker. Uninstall (`:54`, `:89`) then removes the watchdog/support and leaves `SleepDisabled 1`.
- **RED3-002 (med): corrupt lease with missing/corrupt pmset marker reports success and deletes the record.** Write `corrupt` to `session.json` and invalid bytes to both markers, `sleepDisabled=true`, grant true → `.recovered("corrupt lease")`, `clamshellCalls=[false]`, `pmsetCalls=[]`, lease deleted. `Watchdog.swift:104-108` logs “left external … alone” then still `save(nil)`. A valid same-boot marker does clear and verify (control passed).
- **RED3-003 (med): quit removes the only marker after a failed orphan recovery.** Arm, delete lease, force selector failure → `.clearFailed`, clamshell marker still true. `AppModel.shutdown` (`:503-533`) sees only a nil lease, uninstalls the watchdog and calls `store.clearAll()`, deleting the marker; the bit is left without recovery. The app never checks either ownership marker or `clamshellCausesSleep` on quit.
- **RED3-004 (low): the uninstall fix over-corrects.** With no lease, `disarm` returns `.noSession` and `uninstall.sh:50` runs `clamshell off`; the guard allows it, so any private clamshell override (including another tool's) is cleared, despite the `:47-49` comment. The same path cannot clear a marker-proven system flag. Static review; not executed on the host.
## New adversarial cases (scratch)
- Corrupt both markers: clamshell bit is cleared without marker evidence; pmset stays on; lease deleted (RED3-002).
- Lease changes during watchdog tick: a newer lease is not cleared; bit stays on and lease retained (pass, no clobber).
- Repeated marker writes: 100× true + 100× false, no error; final state correct.
- Permissions: dir `0700`; `session.json`, health, both markers `0600`; stable across rewrites.
- The stale-marker race is real and cross-confirms CQ2-003: inject a new arm during `setClamshellOwnedMarker(false)`, the new session's marker is erased; deleting its lease then leaves `runOnce()` `.healthy` with the bit on. Not re-filed as a new RED3.
## Canonical 12 scores (audit/scores.json dimensions; red-team lens)
| # | Dimension | Score | Delta vs r2 | Evidence |
|---|---|---:|---:|---|
| 1 | correctness | 7.0 | -1.0 | Clamshell missing lease fixed; system-mode loss (RED3-001) and corrupt-lease false `.recovered` (RED3-002) remain. |
| 2 | security | 7.0 | 0.0 | Corrupt lease clears external clamshell without marker; marker is user-writable bootID only; no privilege change found. |
| 3 | test_coverage_quality | 6.5 | -0.5 | 172 core + 11 app tests pass; CLI adapter and AppModel still 0%; this round's 16 attack tests are scratch-only. |
| 4 | architecture | 6.0 | 0.0 | Recovery policy is split across Watchdog, SessionController, ManualDisarm, AppModel and uninstall.sh; pmset marker has no consumer. |
| 5 | code_quality | 6.5 | -0.5 | Clear locking/ownership helpers; but duplicated recovery branches and comments that overclaim marker coverage. |
| 6 | performance_efficiency | 6.0 | 0.0 | No new evidence; unchanged from specialist round 2. |
| 7 | documentation | 7.0 | -1.0 | SECURITY.md:41-43 implies both markers clear orphans, but the pmset marker has no nil-lease consumer; :65's “requires the ownership marker” is false for the clamshell clear. |
| 8 | ux_dx | 6.5 | -0.5 | A corrupt-lease false success shows “Recovered” while SleepDisabled stays 1; no UI path names the orphan state. |
| 9 | reliability_error_handling | 7.0 | -1.0 | Missing-lease retry works; system-mode loss and quit-after-failed-recovery delete the last record (RED3-001/003). |
| 10 | maintainability | 6.0 | 0.0 | Marker protocol is ad hoc (bootID string, no per-session token, cleanup outside lock); CQ2-003 remains. |
| 11 | ci_cd_release | 8.0 | 0.0 | No new evidence; specialist round-2 workflow unchanged. |
| 12 | dependency_health | 7.0 | 0.0 | No new dependencies; zero external packages confirmed earlier. |
Average **6.7/10** (80.5/12; `audit/scores.json` r2 currently says 7.08). Deltas are recommendations; the four new findings are in `audit/raw/red-team-round2.jsonl`.
## Board messages (not appended: `audit/BOARD.md` is tracked)
- `[round 2][red-team -> orchestrator][type: ANSWER] RED2-001/002/005 VERIFIED FIXED at b31efcf: 8/8 scratch tests cover missing lease/dir, failed restore, live-owner refusal, force, changed lease, corrupt lease. Red flags: unchanged CLI adapter coverage.`
- `[round 2][red-team -> orchestrator][type: FINDING] RED2-003/007 only PARTIAL. Clamshell markers work, but pmset markers are never read on a nil lease: system-mode lease loss → watchdog `.healthy`, SleepDisabled 1; uninstall removes support/marker. RED3-001/002/003 in audit/raw/red-team-round2.jsonl.`
- `[round 2][red-team -> code-quality][type: FINDING] Corroborated CQ2-003 with an injected new arm: stale marker cleanup erases the new session’s only orphan-recovery evidence. Also RED3-004: uninstall.sh:50 clears external clamshell overrides when no lease exists.`
## Limits
No hardware sleep/lid/battery/thermal, probe/clamshell, sudo, install/uninstall, or real disarm. AppModel quit behavior is code-path verification plus store-level repro, not an executed GUI quit. The working tree was being edited concurrently; target hashes above are the evaluated copy.
