# LidAwake Architecture Audit

Snapshot: `HEAD 49659e8` (audit docs) plus a dirty working tree, 2026-12-03 07:55 UTC. The tree is being edited by another agent during this audit; line refs below are for that snapshot. Live session PID 94288 was not touched.

Tools used: `read`, `grep`, `shell` (`git status/diff/show/log`, `wc`, `sed`, `stat`, `find`, `date`), `swift test`, and `swift test --enable-code-coverage` + `xcrun llvm-cov report`. No install/uninstall, hardware test, `verify.sh`/`test-cli.sh`, sleep/power change, or build-script run. No file outside `audit/` was edited.

## Verified corrections to the brief and PROJECT_MAP

- `swift test` at 07:19 UTC: **81 core + 11 app = 92 pass**, not 76 (`SessionControllerTests` 24, `ManualDisarmTests` 11, `SessionPresentationTests` 27, `WatchdogRunnerTests` 11, `FileLeaseStoreTests` 5, `SystemMonitorTests` 3; app 7+4). `URLCommandTests` (15) were added after that run; the test-engineer reports **107** in the current worktree. Docs still say 68 (DOC2-005).
- **AppModel is linked into `LidAwakeAppTests`, not missing from the binary.** `llvm-cov` lists it as 505 regions / 1,143 instrumented lines with 0 executed. The real blocker is `AppModel.shared`, `UserDefaults.standard`, `Bundle.main` and `launchctl` in `init` (AppModel.swift:60, 98, 151-153, 372/761/918), not target linkage. PROJECT_MAP.md:73 is wrong on the mechanism.
- Coverage after the in-flight tests: Core **83.69%** lines (1,376 regions); the app test binary total is 25.07%, but that denominator includes linked Core — app-target-only is **~1.8%** (63/3,433 lines). AppModel, MenuBarView and all installers are **0%**. PROJECT_MAP's 64.60% core figure is stale.
- `ARCH-002` is partly stale: `ManualDisarmService` (untracked, 11 tests) now owns CLI disarm fencing. The remaining CLI problem is 324 lines of top-level parsing/status code (ARCH2-009), not disarm ownership.
- `ARCH-001`, `ARCH-003`, `CQ-001`/`CQ-002` are directionally confirmed; the working tree fixes `FileLeaseStore.update` (ensureDirectory + closure) and nil-lease disarm, but not the AppModel missing-lease path (ARCH2-001).

## Architecture diagram corrections

1. The app is **not SwiftUI `MenuBarExtra`** (ARCHITECTURE.md:14). It is an `NSStatusItem` + `NSPopover` (`MenuBarController.swift:6-8`) hosting `MenuBarView` in `NSHostingController`.
2. `SessionController` depends on `SystemControlling`/`LeaseStoring`, not concrete `ClamshellSelector`/`PmsetController`; `IOKitSystemMonitor` composes both (`SystemMonitor.swift:12-14`). Tests use `FakeSystem`/`MemoryLeaseStore`.
3. The diagram omits the second front end: `lidawake-ctl` has its own `SessionController` loop (`main.swift:230-257`) and no `CaffeinateHelper`; the caffeinate claim at ARCHITECTURE.md:55-58/:153 is true only for GUI sessions. The CLI also runs `WatchdogRunner` and the new `ManualDisarmService`.
4. The diagram omits `AppModel`'s extra jobs: `WatchdogRunner.runOnce()` at launch (169, 936-947), URL routing (431-477), dev-only render capture (549-631), diagnostics DTO (966-1082), menu icon/accessibility (660-710) and quitting (484-547).
5. `LidAwakeCore` is not a pure domain target: it contains IOKit, launchctl, sudo and `SessionPresentation` copy. The name promises a layer the contents do not provide.
6. "No polling of shell commands" (ARCHITECTURE.md:152) remains false in a narrower form: `renew()` now probes `launchctl` only when the heartbeat is stale (835), but `init`, `start`, `arm` and launch recovery still invoke it synchronously; repair and login-item refresh offload to `workQueue`.

## Top 5 risks

1. **Critical — anonymous clamshell state.** If `session.json` disappears, `reconcileOwnership` abandons the session without clearing the kernel bit (AppModel.swift:876-897); `disarm` then early-returns (307-312), `shutdown` proceeds (484-538), and the watchdog treats no lease as healthy (Watchdog.swift:96-98). Result: lid-close sleep stays disabled until reboot. This is the one finding that should block a "safe" rating.
2. **High — CLI arm is not the same feature as GUI arm.** No caffeinate helper, no battery/thermal preflight, arm-before-check (main.swift:188-247; AppModel.swift:287-293, 250-276). A CLI session can idle-sleep or briefly set the kernel bit below the floor.
3. **High — safety policy is copied four times.** AppModel preflight, `SessionController.tick`, `WatchdogRunner.runOnce` and `SessionPresentationBuilder` already disagree on charging/unknown-percent; 8h and battery-floor constants are spread across five files (ARCH2-003).
4. **High — AppModel is an uninstantiable god object.** 1,083 lines, eight collaborators, settings/timers/subprocess/URL/diagnostics/render/quit, 0% executed. The critical recovery bug lives here, and no test can construct the class without touching the real system.
5. **Medium — the lease contract is weaker than the design assumes.** The protocol's default `claim`/`update` are unlocked load-then-save; only `FileLeaseStore` overrides with `flock`; no test exercises two writers against the real store (ARCH2-005).

