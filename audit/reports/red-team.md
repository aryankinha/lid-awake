# LidAwake Red Team Report

Scope: HEAD `49659e8` plus the uncommitted 13:29 snapshot. Scratch XCTest files
were run only in `/private/var/folders/.../T/lidawake-red.fmnEGm/{head,work,work3,shim}`;
no working-tree edits, no install/uninstall/test-*.sh, no contact with PID 94288
or the live lease. Test bodies: `RedTeamTests`, `RedTeamExtraTests`, `RedTeamRollbackTests`,
`RedTeamCLICorruptTests`, `RedTeamProbeTests`, `RedTeamMarkerTests`, `RedTeamUninstallOrphanTests`,
`RedTeamDisarmFixTests` (temp copies only).
## Verdict table
| ID | Sev | Claim | Verdict |
|---|---|---|---|
| RED2-001 | high | CQ-001: missing dir/lease makes `disarm` false-succeed | **CONFIRMED HEAD**; fixed in 13:29 snapshot |
| RED2-002 | high | CQ-002: CLI disarm breaks live owner / deletes newer lease | **CONFIRMED HEAD**; fenced in 13:29 snapshot |
| RED2-003 | high | Missing lease makes watchdog blind; bit stays set | **CONFIRMED**, still present in snapshot |
| RED2-004 | high | `probe`/`clamshell off` silently break a live session | **CONFIRMED**; lease stays healthy, no recovery |
| RED2-005 | med | Corrupt-lease CLI disarm drops recovery, leaves pmset | **CONFIRMED HEAD**; fixed by ManualDisarm |
| RED2-006 | med | SEC-001: corrupt lease clears external system state | **CONDITIONALLY CONFIRMED** (grant required for pmset) |
| RED2-007 | med | Uninstaller leaves an orphaned bit when no lease exists | **CONFIRMED** regression in 13:29 fence |
| RED2-008 | low | Helper killed before failed restore; name-suffix kill | **CONFIRMED** |
| RED2-009 | low | HEAD uninstaller `pkill -f` kills other app copies | **CONFIRMED HEAD**; fixed by lib.sh |
| RED2-010 | info | URL fuzz (minutes/mode/trip/duplicates/encoding/hosts) | **REFUTED**: no crash or unintended command |
| RED2-011 | info | Arm/rollback/SIGKILL leaves no recovery | **REFUTED**: recovery at every tested point |
| RED2-012 | info | Clock/TTL/sleep-wake edge disarms a live session | TTL boundary OK; post-wake risk **UNVERIFIED** |
## Repro table (all commands from the temp copies)

| # | Exact repro | Observed |
|---|---|---|
| R1 | Arm clamshell with `FileLeaseStore(dir)+FakeSystem`; `removeItem(dir)`; `controller.disarm(.user)` | `RED1 threw=false active=nil calls=[true] dirExists=false` — no throw, bit never cleared. Same with only `session.json` removed: `RED1c ... calls=[true] lease=nil` |
| R1b | After R1 arm, `removeItem(store.leaseURL)`; `WatchdogRunner(...processAlive:{_ in false}).runOnce()` | `RED1b action=healthy calls=[true]` — no recovery |
| R2 | A arms; `store.load()` (CLI); A disarms; B arms; `setClamshellOverride(false)`; `store.save(nil)` | `RED2 ... after=nil bActive=true calls=[true,false,true,false]`, `B.tick=nil`. No-race live break: `RED2b calls=[true,false] lease=nil active=true tick=nil` |
| R3 | Write `corrupt` to `session.json`; FakeSystem `sleepDisabled=true`; watchdog `runOnce()` (sudoers path forced true for HEAD shim) | `SHIM action=recovered clamshell=[false] pmset=[false] sleepDisabled=false`; real host without grant: `EXTRA action=clearFailed(...permissionMissing) clamshell=[false] pmset=[] lease=true` |
| R3b | Snapshot marker test: corrupt file `{"ownsPmset" : true, corrupted`, no marker; inject `pmsetGrantInstalled:{true}` | `MARKER hasMarker=true action=recovered pmset=[false] sleepDisabled=false`; plain `pmset-owned` file behaves the same |
| R4 | Live session; model `probe` (`set true`, `set false`) and `clamshell off`; watchdog `runOnce()` | `PROBE calls=[true,true,false] watchdog=healthy ownerActive=true tick=nil`; `OFF calls=[true,false] lease=true active=true tick=nil` |
| R5 | Corrupt lease; model HEAD CLI `disarm` lines 244-272 | `CLICORRUPT output=disarmed clamshell=[false] pmset=[] sleepDisabled=true leaseFile=false` |
| R6 | Compile local `caffeinate` that sleeps; lease `stopping=true, helperPID=pid`; watchdog clear; separately force selector failure | `RED4 ... aliveAfter=false recognized=true` (unrelated process killed); `RED4b action=clearFailed helperAlive=false leaseExists=true` (bit/lease remain, helper gone) |
| R7 | No lease; `ManualDisarmService.run()` then `run(force:true)` (uninstaller uses the former) | `UNINSTALL plain=noSession calls=[]`; `forced=disarmed(forced:true) calls=[false]` |
| R8 | 40 URL strings through a line-for-line copy of `handle()` | `NaN/inf/1e309/-1` rejected; `1e308/480.0001` clamp 480; `0` unlimited; unknown host/`lidawake:on` ignored; no other command |
| R9 | Claim/selector/pmset-readback failure and three SIGKILL points | `RB claimFail calls=[]`; `RB doubleFail leaseStopping=true` → watchdog recovered; `RB pmsetUnknown calls=[true,false]`; SIGKILL all recovered |
| R10 | TTL 19.9/20/20.01/future; `pmset -g` shows `sleep 1 (sleep prevented by caffeinate)` | `age20=healthy`, `age20.01=recovered("lease expired")`, future=`recovered("clock moved backwards")` |
## Key confirmed details

