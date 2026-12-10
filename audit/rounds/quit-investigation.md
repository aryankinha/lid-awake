# Quit investigation — 2026-12-10

## Report

User: “even when I quit the app, it is still running in the background.”
A clean `lidawake://quit` worked, so this was path-specific. Four reviewers
(lifecycle, launchd/watchdog, QA/UX, test engineering) analysed the paths.

## Confirmed root cause

The app is a custom `NSApplication` accessory (`LidAwakeApp.swift`,
`LSUIElement`) and never installed `NSApp.mainMenu`. AppKit dispatches **Cmd-Q**
through the main menu’s Quit key equivalent. With no menu item, Cmd-Q was a
no-op: `applicationShouldTerminate` never ran, so the app remained running.

Evidence:

1. Launch the installed app; activate it; post Cmd-Q to its PID with
   `CGEvent.postToPid`.
2. Before the fix: app PID remained, watchdog remained, plist remained.
3. `lidawake://quit` and `NSRunningApplication.terminate()` both exited cleanly,
   proving the shutdown implementation itself was sound.
4. After installing `ApplicationMenu`, the same Cmd-Q probe exits the app,
   watchdog, LaunchAgent and support directory.

The log showed the app had been running for ~6 hours after its last session
(`DISARM reason=clamshellIneffective` at 12:43Z), with no lease. That is
consistent with a Cmd-Q that did nothing, not with a failed restore.

## Secondary finding (not a bug)

Force Quit, SIGKILL, SIGTERM, and crash do not run `applicationShouldTerminate`.
The `KeepAlive` watchdog deliberately remains loaded to clear an owned sleep
override, then stays idle with no lease. Activity Monitor shows
`lidawake-ctl`, not `LidAwake`; clean Quit removes it. This is documented in
README troubleshooting and CHANGELOG 1.1.1. Do not make the watchdog exit on
force quit; it is the safety layer.

## Changes

- `Sources/LidAwakeApp/ApplicationMenu.swift`: standard main menu with
  `Quit LidAwake` (`Cmd-Q`) targeting `NSApplication.terminate(_:)`.
- `AppDelegate.applicationDidFinishLaunching`: installs the menu.
- `MenuBarController`: a key popover also routes Cmd-Q through the same clean
  shutdown, so it works when the accessory app is not frontmost.
- `MenuBarView`: Quit help now says it removes the background safety check.
- `README.md`: clean quit vs Force Quit/crash/watchdog distinction, Activity
  Monitor names, `doctor` and `uninstall-watchdog` guidance.
- `CHANGELOG.md` / `Info.plist`: 1.1.1 (build 3).
- `Tests/LidAwakeAppTests/ApplicationMenuTests.swift`: asserts the Cmd-Q menu
  item, modifier, action and target.

## Verification

- 169 tests pass (157 core + 12 app), including the new menu test.
- Manual Cmd-Q on the installed app exits app, watchdog, plist and support.
- 10 consecutive clean URL quits (launch → quit) left no app or watchdog.
- URL quit, AppleEvent quit, and Cmd-Q all exit cleanly.
- Force-quit leaves only `lidawake-ctl` (expected, documented); cleanup was
  performed with a subsequent clean launch/quit.
- `scripts/verify.sh` PASS; final universal 1.1.1 installed and hash-matched (`23dd0dfe…`).

## Residual

- `test-clean-quit.sh` still covers only URL quit; a hosted quit-path harness
  is future work (`QUIT-005`).
- `WatchdogInstaller.uninstall` has a narrow nonzero-status/2 s race
  (`QUIT-004`, not reproduced in 10 iterations).
- Refused quit feedback is still weak when the popover is closed (`QUIT-003`).
