# Test Engineer Report — LidAwake

Baseline: `audit/multi-agent-review` at `f911828` (HEAD), measured from a pristine `git archive HEAD` export in `/tmp/lidawake-baseline` so concurrent edits could not contaminate results. Live session PID 94288 was untouched; no install, uninstall, hardware, power, or sudo command was run. The tree changed during the audit (ManualDisarm, URLCommand, CQ-001 tests); those are not baseline numbers.

## 1. Execution results (HEAD)
| Command | Result | Wall |
|---|---|---|
| `swift test --enable-code-coverage` (run 1) | 65 core + 11 app = **76 passed, 0 failed**; test time 0.011 s / 0.001 s | 14.85 s incl. build |
| `swift test` (runs 2–4) | 76 passed, 0 failed in each run | 7.70 / 1.41 / 1.62 s |
| `swift test --parallel` | 76/76 passed, 0 failed | 10.38 s |
| Current working-tree snapshot (13:24) | 96 core + 11 app = 107 passed, 0 failed | n/a |
**Flakiness: none observed** across 4 serial + 1 parallel runs; zero failures, no retries or order dependence. One test (`testLastStopReasons`) uses `Date()`, but it was stable. The 107-test snapshot includes other agents' in-flight tests, not mine.

## 2. Coverage before (llvm-cov, HEAD, line coverage)
Core test binary (LidAwakeCore):

| File | Lines | Missed | Cover |
|---|---:|---:|---:|
| ClamshellSelector.swift | 31 | 31 | 0.00% |
| LeaseStore.swift | 167 | 9 | 94.61% |
| LoginItemInstaller.swift | 78 | 78 | 0.00% |
| Models.swift | 82 | 24 | 70.73% |
| PmsetController.swift | 64 | 64 | 0.00% |
| SessionController.swift | 263 | 30 | 88.59% |
| SessionPresentation.swift | 256 | 10 | 96.09% |
| SystemMonitor.swift | 115 | 70 | 39.13% |
| Watchdog.swift | 182 | 46 | 74.73% |
| WatchdogInstaller.swift | 118 | 118 | 0.00% |
| **Total** | **1356** | **480** | **64.60%** |

App test binary, LidAwakeApp files only (`-ignore-filename-regex='Tests/|\.build/|LidAwakeCore/'`):

| File (lines) | Cover |
|---|---|
| AppDelegate (27), CaffeinateHelper (27), LidAwakeApp (12) | 0.00% each |
| DesignSystem (519), DiagnosticsView (182), DiagnosticsWindowController (34) | 0.00% each |
| MenuBarController (237), MenuBarIconModel (89), NotificationService (30) | 0.00% each |
| MenuBarView (1073), AppModel (1154, 129 functions) | 0.00% each |
| PopoverInteraction (24), WakeControlState (39) | 100.00% each |
| **Total 3447 app lines / 3384 missed** | **1.83%** |
The quoted 19.55% includes 1,356 LidAwakeCore lines linked into the app binary, not app code. AppModel is linked but never executed; LidAwakeCtl (`main.swift`, 320 lines) is in no test target and is 0% by construction.

## 3. Tests mapped to safety invariants
| Invariant | Evidence at HEAD | Verdict |
|---|---|---|
| Arm writes lease before flag | `testArmClamshellWritesLeaseBeforeSettingFlag` checks final state only | **weak** |
| Failed arm rollback | `testArmFailureKeepsStoppingLeaseWhenRollbackFails`; success/system rollback missing | partial |
| Failed disarm retains stopping lease | `testDisarmFailureKeepsLeaseForWatchdog`, `testFailedDisarmDoesNotRenewAsLive` | pass |
| Missing lease restores flag | no test; probe shows false success | **fail** |
| Ownership fencing | `testRenewalDoesNotRecreateOrReplaceRecoveredLease`; no watchdog race/CLI test | partial |
| Watchdog TTL/PID/boot/deadline | 5 tests (fresh, expired, dead, old boot, deadline) | partial |
| Watchdog battery/thermal | unknown battery only; floor/thermal clears untested | partial |
| Corrupt lease | clamshell path only; pmset/SEC-001 branch untested | partial |
| Helper kill | no test; `isCaffeinate` and `kill` 0% | **fail** |
| Controller battery/thermal/Trip/timer | 11 tests incl. exact floor, AC, charging, 8 h cap | pass |
| External flag / quit guard | controller refuses external system flag; AppModel gates 0% | partial/fail |
| CLI disarm / URL parsing | no CLI target; no HEAD URL test (15 in flight) | **fail** |
| Installer/uninstaller | 0% all four units; no rollback test | **fail** |

