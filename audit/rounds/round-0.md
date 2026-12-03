# Round 0 — Discovery and plan

## State

- Repo clean at `f911828`; branch `audit/multi-agent-review` created.
- 60 tracked files, ~6,700 lines of Swift/shell/docs.
- 76 tests pass; core line coverage 64.60%, app files 19.55%, AppModel 0%.
- Build succeeds; ad-hoc signature verifies; bundle 3.0 MB, executable 1.6 MB.
- No CI, no third-party dependencies, no secrets found by gitleaks.
- ShellCheck: 17 warnings. SwiftLint: style violations in source/tests plus
  generated `.build` files (no config).
- **Live session active** (PID 94288, clamshell, on battery 60%, deadline
  09:25Z). Installation/uninstallation and hardware-toggle tests are deferred.

## Specialist selection

All eleven requested roles are relevant. Reasons:

| Agent | Why it is needed |
|---|---|
| Architect | 1,088-line `AppModel` mixes UI, I/O, URL parsing, diagnostics; CLI is one top-level switch. |
| Code quality | Safety-critical state machine; several ownership/rollback paths need adversarial reading. |
| Security | Private IOKit selector, global URL scheme, sudoers fallback, LaunchAgent integrity. |
| Dependency/supply chain | No deps, but ad-hoc signing, no CI/provenance, universal artifact, no SBOM. |
| Test engineer | 0% AppModel coverage, missing failure/race tests, docs overstate suite. |
| QA/UX | Installer update path appears broken; no CLI docs; docs drift. |
| Performance | Per-second file reads, per-5-second `launchctl` spawns, 2.8% observed CPU. |
| Documentation | README/ARCHITECTURE/SECURITY need accuracy, CLI docs, contribution files. |
| DevOps | No CI, no release automation, hardware tests are not CI-safe. |
| Red team | Failure injection: missing lease, corrupt lease, concurrent disarm, SIGKILL. |
| Skeptic | Challenge severity and reachability; prevent audit theater. |

## Orchestrator's working hypotheses (to verify, not assume)

1. `FileLeaseStore.update` missing-directory early return causes a false-success
   disarm and leaves the clamshell bit set. (High if reproducible.)
2. `lidawake-ctl disarm` has no ownership fencing and can delete a newer
   session's lease. (High if reproducible.)
3. `install.sh` update path is broken by `swift -e` argument handling. (High
   UX/reliability; direct command evidence already exists.)
4. Corrupt-lease watchdog recovery can clear an external `pmset` flag. (Med.)
5. Idle shell polling contradicts docs and costs measurable CPU/wakeups. (Med.)
6. Documentation and test-count claims are stale. (Low but pervasive.)
7. No CI means regressions are not caught automatically. (High process risk.)

## Exit plan

- Round 1: 11 specialist reports, merge findings, cross-examine.
- Round 2: fix high/medium issues with failing tests first; add CI, docs, CLI
  hardening, performance change.
- Round 3: re-run specialists on the new state; re-score; fix regressions.
- Round 4+: iterate until the exit criteria or 8 rounds. Physical/admin gaps
  will be reported as UNVERIFIED, not claimed.

## Constraints recorded

- Do not modify system power/sleep settings on the host.
- Do not install/uninstall while the live session is active.
- Do not run `scripts/test-*.sh`, `verify.sh`, or `test-cli.sh` against the
  live session.
- Hardware claims remain historical/UNVERIFIED unless a controlled test is
  possible after the session ends.
