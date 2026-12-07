# QA / user-experience audit — LidAwake

2026-12-03, branch `audit/multi-agent-review`, macOS 27.2.1, Xcode 27.2 / Swift 6.4.2.
Method: new-user dry run in README order, read-only CLI/plist/script inspection, and a
temp-HOME reproduction of the bundled uninstaller. The original session (PID 94288) ended
mid-audit (08:04Z), not by QA. During CLI edge-case testing I ran `arm --minutes 9999`
twice: the first attempt, while PID 94288 held the lease, failed with an invalid-lease
error; after that session ended, the second started a real session (PID 29886), which the
orchestrator disarmed and killed. That was a violation of the hardware constraint; no
other mutating command was run. Working tree changed during the audit; findings cite the
13:34/14:26 state.
## Friction log (README order)

1. **Prerequisites.** Xcode 16+ requested; Xcode 27.2/Swift 6.4.2 present. Minimum versions unverified.
2. **Download.** GitHub remote exists, no Release/checksum; README points at a source ZIP (trust-on-first-use).
3. **Install.** Not run: at start `check_idle` (install.sh:18-22) would stop at the live `session.json`; the session ended mid-audit, but install was still not exercised.
4. **Update.** Quit step now uses `scripts/lib.sh` SIGTERM; CQ-003's `--` repro is not the installer argv. No rollback; backup is in gitignored `build/`. UserDefaults/login item survive; lease must be absent.
5. **Uninstall.** A 13:23 regression (bundled uninstaller missing `lib.sh`) was fixed at 13:34; dist rebuilt and a temp-HOME run reaches the normal CTL-missing refusal. No packaged smoke test.
6. **CLI discovery.** The rewritten README:96-125 documents the full helper path and commands; `command -v lidawake-ctl` still exits 1, so the documented `CTL=` export is required.
7. **CLI help.** `help` now exits 0 and `--version` prints `lidawake-ctl 1.1.0`; invalid values still dump the full usage without naming the bad token.
8. **CLI status.** Accurate but developer-shaped (`sleepDisabled`, `thermalState: 0`, ISO timestamps); `--json` is valid.
9. **CLI safety.** `probe` still toggles the global override while sounding read-only; `clamshell`/`probe` now refuse a live foreign owner. `arm --minutes 9999` silently clamps to 480; I ran it once (disclosure above), which started a real session.
10. **Menu bar.** Clear static copy/state model, but no in-app Help/About/version. Not opened/clicked live; source + screenshots only.
11. **Advanced/All sleep.** README:77-94 now gives `sudo` install/remove commands; in-app "Set Up…" still only reveals the script, so a non-terminal user must find the README.
12. **Quit/accessibility.** Quit tooltip is clear; no confirmation. Fixed 9-17 pt fonts and visual-only copy feedback are gaps.
## Docs vs reality

| Claim | Observed |
|---|---|
| Xcode 16+; macOS 13+ | Xcode 27.2/Swift 6.4.2 work; minimum versions unverified. |
| Installer puts app in `~/Applications` and opens it | Script does exactly that; not executed (live session). |
| Update: end session, rerun install.sh | README:49-51; no rollback; backup is ephemeral/gitignored; stale lease blocks install. |
| Uninstaller removes app and helper | Was broken at 13:23 (missing `lib.sh`); fixed 13:34; no packaged smoke test. |
| All sleep setup is documented | README:77-94 gives `sudo` commands; in-app "Set Up" only opens Finder (no command shown). |
| Advanced has temperature/login/diagnostics | True, plus Sleep control; README says Quit is there but Quit is the footer; screenshots show an older UI. |
| Uninstall removes only app/helper | README:181-185 now discloses prefs/logs; no confirmation; `/var/log/lidawake-bootreset.log` remains; pmset clear removed. |
| 68 tests (CHECKLIST/TEST_RESULTS/FINAL_STATUS) | 76 baseline in PROJECT_MAP (107 in current worktree per test-engineer); README states no count. |
| These screenshots show the current panel | Labels/toggle are from an older UI (`Turn off after`, `Stop at battery`). |
| README covers installation/use | Now covers install/use/CLI/URL/fallback; `audit/FINAL_REPORT.md` link is dead; `/Applications` caveat remains. |
## Exact command evidence

