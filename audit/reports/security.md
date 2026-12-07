# LidAwake Security Audit (STRIDE)
Scope: local macOS menu-bar utility; branch `audit/multi-agent-review`.
Snapshot: HEAD `49659e8` plus uncommitted round-2 edits taken 2026-12-03T07:57:39Z
(local 13:27) into `/private/var/folders/5t/.../T/lidawake-sec-snapshot`;
`SNAPSHOT_MANIFEST.txt` there records the SHA-256 of each reviewed file. Findings
use snapshot line numbers. Other agents were editing concurrently; re-check before
patching.
Assets: power state (clamshell bit, `SleepDisabled`), the user's session
(`~/Library/Application Support/LidAwake`), the user LaunchAgent/helper, the
optional root sudoers/boot daemon, and the app bundle. Adversaries: same-user
malware, other local apps (including sandboxed apps), browser-triggered URLs,
and a user/admin installing the optional fallback. Physical/thermal safety is
in scope as availability/safety, not a code-execution boundary.
## Tools / evidence
- `swift test` at snapshot: 96 tests, 0 failures. `bash -n scripts/*.sh`: clean.
- `shellcheck -x scripts/*.sh`: clean at snapshot (round-0 had 17 style warnings).
- `gitleaks detect --source .` (7 commits) and `gitleaks dir .` (164.95 MB): no leaks.
- `codesign -dvvv`, `codesign --verify --deep --strict`, `spctl --assess`, `otool -L`, `plutil`.
- `visudo -cf` on the generated rule and injection variants; `plutil -lint` on an `&` path.
- Scratch repros: HEAD Watchdog with forced sudoers precondition; real `FileLeaseStore`
  marker forgery; `ManualDisarmService` no-lease path.
- Not run: semgrep (not installed; avoided a heavy install), sudo/root tests,
  install/uninstall/hardware toggles, browser protocol prompts, sandbox test.
  Live session PID 94288 was only read, never disturbed.
## STRIDE threat table
| STRIDE | Boundary / asset | Scenario | Existing control | Residual |
|---|---|---|---|---|
| Spoofing | URL caller | Any app opens `lidawake://on|quit`; no caller identity | Range validation, 8h cap, preflight, browser prompt only | State changes unauthenticated (SEC2-004) |
| Spoofing | Lease/heartbeat | Same-user writes `session.json` or fresh `watchdog-health.json` | ownerID/PID/bootID, `kind`, freshness | No authentication; forgeable (SEC2-009) |
| Tampering | Support dir / helper | Replace helper, edit plist, forge pmset marker | 0700 dir, 0600 files, atomic writes, lock | Same-user writable; marker forgeable (SEC2-001, 009) |
| Repudiation | Logs | Local actions cannot be attributed | 0600 `lidawake.log`; fixed log callers | No audit identity; not a boundary |
| Information disclosure | Diagnostics/clipboard | `lidawake://status` overwrites clipboard with boot ID/PIDs/paths | User-initiated; no secrets/file contents | Nuisance overwrite; false positive |
| Denial of service | App/watchdog | `quit` URL, FIFO/symlink lease, corrupt-lease log loop | Heartbeat, TTL, launchd KeepAlive | Same-user DoS; watchdog can hang on FIFO (SEC2-010) |
| Elevation of privilege | sudoers / root boot | pmset-only grant; boot daemon reads user lease | Exact two-command rule, visudo, 0440, fixed pmset | Root grant/daemon cleanup and input trust (SEC2-002, 005, 008, 012) |
| Physical/thermal | Lid/battery/thermal | Override left set after logout/crash | Battery floor, thermal guard, deadline, 8h cap, watchdog | No logout cleanup; user can disable thermal (SEC2-003, 011) |
## Verified findings
**SEC-001 (answered).** At HEAD the corrupt-lease path cleared the system-wide flag
whenever the sudoers file existed. Repro: scratch HEAD code with only the
sudoers-existence check forced true, throwing lease store, fake system
`sleepDisabled=true` produced `action=recovered("corrupt lease")`,
`pmsetCalls=[false]`, `finalSleepDisabled=false`. Without the grant the real code
produced `clearFailed(pmsetPermissionMissing)` and no pmset call. The snapshot adds
`hasPmsetOwnedMarker()` and removes the blanket pmset clear, so the original medium
issue is **fixed**; it still clears the clamshell bit before any ownership check.
Residual low: the marker is a user-writable 0600 file containing only
`bootID`, and `hasPmsetOwnedMarker()` also trusts raw `"ownsPmset" : true` in a
corrupt lease. A forged marker + corrupt `session.json` reproduced
`hasMarker=true`, `action=recovered`, `pmsetCalls=[false]`. Preconditions: fallback
installed, same-user write (or a stale corrupt system lease), external flag set.
Impact: clears another owner's sleep prevention; no root code execution.

**SEC2-003 (medium, real).** Missing lease + clamshell override set:
`ManualDisarmService.run(force:false)` returned `.noSession` with
`clamshellCalls=[]` and `clamshellCausesSleepAfter=true`. `lidawake-ctl` exits 0;
`uninstall.sh:40` accepts it and removes the watchdog/app/support (`:45-75`);
`AppModel.shutdown` does the same when `load()` is nil. The override survives
without recovery until reboot/manual clear.

