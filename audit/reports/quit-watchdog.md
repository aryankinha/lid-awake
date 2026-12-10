# Quit / watchdog lifecycle

Read-only audit at HEAD `849f192`, 2026-12-10T14:58Z; refs are HEAD, while `swift test` ran on the concurrently edited worktree (157 core + 12 app, 0 failures). No app/watchdog was killed, installed, uninstalled, armed or power-changed; no LidAwake crash reports.

## Verdict

| Path | GUI app | `lidawake-ctl watchdog` | plist/helper/support | Verdict |
|---|---|---|---|---|
| Clean quit (URL or AppleEvent), guards pass | exits | booted out, exits | removed | **Correct**; observed live |
| Clean quit refused (lease/marker/busy/uninstall) | stays (accessory) | stays | stays | Safety guard; **silent UX bug** |
| SIGTERM (`kill`, `killall`, Activity Monitor Quit) | dies, no delegate cleanup | stays | stays | **Expected** by design |
| SIGKILL / Force Quit / crash | dies | stays; clears lease <=20 s, kills caffeinate | stays | **Expected safety layer** |
| Next login with Open at Login | launched by `open` | reinstalled on app start | recreated | Expected login behavior |
| Two copies (`dist/` + `~/Applications`) | URL quits one; other stays | removed with shared state | removed | Not a lifecycle leak; check exact path |

**Most likely explanation:** the survivor is the watchdog after a non-graceful app exit. With no lease it is an idle safety daemon (`Watchdog.swift:122-128` returns `.healthy`) kept alive by launchd. A successful clean quit does remove it; the live state below shows both states.

## Evidence

- LaunchAgent is `RunAtLoad=true`, `KeepAlive=true`, `ThrottleInterval=10`, `ProcessType=Background` (`WatchdogInstaller.swift:120-134`). launchd starts it at login/bootstrap and restarts it whenever it exits.
- Install is `bootout` then `bootstrap` (`WatchdogInstaller.swift:70-75`). Uninstall is `bootout`, poll `!isLoaded` for 2 s, remove plist/helper (`:81-95`); `isLoaded` is `launchctl print` exit status 0 (`:97-100`).
- Clean quit: `quit()` -> `shutdown(clean:true)` -> disarm/recovery guards -> `uninstall()` -> `store.clearAll()` (`AppModel.swift:485-556`). AppleEvent quit shares that shutdown (`AppDelegate.swift:22-37`); checked by `test-clean-quit.sh:31-56`.
- SIGTERM/SIGKILL never run `applicationShouldTerminate` or `applicationWillTerminate`, so the app cannot uninstall. The watchdog is a separate LaunchAgent and `KeepAlive` restarts it (`test-app-crash.sh:35-52`).
- With SIGKILL and an armed session, the watchdog clears the dead owner's lease within the 20 s TTL and SIGTERMs its recorded caffeinate helper (`Watchdog.swift:177-183,215-260`). With no lease, it only heartbeats.
- The watchdog never launches the GUI app: `/usr/bin/open` appears only in `LoginItemInstaller.swift:40-43`; that job is `RunAtLoad=true`, `KeepAlive=false` (`:44-47`). There is no app LaunchAgent; LaunchServices opens the app only for an explicit `open`/double-click/`lidawake://`.
- Live: 14:54Z `ps` showed PID 46387 (ppid 1) running `.../Application Support/LidAwake/bin/lidawake-ctl watchdog`; `launchctl print gui/502/com.aryankinha.LidAwake.watchdog` was `state = running`, with no `LidAwake` app. At 14:58Z the same probe was status 113, "Could not find service", and plist/helper/support were absent.
- Activity Monitor names the helper **`lidawake-ctl`**, not `LidAwake`. macOS also always runs `/usr/libexec/watchdogd` (PID 572); unrelated. An enabled Open at Login entry may still list "LidAwake" after quit: a preserved preference, not a running app.

## Remaining clean-quit risks (not reproduced)

- `uninstall()` treats any nonzero `launchctl print` as "not loaded", including spawn failure `status = -1` (`WatchdogInstaller.swift:150-168`). A transient probe failure can return true, remove plist/helper and let quit proceed while the job is still loaded; a heartbeat then recreates the support dir (`LeaseStore.swift:134-141,225-228`).
- The poll proves launchd no longer lists the job, not that the PID exited; 2 s is shorter than launchd's default `ExitTimeOut` 5 s. Narrow because `lidawake-ctl` has no SIGTERM handler, but a post-`clearAll()` write is possible.
- A refused quit only sets `errorMessage`; `quit()` returns silently (`AppModel.swift:552-556`). With the popover closed, the user sees an app that "did not quit" (prior CQ3-004/RED3-003).

**Minimal fix only if the matrix proves a leak:** treat only exit 113 as unloaded; capture the job PID before bootout and wait for it to disappear before `clearAll()`; notify on a refused quit. No source change was made.

## Safe test matrix (no session, no power mutation)

Precondition: `lidawake-ctl status` shows no lease, `pmset -g` shows no `SleepDisabled 1`, no app/watchdog running. Never arm.

| # | Action | Expected | Distinguishes |
|---|---|---|---|
| A | `open app`; wait for heartbeat; `open 'lidawake://quit'` | app, watchdog, plist, support gone within 3 s | clean URL quit |
| B | relaunch; `osascript -e 'tell application "LidAwake" to quit'` | same as A | AppleEvent quit |
| C | relaunch; `kill -TERM <app pid>` | app gone; watchdog/plist/support stay | SIGTERM vs clean quit |
| D | relaunch; `kill -KILL <app pid>` | same as C; no relaunch for 10 s | Force Quit/crash leftover |
| E | with C/D watchdog running, `open app`; then A | app reuses watchdog; A removes all | relaunch source is user open, not watchdog |

If A/B leaves the app: quit was refused. If it leaves only `lidawake-ctl`: uninstall false-success/race. If C/D leaves it: expected watchdog behavior.
