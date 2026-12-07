# Round 1 — Specialist review

## Inputs

- Branch `audit/multi-agent-review`, baseline `f911828` then `49659e8`.
- 76 tests at baseline (65 core + 11 app); docs claimed 68.
- Core line coverage 64.60%; app target 19.55% (including linked core),
  AppModel 0%.
- No CI, no issue/PR templates, no CONTRIBUTING/CHANGELOG/CoC.
- One live session was active for the first half of the audit (PID 94288,
  clamshell, battery); hardware tests were deferred. It ended before round 2.

## Reports

All under `audit/reports/`:

`architect.md`, `code-quality.md`, `security.md`, `dependencies.md`,
`test-engineer.md`, `qa.md`, `performance.md`, `documentation.md`,
`devops.md`, `red-team.md`.

Raw findings are in `audit/raw/`. The merged, deduplicated set is
`audit/findings.jsonl`.

## What was found (highest severity)

| ID | Finding | Verdict |
|---|---|---|
| ARCH2-001 / CQ-001 | Missing lease or support directory made `disarm` report success while the clamshell bit stayed set; quit then removed the watchdog. | Confirmed; fixed. |
| ARCH2-001 / TEST2-003 | `reconcileOwnership` abandoned an active local session on a missing lease instead of restoring sleep. | Confirmed; fixed with `OwnershipReconciler`. |
| CQ-002 / RED2-002 | `lidawake-ctl disarm` cleared the bit and `save(nil)` without ownership fencing; a newer lease could be deleted and a live session broken. | Confirmed; fixed with `ManualDisarmService`, `--force` and lock-fenced equality. |
| CQ2-001 | pmset marker cleanup re-entered `flock` from inside `update`; system-mode disarm/watchdog could hang forever. | Confirmed by a hung xctest + stack sample; fixed, regression test added. |
| CQ2-002 | Clean shutdown could delete a foreign dead/stopping lease and uninstall recovery. | Confirmed; shutdown now refuses while any lease exists; foreign disarm throws and stops our helper. |
| SEC-001 | Corrupt lease + sudoers grant cleared an external `SleepDisabled` flag. | Confirmed; fixed with a boot-scoped pmset ownership marker and no raw-JSON fallback. |
| RED2-003/004 / CQ2-004 | Watchdog was blind to a missing lease; `probe`/`clamshell off` could break a live session. | Fixed with clamshell marker, no-lease recovery, live-owner guards and mid-session `causesSleep` check. |
| ARCH2-002 | CLI arm had no caffeinate helper and no battery/thermal preflight. | Fixed: shared `ArmPreflight`, helper lifecycle and ownership reconciliation in the CLI loop. |
| CQ2-005 | Future-dated watchdog heartbeat was accepted as fresh after a clock change. | Fixed with `HealthFreshness` lower bound. |
| CQ2-007 | Watchdog killed the helper before a failed restore. | Fixed: revocation happens after verified restore. |
| CQ-009 | Bundled uninstaller could not source `lib.sh`. | Fixed; bundled layout checked by `verify.sh`. |
| CQ-014 | CLI arm loop ignored loss of lease ownership. | Fixed; it now restores/exits. |

## False positives / corrections

- **CQ-003** (installer `swift -e` broken) was **withdrawn**. The failing
  reproducer added `--`; the actual installer form passes arguments and exits 0.
  The installer was still simplified to exact-process matching.
- **CQ-004** refined: the generic retry was nil when blocked/active, but could
  start a session after an unrelated login-item error. The action was removed.
- **SEC2-012/013** (sudoers command injection, log/XML injection) were verified
  false positives.

## Round-1 scores (independent specialist baseline)

| Dimension | Avg | Min–max | Main evidence |
|---|---:|---:|---|
| Correctness | 4.0 | 3–6 | Missing-lease false success, CLI ownership race, no app orchestration tests |
| Security | 5.0 | 4–9 | Good least privilege, but URL scheme, ad-hoc signing, marker/root gaps |
| Test coverage & quality | 3.5 | 3–5 | 76 tests, core 64.6%, AppModel 0%, installers 0% |
| Architecture | 4.5 | 4–5 | Clean App→Core direction; 1,083-line AppModel, duplicated policy |
| Code quality | 5.0 | 5–6 | Readable; deadlock, duplicated process/plist helpers, dead API |
| Performance/efficiency | 4.5 | 4–5 | 17,280 launchctl spawns/day, 0.6–2.8% CPU, 1 Hz layout |
| Documentation | 4.5 | 3–6 | Strong rationale, stale counts/size/claims, missing CLI/URL/security contact |
| UX/DX | 5.0 | 4–6 | Polished panel, but installer/update/CLI discoverability gaps |
| Reliability/error handling | 4.5 | 4–6 | Good lease/watchdog design, critical missing-lease and foreign-shutdown gaps |
| Maintainability | 4.5 | 4–5 | Small files/comments, but god object and duplicated policy |
| CI/CD & release | 3.0 | 1–5 | No CI at baseline; hardware-mutating verify; ad-hoc manual release |
| Dependency health | 7.0 | 5.5–9 | Zero external packages; provenance/signing weak |

Disagreements ≥3 points (security, documentation, CI, dependency health) were
discussed on the board; they reflect different lenses (e.g. security scores
secrets/sudoers high but URL/signing low).

## Fixes applied after round 1

See commits `75b0eaf`, `74a0ece`, `5411a6f`, `b31efcf`. Highlights: lease
recovery, ownership fencing, markers, shared SafetyGuards, CLI helper/preflight,
closed-lid read-back, future-heartbeat fail-closed, helper staging, log rotation,
safe verify, CI/release workflows, docs/governance.

## Residuals entering round 2

- AppModel still has no dependency injection or direct tests; pure policy is
  extracted and tested.
- `sudo pmset` still runs on the main actor, now bounded to 5 s.
- Corrupt leases still block clean quit (deliberate recovery retention).
- Marker cleanup outside the lock has a small generation race.
- Installer rollback path is implemented but not exercised.
- Signing/notarization, zip reproducibility, macOS 13 CI and accessibility
  font sizes remain.