## 4. Ten highest-risk untested paths
1. `AppModel.handle(_:)` URL parsing, minutes cap, mode/trip validation, quit route — 0% (AppModel.swift:431-491).
2. Arm preflight: unknown/low battery, thermal, external flag, stale watchdog, missing pmset grant — 0% (AppModel.swift:226-305).
3. Quit guard: active disarm failure, foreign live lease, stopping/corrupt lease, uninstall failure — 0% (AppModel.swift:498-548).
4. `reconcileOwnership` on missing lease abandons the session; probe left `clamshell=true`, watchdog `healthy` (AppModel.swift:890-895).
5. Missing lease/support directory during disarm: false success, no restore; reproduced at HEAD (LeaseStore.swift:74-76; SessionController.swift:125-151).
6. Watchdog stopping/battery-floor/thermal clears: 0% lines, so protection could silently not fire (Watchdog.swift:103-133).
7. Watchdog helper kill: injected `isHelperProcess` never used with a helper PID; PID-reuse safety unproven (Watchdog.swift:42-50,154-159).
8. System-mode arm verification/rollback: pmset success-but-flag-off, rollback success, restore verification all 0% (SessionController.swift:78-99,127-136).
9. CLI disarm ownership: load→clear→save with no fence; no executable test (main.swift:242-277).
10. Installer/privilege failure ordering: delete helper then copy/bootstrap; no rollback test (WatchdogInstaller.swift:32-47; PmsetController.swift:17-46).

## 5. Test plan (exact names; round 2)
**P0 — safety invariants**
- `Tests/LidAwakeAppTests/ArmPreflightTests.swift`: `testPreflightRejectsUnknownBattery`, `testPreflightRejectsBatteryAtFloor`, `testPreflightAllowsChargingAtFloor`, `testPreflightRejectsThermalWhenGuardOn`, `testPreflightRejectsExternalSleepFlag`, `testPreflightRejectsSystemModeWithoutGrant`, `testPreflightRejectsSystemModeUnknownSleepState`, `testPreflightRequiresFreshWatchdogHeartbeat`. Catches a path that arms past a safety gate.
- `QuitGuardTests.swift`: `testQuitDisarmsActiveSession`, `testQuitCancelledWhenDisarmFailsAndHelperKept`, `testQuitBlockedByLiveForeignLease`, `testQuitBlockedByStoppingLease`, `testQuitBlockedByCorruptLease`, `testQuitCancelledWhenWatchdogUninstallFails`. Catches quitting with unresolved recovery.
- `OwnershipReconcileTests.swift`: `testReconcileMissingLeaseRestoresClamshellOrSurfacesError`, `testReconcileDoesNotClearForeignLease`, `testReconcileStopsHelperOnlyAfterOwnershipCheck`. Catches the new flag-left-set bug and foreign disruption.
- `Tests/LidAwakeCoreTests/SessionControllerSafetyTests.swift`: `testArmClamshellObservesLeaseDuringFlagSet`, `testArmSystemModeObservesLeaseDuringFlagSet`, `testArmSystemModeThrowsWhenFlagStaysOff`, `testArmSystemRollbackSuccessClearsLease`, `testArmClamshellRollbackSuccessClearsLease`, `testSystemTickUnknownSleepStateReturnsError`, `testSystemDisarmVerificationFailureKeepsStoppingLease`, `testTripModeArmWithLidAlreadyClosedDisarmsOnFirstOpen`. Catches ordering, ineffective fallback, rollback leaks.
- `Tests/LidAwakeCoreTests/WatchdogSafetyTests.swift`: `testStoppingLeaseClearsClamshell`, `testBatteryFloorClearsClamshell`, `testChargingAtFloorDoesNotClear`, `testThermalSeriousClearsClamshell`, `testThermalGuardOffDoesNotClear`, `testClockMovedBackwardsClears`, `testTTLBoundaryAtTwentySecondsIsHealthy`, `testHelperKillUsesInjectedKillerOnlyForCaffeinate`, `testHelperKillSkippedForPreviousBoot`, `testWriteHealthWritesHeartbeat`, `testWatchdogDoesNotClearNewerLeaseAfterConcurrentRenewal`, `testCorruptLeaseWithPmsetGrantDoesNotClearForeignFlag`. Catches cutoffs, TTL boundaries, wrong-PID kill, stale-read clearing, SEC-001.
- `Tests/LidAwakeCoreTests/ManualDisarmTests.swift` (in flight): keep 11 tests; add `testCLIDisarmUsesManualDisarmService`, `testCLIDisarmRefusesChangedLease`, and parser boundary tests. Catches CQ-002 without real sleep changes.

