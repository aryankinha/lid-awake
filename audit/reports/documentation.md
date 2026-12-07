# Documentation audit — LidAwake

Scope: README, ARCHITECTURE, SECURITY, TEST_RESULTS, CHECKLIST, FINAL_STATUS, CRITIC_REVIEWS, LICENSE, AGENTS, screenshots, scripts. Read-only; no docs/source edits, no install/uninstall, live session PID 94288 untouched. Baseline: 2026-12-03, branch `audit/multi-agent-review`, macOS 27.2.1 (26B131), M3 arm64.

## 1. Claim audit

| # | Claim (file:line) | Actual / evidence | Verdict |
|---|---|---|---|
| 1 | 68 tests, 61 core + 7 app (`TEST_RESULTS.md:52,55`, `CHECKLIST.md:39`, `FINAL_STATUS.md:58`, `CRITIC_REVIEWS.md:347`) | Baseline `swift test`: 65 core + 11 app = 76; during this audit concurrent fixes grew it to 81, then 107 (96 + 11) at last run | STALE |
| 2 | App bundle ~1 MB (`FINAL_STATUS.md:80`) | Thin bundle 3.0 MB, executable 1.6 MB; universal bundle 5.1 MB, zip 1.9 MB | FALSE |
| 3 | "No polling of shell commands" (`ARCHITECTURE.md:152`) | `AppModel.swift:840` calls `watchdogInstaller.isLoaded` every 5 s → `/bin/launchctl print` (`WatchdogInstaller.swift:69-71`) | FALSE |
| 4 | "SwiftUI MenuBarExtra" (`ARCHITECTURE.md:14`) | Shipping app is `NSStatusItem` + `NSPopover` (`MenuBarController.swift:7-8`); `TEST_RESULTS.md:92-94` agrees | STALE |
| 5 | Intel build passed automated tests under Rosetta (`README.md:8`) | No x86_64 test binary/log; `swift test` is arm64; only `arch -x86_64 .../lidawake-ctl status` succeeds. Same commit replaced "Intel builds are source-build only and untested" | UNVERIFIED |
| 6 | Requires macOS 13+ (`README.md:9`) | Deployment target is 13 (`Package.swift:6`), but runtime evidence is only macOS 27.2 | UNVERIFIED for 13–26 |
| 7 | Xcode 16 or newer (`README.md:16`) | Tested toolchain is Xcode 27.2 / Swift 6.4.2; no Xcode 16 build evidence | UNVERIFIED |
| 8 | Physical selector PASS, 21 samples; 672 workload ticks; Trip Mode PASS (`TEST_RESULTS.md:212-233,268-293`; `CHECKLIST.md:49-51,83-85`) | No raw logs in repo; cited `/tmp` logs are gone; cannot rerun with the live session protected | UNVERIFIED (historical) |
| 9 | Captures 386×497/545/617 pt at 2× (`TEST_RESULTS.md:173-175`) | PNGs are 772×994, 772×1090, 772×1234 → exact 2× match; QA reports the visible labels are from the old UI ("Keep this Mac awake", "Turn off after") | DIMENSIONS VERIFIED / CONTENT STALE |
| 10 | Watchdog never clears external `SleepDisabled` with no lease (`ARCHITECTURE.md:126`) | Corrupt-lease path clears it whenever the sudoers file exists (`Watchdog.swift:76-87`) | OVERSTATED |
| 11 | Diagnostics contain "power state and file paths only" (`SECURITY.md:41`) | Payload includes boot ID, PIDs, ownerID, lease, watchdog health, settings and errors (`AppModel.swift:971-1082`) | INACCURATE |
| 12 | Docs now match caffeinate/rollback (`CRITIC_REVIEWS.md:176`) | Architecture still stale on menu bar and polling; README lost CLI/URL/fallback content | STALE |
| 13 | Current state: no lease, `SleepDisabled 0` (`FINAL_STATUS.md:73-79,114-118`) | Audit status: lease present, lid closed, battery 58%, watchdog loaded | STALE |
| 14 | Open blockers include physical lid-close and Trip Mode (`CHECKLIST.md:110-116`) | Same file marks both PASS at lines 11, 49-51, 83-85 | CONTRADICTION |
| 15 | Update by repeating steps 3-5; run bundled uninstaller (`README.md:28,55`) | README omits backup/rollback, stale-lease recovery and refusal cases. Bundled uninstaller currently fails: `build.sh:50-53` copies `uninstall.sh` but not `lib.sh`; `uninstall.sh:6` sources `Contents/scripts/lib.sh` (QA temp-HOME repro: file not found, `stop_app_at_path: command not found`, exit 1). The `swift -e` quit snippet itself works; the earlier `--` repro was invalid | INCOMPLETE / BROKEN UNINSTALL |
| 16 | All sleep "Details are in Architecture" (`README.md:46`) | `ARCHITECTURE.md:136-146` has design only; no setup/removal commands or caveats | INSUFFICIENT |
| 17 | CLI/URL are documented | README has zero `lidawake-ctl` / `lidawake://` mentions; old README had both | MISSING |
| 18 | 3 lease tests in breakdown (`TEST_RESULTS.md:55`) | Suite is 3 `SystemMonitorTests`; no lease suite | WRONG LABEL |

