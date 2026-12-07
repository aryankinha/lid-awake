# Performance & Resource Audit — LidAwake

Measured 2026-12-03 07:45–08:10Z on `audit/multi-agent-review` (HEAD f911828 + concurrently edited working tree). Live session PID 94288, lease present, on battery; **panel closed** (verified: `CGWindowListCopyWindowInfo` says `onscreen=false`, 410×510 window exists). No install/uninstall/sleep changes, no sudo, no powermetrics. Installed app is the Nov 23 universal bundle, so numbers are the *before* build.

## 1. Steady state (13 `top` samples × 5 s + 30 s `ps` delta)

| Metric | min | median | mean | max | Source |
|---|---:|---:|---:|---:|---|
| App CPU | 0.0% | **0.6%** | 0.63% | 1.0% | `top -l 13 -s 5` |
| App CPU (cumulative) | — | **0.83%** | — | — | `ps TIME` +0.25 s / 30 s |
| App RSS | 24.1 MiB | 25.7 MiB | — | 28.0 MiB | 35× `ps` |
| App footprint | — | 38.3 MB | — | 98.1 MB peak | `sample` header |
| Threads | 4 | 5 | — | 5 | `top`, `ps -M` |
| Watchdog CPU | 0.0% | 0.0% | 0.0% | 0.1% | `top` |
| Watchdog RSS | 2.8 MB | 2.8 MB | — | 4.2 MiB | `top`/`ps` |
| App wakeups | — | 2.23 int/s, 0.17 pkg-idle/s | — | — | `proc_pid_rusage` 30 s |

`top` IDLEW rose 509→511 in 60 s (+2/min). `sample 94288 10` showed 0.8% CPU is mostly **offscreen SwiftUI layout**, not the timers: 192 `LayoutEngineBox.sizeThatFits`, 35 display-cycle flushes, 29 `NSHostingView.layout` calls in 10 s. Explicit polling I/O is only ~0.15 ms/s (below). At 0.75%, idle cost ≈ 650 s CPU/day (estimate).

## 2. Timer, polling and spawn costs

| Operation | n | min | median | mean | max |
|---|---:|---:|---:|---:|---:|
| IOKit `snapshot()` (LidAwakeCore) | 1000 | 0.050 ms | 0.068 ms | 0.068 ms | — |
| `lease.load()` (flock+JSON) | 1000 | — | 0.0445 ms | 0.0445 ms | — |
| `loadHealth()` | 1000 | — | 0.0397 ms | 0.0397 ms | — |
| `isHeartbeatFresh()` (incl. bootID sysctl) | 1000 | — | 0.0406 ms | 0.0406 ms | — |
| `lease.save()` atomic+chmod | 200 | — | 0.218 ms | 0.218 ms | — |
| `health.save()` atomic+chmod | 200 | — | 0.219 ms | 0.219 ms | — |
| `/bin/launchctl print` raw exec (Python) | 20 | 2.85 ms | **3.06 ms** | 3.10 ms | 3.79 ms |
| `isLoaded` via Foundation `Process` | 20 | 71.83 ms | **80.18 ms** | 79.92 ms | 91.50 ms |
| Health file read+JSON (Python) | 200 | 0.013 ms | **0.015 ms** | 0.015 ms | 0.089 ms |

**Spawn math.** `renew()` runs every 5 s → 17,280 `launchctl print` spawns/day (86,400/5). Raw exec costs 3.06 ms wall / 1.75 ms child CPU; Foundation `Process` costs 80 ms wall because `waitUntilExit()` alone takes ~69 ms even for `/bin/echo` (run() is 0.3 ms). So baseline = 53 s/day wall at raw cost but **11.5–23 min/day of main-thread block** (in-app `sample` 477/60,000 samples in `waitUntilExit`; standalone 17,280×80 ms = 23.1 min). Current working tree already gates `isLoaded` on a fresh heartbeat (`AppModel.swift:805-820`), so the healthy path should be 0 spawns; **uninstalled/unverified**.

**1 Hz polling.** Active: `store.load()` in `reconcileOwnership()` + `isHeartbeatFresh()` in tick + `isHeartbeatFresh()` in refresh + lease renew every 5 s. Off: `store.load()` + `isHeartbeatFresh()` in refresh. ≈86,400 lease loads and 104k–190k health loads/day, ~9–13 s CPU/day and ~1.2 M open/flock/close syscalls/day. The 1 s timer itself has no tolerance.

**Drift (32 s watch, 50 ms stat poll).** Lease writes 4.966–5.047 s (median 4.998); watchdog heartbeats 5.176–5.205 s (median 5.183, +3.6% from background coalescing). No cumulative drift; TTL 20 s / freshness 15 s still have 3–4× margin.

## 3. Build and package

| Command / artifact | Result |
|---|---|
| `./scripts/build.sh` (warm) | **3.53 s** (Swift build 1.68 s) |
| clean arm64 release (`swift build -c release`, temp scratch) | **10.25 s** |
| `./scripts/build.sh --universal` (warm cache) | 1.90 s incl. zip |
| clean universal (`--arch arm64 --arch x86_64`) | **12.71 s** (user 30.43 s) |
| thin app / executable / helper | 3.0 MB / 1,679,056 B / 503,136 B |
| universal app / executable / helper / zip | 5.1 MB / 3,367,024 B / 1,011,264 B / 2,019,817 B |
| installed app (universal) | 5.0 MB / executable 3.34 MB |
| `lidawake-ctl status` (10 runs) | 0.08–0.13 s, median **0.10 s** |
| app launch proxy | **UNVERIFIED** (would create a second instance / disturb session) |