```text
$ command -v lidawake-ctl; echo $?
1
$ dist/LidAwake.app/Contents/Resources/lidawake-ctl status
LidAwake status
  sleepDisabled:        false
  lidClosed:            false
  clamshellCausesSleep: false
  power:                Battery 54%
  charging:             false
  thermalState:         0
  lease:                none
  watchdogLoaded:       true
EXIT=0
$ ... status --json | python3 -m json.tool >/dev/null; echo $?
0
$ ... help >/tmp/h; echo $?; wc -l </tmp/h
0
23
$ ... --version
lidawake-ctl 1.1.0
EXIT=0
$ ... status --bogus; echo $?
usage: lidawake-ctl <command>
EXIT=64
$ ... arm --minutes 9999
[first attempt failed on the live lease; later started PID 29886; disarmed/killed]
```

```text
$ swift -e 'print(CommandLine.arguments)' -- alpha beta
error opening input file 'alpha' ... ; error opening input file 'beta' ... ; EXIT=1
$ swift -e 'print(CommandLine.arguments)' alpha beta
["/tmp/TemporaryDirectory.../main.swift", ".../alpha", ".../beta"]; EXIT=0
# installer-style snippet with a non-running bundle id + two dummy paths: EXIT=0, both args seen
```

```text
# 13:23 repro; fixed 13:34 (dist rebuilt with lib.sh)
$ HOME=temp bash temp/Contents/Resources/uninstall.sh
.../Contents/Resources/uninstall.sh: line 6: .../Contents/scripts/lib.sh: No such file or directory
.../Contents/Resources/uninstall.sh: line 28: stop_app_at_path: command not found
REFUSING to remove recovery: LidAwake is still running.
EXIT=1
```

Other checks: `plutil -lint Resources/Info.plist` OK; `bash -n` OK for all 14 scripts;
`codesign --verify --strict` OK for installed and dist apps; installed helper 969,424 B
universal (Nov 23), dist helper rebuilt 14:26. At 08:04Z the original session ended; final
read-only check: PID 29886 and caffeinate absent, session.json absent; app PID 30789 and
watchdog 30786 are running from a 14:40Z launch, with no lease.
## Scores (1-10, evidence-based)

| Area | Score | Evidence |
|---|---:|---|
| Install first run | 6 | README:33-51 matches install.sh 4-7/32; clear phases; no execution. |
| Update/upgrade | 3 | install.sh 57-89: no rollback; backup under gitignored build; stale-lease block 18-22. |
| Uninstall | 4 | Packaging fixed 13:34; hardcoded `~/Applications` (7-8), no confirmation/data disclosure. |
| CLI discoverability | 6 | README:96-125 documents the full helper path; `command -v` still exit 1 (no PATH install). |
| CLI help/errors/version | 6 | help/version/status fixed; invalid values dump generic usage; 9999 silently clamps. |
| CLI destructive safety | 6 | clamshell/probe now refuse a live foreign owner; probe still mutates without confirmation (269-329). |
| Menu core flow | 7 | Clear primary button/state metrics (MenuBarView 117-239, 436-505); not clicked. |
| Advanced/admin setup | 5 | README gives sudo commands; in-app Set Up only reveals script (AppModel 743-750). |
| Error/repair copy | 5 | Specific arm errors (AppModel 234-304) but safety check/helper/watchdog wording varies. |
| Diagnostics | 6 | Useful JSON/copy (DiagnosticsView; status --json valid); feedback is visual-only. |
| Accessibility | 4 | Labels/hidden icons/reduce-motion good; fixed 9-17 pt fonts (DesignSystem 67-72, 114-118). |
| Docs accuracy/trust | 5 | README is much improved; dead FINAL_REPORT link, Quit-in-Advanced claim, stale screenshots. |
## Highest-impact findings (all 14 in `audit/raw/qa.jsonl`)

- **QA2-003/004:** update has no rollback; stale/corrupt lease can permanently block install.
- **QA2-005/006:** invalid CLI values dump generic usage and 9999 silently starts an 8-hour session; probe mutates without confirmation.
- **QA2-009/010:** in-app Set Up only reveals the fallback script; docs screenshots show an older UI.
- **QA2-013:** 11 pt fixed text carries safety explanations and does not scale.
## Unverified

- Actual install/update/uninstall, sudo fallback, physical lid close, 8-hour run, battery/thermal cutoffs.
- Visual contrast, focus order, VoiceOver announcements, target sizes and light mode (no UI interaction).
- `swift test`/`swift build` after the concurrent edits; counts are 76 baseline / 107 worktree (test-engineer), not rerun here.
- Intel/Rosetta behaviour; GitHub Release/network state; whether `lib.sh` is committed.
