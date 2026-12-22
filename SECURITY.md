# LidAwake Security Notes

This is a local personal utility, not a hardened security boundary. It controls
sleep state, not code execution or data access. The notes below describe the
actual trust boundaries and residual risks.

## Supported versions

| Version | Security fixes |
|---|---|
| 1.1.x | Yes |
| 1.0.x | No (upgrade to 1.1.x) |

## Reporting a vulnerability

Use GitHub private vulnerability reporting:
<https://github.com/aryankinha/lid-awake/security/advisories/new>

Do not open a public issue for a vulnerability. Include the version, macOS
version, Mac model, reproduction steps, and the output of:

```sh
~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl doctor
```

Remove anything you consider private before posting. There is no bug bounty and
no guaranteed response time.

## Default path (no administrator access)

- The app calls the private IOKit selector `kPMSetClamshellSleepState` (12) on
  `IOPMrootDomain`. The app runs as the logged-in user; no entitlement check is
  used by the open-source xnu handler.
- No `sudo`, no sudoers file, no root daemon, no kernel extension, no SIP
  change on this path.
- The watchdog is a user LaunchAgent. Its lease, heartbeat and marker files are
  in `~/Library/Application Support/LidAwake` with user-only permissions.
- The watchdog never turns sleep prevention on. It only clears a session whose
  owner stopped renewing the lease, whose stored safety contract expired, or
  whose ownership record is corrupt.
- Boot-scoped `clamshell-owned` and `pmset-owned` markers are written before
  the corresponding mechanism is armed. They let recovery clear an orphaned
  override without guessing about external state.
- Lid-closed focus uses the private DisplayServices brightness API on the
  built-in display. For audio it first ramps the default output volume to zero,
  pauses Music/Spotify/VLC via AppleScript only when they report “playing”
  (permission is preflighted at arm time while the lid is open), then freezes (SIGSTOP)
  same-user processes that CoreAudio reports as actively producing output,
  excluding processes that are also capturing input (calls/meetings), LidAwake
  itself, and system processes. Stopped processes are recorded with bundle
  identity in a `0600` file and unfrozen (SIGCONT) on lid open, session end,
  quit, crash recovery or next launch; a reused PID whose bundle ID no longer
  matches is never signaled. No play command is ever sent: scriptable apps stay
  paused for the user to resume manually. MediaRemote pause was evaluated and
  rejected: `mediaremoted` returns “Operation not permitted” to this ad-hoc
  signed app on macOS 27.

Residual risk: any process already running as the user can call the same private
selector and keep the lid-close sleep override set, or write the user-owned
lease/marker files. The impact is limited to power state (awake/asleep), not
root code execution or file access.

## Optional fallback (administrator access)

`scripts/install-pmset-fallback.sh` runs once as root and writes exactly:

```sudoers
<user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

- No wildcard, wrapper script or shell. `visudo -cf` validates before install.
- The file is `root:wheel 0440`.
- The boot reset script is root-owned `0755`, uses fixed `/usr/bin/pmset`, and
  reads only a user-owned lease for `ownsPmset`. The grantee can already toggle
  the flag while the sudoers rule exists; the boot daemon adds no new primitive
  unless it is left installed after the rule is removed.
- The fallback can be removed with `sudo ./scripts/uninstall-pmset-fallback.sh`.
- Corrupt-lease recovery requires the ownership marker; it does not clear an
  unknown global flag.

Residual risk: a process running as the user can toggle the system-wide sleep
flag through the scoped rule. The worst case is awake/asleep, not root code
execution. The default path does not need this grant.

## URL scheme

`lidawake://on|off|toggle|status|quit` is registered globally. Any local
process can invoke it; a website may ask the browser to open it. There is no
caller authentication. A malicious local app could start an eight-hour session
(battery drain) or quit LidAwake (which disarms cleanly). Treat the URL scheme
as a local convenience, not a privileged control channel. Do not approve a
browser's external-protocol prompt unless you intended to start a session.

## Watchdog and helper integrity

- The watchdog and `caffeinate` helper run as the user. The helper is started
  with `-w <app pid>` so it exits if the app dies; the watchdog can also revoke
  it by PID.
- The watchdog validates the helper path with `proc_pidpath` before signalling
  it, which reduces (but does not eliminate) PID-reuse risk.
- `WatchdogInstaller` stages and byte-compares the helper before replacing the
  running copy.
- Because the helper and LaunchAgent live in user-writable locations, a
  same-user attacker can replace them. This is not a privilege escalation; the
  attacker already has the user's privileges.

## Installer and update integrity

- There is no auto-update, telemetry, account, or network request.
- Builds are ad-hoc signed, not Developer ID signed or notarized. macOS
  Gatekeeper will reject a downloaded build unless the user explicitly opens
  it. Verify the published SHA-256 and build from source when possible.
- The installer refuses to run as root, refuses to replace a copy while a
  session is active or an external sleep flag is set, and verifies the
  installed executable and helper hashes.
- The uninstaller refuses to remove recovery if disarm or watchdog shutdown
  fails. It removes the optional root fallback only with administrator
  approval and does not clear an external `SleepDisabled` flag.

## Data and privacy

- No telemetry, analytics, accounts or network requests.
- No reading of documents, browser data, or personal files.
- The app reads only power/lid/thermal state and its own session files.
- Diagnostics copied by the user contain power state, settings, process IDs,
  file paths and the lease/heartbeat JSON. Treat the clipboard output as local
  diagnostic data and review it before sharing.

## Private API

The clamshell selector is undocumented and may change in a macOS update. The app
detects call failures, verifies the closed-lid property when it can, and exposes
the optional `pmset` fallback. Do not use this app as the only safety mechanism
for a machine that must never sleep (for example, a medical or life-support
system).

## What this document does not claim

- That the private selector works on every Mac or macOS version.
- That the optional fallback has been tested across reboot, FileVault or the
  login window on every supported configuration.
- That an ad-hoc-signed build is safe to download from an untrusted mirror.
