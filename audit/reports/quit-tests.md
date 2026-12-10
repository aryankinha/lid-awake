# Quit-path test coverage (HEAD 849f192)

Read-only review at HEAD 849f192, 2026-12-10. At review start `swift test`: 168 pass (157 core + 11 app), 0 failures; concurrent uncommitted worktree changes (not ours) later added `ApplicationMenu` and now run 169 pass (157 + 12). The app was not running; no quit/kill/install/power command was run.

## Verdict

- **At HEAD, Cmd-Q is the deterministic failure.** `LidAwakeApp.main()` never sets `NSMenu`/`mainMenu`; no `keyboardShortcut`, `performKeyEquivalent`, or `terminate:` responder exists. AppKit routes Cmd-Q through the main menu's Quit item, so Cmd-Q is a no-op and `applicationShouldTerminate` never runs. The concurrent worktree now installs `ApplicationMenu` (Cmd-Q -> terminate) and a popover local monitor; that fixes the binding but is uncommitted and only structurally tested.
- **Every graceful path shares one guard.** URL quit, menu Quit, AppleEvent quit and logout all reach `AppModel.shutdown(clean: true)`. It returns false - so the app stays running - when `isBusy`; `store.load()` throws; any lease remains after one `WatchdogRunner.runOnce()`; either ownership marker exists without a lease; or `watchdogInstaller.uninstall()` returns false. URL/menu show an error; `applicationShouldTerminate` returns `.terminateCancel`.
- **SIGTERM/install bypass the delegate; SIGKILL is watchdog-recovered; logout is untested.** SIGTERM exits with no AppDelegate callbacks, leaving watchdog/lease/support; the KeepAlive watchdog recovers the lease and stays loaded. `kill -9` is covered for lease recovery only.
- **Symptom split:** if `LidAwake` itself is still running, it is the HEAD Cmd-Q no-op or a refused guard; if only `lidawake-ctl` remains, that is the by-design KeepAlive watchdog after SIGTERM/Force Quit/crash.

## Path matrix

| Path | Entry | What actually runs | Current evidence |
|---|---|---|---|
| URL quit | `lidawake://quit`/`exit` -> `application(_:open:)` -> `handle` -> `quit()` | `shutdown(clean:true)` -> `prepareForTermination` -> `terminate`; all cleanup on success, no terminate on false | `test-clean-quit.sh` (happy, armed) |
| Menu Quit | popover `quitButton` -> `model.quit()` | same as URL | none |
| Cmd-Q | key equivalent | HEAD: none, app stays; worktree: main menu Quit + popover local monitor -> `model.quit()` | `ApplicationMenuTests` (structure only, worktree) |
| AppleEvent | `osascript ... quit` / loginwindow quit AE | AppKit quit AE -> `applicationShouldTerminate` -> shutdown; `.terminateNow` or `.terminateCancel` | none |
| SIGTERM | `kill -TERM`; `stop_app_at_path` | default disposition; exit 143; no delegate; KeepAlive watchdog recovers lease within ~5-10 s and stays loaded; support/LaunchAgent remain | dummy AppKit probe in `audit/reports/code-quality.md`; no repo assertion |
| SIGKILL | `kill -9` | immediate death; KeepAlive watchdog recovers lease/helper and stays loaded | `test-app-crash.sh` (hardware) |
| Logout | loginwindow quit AE (SIGKILL fallback) | as AppleEvent; cancel can delay/abort logout; per-user watchdog is booted out with the GUI session | none; explicitly UNVERIFIED |
| Install | `install.sh` -> `stop_app_at_path` TERM + 8 s wait + `check_idle` | delegate cleanup skipped; aborts if lease remains; replaces bundle, re-installs watchdog | none; only process exit checked |
| Uninstall | `uninstall.sh` -> TERM, KILL fallback, `ctl disarm`, `recover`, `uninstall-watchdog` | cleanup independent of the delegate | none |

## Existing coverage

- `scripts/test-clean-quit.sh`: arms 5 min via URL, sends `lidawake://quit`, asserts app/caffeinate/watchdog/plist/support gone, bundle kept, `SleepDisabled` off, CLI status does not recreate support. Hardware/manual; not called by `verify.sh` or CI; happy path only.
- `scripts/test-app-crash.sh` covers SIGKILL recovery; `URLCommandTests.testCommandAliases` only parses `lidawake://exit`; neither executes a quit path.
- `ApplicationMenuTests.testMainMenuHasCmdQQuit` (uncommitted worktree): checks menu item/key/target; does not dispatch Cmd-Q or run termination.
- `SessionControllerTests` disarm tests use `.user`/`.battery`, never `.appQuit`; `AppModel`/`AppDelegate` have no tests.
- `install.sh`/`uninstall.sh`: no behavioral tests; `verify.sh` only runs `bash -n` and resource-layout checks.