**P1 — components and edge cases**
- `Tests/LidAwakeCoreTests/InstallerTests.swift`: `testWatchdogInstallBootstrapFailureRestoresPreviousHelper`, `testWatchdogUninstallReturnsFalseWhileLoaded`, `testWatchdogHeartbeatRejectsStaleWrongBootAndKind`, `testLoginItemPlistEscapesPath`, `testLoginItemInstallFailureRemovesPlist`, `testPmsetMapsPasswordRequiredToPermissionMissing`, `testPmsetUsesFixedArgumentsWithoutShell`. Catches CQ-005 and privilege-error misreporting.
- `BatteryReadingTests.swift` + `ModelValueTests.swift`: `testPercentRoundsDownAndClampsCurrentToMax`, `testZeroMaxYieldsUnknownPercent`, `testAbsentSourceIsSkipped`, `testChargingOnlyWhenOnAC`, `testUPSAndInternalBatteryOrdering`, `testSessionConfigClampsFloorAndMaximum`, `testDisarmReasonDisplayNames`, `testErrorDescriptions`, `testLeaseAndHealthCodableRoundTrip`. Catches battery/config/error edges.
- `FileLeaseStoreTests.swift` additions: `testLoadRejectsMalformedJSON`, `testLoadRejectsUnsupportedVersion`, `testClearAllRemovesDirectory`, `testAppendLogCreatesAndAppends`, `testConcurrentUpdatesDoNotLoseWrites`. Catches corrupt-lease and lock races.

**P2 — reporting/UI**
- `Tests/LidAwakeAppTests/AppModelFormattingTests.swift`: `testTimeRemainingClampsAtZero`, `testTimerPresetRoundTrips`, `testExternalSleepDisabledIgnoresOwnedSystemLease`, `testIsArmBlockedMatrix`, `testDiagnosticsJSONContainsRecoveryFields`. Catches wrong countdown/blocked-state copy.
- Shell tests for install/uninstall exit handling (CQ-003/CQ-006) with dummy processes; UI snapshot tests for `MenuBarView`/`DiagnosticsView` only after logic extraction. Not run here because of the live session.

## 6. Hardware-only behavior and fakes
| Hardware-only path | Why unit tests cannot prove it | Fake/injection |
|---|---|---|
| Selector 12 + IOKit snapshot | Kernel effect and real IOPMrootDomain/IOPS state | Keep `SystemControlling`; add `IOKitPropertyReading`/`BatterySourceProviding`; read back `AppleClamshellCausesSleep` |
| `pmset`/`launchctl` | Root/NOPASSWD and real launchd reaping | `CommandExecuting`; inject sudoers path, home/support dirs; separate integration test |
| `proc_pidpath`/`kill`/caffeinate | Real PID reuse, signals, child lifetime | `isHelperProcess` (exists) + `killHelper`; `HelperStarting` |
| Bundle/NSApplication/NSPasteboard/timers | AppKit singletons and UI | Inject resource path, pasteboard, termination closure, clock/scheduler |
| Physical lid/battery/thermal/low-power | Sensor truth and lid switch | Fake `SystemSnapshot` for policy; manual hardware matrix for truth |
Residual untestable here: actual lid-close blocking, real battery/thermal cutoffs, launchd/sudoers, Intel/Rosetta, notarization, and install/uninstall scripts. Tests can prove policy and fencing, not kernel or launchd truth.

## 7. Audit scores (0–10, evidence)
| Dimension | Score | Evidence |
|---|---:|---|
| Suite health | 8 | 76/76 pass, 4 serial + parallel, 0 flakes |
| Core line coverage | 6 | 64.60% (876/1356); 4 core units at 0% |
| AppModel coverage | 0 | 0/129 functions; 1154 lines missed |
| App-target coverage | 1 | 1.83% (63/3447); only Popover/WakeControl |
| Arm/rollback invariants | 4 | ordering test non-observational; system rollback untested |
| Disarm/recovery invariants | 3 | failed-disarm tested; missing lease false success |
| Watchdog safety | 5 | 10 tests; battery/thermal/stopping/helper/corrupt-pmset gaps |
| Ownership fencing | 3 | renewal covered; CLI/reconcile untested; flag-left-set probe |
| CLI testability | 0 | 320 lines, no target, top-level switch |
| Installer/privilege | 1 | all four units 0%; no command injection |
| Determinism | 8 | 5 runs clean; one Date()-based test |
| CI/reproducibility | 1 | no CI; hardware-mutating verify; docs count stale (68 vs 76) |
Average 3.33/10. No "fully tested" claim: 76 tests cover presentation and core happy paths, not app orchestration, CLI, or installer failure paths.

## 8. Residual gaps / limits
- Baseline is HEAD, not the moving tree; the 107-test snapshot was not coverage-measured.
- No hardware test ran; selector 12, real cutoffs, launchd, and sudoers remain unproven.
- AppModel needs extraction/injection first; instantiating it would touch the real support directory and launchd. Test count drift is 76 at HEAD vs 68 in docs.