## 2. Documented-command verification

| Command | Result |
|---|---|
| `swift test` | PASS: 96 core + 11 app = 107 at last run, 0 failures; docs say 68; baseline was 76 |
| `./scripts/build.sh` | PASS: thin arm64, bundle 3.0 MB, executable 1.6 MB, codesign valid |
| `./scripts/build.sh --universal` | PASS: x86_64+arm64, bundle 5.1 MB, zip 1.9 MB; warning "x86_64 architecture is deprecated for your deployment target (macOS 27.2)" |
| `arch -x86_64 dist/.../lidawake-ctl status` | PASS: CLI slice runs under Rosetta; not a test-suite run |
| `plutil -lint Resources/Info.plist` | PASS: OK |
| `bash -n scripts/*.sh` | PASS: all scripts parse |
| `codesign --verify --strict dist/LidAwake.app` | PASS: valid on disk / satisfies DR |
| `./scripts/test-monitor.sh` | PASS: SleepDisabled/lid/AC/battery all match ioreg/pmset |
| `<bundle>/Contents/Resources/lidawake-ctl status` | PASS: live lease shown; safe read-only |
| `<bundle>/.../lidawake-ctl help` | PASS via full path; bare `lidawake-ctl` FAILS (`command not found`, not on PATH) |
| `swift package show-dependencies` | PASS: no external dependencies |
| `./scripts/verify.sh` | PASS with SwiftLint warnings: safe default tests/build/plutil/bash -n/shellcheck/swiftlint/gitleaks/codesign/monitor; `--hardware` adds test-cli/timer |
| `./scripts/install.sh` | NOT RUN (live session; constraint). Update docs omit backup/rollback and stale-lease recovery; no update was executed |
| `./scripts/uninstall.sh` | NOT RUN (would remove installed app/agents). QA temp-HOME repro of the bundled copy fails: missing `Contents/scripts/lib.sh`, `stop_app_at_path: command not found`, exit 1 |
| `lidawake-ctl probe/clamshell/arm/disarm` | NOT RUN (mutates real clamshell state) |
| `test-{lid,trip,timer,cli,clean-quit,app-crash,crash-recovery}.sh` | NOT RUN (arm sessions or toggle sleep; unsafe with live session) |
| README URLs (GitHub repo, Xcode, notarization) | PASS: all HTTP 200 |
| `git tag -l` | 0 tags; no release/versioning policy |

## 3. Missing documentation

