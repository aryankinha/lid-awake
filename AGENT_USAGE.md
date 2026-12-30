# Using LidAwake from an AI agent

LidAwake can keep a MacBook awake for an agent task and stop itself on a timer,
battery floor, thermal pressure, or lid reopen. The agent-facing commands are
deliberately small and non-blocking.

```sh
CTL=~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl

# Start a 90-minute session and return immediately.
"$CTL" on --minutes 90

# One compact JSON line; poll no faster than every 15–30 s.
"$CTL" status --brief

# Stop now.
"$CTL" off
```

`on` asks the running menu-bar app to own the session. If the app is not running
yet, `on` launches it and waits for the safety watchdog to write its first
heartbeat before arming. The agent process can exit, be killed, or hit a usage
limit without ending the session: the app keeps renewing the lease until the
timer, battery floor, thermal guard, Trip Mode, or an explicit `off`. This is the
recommended mode for agents.

`arm` is the older blocking CLI session. It is useful for foreground scripts
that must watch the session, but it is tied to the calling process; if that
process is killed, the watchdog clears the session after roughly 20 seconds.
Do not use `arm` when the work should continue after the agent exits.

## One-line status

```json
{"active":true,"battery":67,"lid":"closed","mode":"clamshell","power":"battery","remaining":4800,"sleep_blocked":true,"stopping":false,"thermal":"nominal","watchdog":"ok"}
```

| Key | Meaning |
|---|---|
| `active` | A lease exists and LidAwake is armed. |
| `remaining` | Seconds until the deadline; `0` when expired; `null` if no lease. |
| `lid` | `open`, `closed`, or `unknown`. |
| `sleep_blocked` | The active mechanism is currently blocking sleep. For clamshell mode this is the kernel `AppleClamshellCausesSleep=false` property; for system mode it is `SleepDisabled=true`. |
| `power` | `ac`, `battery`, `charging`, or `unknown`. |
| `thermal` | `nominal`, `fair`, `serious`, `critical`, or `unknown`. |
| `watchdog` | `ok`, `stale`, or `missing`. |
| `idle_seconds` | Seconds since the last keyboard/mouse input. Read once at finish; never stored. |
| `stopping` | The session is restoring sleep; do not start new work. |

Exit codes: `0` success, `1` failed/timeout, `64` usage error.

## Recommended agent loop

1. `on --minutes N` with a realistic budget. Do not arm for more than the task
   needs; the hard cap is eight hours.
2. Parse `status --brief`. If `active` is false or `watchdog` is not `ok`, stop
   and report the error instead of retrying in a tight loop.
3. While working, check every 15–30 seconds. If `remaining` is low, extend with
   another `on --minutes N` only if the app is idle; otherwise finish up.
4. If `lid` is `closed`, confirm `sleep_blocked` is true. If it is false, the
   app will disarm on its next tick; keep important work in the foreground.
5. At finish, decide the ping from this one read: user active
   (`idle_seconds` under the threshold, default 120s) → no ping; user inactive
   → ping (rich brief if lid closed and blocked, short text otherwise). The
   Telegram send scripts enforce this gate and fail open on any error.
6. Call `off` when done. A timer will also stop the session if the agent dies.

## Usage limits and failures

- **Agent killed / usage limit:** the app-owned `on` session continues until its
  timer or a safety guard stops it. There is no orphaned CLI process to clean up.
- **App quit or crash:** a clean Quit disarms; a crash is recovered by the
  watchdog within about 20 seconds. Do not assume a session survives the app.
- **Battery/thermal:** the app stops at the configured battery floor and thermal
  pressure even if the agent is gone.
- **Do not disable safety guards** for agent sessions. `on` does not expose
  `--no-thermal`; use the app UI only for deliberate manual overrides.

## Minimal help

```sh
"$CTL" agent-help
```