## Missing tests

Pure unit (SessionController tests now; guard/delegate tests after extraction):

- `QuitGuardTests.testCancelsWhenBusy` - repair/update window must not quit mid-action.
- `QuitGuardTests.testCancelsOnUnreadableLease` - CQ2-004 corrupt-lease trap.
- `QuitGuardTests.testCancelsWhenLeaseRemainsAfterRecovery` - dead/foreign/stopping lease must block, not lose recovery.
- `QuitGuardTests.testCancelsOnOrphanedMarkerWithoutLease` - marker-only state currently has no recovery pass before cancel.
- `QuitGuardTests.testWatchdogUninstallFailurePreservesSupport` - `clearAll()` must not run after failed bootout.
- `QuitGuardTests.testHappyPathStopsWatchdogThenClearsSupport` - verifies ordering.
- `SessionControllerTests.testAppQuitDisarmRestoresAndClearsLease`, `...testAppQuitDisarmFailureKeepsStoppingLease`, `...testForeignLeaseAtQuitThrowsWithoutClearingLease`; `QuitGuardTests.testForeignLeaseAtQuitStopsOwnHelperAndCancels` - reason-specific restore, cancellation, foreign lease/helper leak.
- `AppDelegateTerminationTests.testShouldTerminateCancelsOnFailedShutdown`, `...testShouldTerminateReturnsNowWhenPrepared`, `...testWillTerminateIsIdempotent` - delegate mapping/double cleanup.

Hosted integration (real NSApplication/launchd in an isolated HOME; not plain XCTest):

- `QuitPathTests.testCmdQQuitsApp` and `...testCmdQWithPopoverOpenConsumesEvent` - the current test only inspects the menu; neither event delivery nor the local monitor is covered.
- `QuitPathTests.testMenuQuitExitsIdleApp` and `...testMenuQuitShowsErrorAndStaysOnCorruptLease`.
- `QuitPathTests.testURLQuitStaysOnCorruptLease` and `...testAppleEventQuitCancelsOnCorruptLease`.
- `QuitPathTests.testSIGTERMLeavesWatchdogAndSupportThenRecovers` (or asserts new handler cleanup) and `...testSIGKILLLeavesWatchdogAndSupportThenRecovers`.
- `QuitPathTests.testLogoutRunsQuitGuardOrCancelsLogout` (manual/VM).
- `QuitPathTests.testInstallReplacesRunningAppWithoutOrphanWatchdog` and `...testUninstallRemovesAppWatchdogAndSupportWhileIdle`.
- `QuitPathTests.testQuitWithHungLaunchctlIsBounded` - catches unbounded `Process.waitUntilExit` in `WatchdogInstaller.uninstall()`; needs an injectable runner seam.

## Can a unit test exercise AppModel's quit guard?

Not as written. `@testable import LidAwakeApp` links (12 app tests in the worktree), but `AppModel()` constructs `FileLeaseStore`, `IOKitSystemMonitor`, `WatchdogInstaller`, `LoginItemInstaller`, `CaffeinateHelper`, and `NotificationService` concretely. `shutdown(clean:true)` probes/removes the real user LaunchAgent and `store.clearAll()` deletes the real support directory; `isBusy`/`controller` are private, `controller.active` cannot be seeded without a real arm, and `quit()` calls `NSApplication.shared.terminate`, which would kill the xctest host. A test run with LidAwake installed could stop the user's real watchdog.

Feasible now: extract a pure `QuitGuard`/`ShutdownPolicy` (state -> allow/cancel plus ordered actions), inject a `QuitCoordinating` protocol into `AppDelegate` (default `AppModel.shared`), and inject a terminate closure into `AppModel`. That makes the guard and delegate mapping real unit tests. Cmd-Q, AppleEvent, logout, SIGTERM and install/uninstall still need a focused hosted harness because they test OS delivery, not Swift decisions.

## Misleading / overclaimed

- `test-clean-quit.sh` is named for "clean quit" but covers only URL quit in a healthy state; it cannot catch menu/Cmd-Q/AppleEvent/SIGTERM/logout or any cancelled quit.
- `CRITIC_REVIEWS.md:277-278` says "handles Cmd-Q through applicationShouldTerminate" - false at HEAD; the worktree adds a menu, but no test proves Cmd-Q delivery or termination.
- `audit/FINAL_REPORT.md` P0 "clean quit" and the PR text imply a general quit guarantee; the only hard evidence is the URL happy path.
- `URLCommandTests.testCommandAliases` only parses `.quit`; citing it as quit coverage would overclaim.
- `test-app-crash.sh` proves watchdog recovery, not graceful quit; it should not substitute for a quit test.
- `test-clean-quit.sh` uses substring `pgrep -f` patterns; it can match a `/Applications` copy and does not prove the installed PID exited.
