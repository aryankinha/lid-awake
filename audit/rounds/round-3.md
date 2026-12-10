# Round 3 — Stabilisation after round-2 findings

Round 2 produced new medium findings from code-quality, security, red-team,
devops, dependencies and QA. This pass closed the ones that were reachable in
code; no new hardware test was run.

## Fixed in this pass

| Finding | Fix |
|---|---|
| SEC3-001 / RED3-001 | No-lease watchdog now reads the pmset ownership marker and clears a system-mode orphan with read-back verification. Unknown sleep state fails closed and keeps the marker. |
| RED3-002 | Corrupt lease with no ownership evidence returns `externalStateRetained` instead of claiming a clean recovery; the external flag is left alone. |
| RED3-003 / CQ3-004 | Shutdown refuses while a lease or ownership marker remains, and attempts one watchdog recovery pass for a dead lease. |
| RED3-004 | Uninstaller no longer calls `clamshell off` unconditionally; it runs `recover`, which only clears marker-proven state. |
| CQ3-002 | Foreign shutdown stops our caffeinate helper. |
| CQ3-003 | `doctor` uses `HealthFreshness` and rejects future-dated heartbeats. |
| CQ3-005 | Missing pmset grant + unknown sleep state no longer removes the marker. |
| QA3-001 | Usage goes to stderr on errors; `doctor`/`version` reject extra flags. |
| QA3-002 | Uninstaller checks app/support removal and reports failure. |
| QA3-003 | Uninstaller removes the durable rollback copy. |
| CI3-001/002/003/005 | Release fails closed until configured, checks tag ancestry, scopes write permission, and re-checks the assembled universal bundle. |
| DEP3-004 | CI checks bundled LICENSE/lib.sh/uninstaller/helper. |
| QA3-004 | Still open: no executed installer/uninstaller smoke test. |
| DEP3-002/003, DEP3-001 | Release traceability/unpinned brew tools open; stale ZIP finding disputed after rebuilding 1.1.0. |

## Final state

- 169 tests pass (157 core + 12 app); zero failures.
- All linked core coverage 73.38%; core logic excluding hardware/UI adapters
  ~92.6%; AppModel/AppKit/installers remain 0%.
- 172 findings: 93 fixed, 61 open, 13 wontfix, 5 disputed; zero open
  critical/high.
- `scripts/verify.sh` passes (shellcheck, SwiftLint non-strict, gitleaks,
  codesign, bundled layout, read-only monitor).
- Final universal `dist` build is 1.1.0, `x86_64 arm64`, ad-hoc signature valid,
  executable SHA-256 `99207851bfa95273b5d85949849c771a1c3dbc94c4d2d5cb24a410d2bf675b8c`.
- **Installation of the final dist is pending**: a user session (app PID
  74587, 2-hour timer) is active. Per AGENTS.md it was left running; the
  installed copy is the earlier 1.1.0 build.

## Exit criteria status

| Criterion | Status |
|---|---|
| Zero open critical/high | Met (0) |
| All tests pass on supported platforms | Unit tests pass on macOS 27.2 arm64; Intel/macOS 13 physical/CI unproven |
| Core coverage sensible | Met for core logic (~92.6%); AppModel/UI/installers not covered |
| Every dimension 8+ | Not met; reasons documented (AppModel, coverage, performance A/B, signing, dependency provenance) |
| Two consecutive rounds with no new medium+ | Not met; round 2/3 still found medium residuals (now fixed), so the loop is not claimed complete |
| Every docs command executed | Safe commands executed; install/uninstall/hardware commands not run on the host |

The project is substantially safer and better documented, but it is not
“fully verified”. The remaining blockers are listed in `FINAL_REPORT.md`.
