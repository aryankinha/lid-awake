# Quit lifecycle — every exit path (HEAD 849f192)

Read-only, 2026-12-10, no app/watchdog launched, killed, installed or armed and no power change. Installed binary
matches `dist/LidAwake.app` (1.1.0); findings describe HEAD 849f192, with the concurrent worktree delta noted.

New evidence: a scratch AppKit app (temp dir, delegate logs `applicationShouldTerminate`/`applicationWillTerminate`)
received `kill -TERM` → exit 143, log contained only `didFinishLaunching`. AppKit does not route SIGTERM to the delegate.
`kill -INT` was ignored (needed SIGKILL). HEAD has no `NSMenu`/`mainMenu` and no signal handlers (`git grep` empty).

## Paths

| # | Path | App exits? | `lidawake-ctl` / plist / support | Mechanism |
|---|---|---|---|---|
| 1 | Footer **Quit** (`MenuBarView.swift:665-677`) | iff `shutdown` true | removed | `AppModel.quit()` 552-556 → `shutdown(clean:true)` 485-546 → `terminate` |
| 2 | **Cmd-Q** | **never at HEAD** | untouched | no main menu, no `.keyboardShortcut`; `applicationShouldTerminate` unreachable |
| 3 | `lidawake://quit` (`AppModel.swift:460-461`) | yes (verified) | removed | same `quit()` as path 1; the only proven clean exit |
| 4 | SIGTERM / SIGKILL / Force Quit | dies, no delegate | **stay forever** | no handler; watchdog is KeepAlive + `runForever` |
| 5 | AppleEvent quit / logout (`AppDelegate.swift:22-31`) | iff `shutdown` true | removed if true | same shutdown; refusal returns `.terminateCancel` |
| 6 | Login / launchd | relaunch at next login only | watchdog `RunAtLoad` restarts it | login item `KeepAlive=false` (`LoginItemInstaller.swift:44-45`) |

## Failure modes

- **F1 Cmd-Q is inert (deterministic at HEAD).** No main menu is ever installed (`LidAwakeApp.swift:6-13`;
  `git grep -e NSMenu -e mainMenu` at HEAD is empty) and the button has no shortcut, so ⌘Q is delivered to a nil menu.
  The accessory app keeps running (`LSUIElement`, `Resources/Info.plist:23-26`); its status item may be hidden in
  menu-bar overflow. *What must be true:* a main menu with a ⌘Q item targeting `terminate:` — exactly what the
  untracked `ApplicationMenu.swift:8-23` now adds, independently confirming the gap. *Minimal test:* launch the
  installed app, open the panel, post a ⌘Q `NSEvent`/CGEvent, assert the PID is unchanged; repeat with the fix.
- **F2 SIGTERM/SIGKILL/Force Quit skip all cleanup (deterministic).** The probe above proves the delegate is never
  called, so `AppModel.swift:536` (`uninstall`) cannot run. *What must be true:* none — this is the observed behavior.
  *Minimal test:* `kill -TERM <exact app pid>`; then `launchctl print gui/$UID/com.aryankinha.LidAwake.watchdog` and
  `pgrep -f 'lidawake-ctl watchdog'` both still succeed, and `~/Library/Application Support/LidAwake` remains.
- **F3 The watchdog has no exit condition (deterministic, by design).** `Watchdog.swift:207-213` loops with no
  app/lease check; `WatchdogInstaller.swift:125-129` sets `RunAtLoad`+`KeepAlive`. Only `AppModel.swift:536` and
  `main.swift:541-547` boot it out. *What must be true:* launchd keeps it registered, which `KeepAlive` guarantees.
  *Minimal test:* after F2, reboot; before opening the app, `launchctl print` is `state = running` because the surviving
  plist runs it at login even though the app is closed. This is the only path that persists across login.
