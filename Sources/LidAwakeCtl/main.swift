import Foundation
import LidAwakeCore

private let monitor = IOKitSystemMonitor()
private let store = FileLeaseStore()

private func lidFocusEffects() -> LidFocusEffects {
    LidFocusEffects(
        stateURL: store.directory.appendingPathComponent("lid-focus-state.json")
    )
}

private func json<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(value),
          let string = String(data: data, encoding: .utf8) else {
        return "{}"
    }
    return string
}

private struct StatusPayload: Codable {
    var sleepDisabled: Bool
    var sleepDisabledKnown: Bool
    var lidClosed: Bool
    var lidStateKnown: Bool
    var clamshellCausesSleep: Bool
    var clamshellCausesSleepKnown: Bool
    var onAC: Bool
    var batteryPercent: Int?
    var batteryInfoKnown: Bool
    var charging: Bool
    var thermalState: Int
    var lowPowerMode: Bool
    var lease: SessionLease?
    var leaseError: String?
    var watchdogHealth: WatchdogHealth?
    var watchdogLoaded: Bool
}

private func snapshotPayload() -> StatusPayload {
    let snapshot = monitor.snapshot()
    let installer = WatchdogInstaller(store: store)
    let lease: SessionLease?
    let leaseError: String?
    do {
        lease = try store.load()
        leaseError = nil
    } catch {
        lease = nil
        leaseError = error.localizedDescription
    }
    return StatusPayload(
        sleepDisabled: snapshot.sleepDisabled,
        sleepDisabledKnown: snapshot.sleepDisabledKnown,
        lidClosed: snapshot.lidClosed,
        lidStateKnown: snapshot.lidStateKnown,
        clamshellCausesSleep: snapshot.clamshellCausesSleep,
        clamshellCausesSleepKnown: snapshot.clamshellCausesSleepKnown,
        onAC: snapshot.onAC,
        batteryPercent: snapshot.batteryPercent,
        batteryInfoKnown: snapshot.batteryInfoKnown,
        charging: snapshot.charging,
        thermalState: snapshot.thermalState.rawValue,
        lowPowerMode: snapshot.lowPowerMode,
        lease: lease,
        leaseError: leaseError,
        watchdogHealth: try? store.loadHealth(),
        watchdogLoaded: installer.isLoaded
    )
}

private func describe(_ snapshot: SystemSnapshot) -> String {
    "sleepDisabled=\(snapshot.sleepDisabled) "
        + "lidClosed=\(snapshot.lidClosed) "
        + "clamshellCausesSleep=\(snapshot.clamshellCausesSleep)"
}

private func printStatus() {
    let payload = snapshotPayload()
    let clamshell = payload.clamshellCausesSleepKnown
        ? "\(payload.clamshellCausesSleep)"
        : "unknown"
    let battery = payload.batteryPercent.map { "\($0)%" } ?? "n/a"
    let batteryNote = payload.batteryInfoKnown ? "" : " (unknown)"
    print("LidAwake status")
    print("  sleepDisabled:        \(payload.sleepDisabledKnown ? "\(payload.sleepDisabled)" : "unknown")")
    print("  lidClosed:            \(payload.lidStateKnown ? "\(payload.lidClosed)" : "unknown")")
    print("  clamshellCausesSleep: \(clamshell)")
    print("  power:                \(payload.onAC ? "AC" : "Battery") \(battery)\(batteryNote)")
    print("  charging:             \(payload.charging)")
    print("  thermalState:         \(payload.thermalState)")
    if let leaseError = payload.leaseError {
        let oneLine = leaseError.replacingOccurrences(of: "\n", with: " ")
        print("  lease:                corrupt (\(oneLine))")
    } else {
        print("  lease:                \(payload.lease == nil ? "none" : "present")")
    }
    print("  watchdogLoaded:       \(payload.watchdogLoaded)")
    if let lease = payload.lease {
        print("  lease.mode:           \(lease.mode.rawValue)")
        print("  lease.deadline:       \(lease.deadline.map { ISO8601DateFormatter().string(from: $0) } ?? "none")")
        print("  lease.updatedAt:      \(ISO8601DateFormatter().string(from: lease.updatedAt))")
    }
}