## Two-hour refactor sequence

| # | Change | Risk | Effort | Verification |
|---|---|---|---|---|
| 0 | Fix missing-lease recovery: call `controller.disarm(.watchdog)` before abandoning, keep a stopping lease on failure | Medium (safety path) | 15m | controller-level missing-lease test; code review; no hardware |
| 1 | Extract pure `SessionPolicy`/`SafetyLimits`; use it in arm, tick, watchdog and presentation | Medium (behavior-preserving extraction) | 40m | table tests for AC/battery/charging/unknown/floor/thermal/deadline |
| 2 | Centralize user-facing mode/timer/battery/lid labels in Core; delete `TimerChoice` indirection or reduce it | Low | 20m | label snapshot tests; grep for string duplication |
| 3 | Dedupe `ProcessRunner` + plist writer; remove dead API (`setHelperPID`, `isHealthy`, `loadExistingLease`, `clearLease`, `SleepMode.displayName`) | Low | 20m | temp-dir/fake-runner tests |
| 4 | Move CLI parsing/status DTO into a library; `main.swift` becomes dispatch only | Low-Medium | 25m | parse table tests; `swift test` |
| 5 | Correct ARCHITECTURE/README claims (MenuBarExtra, CLI caffeinate, no-shell-polling) | Low | 10m | grep every claim |

**Do not touch in two hours:** split AppModel into a dozen types; introduce `SleepMechanism`; rewrite installers for atomic swap; unify CLI/GUI session semantics without a product decision; change the lease schema; redesign the panel; signing/CI. Those are multi-day changes and would obscure the safety fix.

## Over/under-abstraction

- Right-sized: `SystemControlling`/`LeaseStoring` seams, `WakeControlState`, `PopoverInteraction`, `LidAwakeURLParser`, and the new `ManualDisarmService`. These are small, pure and tested or testable.
- Over-built: `SessionPresentationInput` has 24 fields and the builder is 344 lines for a 384pt panel; it repeats gates already in AppModel. It is tested and valuable, so keep it, but do not add another presentation model.
- Under-built: no `SessionPolicy`, no `SessionCoordinator`, no installer protocols, and no single diagnostics DTO. AppModel and the CLI each reimplement pieces; policy lives in the app layer while the CLI needs the same rules.

## Scores (0-10)

| Area | Score | Evidence |
|---|---:|---|
| Correctness | 4 | Critical missing-lease recovery gap; CLI arm semantics; otherwise 92 tests pass and core paths are well covered |
| Security | 5 | No network, least-privilege default and scoped sudo are good; global `lidawake://`, private selector, ad-hoc signing, no notarization |
| Test coverage | 4 | Core 83.69% lines; app-target-only ~1.8% (app test binary 25.07% includes linked Core); AppModel 0/1,143 lines; installers, CLI and MenuBarView 0% |
| Architecture | 4 | Clean App→Core direction and protocol seams, but 1,083-line AppModel, policy in App, five-way mechanism switches, duplicated presentation |
| Code quality | 5 | Readable, consistent, well-commented; duplicated process/plist helpers, dead API, 324-line top-level CLI, scattered constants |
| Performance | 5 | 1s UI + 5s lease timers, 1s file reads, measured 2.8% CPU active; launchctl probe reduced but main-thread blocking remains |
| Documentation | 5 | Strong rationale/failure table; stale counts, MenuBarExtra, CLI/caffeinate and no-shell-polling claims (also DOC2-006) |
| UX/DX | 6 | Polished native panel, clear error copy, accessibility labels; `swift run` cannot arm, CLI undocumented, no diagnostics privacy note |
| Reliability | 4 | Watchdog TTL/boot-ID/rollback design is good; missing-lease gap, non-atomic install, CLI inconsistency, single `isBusy` can wedge |
| Maintainability | 4 | Files are small and commented, but AppModel, duplicated policy/presentation/infrastructure and 0% app orchestration coverage dominate |
| CI/CD | 1 | No `.github` workflow; `verify.sh` is hardware-mutating; ad-hoc signing and manual release only |
| Dependency health | 8 | Zero external packages; Foundation/AppKit/SwiftUI/IOKit only; no lockfile/SBOM needed, but toolchain version is only implicit in `Package.swift:1` |

**Bottom line:** the core session/watchdog primitives are decent and the recent extractions (`URLCommand`, `ManualDisarmService`) are the right direction, but the app layer is still a monolith and the missing-lease path breaks the product's central safety promise. Fix that first, then extract policy, then labels/CLI/docs; leave mechanism and installer rewrites for later.
