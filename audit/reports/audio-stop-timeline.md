# LidAwake 1.4.1 audio-stop timeline audit (HEAD 7acc566, read-only)

Scope: lid close/open during an active session. Timers: `tick` 1s poll (`AppModel.swift:226`), `renew` 5s (`:234`), `attemptDisarm` 5s throttle (`:1018-1027`). No lid event observer — detection is poll-only, so effects start ≤1s after the sensor flips. Defaults: `enabled/dim/stopAudio=true`, dim 20% (`LidFocus.swift:11-21`, `AppModel.swift:98-121`, loaded `:186-203`).

## Lid CLOSE (session active, trip on or off)

| # | When | Event | Sound? | Cite |
|---|------|-------|--------|------|
| 1 | ≤1s after close | `tick→refresh→updateLidFocus→LidFocusController.update` (gate: enabled+session+known+closed) | — | `AppModel.swift:846,892,952,960-972`; `LidFocus.swift:55-68` |
| 2 | same | Brightness capture+persist, `setBrightness(target)` ×1 | silent | `LidFocusEffects.swift:127-146` |
| 3 | same | HAL process list → `eligibleProcesses()` (no pid dedup) | silent | `:161,601-611,666-696` |
| 4 | same | Persist found list before signaling | silent | `:164-166` |
| 5 | same | `captureAudioOriginalsIfNeeded` + `applyMuteSilencer`: `setMuted(true)` ×1 (fallback `setVolume(0)`) | **amp click possible ×1–2** | `:170-173,475-507` |
| 6 | +0.15s | `Thread.sleep` settle | — | `:174` |
| 7 | same | `appPauser`: per known bundle ×2 `osascript` (`get player state`, then `pause` if "playing") | silent if muted | `:177-178,537-554` |
| 8 | same | `SIGSTOP` per found HAL object (duplicate pids possible) | pop **only if unmuted** | `:180-185,698-700` |
| 9 | +≤5s | `renew→lidFocus.refresh()` (5s): fresh-only re-stop; steady state = HAL list only, no signals/mute/scripts | silent normally | `AppModel.swift:895-919`; `LidFocusEffects.swift:202-248` |
| — | never | No notification, no caffeinate start/stop, no unmute on close | — | `notify` only arm `:345`/disarm `:371` |

## Lid OPEN — trip mode ON (default: `tripMode=true`, `AppModel.swift:89-91`)

| # | When | Event | Sound? | Cite |
|---|------|-------|--------|------|
| 1 | ≤1s | `tick→SessionController.tick` returns `.lidOpened` (hasSeenLidClosed) | — | `SessionController.swift:266-276` |
| 2 | same (≥5s throttle) | `disarm`: sleep-bit restore, `caffeinate.stop()` (SIGTERM) | silent | `AppModel.swift:354-386`; `CaffeinateHelper.swift:31-37` |
| 3 | same | `notify("LidAwake is OFF")` with `content.sound=.default` — fires **before** unmute, normally muted out | `.default` sound (device still muted) | `AppModel.swift:371`; `NotificationService.swift:16-29` |
| 4 | same | `refresh→updateLidFocus` gate-off → `restore()`: brightness restore ×1 | silent | `AppModel.swift:385,952`; `LidFocusEffects.swift:254-265` |
| 5 | same | `SIGCONT` every recorded pid (identity-checked), **while still muted** | silent if muted | `:511-521,615-636,702-705` |
| 6 | +0.15s | unmute: `setMuted(orig)` or `setVolume(orig)` fallback ×1; `pausedApps` cleared, **no Play sent** | amp click possible | `:522-533,393-407` |

Trip OFF: no disarm/notify/caffeinate; step 4–6 run from the next `refresh` (`:892`) and the session continues.

Watchdog recovery (owner dead/lease stale): `runOnce` 5s loop calls `recoverIfOwnerGone(false)` (`Watchdog.swift:81-83,214-219`); `clear()` forces restore (`:232-234`) then clears sleep bit + SIGTERMs caffeinate (`:257-262`). Same SIGCONT→unmute order, no notification.

## Direct answers

