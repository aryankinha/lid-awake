# Lid-closed focus — final score (round 3)

**Verdict: 8/10.** The specified restore matrix is implemented and crash-safe; two narrow code gaps and one
test gap remain, none of which leave a mute/brightness change without a recovery path.

Safety 9 · Restore 8 · UX 8 · Testability 7 · Scope 8 · **Overall 8**

## Verified in the current tree
- Originals persist before setters; `dimmed`/`mutedApplied`/`usedVolumeFallback` are written before the set and rolled back on failure (`LidFocusEffects.swift:93,98-99,147-160`). A crash now always leaves a restorable record.
- Unknown lid holds only when master+session gate is on; session end or master off restores through the gate-off branch (`LidFocus.swift:53-74`).
- The watchdog force-restores when it clears a lease, including a hung/expired owner (`Watchdog.swift:222-225`, `LidFocusEffects.swift:47-62`).
- `renew()` re-evaluates gating before `refresh()`, so a lid-open state cannot mute a newly selected device (`AppModel.swift:905-914`).
- dlsym symbols are nil-checked; brightness capture rejects ≤0.01; the target is `min(dim, original)` and read-back rejects an increase (`:255-293`, `:96-108`).
- Quit keeps `lid-focus-state.json` whenever the controller or effects still report applied (`AppModel.swift:587-601`); `isApplied` now includes the effects layer (`LidFocus.swift:44`).
- Evidence: `swift test` 179 core + 12 app = 191 pass, 0 failures; build 1.3.0 / plist build 5.

## Remaining concrete code blockers
1. **Restore still keys on a numeric `AudioDeviceID`** (`LidFocusEffects.swift:360-374`; record `:11-21`). The ID is not stable across boots or re-plugs, and there is no UID lookup or existence check, so `setMuted` on a stale ID fails and the record never clears: retry and an error line every 1 s after the session and every 5 s in the watchdog, and `focusPending` keeps skipping `clearAll`. ID reuse could also write a stale mute to an unrelated device. The new boot-forced restore makes this path more common, not less. Fix: store `kAudioDevicePropertyDeviceUID`, resolve it at restore, treat an absent UID as restored.
2. **The watchdog force-restore runs before the lease ownership check** (`Watchdog.swift:222-225`). `clear()` calls `recoverLidFocus(true)` before `update` decides whether this process still owns the lease. If a newer session owns it, the clear is declined but that session’s record is already restored and deleted, and the app keeps `appliedSettings`, so it will not re-apply and the session silently loses dim/mute. The forced restore is also not scoped to the lease’s `pid`. Fix: run it only after `recovered == true` (inside/after the ownership check) and only for a record whose `ownerPID` matches the cleared lease.
3. **New semantics are untested.** `LidFocusControllerTests` is unchanged since the first feature commit: no test for gate-off restore while the lid is unknown, for `isApplied` including effects, or for the watchdog `force: true` path; the effects layer still has no tests. Testability stays 7 until those exist.
4. Low: the fallback flag is saved after `setVolume(0)` (`:162-165`), so a crash in that window restores the mute instead of the volume; `setBrightness(to: Int)` (`:302-304`) is now dead; a skipped dim due to unreadable brightness logs nothing (`:109-112`).

Not a code issue: the closed-lid DisplayServices path is still unverified on hardware; one manual check remains before
the release note promises dimming.
