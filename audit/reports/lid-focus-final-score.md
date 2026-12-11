# Lid-closed focus — re-score after fixes

**Verdict: 8/10 overall.** The restore matrix, persistence order and recovery paths now match the brief; the
remaining items are hardening and test depth, not broken behavior.

Safety 9 · Restore 8 · UX 8 · Testability 7 · Scope 8 · **Overall 8**

## Verified in the working tree
- Originals are captured and saved before any hardware write (`LidFocusEffects.swift:66-75`); the record is updated after the sets (`:146`).
- Dim applies only with a captured original; a missing original clears `dimmed` with no false error (`:91-100`, `:185-194`).
- Volume fallback restores volume only; an unreadable mute returns success instead of guessing (`:323-340`).
- Clean quit keeps `lid-focus-state.json` whenever `lidFocus.isApplied` (`AppModel.swift:587-601`); the deletion that lost the record is gone.
- `ownerBootID` is stored and a boot change forces restore before the PID check (`:20,58,399`); device changes are re-muted on refresh (`:150-176`); failures only log (`AppModel.swift:905,963-967`).
- Evidence: `swift test` 179 core + 12 app = 191 pass, 0 failures; Info.plist 1.3.0 / build 5.

## Remaining (non-blocking, code-actionable)
1. **Restore is keyed to a numeric `AudioDeviceID`** (`:323-339`, `:394-408`). IDs are not stable across boots or replugs; a stale ID makes `setMuted` fail forever, so the record never clears — an error line every 1 s after the session and every 5 s in the watchdog — and `focusPending` keeps skipping `clearAll`. ID reuse could write a stale mute to an unrelated device. Fix: persist `kAudioDevicePropertyDeviceUID`, resolve it at restore, treat an absent UID as already restored.
2. **Crash window between the set calls and the second save** (`:75-146`). If the app dies after dimming/muting but before `saveState()`, the record still says `dimmed=false`/`mutedApplied=false`, so `restore()` skips both and deletes the record, leaving the panel dim and output muted. Fix: set the flags and save before the set calls, or restore from the captured originals whenever a record exists (rewriting the original is a no-op if nothing changed).
3. **No effects-layer tests.** Save-before-apply, boot-change restore, nil-mute handling, volume-only fallback and absent-device handling are untested; the 191 tests cover the controller only. `LidFocusEffects` already takes a `stateURL`, so a temp directory suffices.
4. Low: when brightness is unreadable, dim is skipped with no log, so “Dim display” can be on with no effect and no diagnosis (`:91-94`). Log once.

Not a code issue: whether DisplayServices exposes the built-in panel while the lid is shut is still unverified on
hardware; one manual check before the release note promises dimming.