- **F4 A refused quit silently leaves the app (conditional).** `.terminateCancel` at `AppDelegate.swift:30` on any
  false from `shutdown`: busy 486-489, disarm failure 491-505, unreadable lease 507-513, lease surviving one recovery
  pass 514-524, orphan marker 525-530, uninstall failure 536-539. Only `errorMessage` changes; URL/AppleEvent/logout
  show nothing outside the popover. *Permanent case, what must be true:* a system-mode lease (`ownsPmset`) plus a
  missing sudoers grant → `PmsetController.swift:22-31` throws `pmsetPermissionMissing`, `SessionController.swift:174-191`
  keeps a stopping lease and leaves `active` set, so `AppModel.swift:491-505` returns false on every retry.
  *Minimal test:* plant a system lease with `ownsPmset=true` and no grant, `open 'lidawake://quit'`, assert the app PID
  and support directory survive.
- **F5 `isBusy` can wedge every quit (conditional).** `WatchdogInstaller.run` has no timeout (`:150-169`) unlike
  `PmsetController.run` (`:80-90`); `repairWatchdog` (`AppModel.swift:379-399`) and `setLaunchAtLogin` (`:406-429`)
  hold `isBusy` across it, and `shutdown` refuses at 486. The same unbounded `run` is inside `uninstall` (536), so a
  wedged `launchctl` hangs rather than exits. *What must be true:* `launchctl` stops responding. *Minimal test:*
  PATH-shim `launchctl` that sleeps 30 s in a scratch bundle, trigger Repair, click Quit.
- **F6 `uninstall` 2 s window (unproven, not a trigger here).** `uninstall` treats any nonzero `launchctl print` as
  unloaded and waits 2 s (`:81-95`); `isLoaded` conflates spawn failure with absence (`:150-168`). A false success
  deletes plist/helper and lets `clearAll()` run; a still-running heartbeat recreates the directory
  (`LeaseStore.swift:134-141,225-228`). *What must be true:* `bootout` deregisters but the PID outlives 2 s; `lidawake-ctl`
  dies on default SIGTERM, so this is narrow. *Minimal test:* inject an `isLoaded` that stays true, or measure bootout
  latency on a scratch agent; no seam exists today.
- **F7 Login item relaunch is opt-in (expected).** `LoginItemInstaller.swift:40-47` runs `/usr/bin/open <app>` with
  `RunAtLoad=true`, `KeepAlive=false`: no in-session resurrection, one launch at every login while the plist exists
  (a clean quit preserves it by design, `AppModel.swift:480-483`). *Test:* enable it, quit, log out/in, check the PID.
- **Logout/restart: UNVERIFIED.** Same AppleEvent shutdown as F4, inside a tearing-down gui domain. `uninstall` reads
  any nonzero `print` as unloaded, so cleanup usually still proceeds; if loginwindow kills the app first, F2/F3 apply
  and the surviving plist restarts the watchdog at next login. *Minimal test:* log out with the app idle, then check
  `launchctl print` before opening the app.

## Ruled out (no evidence of a defect)

- `terminationPrepared` ordering: prepared is set only after a successful shutdown (`AppModel.swift:552-556`) and
  `applicationShouldTerminate` short-circuits on it (`AppDelegate.swift:23-25`); no double shutdown, no
  cancel-after-prepare.
- `NSApplication.terminate` from async: every caller is main-actor (`MenuBarView.swift:667`, `AppModel.swift:461,555`);
  there is no Task/async terminate at HEAD.
- `caffeinate`: `-i -w <app pid>` exits when the app dies (`CaffeinateHelper.swift:13-29`), so it is not the survivor.

## Bottom line

Only two things can leave the **app** running: a quit that was never delivered (F1) or one refused by `shutdown`
(F4/F5). A surviving **`lidawake-ctl`** is the watchdog after any non-graceful exit (F2/F3) — a recovery layer that
is intentionally separate (`ARCHITECTURE.md:33,78,136`) but has no idle exit and no removal path except a later clean
quit or the uninstaller. `pgrep -fl 'LidAwake|lidawake-ctl'` names the survivor in one step; assign the root cause by
name, not by assumption.