- **CQ-001 (RED2-001):** a missing `session.json` or directory returns before the
  restore closure; app quit then removes watchdog/support (`AppModel.swift:538-546`).
  The 13:29 fix restores (`calls=[true,false]`); no committed regression test.
- **CQ-002 (RED2-002):** `ManualDisarmService` refuses a live owner (`FIX refused=...`)
  and needs `--force`; a changed lease throws (`testChangedLeaseIsNotCleared`).
  The remaining owner gap is `probe`/`clamshell`, not `disarm`.
- **SEC-001 (RED2-006):** at HEAD the pmset clear is gated only on the sudoers
  file, not on lease ownership. On this host that file is absent, so the
  observable HEAD effect is that a corrupt lease still clears an external
  **clamshell** override and keeps the corrupt lease. The snapshot marker is an
  improvement, but trusts a user-writable `pmset-owned` file and a raw
  `"ownsPmset" : true` substring in a corrupt lease. Same-user only; no EoP.
- **Uninstall (RED2-007):** `noSession` is right for bare `disarm`, but `uninstall.sh:31`
  accepts it and removes watchdog/support, so an orphaned bit remains after
  `clamshell on` or a lost lease.
## Refuted / non-issues

- URL parsing: no crash, no path traversal to another host, no cap bypass. The
  pending `URLCommand` parser lowercases scheme/host (RFC-correct) and has tests.
- Arm rollback: claim failure touches nothing; selector failure retains a
  stopping lease the watchdog clears; pmset read-back failure retains a stopping
  lease; SIGKILL after lease/before flag/after flag recovers. A failed
  `save(stopping)` leaves the old live lease, which expires at the 20 s TTL.
- TTL: exact 20 s is healthy, 20.01 expires; clock-back/forward fails closed.
- Long paths/spaces: `ps -axo pid=,command=` was not truncated on this macOS
  (207-char path observed); `scripts/lib.sh:running_app_pids` matched a path
  with spaces. `pkill -f` substring was the real installer issue (RED2-009).
- PID reuse for a non-`caffeinate` process: not killed (`PIDREUSE alive=true
  recognized=false`). The unsafe part is the path-suffix check, not ordinary
  non-caffeinate reuse.
## Residual attack surface

- Same-user malware can write `session.json`, `watchdog-health.json`, the
  `pmset-owned` marker, the helper, or the LaunchAgent; it can also call selector
  12 or the two granted pmset commands. This is outside any local privilege
  boundary but breaks every "lease is truth" assumption.
- The `lidawake://` scheme remains unauthenticated for arm/quit/status; browser
  prompting is the only gate (SEC-002).
- Lease loss (deletion, cleanup, disk error, CQ-001 chain) leaves an unrecoverable
  kernel bit because no durable armed marker exists.
- `probe`/`clamshell` are documented diagnostic/control commands with no live-session
  guard; `verify.sh` runs them through `test-cli.sh`.
- Helper revocation is path-suffix based and ordered before restore verification.
- Sleep/wake: the wake observer does not renew the lease; hardware sleep was not
  tested under the audit constraint.
## Scores (1-10, evidence-based)

| # | Dimension | Score | Evidence |
|---|---|---:|---|
| 1 | Missing-lease/dir recovery | 2 | RED2-001 false success at HEAD; fixed only in uncommitted snapshot |
| 2 | CLI disarm ownership fencing | 1 | RED2-002 live break and newer-lease deletion at HEAD; pending fix verified |
| 3 | CLI diagnostic command safety | 2 | RED2-004 probe/off leave a fresh lease and a healthy watchdog with the bit off |
| 4 | Watchdog loss-of-lease detection | 2 | RED2-003 `.healthy` on absent lease; still present |
| 5 | Corrupt-lease external-state handling | 4 | RED2-006 HEAD clears clamshell/external pmset with grant; marker heuristic remains |
| 6 | Disarm/rollback failure recovery | 7 | RED2-011 matrix: stopping leases and TTL cover all tested points |
| 7 | Helper revocation correctness | 5 | RED2-008 kill-before-restore and name-suffix; non-caffeinate reuse safe |
| 8 | Installer/uninstaller adversarial behavior | 4 | RED2-007 orphan bit; RED2-009 substring kill; spaces/long paths OK |
| 9 | URL/input validation | 9 | RED2-010 40 cases, no crash/bypass; pending parser tests |
| 10 | Time/battery/thermal/lid fail-closed | 8 | RED2-012 TTL/battery/thermal/lid checks pass; wake integration unverified |
| 11 | Repro/test coverage of attack paths | 3 | CLI/AppModel 0% at HEAD; scratch tests not committed; pending tests help |
| 12 | Safety-model honesty/residual risk | 4 | "Lease is truth" and "no external flag clear" overclaimed; docs/UI say protected when bit can be off |

Average **4.25/10**. All 12 findings are in `audit/raw/red-team.jsonl`.
## Limits

No hardware sleep, lid close, battery/thermal cutoff, sudoers install, or
install/uninstall execution. HEAD CLI paths were modeled line-for-line with
`FileLeaseStore`/`FakeSystem`, not executed against the live session. The 13:29
snapshot changed concurrently; its fix results are from that snapshot only.