- **P0:** CLI reference (commands, flags, full bundle path, exit codes, `disarm --force` warning); URL/automation reference (on/arm, off/disarm, toggle, status, quit, render; minutes/mode/trip; security impact).
- **P0:** Admin fallback setup/removal: exact `sudo` commands, sudoers rule, UI path, boot-reset, FileVault/logout limits, verification, rollback.
- **P0:** Supported OS/hardware matrix and prerequisites: tested vs untested macOS 13–26, Intel physical, Xcode 16, external display, FileVault, desktop, multi-session.
- **P1:** Troubleshooting/FAQ for common states: "All sleep needs a one-time setup", "Lid-close sleep isn't blocked", "Sleep is already off outside LidAwake", external session, unhealthy watchdog, icon hidden.
- **P1:** SECURITY contact/private reporting, supported versions, disclosure policy; diagnostics data/privacy correction; URL-scheme residual risk.
- **P1:** CONTRIBUTING, CHANGELOG, CODE_OF_CONDUCT, issue/PR templates, release/versioning policy (semver, tags, checksums, no notarization claim). `.github/workflows/{ci,release}.yml` now exist but are undocumented.
- **P2:** Screenshots/demo in README (three valid captures exist but are unreferenced); quit/cleanup behavior; update/rollback behavior; app login/LaunchAgent behavior; evidence archive; `./scripts/verify.sh` (safe default) is undocumented.
- **P2:** Architecture accuracy: menu-bar implementation, polling cadence, corrupt-lease ownership; CLI/URL control-flow section.
- **P2:** AGENTS.md is an internal workflow, not user docs; it assumes install after every change, which conflicts with audit/live-session constraints.

## 4. Proposed structure

```text
README.md                  # pitch, support matrix, install, use, update, troubleshooting, uninstall, build/test, links
docs/CLI.md                # full CLI reference + safety notes
docs/AUTOMATION.md         # lidawake:// routes, parameters, security
docs/FALLBACK.md           # All sleep setup/removal/verification/caveats
docs/TROUBLESHOOTING.md    # state → action table, log commands
docs/evidence/README.md    # dated/commit-stamped raw evidence; sanitized logs
ARCHITECTURE.md            # current implementation + protocol + privileges
SECURITY.md                # contact, scope, data, URL scheme, residual risk
CONTRIBUTING.md  CHANGELOG.md  CODE_OF_CONDUCT.md
.github/ISSUE_TEMPLATE/{bug,feature}.yml  .github/PULL_REQUEST_TEMPLATE.md
```

Keep `TEST_RESULTS.md` as dated evidence, not "current"; move `CHECKLIST.md`, `FINAL_STATUS.md`, `CRITIC_REVIEWS.md` under `docs/history/` or add a one-line historical banner.

## 5. Exact edit plan (concise, not a rewrite)