**SEC2-005/006 (medium/low, real).** `uninstall.sh` ignores `sudo rm` failure (no
`-e`), can leave the 0440 sudoers rule/boot daemon while printing "removed", and
clears `SleepDisabled` regardless of lease ownership. Current `dist` bundles an
`uninstall.sh` that sources `Contents/Resources/scripts/lib.sh`, but `build.sh:50`
copies no such file; the bundled uninstaller fails before cleanup. `scripts/lib.sh`
is also untracked.

**SEC2-002/004/007/008/009/010 (low, real/hardening).** Boot daemon trusts a
user-writable lease as root (grep `ownsPmset`, no marker/owner/symlink check). URL
scheme is unauthenticated (local app no prompt; browser prompt dependent; sandboxed
deputy UNVERIFIED). Ad-hoc signature, no hardened runtime/notarization; `spctl`
rejected. Root installer uses PATH lookup and unvalidated `REAL_USER`/raw XML path;
visudo rejects newline/space but accepted `evil,root`. Lease/health fields and the
helper are trusted as user-writable control input. `fileExists` then
`Data(contentsOf:)` follows symlinks/FIFOs; a FIFO can hang the watchdog.
## False positives / non-findings
- **Sudoers command injection:** exactly two `pmset -a disablesleep` commands, no
  wildcard/wrapper/shell; `visudo -cf` parsed it OK. Newline/space usernames are
  rejected; a comma list parses but needs a root-created account name (SEC2-008).
- **Log injection:** `appendLog` lacks CR/LF filtering, but no lease/URL/user text
  reaches it; callers use fixed strings/enums and fixed system binaries.
- **XML/plist injection in Swift installers:** `WatchdogInstaller`/
  `LoginItemInstaller` escape `& < > "`; the only raw interpolation is the
  admin-created home path in the root boot plist (fails `plutil -lint`, no code exec).
- **Diagnostics confidentiality:** JSON has power state, boot ID, PIDs, ownerID,
  paths and errors, but no credentials/file contents; clipboard write only.
- **Symlink/TOCTOU as privilege escalation:** all writable paths are same-user
  (support dir, LaunchAgent, helper). No root write path was found; root boot script
  only reads. Severity is DoS/safety, not escalation.
- **Private selector:** selector 12 needs no entitlement, but impact is the clamshell
  power bit only; accepted residual, not a LidAwake code-exec bug.
## 12 security scores (evidence-based; 10 requires hardware/admin/independent proof)
| # | Dimension | Score | Evidence |
|---|---|---:|---|
| 1 | Threat model/documentation | 6 | SECURITY.md good on default path; omits URL/lease/boot trust and wrongly says boot script has no user input (`SECURITY.md:28`) |
| 2 | Least privilege / privilege separation | 7 | Default path unprivileged; optional root scoped to two pmset commands; no setuid/kernel extension |
| 3 | Private IOKit API | 6 | Selector 12 undocumented, no entitlement; physical effect historical, not re-tested; power-state only |
| 4 | URL/IPC authorization | 3 | Global scheme, no caller auth; arm/quit/status; browser prompt only, sandbox case unverified (SEC2-004) |
| 5 | Lease/ownership integrity | 6 | ownerID/PID/bootID fencing, flock, atomic writes, new pmset marker; marker/JSON still user-forgeable (SEC2-001/009) |
| 6 | Root sudoers rule | 8 | Exact two-command NOPASSWD, no wildcard/shell, `visudo -cf`, 0440; injection false positive (SEC2-012) |
| 7 | Root boot-daemon input | 4 | Root reads user-writable lease with grep; no marker/owner/symlink checks; only clears, no code exec (SEC2-002) |
| 8 | Installer/uninstaller integrity | 5 | Signature verified but ad-hoc; no-lease orphan; sudo failure ignored; bundled lib.sh missing (SEC2-003/005/006) |
| 9 | Secret hygiene | 9 | gitleaks 7 commits + 164.95 MB dir: no leaks; no network code/telemetry; no credentials in repo |
| 10 | Signing/provenance/Gatekeeper | 4 | Ad-hoc, TeamIdentifier not set, no hardened runtime/notarization; `spctl` rejected; no checksum (SEC2-007) |
| 11 | Local data permissions/privacy | 8 | Support dir 0700, lease/health/log 0600; `watchdog.log` 0644 but no secrets; diagnostics paths only |
| 12 | Physical/thermal safety | 6 | 8h cap, battery floor, thermal guard, deadline, watchdog; user can disable thermal; no logout cleanup; physical cutoffs unverified (SEC2-011) |

Overall security score: **6/10** (average 6.0). The default path is unusually careful
for a personal utility; the weak areas are authorization of ambient inputs
(URL/lease) and the optional root cleanup path, not memory safety.
## Residual risks and limits
- Same-user malware is outside the trust boundary: it can call selector 12, write
  lease/health/marker/helper, kill the watchdog, or run the two pmset commands.
- The optional fallback was not installed (no `/etc/sudoers.d/lidawake-disablesleep`,
  no boot plist/script), so root behavior is code/logic-verified only.
- Logout/fast-user-switch, real battery-floor, real thermal cutoff and downloaded
  Gatekeeper behavior are UNVERIFIED; no hardware power/sleep mutation was run.
- CI arrived concurrently and was not reviewed; semgrep was not run; no
  sandboxed-app URL test and no browser protocol-prompt test.
- The live session (PID 94288) and installed app were not modified; AGENTS.md's
  post-change install step is intentionally skipped because this audit made no
  source changes and installation would disturb the session.