- **Sound emitters on close:** HAL mute/volume setters (`:494`/`:499`/`:482`, max 2 if mute unsupported), SIGSTOP transients if unmuted (`:182`), app `pause` transients if unmuted. Notifications: none on close. Caffeinate/brightness: silent, and neither toggles on close.
- **Exactly 3?** No code path emits exactly 3 by construction. Closest: pops from N unmuted SIGSTOPs (step 8) with N=3 processes, or setter clicks from apply fallback (2) + a first-`refresh` re-mute retry (≤5s later, only if the first mute failed, `:218-222`).
- **`refresh()`/respawn loops:** steady state no (fresh-empty → nil, `:214-216`). Failure loop yes: a pid whose SIGSTOP fails is dropped from the record (`:237-241`), re-seen as fresh every 5s, re-pausing its app each time (`:223`) — with dedup absent this compounds H3 below. `mute` re-runs only while `mutedApplied==false` (`:218`).
- **Mute before first SIGSTOP?** `apply`: yes if found non-empty (`:170-174` before `:182`), and via didSet toggle-on mid-close it routes through the same `apply` (`AppModel.swift:98-121,956-958`). **Exception:** if mute fails, code continues to pause+SIGSTOP unmuted (`:171-173` only appends an error). `refresh`: only if `mutedApplied!=true` (`:218-222`); a stale recorded device (`:462-464` captures only when nil) or user unmute mid-session means fresh stops run unmuted.
- **Apply while lid OPEN via settings didSet?** No: didSet→`updateLidFocusNow` (`:956-958`)→controller gate requires session+known+closed (`LidFocus.swift:55-63`); open lid → restore-only. Only a stale-snapshot race (<1s poll) could apply briefly. Init assignments don't fire didSet and defaults load at `:186-203`.

## Auto-resume paths on open (ranked)

1. **Non-scriptable apps (browsers etc.) — by design.** Only Music/Spotify/VLC are pauseable (`:538-542`); everything else is SIGSTOP→SIGCONT (`:182`/`:628`) and resumes mid-stream at unmute (`:522`). Evidence strong; this alone explains "music auto-plays" for browser audio.
2. **AppleScript pause silently fails, never verified.** `pause` exit-0 is trusted with no state re-read (`:549-551`); stderr discarded, non-zero→nil (`:563,582`); 2s timeout then SIGKILL (`:569-578`); TCC prompt unanswerable once the lid is closing; exact `"playing"` string gate (`:546-548`); bundleID `""` when HAL reports nil (`:692`) or app renamed. `pausedApps` is recorded (`:52,177`) but restore ignores it (`:530` only clears) — recording is cosmetic.
3. **VLC toggle + duplicate pause calls.** `eligibleProcesses` doesn't dedup pids/bundles (`:601-611`) and `pauseKnownMediaApps` iterates raw bundleIDs (`:544`), so one app can get `pause` twice; VLC's `pause` toggles (UNVERIFIED on user's build), so call 2 resumes it before freezing → SIGCONT auto-plays. Same risk via the refresh failure loop re-pausing every 5s (`:223`).
4. **Apps that start after `apply`** are caught only by 5s `refresh` (`:214-216`); between enumerations they play (muted) and are simply revealed at unmute.
5. **OFF notification sound** (`.default`, `:371`) is normally muted out (step 3 above) — ruled out as the resume cause; it can only pop through if unmute raced ahead via a prior tick `refresh`.

## Hypotheses for the 3 close "bumps" (ranked)

- **H1 (likely): unmuted SIGSTOP pops.** Mute failed/no-op (no default device `:476`, both setters fail `:503-506`, or refresh stale-device `:218`) yet stops proceed (`:180-185`) — pops = stopped processes (3 typical). Against: mute-first works in the common path.
- **H2 (possible): HAL setter clicks.** Apply fallback emits `setMuted`+`setVolume(0)` (`:494,499`); a failed mute retries at first refresh (`:220`). Max ~3 clicks spanning ≤5s. Against: timing/count don't match "3 quick bumps" in the healthy path (1 setter).
- **H3 (possible): audible window before ≤1s poll detection** (`:226`) — normal playback heard while closing, then mute click. Explains "before it closes", not bumps.
- **Ruled out:** notification sound on close (none), caffeinate (silent, arm/disarm only `AppModel.swift:334,367`), brightness (silent).

## Minimal fixes

1. **Dedup + verify pause:** dedup pids in `eligibleProcesses` and bundleIDs in `pauseKnownMediaApps`; re-read player state after `pause`, record only verified-paused (kills H3/VLC toggle-back and most of path 2).
2. **Never SIGSTOP unmuted:** if mute fails in `apply`/`refresh`, abort that process's stop (retry mute next renew) instead of continuing (`:171-185`, `:218-236`); re-read the current default device in `refresh` instead of trusting the recorded one (`:462-464`), and read back `muted==true` before stopping.
3. **Non-scriptable apps:** AppleScript cannot pause browsers — use MediaRemote (`MRMediaRemoteSendCommand`) pause for all NowPlaying apps before freezing, or accept muted-only and document that browser audio resumes at unmute. Until then, path 1 remains by-design.
4. **Break the refresh failure loop:** keep failed pids in the record with backoff; skip re-pausing bundles already in `pausedApps` (`:223-227`).
5. **Notification hygiene:** set `content.sound=nil` while lid-focus is applied (`NotificationService.swift:21`) so the OFF sound can't pop through on any race.
