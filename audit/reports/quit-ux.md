# Quit UX review — HEAD 849f192

Clean Quit is technically correct but under-communicated. It restores sleep and removes the watchdog; force quit/crash deliberately leaves the watchdog, and nothing user-facing explains that. That is a UX/docs defect, not a clean-quit bug.

Baseline note: this reviews HEAD 849f192. Concurrent uncommitted edits in this workspace already add a main menu/Cmd-Q, the clean-vs-force-quit README text, and a new Quit help string; I did not author or edit them. One new wording bug: `README.md:181` says a normal Quit "removes the app"; it removes the watchdog, LaunchAgent and support files, not `~/Applications/LidAwake.app` (`AppModel.swift:480-483`).

## Does "Quit" promise to stop the watchdog?

- Code: yes on clean success. `quit()` -> `shutdown(clean: true)` -> `watchdogInstaller.uninstall()` -> `store.clearAll()` (`AppModel.swift:552-556`, `536-545`); `test-clean-quit.sh:38-52` asserts process, plist and support dir are gone.
- UI at HEAD: no. `.help("Quit LidAwake and restore normal sleep for this session.")` (`MenuBarView.swift:673`) never mentions the background safety check/watchdog; the button is disabled by `model.isBusy` (`:671`). The uncommitted tree already fixes the help copy.
- Docs at HEAD: no. README only says a session stops on "app quit, or a crash/force-quit recovered by a user LaunchAgent watchdog" (`README.md:18`) and "Quit is in the panel footer" (`:67-68`); it never distinguishes clean quit from force quit. The CLI table lists `install-watchdog`/`uninstall-watchdog` (`:124`) without lifecycle. `ARCHITECTURE.md:175` says the watchdog clears after force quit, not that it stays loaded; `SECURITY.md:77` says quit "disarms cleanly" and omits it.
- So the label creates the expectation "no LidAwake process remains"; the docs do not correct it.

## Activity Monitor after each exit

| Exit | LidAwake | lidawake-ctl | caffeinate | LaunchAgent + support |
|---|---|---|---|---|
| Clean quit succeeds | gone | gone | gone | removed |
| Clean quit refused | stays, attention icon | stays | stays unless disarm completed | stays |
| Force quit / SIGKILL | gone | stays | exits via `-w`, or watchdog kills it | stays |
| Crash | gone | stays | exits via `-w`, or watchdog kills it | stays |

`lidawake-ctl` is a different name from `LidAwake`, so searching for "LidAwake" still shows a related process. It is `KeepAlive` (`WatchdogInstaller.swift:127`) and `runForever` loops with no lease (`Watchdog.swift:207-213`), so after force quit/crash it remains indefinitely, not just the ~20 s recovery window. After a clean quit it is gone. The helper exits by `-w` when the app dies (`CaffeinateHelper.swift:4-5,16-17`).

## Missing status and visible failure

- Healthy watchdog has no UI; only unhealthy gets a notice (`MenuBarView.swift:349-358`). `SessionPresentation.swift:249-251` already computes `watchdogText` ("Active"/"Not responding"/"Not installed") but never renders it (only definition/assignment in the tree). Cheapest status fix.
- `watchdogLoaded`/`watchdogHealthy` appear only as raw JSON in Advanced Diagnostics (`AppModel.swift:1020-1022,1097-1099`; `MenuBarView.swift:628-648`). `lidawake-ctl doctor` reports it (`main.swift:220-243`), but at HEAD README troubleshooting never points there for a leftover watchdog.
- Failed Quit only sets `errorMessage` and returns (`AppModel.swift:487-488,503,511,521,528,537-539,553`); `applicationShouldTerminate` returns `.terminateCancel` with no alert (`AppDelegate.swift:22-31`). Panel open -> generic banner (`MenuBarView.swift:327-345,383-392`); panel closed / `lidawake://quit` / logout -> only the attention icon (`AppModel.swift:673,680`), effectively silent. Not acceptable: show an NSAlert or notification.
- At HEAD there is no main menu/Cmd-Q (`git grep mainMenu` empty); the footer is the only quit. A standard Quit item should route through the same guarded handler.

## Busy / lease behavior

- Quit is disabled by `isBusy` (`MenuBarView.swift:671`), covering watchdog repair, Open at Login changes and external-flag clearing (`AppModel.swift:346,379,406`), not arm/disarm. There is no visible reason; Cmd-Q/URL during those windows hits the same hidden error.
- A normal active lease does not block: Quit disarms first (`AppModel.swift:491-505`). It can still block when the lease is unreadable or disarm fails, a lease survives one recovery pass (`:514-523`), a marker remains (`:525-530`), or uninstall fails (`:536-539`). Safe, but "try again" can be a permanent dead end with no "quit and keep the safety check" choice.
- Correct behavior: attempt disarm, then show a modal reason with "Try Again" and "Quit and keep the safety check"; never auto-remove recovery. Busy should say "Finishing safety action…" or queue the quit, not silently disable.

## Recommended minimal changes (no code edits)

1. README Use/Troubleshooting: the working tree already drafts clean-vs-force Quit at `README.md:62-63,180-194`; fix line 181 ("removes the app") and keep "closing the panel is not quitting" plus Open at Login. Ensure the safe `uninstall-watchdog`/full-uninstall path is only given when no session is active and names the three Activity Monitor processes.
2. Quit help is already updated in the working tree (`MenuBarView.swift:673`); keep "restore normal sleep and remove the background safety check."
3. Render the existing `watchdogText` in Diagnostics (and optionally a compact "Safety check" row).
4. Show an NSAlert/notification on any failed quit; never rely on the icon or a closed popover.
5. Explain/queue the busy state; add the confirmed "Quit and keep the safety check" path for an unrecoverable lease. The working tree's new main-menu/Cmd-Q already routes through the guarded handler; keep that.

**Bottom line:** do not make the watchdog exit after force quit — it must stay to clear the sleep override. Fix the words and feedback so "still running" is explainable and removable.