The universal zip doubles artifact size versus arm64-only; the compiler warns x86_64 is deprecated for the macOS 27 deployment target.

## 4. Long-running risks

- **Atomic writes:** 34,560/day (lease 405 B + health 133 B every 5 s) = ~7.5 s CPU/day, ~9.3 MB/day, ~100k metadata ops; not a wear concern, but avoidable churn.
- **Main-thread blocking:** `Process.waitUntilExit` 69–91 ms, `flock(LOCK_EX)` unbounded, `pmset`/`osascript` synchronous on arm/disarm. No hang observed; the 80 ms probe every 5 s was real in the installed build.
- **Logs:** healthy 54 min = 319 B; worst-case clear-failure loop ≈1.9 MB/day (~695 MB/year), no rotation (`LeaseStore.swift:185-199`; CQ-007).
- **Memory/leaks:** RSS 24–28 MiB over 35 s, footprint 38.3 MB at 54 min; timers/observers use `[weak self]`, app is a singleton. No growth trend, but no long soak or `leaks` run.
- **Timers:** lease 5 s ±1%; watchdog 5.18 s; both no tolerance. TimelineView at 1 Hz keeps re-laying out the closed panel.

## 5. Top opportunities (estimate; before/after required)

1. **Stop 1 Hz work when the panel is closed (PERF2-001).** Gate `TimelineView` on popover visibility or create the hosting view lazily. Before 0.63% median / 0.83% cumulative CPU; target ≤0.2%. Plan: 10 min `ps -o time` delta + `sample` count of `NSHostingView.layout`, panel closed. Estimated saving 0.4–0.7% CPU (~350–600 s/day); low risk, effort M.
2. **Keep the launchctl probe off the main thread (PERF2-002/005).** Source already trusts a fresh heartbeat; additionally make the stale path async with a 1–2 s timeout. Before: 17,280 spawns/day, 0.8% of wall in `waitUntilExit` (~11.5 min/day); after: 0 healthy-path spawns, no main-thread block. Measure on the installed new build with `sample` + a spawn counter; low risk, effort S.
3. **Cut redundant 1 Hz lease/health reads (PERF2-003).** Move external-lease detection to the 5 s timer and cache health for 1 s. Before ~1.2 M file ops and ~9–13 s CPU/day; target ≤20k ops/day. Measure with file-open counters and CPU; low risk, but a foreign session may appear up to 5 s later; effort M.
4. **Coalesce atomic writes (PERF2-004) and set timer tolerances (PERF2-006).** Health every 10 s saves ~3.8 s CPU/day; tolerances 0.1 s/0.5 s cut wakeups (2.23 int/s baseline). Measure rusage wakeups and write latency; keep heartbeat <10 s; effort S.

## 6. Scores (0–10, evidence-based)

| # | Dimension | Score | Evidence |
|---:|---|---:|---|
| 1 | Idle CPU (panel closed) | 3 | 0.6% median, 1.0% max, 650 s/day estimate |
| 2 | Memory footprint | 7 | RSS 24–28 MiB, 38.3 MB footprint, stable 54 min |
| 3 | Wakeups / energy | 5 | 2.23 int/s, 0.17 pkg-idle/s; no powermetrics |
| 4 | Timer efficiency | 4 | 1 Hz tick + 1 Hz TimelineView + 5 s lease; no tolerance |
| 5 | Subprocess cost | 2 | 80 ms Foundation `Process` vs 3.06 ms raw; 17,280/day baseline |
| 6 | File-I/O churn | 5 | 86k lease + 104–190k health loads/day; 34.5k writes/day |
| 7 | Main-thread responsiveness | 4 | 0.8% wall in `waitUntilExit`; flock/pmset unbounded |
| 8 | Build time | 8 | 3.5 s warm, 10.3 s clean arm64, 12.7 s universal |
| 9 | Package size | 6 | 3.0 MB thin vs 5.1 MB universal; x86_64 deprecated |
| 10 | Startup | 5 | CLI 0.10 s; app launch unverified; 2 startup probes |
| 11 | Long-run stability | 6 | No leak trend/54 min; no rotation; no soak |
| 12 | Observability | 3 | No built-in CPU/wakeup counters; diagnostics is state-only |

## 7. Limits

- The session is live, so install/launch A/B and `pmset`/sleep paths were not run; per-op numbers are warm-cache microbenchmarks of the real `LidAwakeCore` types.
- The working tree changed during measurement (other agents); current line numbers are as of 08:03Z and were re-grepped. Installed binary still matches HEAD behavior.
- `proc_pid_rusage` CPU/energy fields were inconsistent on this host (0.7 s vs `ps` 29 s); only its wakeup counters are used. `powermetrics` needs sudo and was skipped.
- The TimelineView wakeup contribution is inferred from layout samples; there is no per-view wakeup counter, and per-view A/B requires a build/install that would disturb the live session.
- During write-up (08:12Z) PID 94288 and its support directory disappeared; not initiated by this agent (only read-only sampling and `dist` builds were run). All measurements above are from 07:45–08:10Z.
