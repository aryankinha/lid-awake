# LidAwake

[![CI](https://github.com/aryankinha/lid-awake/actions/workflows/ci.yml/badge.svg)](https://github.com/aryankinha/lid-awake/actions/workflows/ci.yml)

LidAwake is a menu bar app that keeps a MacBook awake when you close its lid.
Use it for downloads, builds, renders, or other work that should finish in the
background.

It is a small, local, no-telemetry utility. The default mode needs no
administrator access. It is **not** a guarantee that a closed Mac in a bag is
thermally safe, and it is not for life-support or other must-never-sleep systems.

## What it does

- Keeps lid-close sleep disabled with the private IOKit clamshell selector.
- Holds a revocable idle-sleep assertion while a session is armed.
- Stops on a timer, a battery floor, thermal pressure, lid reopen (Trip Mode),
  app quit, or a crash/force-quit recovered by a user LaunchAgent watchdog.
  Boot-scoped ownership markers let the watchdog clear an orphaned override
  without touching sleep state it did not set.
- Shows truthful state from IOKit: global sleep flag, lid state, whether a
  closed lid would sleep, battery, charging, thermal pressure.
- Optionally blocks all sleep with a narrowly scoped `pmset` fallback that
  requires one-time administrator setup.

## Requirements

| Requirement | Notes |
|---|---|
| MacBook with an internal battery | A desktop Mac cannot start a session. |
| macOS 13 Ventura or newer | Built and tested on macOS 27.2 / Apple M3. |
| Xcode 16 or newer | Needed to build from source. |
| Apple silicon or Intel | Universal build is available; physical Intel lid behaviour is not verified by this project. |

## Install

There is no notarized GitHub release yet. Build from source:

1. Install Xcode and open it once.
2. Download or clone this repository.
3. In Terminal, from the repository root:

   ```sh
   ./scripts/install.sh
   ```

The installer builds a release, verifies the ad-hoc signature, installs
`~/Applications/LidAwake.app`, installs the user watchdog LaunchAgent, opens the
app, and verifies the installed executable and helper hashes.

To update, end any active session, download the new source, and run
`./scripts/install.sh` again. The installer refuses to replace a copy while a
session is active or a sleep flag is set outside LidAwake.

## Use

1. Click the LidAwake icon in the menu bar.
2. Choose an **Auto-stop timer** and **Battery limit**.
3. Click **Turn On**.
4. Close the lid after the panel says the session is on.
5. Click **Turn Off** to restore normal sleep.
6. To stop LidAwake itself, click **Quit** in the panel footer or press
   **Cmd-Q**. Closing the panel does not quit the app.

**Trip Mode** (on by default) waits for the first lid close and then turns the
session off when the lid is reopened. Sessions are capped at eight hours.

In **Advanced Settings** you can switch sleep control, enable temperature
protection, configure **Lid-closed focus**, open LidAwake at login, or open
Diagnostics. Quit is in the panel footer.

### Lid-closed focus

While a LidAwake session is active and the lid is closed, LidAwake can dim the
built-in display and **stop audio playback instead of just muting it**, so apps
stop decoding audio and stop draining battery. Both are on by default:

- **Dim display** — selectable 10%, 20%, 30% or 50%; default 20%.
- **Stop audio playback** — ramps the output volume to zero (so freezing does
  not pop through the speakers), pauses Music/Spotify/VLC if they are playing,
  then
  freezes processes that are actively playing output audio (for example a
  browser's audio service) while the lid is closed. Apps that are also using the
  microphone (calls, meetings) are left alone, and system processes are never
  touched. Turn this off if you need audio to keep playing with the lid closed.

When the lid opens, the session ends, the feature is toggled off, or the app
quits, frozen apps are unfrozen and the original brightness/volume are ramped
back. If silencing fails, nothing is frozen (no pops).
Playback is **never auto-resumed**: Music, Spotify and VLC stay paused for you
to press play yourself. Browser tabs have no reliable pause API for this app, so
a browser that was playing resumes when it is unfrozen — pause the tab yourself
if you do not want that. A persisted state record (with process identity checks)
lets the watchdog or the next launch restore everything after a crash or force
quit. External displays are not dimmed. See [AGENT_USAGE.md](AGENT_USAGE.md) for
the agent status fields.

Keep the MacBook on a hard, ventilated surface while it runs with the lid
closed. Do not put an awake Mac in a bag.

## Sleep modes

| Mode | Root needed | Scope | Trade-off |
|---|---|---|---|
| Lid close (default) | No | Only clamshell sleep | Uses a private selector; some Macs/macOS versions may ignore it. Idle sleep is separately held off by `caffeinate` while armed. |
| All sleep (fallback) | Once, for a two-command sudoers rule | Global sleep flag | Blocks low-battery and thermal sleep at the OS level; LidAwake's own guards still run while the app/watchdog are alive. |

Set up the optional fallback only if the default selector does not work on your
Mac:

```sh
sudo ./scripts/install-pmset-fallback.sh
```

This writes exactly this rule and validates it with `visudo`:

```sudoers
<user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Remove it with:

```sh
sudo ./scripts/uninstall-pmset-fallback.sh
```

## Command line

The CLI is bundled at
`~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl`:

```sh
CTL=~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl
"$CTL" status
"$CTL" status --json
"$CTL" doctor
"$CTL" arm --minutes 60 --mode clamshell --trip --battery-floor 20
"$CTL" disarm
"$CTL" help
```

| Command | Purpose |
|---|---|
| `on --minutes N` | Start an app-owned, non-blocking session; survives the caller exiting. |
| `off` | Stop the app-owned session. |
| `status [--json]` | Read live sleep/lid/battery/thermal state and the lease. |
| `status --brief` | One-line JSON for agents/scripts. |
| `agent-help` | Minimal agent command reference. |
| `doctor` | Read-only install/session/watchdog diagnostics; exits non-zero on failures. |
| `clamshell on\|off` | Set or clear the private clamshell override directly. |
| `probe [--json]` | Set/clear the override and print the observed transition. |
| `arm [options]` | Start a session and hold it until it auto-ends. Starts the same revocable `caffeinate` helper as the app. |
| `disarm [--force]` | Clear the session. Refuses a live session owned by another process; `--force` breaks it. |
| `recover` | Run one watchdog recovery pass; clears only marker-proven LidAwake state. |
| `watchdog` | Run the watchdog loop (normally launched by launchd). |
| `install-watchdog` / `uninstall-watchdog` | Manage the user LaunchAgent. |
| `install-login <app>` / `uninstall-login` | Manage the Open at Login item. |
| `version` / `--version` | Print `lidawake-ctl` version. |
| `help` | Print usage; exits 0. |

`arm` options: `--minutes N` (0 means the 8-hour cap; values above 480 print a
warning and are capped), `--mode clamshell|system`, `--trip` / `--no-trip`,
`--battery-floor N` (10–50), `--no-thermal`.

### AI agents

Use `on`, `status --brief` and `off`; they are non-blocking and token-efficient.

```sh
CTL=~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl
"$CTL" on --minutes 90
"$CTL" status --brief
"$CTL" off
"$CTL" agent-help
```

The app owns the session, so it continues if the agent process ends or hits a
usage limit, until the timer or a safety guard stops it. See
[AGENT_USAGE.md](AGENT_USAGE.md) for the JSON schema and failure guidance.

## URL automation

The app registers `lidawake://`:

```text
lidawake://on
lidawake://on?minutes=90&mode=clamshell&trip=1
lidawake://off
lidawake://toggle
lidawake://status
lidawake://quit
```

`minutes=0` means “no timer, use the 8-hour cap”; values above 480 are capped.
Unknown hosts and invalid values are ignored or reported in the panel.

Any local process can invoke a registered URL scheme, so treat `lidawake://` as
a local convenience, not an authenticated control channel. A website may ask
the browser to open it; do not approve that prompt unless you intended to start
a session.

## Troubleshooting

**The icon is missing.** Open `~/Applications/LidAwake.app` and check the menu
bar. If it still does not appear, run `"$CTL" doctor` and include the output in
a bug report (remove anything you consider private).

**“Safety check needs repair.”** Click **Repair** in the panel. The app installs
or restarts the user watchdog and waits for a fresh heartbeat before arming.

**The Mac still sleeps with the lid closed.** The private selector is not
effective on every Mac/macOS combination. Keep the lid open for important work,
or set up the optional All sleep fallback above and test it with a small task.

**“Sleep is already off outside LidAwake.”** Another tool or a manual `pmset`
command set `SleepDisabled 1`. Click **Restore Sleep…** (administrator approval
is required), or run:

```sh
sudo pmset -a disablesleep 0
```

**I see an older interface.** Quit LidAwake, rerun the installer, and open the
copy in `~/Applications`, not an older build in Downloads.

**LidAwake still appears in Activity Monitor after quitting.** A normal Quit
(Cmd-Q or the footer button) stops the app process and removes its
`lidawake-ctl watchdog` helper, the LaunchAgent and the support directory. The
app bundle stays in `~/Applications`. A **Force Quit or crash**
kills only the app; the watchdog deliberately remains to clear an owned sleep
override, and then stays loaded as a safety helper. Check with:

```sh
~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl doctor
```

If no session is active and you want to remove a leftover watchdog, run
`~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl uninstall-watchdog`
or the full uninstaller. Do not remove it while a session is active. Activity
Monitor may show `LidAwake`, `lidawake-ctl`, and `caffeinate`; the latter is the
temporary idle-sleep helper.

## Uninstall

1. Turn off any active session.
2. Run:

   ```sh
   ~/Applications/LidAwake.app/Contents/Resources/uninstall.sh
   ```

The uninstaller stops the app, clears owned sleep state, removes the watchdog,
login item, app, support files and preferences. If the optional All sleep
fallback is installed, it asks for administrator approval to remove the sudoers
rule and boot reset daemon. It never silently clears a `SleepDisabled` flag it
does not own; if one remains it prints the exact command to clear it.

## Build, test, verify

```sh
swift test                 # unit tests
./scripts/build.sh         # release build + ad-hoc signature
./scripts/build.sh --universal
./scripts/verify.sh        # tests, build, signing, lint, secret scan, read-only monitor check
```

`verify.sh` is safe by default and never toggles sleep. The hardware tests
(`test-cli.sh`, `test-lid.sh`, `test-trip.sh`, `test-timer.sh`,
`test-app-crash.sh`, `test-clean-quit.sh`, `test-crash-recovery.sh`) mutate real
sleep state. They refuse to run when a LidAwake lease exists or when `CI=true`.
Run them deliberately on a test Mac:

```sh
./scripts/verify.sh --hardware
```

CI runs unit tests, release build, signature/plist checks, ShellCheck,
SwiftLint and a full-history secret scan on both `macos-15` and
`macos-15-intel` runners. It never touches sleep state.

## Platform support

| Platform | Status |
|---|---|
| Apple silicon MacBook, macOS 27.2 | Tested by the project (physical lid-close, Trip Mode, workload continuity). |
| Apple silicon MacBook, macOS 13–26 | Builds; physical verification is incomplete. |
| Intel MacBook | Universal slice builds; physical lid behaviour is **unverified**. |
| Desktop Mac | Unsupported for sessions (no internal battery). |
| Virtual machine | Not supported; IOKit clamshell state may be absent. |

## Security and privacy

- No telemetry, accounts, analytics or network requests.
- Reads only power/lid/thermal state and its own support files.
- Default path runs as the logged-in user with no root artifacts.
- The optional fallback grants a two-command passwordless `pmset` rule; read
  [SECURITY.md](SECURITY.md) before installing it.
- Builds are ad-hoc signed, not notarized. Download only source you trust and
  build it yourself, or verify the SHA-256 published with a release.

Report vulnerabilities through GitHub’s private vulnerability reporting:
<https://github.com/aryankinha/lid-awake/security/advisories/new>.

## Documentation

- [Architecture](ARCHITECTURE.md)
- [Security notes](SECURITY.md)
- [Test evidence](TEST_RESULTS.md)
- [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md)
- [AI agent usage](AGENT_USAGE.md)
- [Audit report](audit/FINAL_REPORT.md) (multi-agent review, 2026-12)
- [License](LICENSE) (MIT)
