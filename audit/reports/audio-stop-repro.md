# Audio-stop empirical repro (2026-12-22 ~10:34-10:36 IST)

Setup: `/tmp/player.html`+`tone.wav` (440Hz loop, vol 0.02, JS title PLAYING/PAUSED),
new Chrome `--user-data-dir=/tmp/chrome-lidawake-test --autoplay-policy=no-user-gesture-required`.
Title confirmed advancing via AppleScript (`PLAYING 0->_1` loop). Temp XCTest
(`TempAudioReproTests`, deleted after) with REAL `LidFocusEffects` mute/pause/signal paths,
settings stopAudio only, dim off, state in `/tmp/lidawake-repro-state/state.json`.
Safety deviation: wrapper around real `CoreAudioProcessStopper` filtered
`runningOutputProcesses()` to `com.google.Chrome.helper` only — plain apply would have
frozen Brave 16370 (see baseline), which was forbidden. Mute/stop/resume signals were real.

## Baseline HAL (running-output, real stopper)
- 10:34:31 list-only run: 3 PIDs — `16370 com.brave.Browser.helper S`,
  `33435 com.google.Chrome.helper SN`, `33653 bundle="" afplay` (transient, gone by 10:34:33).
- 10:35:10 full run: 2 PIDs — Brave 16370 `S`, Chrome helper 33435 `SN`. Volume before:
  `output volume:81, input volume:57, alert volume:100, output muted:false`. Title `PLAYING 1`.

## Timeline (full run)
- 10:35:10.645 APPLY start vol muted:false, title PLAYING 0.
- 10:35:11.340 WRAPPER stop pid=33435, volAtStopCall muted:true (single SIGSTOP).
- 10:35:11.340 APPLY done err=nil; stat(33435)=`TN`; Brave 16370 stat=`S` (never T).
- 10:35:16.8/22.2/27.5/32.9/38.3/43.6 REFRESH x6 (every 5s): err=nil, stopEvents 1->1 each,
  halChrome=[33435] each 1s poll, stat=`TN`, title stuck `PLAYING 1` (audio clock halted).
- 10:35:43.9 FREEZE-END: totalStopEvents=1, uniquePids=[33435], respawns=[].
- 10:35:44.352 RESTORE resume pid=33435; 10:35:44.516 err=nil, muted:false vol 81 restored,
  stat=`SN`. +2s title PLAYING (looping), shell after: PLAYING 0. Brave `S` throughout.

## Verdicts
- Bumps/respawn hypothesis REJECTED for Chrome: 0 new helper PIDs in 30s, 0 extra stops
  across 6 refreshes, exactly 1 mute + 1 stop + 1 resume + 1 unmute. No repeated-freeze
  cycle exists in this path. (Real-session bumps more likely from non-Chrome causes not
  reproduced here — e.g. transient HAL entrants like the 10:34:31 `afplay`, lid-sensor
  apply/restore flapping, or Brave differing from Chrome; all SPECULATIVE, untested.)
- Mute order PROVEN: device already `muted:true` at the SIGSTOP call (10:35:11.340),
  matching `LidFocusEffects.swift:171-185` (mute, 0.15s, pause-check, stop loop).
- Auto-resume PROVEN for browsers: Chrome is not in `pauseKnownMediaApps`
  (`LidFocusEffects.swift:538-542` Music/Spotify/VLC only); the `<audio>` element was
  never paused, only its helper frozen, so SIGCONT+unmute (`:514-528`) resumes playback
  automatically. Title advanced again within 2s of restore with no play command sent.
- HAL includes idle Brave 16370 even with no Brave playback: unfiltered apply would
  SIGSTOP Brave's audio service whenever it lists as running-output. Safety-relevant.

## Music/Spotify AppleScript path (step 5, read-only)
- `pgrep` at 10:35:54: NOT_RUNNING (no Music/Spotify process; Spotify bundle not found
  via mdfind, Music present at `/System/Applications/Music.app` but not running).
  Per instructions neither was launched and no `tell application "Music/Spotify"` call
  was made: UNTESTED.
- Attribution inference (code-read, NOT empirical): `pauseKnownMediaApps` spawns
  `/usr/bin/osascript` as a LidAwake child (`:556-549,558`) with a 2s timeout and stderr
  discarded (`:569-585`); a TCC Automation prompt would therefore block/timeout and the
  pause would silently fail, leaving Music/Spotify to auto-resume after SIGCONT.
  Whether the installed app bundle holds prior Automation grants is unknown.

Cleanup: effects restored (verified above), test Chrome instance quit, temp test +
`/tmp/player.html|tone.wav|chrome-lidawake-test|lidawake-repro-state|repro-test.log`
deleted. No tracked source/test edited; no `lidawake-ctl` on/off/arm/disarm run.
Postscript 10:36:19: device showed muted:true again after our verified unmute at
10:35:47; a live LidAwake session (app 33051 + watchdog, since 10:32, session.json
renewing) and a concurrent `swift test` agent were active — left untouched, cause
not attributed to this repro (our last audio action was the 10:35:44 restore).