private func usage(exitCode: Int32 = 64) -> Never {
    let text = """
    usage: lidawake-ctl <command>

      on --minutes N         Start an app-owned session and return immediately
      off                    Stop the app-owned session and return
      status [--json|--brief]
                             Read live state; --brief is one-line JSON for agents
      agent-help             Minimal commands/JSON for AI agents
      doctor                 Read-only install/session/watchdog diagnostics
      clamshell on|off       Set or clear the private clamshell override
      probe [--json]         Set/clear the override and print state transitions
      arm [options]          Start a blocking CLI-owned session
      disarm [--force]       Clear the current session/override
                             --force breaks a live session owned elsewhere
      recover                Run one watchdog recovery pass (safe, read-back verified)
      watchdog               Run the safety watchdog loop
      install-watchdog       Install the user LaunchAgent from this executable
      uninstall-watchdog     Remove the user LaunchAgent and copied helper
      install-login <app>    Install the app login LaunchAgent
      uninstall-login        Remove the app login LaunchAgent
      version                Show the CLI/app version
      help                   Show this help

    arm options:
      --minutes N            Auto-off after N minutes (default 120)
      --mode clamshell|system
      --trip / --no-trip     Trip Mode (default on)
      --battery-floor N      Battery floor (default 20)
      --no-thermal           Disable the thermal guard
    """
    if exitCode == 0 {
        print(text)
    } else {
        fputs(text + "\n", stderr)
    }
    exit(exitCode)
}

private func currentLease() -> SessionLease? {
    do { return try store.load() } catch { return nil }
}

private func briefStatus() -> BriefStatus {
    BriefStatus(
        snapshot: monitor.snapshot(),
        lease: currentLease(),
        health: (try? store.loadHealth()) ?? nil
    )
}

private func printBrief() {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(briefStatus()),
          let text = String(data: data, encoding: .utf8) else {
        print("{}")
        return
    }
    print(text)
}

private func installedAppURL() -> URL? {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let candidate = executable
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    if FileManager.default.fileExists(
        atPath: candidate.appendingPathComponent("Contents/Info.plist").path
    ) {
        return candidate
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let fallbacks = [
        home.appendingPathComponent("Applications/LidAwake.app"),
        URL(fileURLWithPath: "/Applications/LidAwake.app")
    ]
    return fallbacks.first {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Info.plist").path)
    }
}

private func open(_ target: URL, with app: URL) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-a", app.path, target.absoluteString]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return false
    }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

private func waitForLease(present: Bool, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if (currentLease() != nil) == present { return true }
        Thread.sleep(forTimeInterval: 0.2)
    }
    return (currentLease() != nil) == present
}

private func printAgentHelp() -> Never {
    print("""
    lidawake-ctl — agent commands
      on --minutes N [--mode clamshell|system] [--trip|--no-trip]
      status --brief
      off

    `on` is non-blocking and app-owned: the session survives the agent process
    ending (including a usage-limit kill) until its timer, battery floor or
    thermal guard stops it. `arm` is blocking and tied to the calling process.
    `status --brief` prints one compact JSON line with:
      active stopping mode remaining lid sleep_blocked battery power thermal watchdog

    Exit codes: 0 success, 1 failed/timeout, 64 usage. Poll status no faster
    than every 15–30 s. Docs: AGENT_USAGE.md.
    """)
    exit(0)
}