1. **README.md:5-16** — replace the four bullets with a 5-row Tested/Untested table and a "Requirements" block: macOS 13+ (tested 27.2), Xcode 16+ (tested 27.2), Apple silicon or Intel universal build, MacBook with battery, no third-party deps.
2. **README.md:26-28,49-58** — update/uninstall: quit app, require no active/stale lease and `SleepDisabled 0`; document backup path/manual rollback, failure recovery and the bundled uninstaller. Fix `build.sh`/`lib.sh` packaging first; mark both flows UNVERIFIED until tested.
3. **README.md:30-40** — add a "Sleep control" paragraph: Lid-close only (default, no admin) vs All sleep (admin, whole Mac); timer 1/2/4/8 h, 8 h cap; battery floor 10–50%; Trip Mode; Quit behavior; Diagnostics.
4. **README.md:42-47** — expand to 6 troubleshooting rows and link `docs/TROUBLESHOOTING.md`; add `SECURITY.md` and `CONTRIBUTING.md` links.
5. **README.md** — embed `docs/ui-dark-collapsed.png`, `ui-dark-active.png`, `ui-dark-advanced.png` under "Use"; add "CLI and automation" links.
6. **New docs/CLI.md** — sections: Location, Commands, Arm options, Exit codes, Safety. Copy the `help` table; state `arm` is foreground and `disarm --force` breaks a live foreign session; note `probe`/`clamshell` mutate real state.
7. **New docs/AUTOMATION.md** — route table (`on|arm`, `off|disarm`, `toggle`, `status|diagnostics`, `quit|exit`, `render`), query params (`minutes`, `mode`, `trip`), validation, and "any local app can arm/quit" warning.
8. **New docs/FALLBACK.md** — exact `sudo .../install-pmset-fallback.sh` and `sudo .../uninstall-pmset-fallback.sh`; UI path Advanced Settings → Sleep control → All sleep; sudoers line; boot reset; FileVault/logout/hung-app limits; verification with `pmset -g`; rollback.
9. **ARCHITECTURE.md:14,126,152** — NSStatusItem/NSPopover; qualify corrupt-lease external-flag behavior; replace "No polling" with "1 s UI, 5 s lease, 5 s launchctl probe" and cost. Add CLI/URL section.
10. **TEST_RESULTS.md:1-12,52-55,175-177,509** — header: evidence date 2026-11-23, commit f911828, machine Mac15,3/M3/8 GB/macOS 27.2 (26B123); state the 76 audit baseline and current count at publication; remove `/tmp` citations; link `docs/evidence/`.
11. **FINAL_STATUS.md:8,58,80,114-118** — historical banner; measured 3.0 MB thin / 5.1 MB universal; remove missing zip or generate it; date the state snapshot.
12. **CHECKLIST.md:11,39,42,78,110-116** — reconcile PASS vs blockers; mark re-review complete; date remaining battery/thermal/admin items; archive.
13. **SECURITY.md:41,50-53** — private advisory link + supported 1.0.x + response targets; list real diagnostics fields and redaction advice; add URL-scheme risk.
14. **Hygiene** — add CONTRIBUTING, CHANGELOG (1.0.0), Contributor Covenant CoC, issue forms/PR template, release policy (semver, `v1.0.0` tag, SHA-256, ad-hoc caveat); document the new CI/release workflows and safe `./scripts/verify.sh`; do not claim notarization.

Mark **UNVERIFIED**: Intel/Rosetta full suite; macOS 13–26; Xcode 16; physical 21-sample/672-tick/Trip Mode evidence; real battery/thermal cutoffs; logout/login-window/FileVault fallback; notification permission; admin install/removal; automatic update and bundled uninstaller (until tested).

## 6. Documentation scores

| Dimension | Score | Evidence |
|---|---:|---|
| Accuracy | 3/10 | False 1 MB, 68 tests, no-polling, MenuBarExtra; unsubstantiated Intel claim |
| User completeness | 4/10 | Friendly install/use, but CLI/URL/fallback/quit absent |
| Install/update/uninstall | 3/10 | Install path exists; update rollback/recovery undocumented; bundled uninstaller currently broken |
| Architecture docs | 6/10 | Strong design/failure table; three stale or overstated claims |
| Security/privacy docs | 5/10 | Good residual-risk notes; no contact; diagnostics/URL understated |
| Test evidence integrity | 3/10 | Counts stale; /tmp logs gone; no commit/date header |
| Prerequisites/support matrix | 4/10 | Four bullets; macOS 13/Xcode 16/Intel unverified |
| Troubleshooting/FAQ | 3/10 | Four bullets; common UI states unexplained |
| CLI/URL reference | 1/10 | None in README; old reference was deleted in f911828 |
| Project hygiene | 2/10 | CI/release workflows now exist, but no CONTRIBUTING/CHANGELOG/CoC/templates/tags |
| Release/versioning | 2/10 | Zero tags, no changelog/policy; claimed zip missing |
| Screenshots/demo | 3/10 | Three captures match 2× dimensions but show old labels; unreferenced, no demo |
| **Overall** | **3.3/10** | Documentation is usable for a first install, not for support, automation or audit |

Bottom line: the README rewrite improved tone but removed operational reference content and added an unprovable Intel claim. Fix uninstaller packaging and test update/rollback first, then restore CLI/URL/fallback docs, date the evidence, and separate current docs from historical status files.
