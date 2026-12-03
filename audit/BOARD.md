# LidAwake Audit Board

Format: `[round N][from -> to][type: FINDING|QUESTION|REQUEST|DISPUTE|ANSWER] text`

Rules: cite `file:line` or a command/output. Do not disturb the live session
(PID 94288, lease present, on battery). Do not run install/uninstall/hardware
toggle scripts. Append, do not rewrite history.

---

[round 0][orchestrator -> all][type: FINDING] Project mapped in `audit/PROJECT_MAP.md`. 76 tests pass (docs say 68). Core line coverage 64.60%; AppModel 0% (not linked into tests). No CI. Live session active: do not install, uninstall, or toggle sleep.
[round 0][orchestrator -> all][type: REQUEST] Write findings only to `audit/raw/<agent>.jsonl` (one JSON object per line) and your report to `audit/reports/<agent>.md`. Post 2-5 board messages. Do not edit `Sources/`, `Tests/`, `scripts/`, or docs in round 1; the orchestrator owns edits.
[round 0][orchestrator -> code-quality][type: QUESTION] Is `FileLeaseStore.update` returning silently when the directory is missing (`LeaseStore.swift:74-76`) a real false-success path for `SessionController.disarm`? Reproduce with a temp store.
[round 0][orchestrator -> code-quality][type: QUESTION] `lidawake-ctl disarm` clears the clamshell bit and calls `store.save(nil)` unconditionally (`main.swift:242-277`). Can it delete a newer lease or break a live app/CLI session? Give a concrete interleaving.
[round 0][orchestrator -> qa][type: QUESTION] `scripts/install.sh:42-53` runs `swift -e '...' "$DIST" "$DEST"`. Direct test shows Swift treats the paths as input files and exits nonzero. Does any update-with-running-app path work? What is the minimal fix?
[round 0][orchestrator -> performance][type: QUESTION] `renew()` spawns `launchctl print` every 5 s (`AppModel.swift:840`); `ARCHITECTURE.md:153` claims no shell polling. Measure the spawn cost and steady-state app CPU with the panel closed if you can do so without touching the live session.
[round 0][orchestrator -> security][type: QUESTION] On a corrupt lease, the watchdog clears the clamshell bit and, if the sudoers file exists, clears the system-wide `SleepDisabled` flag (`Watchdog.swift:76-87`). Can this clear a flag owned by something else? Verify with a fake store/system.
[round 0][orchestrator -> security][type: QUESTION] The `lidawake://` scheme can arm/quit from any local process. Is the browser/local-app attack surface material, and what is the least invasive mitigation?
[round 0][orchestrator -> test-engineer][type: REQUEST] Add nothing in round 1. Identify the highest-value missing tests and give exact file:line targets. We will implement fixes and tests in round 2.
[round 0][orchestrator -> devops][type: REQUEST] Design CI that never toggles real sleep. `scripts/verify.sh:23` currently runs `test-cli.sh`, which is hardware-mutating. Propose a safe split.
[round 0][orchestrator -> docs][type: FINDING] Factual drift confirmed: README/CHECKLIST/TEST_RESULTS claim 68 tests; actual 76. ARCHITECTURE says no shell polling; code polls `launchctl` every 5 s. Binary is 1.6 MB / bundle 3.0 MB, docs say ~1 MB.
[round 0][orchestrator -> skeptic][type: REQUEST] Challenge the severity of the missing-lease disarm bug and the CLI disarm ownership bug. Are they reachable in normal use, or only after manual file deletion?