/// Refuse a selector-level command when another live process owns a session.
/// `clamshell` and `probe` bypass the lease; they must not silently break it.
private func refuseLiveForeignOwner() {
    guard let lease = try? store.load(),
          lease.pid != getpid(),
          !lease.stopping,
          SystemInfo.processIsAlive(lease.pid) else { return }
    fputs(
        "error: session owned by live process \(lease.pid); "
            + "use `disarm --force` first\n",
        stderr
    )
    exit(1)
}

private func printVersion() {
    // The CLI lives in Contents/Resources; Bundle.main is not the app bundle.
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let appBundle = Bundle(
        url: executable
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    )
    let version = appBundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? "dev"
    print("lidawake-ctl \(version)")
}

private func requireClamshellArg(_ args: [String]) -> Bool {
    guard args.count >= 2 else { usage() }
    switch args[1] {
    case "on", "1", "true": return true
    case "off", "0", "false": return false
    default: usage()
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { usage() }

switch command {
case "status":
    let flags = Array(arguments.dropFirst())
    guard flags.allSatisfy({ $0 == "--json" || $0 == "--brief" }),
          !(flags.contains("--json") && flags.contains("--brief")) else { usage() }
    if flags.contains("--brief") {
        printBrief()
    } else if flags.contains("--json") {
        print(json(snapshotPayload()))
    } else {
        printStatus()
    }

case "agent-help":
    printAgentHelp()

case "--version", "version":
    guard arguments.count == 1 else { usage() }
    printVersion()

case "doctor":
    guard arguments.count == 1 else { usage() }
    let snapshot = monitor.snapshot()
    let installer = WatchdogInstaller(store: store)
    var failures = 0
    var warnings = 0

    func pass(_ message: String) { print("  PASS  \(message)") }
    func warn(_ message: String) {
        warnings += 1
        print("  WARN  \(message)")
    }
    func fail(_ message: String) {
        failures += 1
        print("  FAIL  \(message)")
    }

    print("LidAwake doctor")
    print("  boot: \(SystemInfo.bootID)")

    if snapshot.sleepDisabledKnown {
        pass("SleepDisabled reads as \(snapshot.sleepDisabled)")
    } else {
        warn("SleepDisabled is unavailable from IOKit")
    }
    if snapshot.lidStateKnown {
        pass("lid reads as \(snapshot.lidClosed ? "closed" : "open")")
    } else {
        warn("lid state is unavailable from IOKit")
    }
    if snapshot.batteryInfoKnown {
        pass("battery reads as \(snapshot.batteryPercent.map { "\($0)%" } ?? "unknown")")
    } else {
        warn("battery state is unavailable")
    }

    if installer.isLoaded {
        pass("watchdog LaunchAgent is loaded")
    } else {
        fail("watchdog LaunchAgent is not loaded")
    }

    let health = try? store.loadHealth()
    if let health {
        if health.kind != "watchdog" {
            fail("health file kind is \(health.kind), expected watchdog")
        } else if health.bootID != SystemInfo.bootID {
            fail("health file is from a previous boot")
        } else if !HealthFreshness.isFresh(
            now: Date(),
            updatedAt: health.updatedAt,
            maxAge: 15
        ) {
            fail("watchdog heartbeat is stale or future-dated")
        } else {
            pass("watchdog heartbeat is fresh (pid \(health.pid))")
        }
    } else {
        fail("watchdog heartbeat is missing or unreadable")
    }

    let lease: SessionLease?
    do {
        lease = try store.load()
    } catch {
        fail("session lease is unreadable: \(error.localizedDescription)")
        lease = nil
    }

    if let lease {
        print("  ------ session -----")
        print("  mode: \(lease.mode.rawValue)  stopping=\(lease.stopping)  ownsPmset=\(lease.ownsPmset)")
        print("  pid: \(lease.pid)  helper: \(lease.helperPID.map(String.init) ?? "none")")
        if lease.bootID != SystemInfo.bootID {
            warn("lease is from a previous boot")
        }
        if lease.pid > 0, !SystemInfo.processIsAlive(lease.pid) {
            warn("lease owner \(lease.pid) is not running; watchdog recovery is pending")
        }
        if !lease.stopping, Date().timeIntervalSince(lease.updatedAt) > 20 {
            warn("lease has not been renewed for more than 20 s")
        }
        if let deadline = lease.deadline, Date() >= deadline {
            warn("stored deadline has passed")
        }
        if let helperPID = lease.helperPID, helperPID > 0,
           !WatchdogRunner.isCaffeinate(helperPID) {
            warn("helper pid \(helperPID) is not a live caffeinate process")
        }
        if lease.mode == .system, lease.ownsPmset, !PmsetController().isGrantInstalled {
            fail("system-mode lease owns pmset but the sudoers grant is missing")
        }
    } else {
        pass("no session lease")
        if snapshot.sleepDisabledKnown, snapshot.sleepDisabled {
            warn("SleepDisabled is on without a LidAwake lease; it is external")
        }
    }

    if PmsetController().isGrantInstalled {
        pass("optional scoped pmset fallback is installed")
    } else {
        pass("optional scoped pmset fallback is not installed")
    }

    print("  ------ result ------")
    if failures > 0 {
        print("  \(failures) failure(s), \(warnings) warning(s)")
        exit(1)
    }
    print("  OK (\(warnings) warning(s))")
    exit(0)

case "clamshell":
    let enabled = requireClamshellArg(arguments)
    refuseLiveForeignOwner()
    do {
        try monitor.setClamshellOverride(enabled)
        if !enabled {
            try? store.setClamshellOwnedMarker(false)
        }
        print("clamshell override \(enabled ? "ON" : "OFF")")
        print(describe(monitor.snapshot()))
    } catch {
        fputs("error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "probe":
    refuseLiveForeignOwner()
    let before = monitor.snapshot()
    do {
        defer {
            try? monitor.setClamshellOverride(false)
            try? store.setClamshellOwnedMarker(false)
        }
        try monitor.setClamshellOverride(true)
        Thread.sleep(forTimeInterval: 0.5)
        let on = monitor.snapshot()
        try monitor.setClamshellOverride(false)
        Thread.sleep(forTimeInterval: 0.5)
        let off = monitor.snapshot()

        let payload: [String: Any] = [
            "before": [
                "sleepDisabled": before.sleepDisabled,
                "lidClosed": before.lidClosed,
                "clamshellCausesSleep": before.clamshellCausesSleep
            ],
            "afterOn": [
                "sleepDisabled": on.sleepDisabled,
                "lidClosed": on.lidClosed,
                "clamshellCausesSleep": on.clamshellCausesSleep
            ],
            "afterOff": [
                "sleepDisabled": off.sleepDisabled,
                "lidClosed": off.lidClosed,
                "clamshellCausesSleep": off.clamshellCausesSleep
            ]
        ]
        if arguments.contains("--json") {
            let data = try JSONSerialization.data(
                withJSONObject: payload,
                options: [.prettyPrinted, .sortedKeys]
            )
            print(String(data: data, encoding: .utf8) ?? "{}")
        } else {
            print("before:  \(describe(before))")
            print("afterOn: \(describe(on))")
            print("afterOff:\(describe(off))")
        }
    } catch {
        fputs("error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "on":
    var minutes = 120.0
    var mode = SleepMode.clamshell
    var tripMode = true
    var index = 1
    while index < arguments.count {
        switch arguments[index] {
        case "--minutes":
            index += 1
            guard index < arguments.count, let value = Double(arguments[index]),
                  value.isFinite, value >= 0 else { usage() }
            if value > 480 {
                fputs("warning: --minutes is capped at 480 (8 hours)\n", stderr)
            }
            minutes = min(value, 480)
        case "--mode":
            index += 1
            guard index < arguments.count,
                  let value = SleepMode(rawValue: arguments[index]) else { usage() }
            mode = value
        case "--trip":
            tripMode = true
        case "--no-trip":
            tripMode = false
        default:
            usage()
        }
        index += 1
    }

    guard let app = installedAppURL() else {
        fputs("error: LidAwake.app was not found; run scripts/install.sh\n", stderr)
        exit(1)
    }
    let url = AgentControlURL.on(minutes: minutes, mode: mode, tripMode: tripMode)
    guard open(url, with: app) else {
        fputs("error: could not open LidAwake.app\n", stderr)
        exit(1)
    }
    if waitForLease(present: true, timeout: 10) {
        printBrief()
    } else {
        fputs("error: session did not start; check doctor and the panel\n", stderr)
        printBrief()
        exit(1)
    }

case "off":
    guard arguments.count == 1 else { usage() }
    if currentLease() == nil {
        printBrief()
        exit(0)
    }
    guard let app = installedAppURL() else {
        fputs("error: LidAwake.app was not found; use `disarm` for a CLI session\n", stderr)
        exit(1)
    }
    guard open(AgentControlURL.off, with: app) else {
        fputs("error: could not open LidAwake.app\n", stderr)
        exit(1)
    }
    if waitForLease(present: false, timeout: 10) {
        printBrief()
    } else {
        fputs("error: session did not stop; use `disarm` or check the panel\n", stderr)
        printBrief()
        exit(1)
    }

case "arm":
    var minutes = 120.0
    var mode = SleepMode.clamshell
    var tripMode = true
    var batteryFloor = 20
    var thermalGuard = true
    var index = 1
    while index < arguments.count {
        switch arguments[index] {
        case "--minutes":
            index += 1
            guard index < arguments.count, let value = Double(arguments[index]),
                  value.isFinite, value >= 0 else { usage() }
            if value > 480 {
                fputs("warning: --minutes is capped at 480 (8 hours)\n", stderr)
            }
            minutes = min(value, 480)
        case "--mode":
            index += 1
            guard index < arguments.count,
                  let value = SleepMode(rawValue: arguments[index]) else { usage() }
            mode = value
        case "--trip":
            tripMode = true
        case "--no-trip":
            tripMode = false
        case "--battery-floor":
            index += 1
            guard index < arguments.count, let value = Int(arguments[index]),
                  (10...50).contains(value) else { usage() }
            batteryFloor = value
        case "--no-thermal":
            thermalGuard = false
        default:
            usage()
        }
        index += 1
    }

    let installer = WatchdogInstaller(store: store)
    guard installer.isLoaded, installer.isHeartbeatFresh() else {
        fputs("error: safety watchdog is not healthy; run install.sh and retry\n", stderr)
        exit(1)
    }
    if mode == .system, !PmsetController().isGrantInstalled {
        fputs("error: the scoped pmset permission is not installed\n", stderr)
        exit(1)
    }
    let preflightSnapshot = monitor.snapshot()
    if preflightSnapshot.sleepDisabledKnown, preflightSnapshot.sleepDisabled {
        fputs("error: sleep is already off outside LidAwake; clear it first\n", stderr)
        exit(1)
    }
    if case .blocked(let message) = ArmPreflight.evaluate(
        snapshot: preflightSnapshot,
        mode: mode,
        batteryFloor: batteryFloor,
        thermalGuard: thermalGuard
    ) {
        fputs("error: \(message)\n", stderr)
        exit(1)
    }

    let controller = SessionController(system: monitor, leaseStore: store)
    let config = SessionConfig(
        mode: mode,
        duration: minutes * 60,
        batteryFloor: batteryFloor,
        tripMode: tripMode,
        thermalGuard: thermalGuard,
        maxDuration: 8 * 60 * 60
    )

    // Match the app's revocable idle-sleep helper. Without it a CLI arm can
    // idle-sleep even though the clamshell bit is set. `-w` makes caffeinate
    // exit automatically if this process dies; the watchdog can also kill it.
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
    helper.arguments = ["-i", "-w", "\(getpid())"]
    helper.standardInput = FileHandle.nullDevice
    helper.standardOutput = FileHandle.nullDevice
    helper.standardError = FileHandle.nullDevice
    do {
        try helper.run()
    } catch {
        fputs("error: could not start the idle-sleep helper: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
    defer {
        if helper.isRunning { helper.terminate() }
    }

    do {
        let session = try controller.arm(
            config: config,
            helperPID: helper.processIdentifier
        )
        let deadline = session.deadline.map { ISO8601DateFormatter().string(from: $0) } ?? "none"
        print(
            "ARMED mode=\(session.mode.rawValue) trip=\(session.config.tripMode) "
                + "floor=\(session.config.batteryFloor) deadline=\(deadline)"
        )
        while true {
            let lease: SessionLease?
            do {
                lease = try store.load()
            } catch {
                fputs("error: session lease became unreadable; stopping\n", stderr)
                try? controller.disarm(reason: .error)
                exit(1)
            }
            guard let lease, controller.owns(lease) else {
                fputs("error: session ownership changed; stopping\n", stderr)
                // A missing lease is ours to restore; a foreign lease is not.
                try? controller.disarm(reason: .watchdog)
                exit(1)
            }
            if let reason = controller.tick() {
                print("AUTO-DISARM reason=\(reason.rawValue)")
                try controller.disarm(reason: reason)
                break
            }
            controller.renewLease()
            Thread.sleep(forTimeInterval: 5)
        }
    } catch {
        fputs("error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "disarm":
    let options = Array(arguments.dropFirst())
    guard options.allSatisfy({ $0 == "--force" }) else { usage() }
    let force = options.contains("--force")
    do {
        let service = ManualDisarmService(store: store, system: monitor)
        switch try service.run(force: force) {
        case .noSession:
            print("no active session")
        case .disarmed(let forced):
            print(forced ? "disarmed (forced)" : "disarmed")
        case .refusedLiveOwner(let pid):
            fputs(
                "error: session owned by live process \(pid); use --force to break it\n",
                stderr
            )
            exit(1)
        }
    } catch {
        fputs("error: \(error.localizedDescription); lease retained for recovery\n", stderr)
        exit(1)
    }

case "recover":
    let effects = lidFocusEffects()
    let runner = WatchdogRunner(
        leaseStore: store,
        system: monitor,
        recoverLidFocus: { force in effects.recoverIfOwnerGone(force: force) }
    )
    switch runner.runOnce() {
    case .healthy:
        print("nothing to recover")
    case .recovered(let reason):
        print("recovered: \(reason)")
    case .externalStateRetained(let reason):
        print("recovered with external state retained: \(reason)")
    case .clearFailed(let reason):
        fputs("error: recovery failed: \(reason)\n", stderr)
        exit(1)
    }

case "watchdog":
    let effects = lidFocusEffects()
    let runner = WatchdogRunner(
        leaseStore: store,
        system: monitor,
        recoverLidFocus: { force in effects.recoverIfOwnerGone(force: force) }
    )
    runner.runForever()

case "install-watchdog":
    do {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath()
        try WatchdogInstaller(store: store).install(helperSource: executable)
        print("watchdog installed")
    } catch {
        fputs("error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "uninstall-watchdog":
    if WatchdogInstaller(store: store).uninstall() {
        print("watchdog removed")
    } else {
        fputs("error: watchdog did not exit; recovery retained\n", stderr)
        exit(1)
    }

case "install-login":
    guard arguments.count >= 2 else { usage() }
    do {
        try LoginItemInstaller().install(appPath: arguments[1])
        print("login item installed")
    } catch {
        fputs("error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "uninstall-login":
    LoginItemInstaller().uninstall()
    print("login item removed")

case "help", "--help", "-h":
    usage(exitCode: 0)

default:
    usage()
}
