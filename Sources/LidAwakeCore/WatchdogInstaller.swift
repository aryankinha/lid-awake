import Foundation

/// A heartbeat is fresh only when it is in the past and within the age limit.
/// A future timestamp (clock moved backwards) must not resurrect a dead
/// watchdog as healthy.
public enum HealthFreshness {
    public static func isFresh(
        now: Date,
        updatedAt: Date,
        maxAge: TimeInterval
    ) -> Bool {
        let age = now.timeIntervalSince(updatedAt)
        return age >= 0 && age <= maxAge
    }
}

/// Bounded poll for the watchdog's first heartbeat after `launchctl bootstrap`.
/// The watchdog process starts asynchronously, so checking freshness
/// immediately after bootstrap races its first write and fails a cold-start
/// `lidawake-ctl on` with a false "safety check isn't running yet" error.
public enum HeartbeatWait {
    public static func waitUntilFresh(
        timeout: TimeInterval = 3,
        pollInterval: TimeInterval = 0.05,
        now: () -> Date = Date.init,
        sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        isFresh: () -> Bool
    ) -> Bool {
        let deadline = now().addingTimeInterval(timeout)
        while true {
            if isFresh() { return true }
            if now() >= deadline { return false }
            sleep(pollInterval)
        }
    }
}

/// Installs the unprivileged watchdog LaunchAgent and the copied helper.
/// No administrator access is required.
public final class WatchdogInstaller {
    public static let label = "com.aryankinha.LidAwake.watchdog"

    public let store: FileLeaseStore
    public let fileManager = FileManager.default

    public init(store: FileLeaseStore = FileLeaseStore()) {
        self.store = store
    }

    public var supportDirectory: URL { store.directory }
    public var binDirectory: URL { supportDirectory.appendingPathComponent("bin", isDirectory: true) }
    public var helperURL: URL { binDirectory.appendingPathComponent("lidawake-ctl") }
    public var launchAgentURL: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }
    public var logURL: URL { supportDirectory.appendingPathComponent("watchdog.log") }

    public func install(helperSource: URL) throws {
        try fileManager.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: launchAgentURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Stage and verify before replacing the running helper. A failed copy
        // used to remove the old helper first, leaving the LaunchAgent pointing
        // at a missing binary.
        let staged = binDirectory.appendingPathComponent(".lidawake-ctl.new-\(UUID().uuidString)")
        try? fileManager.removeItem(at: staged)
        try fileManager.copyItem(at: helperSource, to: staged)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        let sourceData = try Data(contentsOf: helperSource)
        let stagedData = try Data(contentsOf: staged)
        guard sourceData == stagedData else {
            try? fileManager.removeItem(at: staged)
            throw LidAwakeError.invalidLease("watchdog helper copy verification failed")
        }
        if fileManager.fileExists(atPath: helperURL.path) {
            _ = try fileManager.replaceItemAt(helperURL, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: helperURL)
        }
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)

        let plist = launchAgentPlist()
        try plist.write(to: launchAgentURL, atomically: true, encoding: .utf8)
        try? fileManager.removeItem(at: store.healthURL)

        let domain = "gui/\(getuid())"
        _ = run("/bin/launchctl", ["bootout", "\(domain)/\(Self.label)"])
        let result = run("/bin/launchctl", ["bootstrap", domain, launchAgentURL.path])
        guard result.status == 0 else {
            throw LidAwakeError.pmsetFailed(result.status, "launchctl bootstrap failed: \(result.stderr)")
        }
        // Callers (including the app's URL handler) arm right after install.
        // Wait for the freshly spawned watchdog to prove it is alive instead
        // of racing its first heartbeat file write.
        guard HeartbeatWait.waitUntilFresh(isFresh: { self.isHeartbeatFresh() }) else {
            throw LidAwakeError.watchdogNotInstalled
        }
    }

    /// Returns false when the watchdog could not be confirmed stopped. The
    /// caller must not delete the support directory in that case.
    @discardableResult
    public func uninstall() -> Bool {
        let domain = "gui/\(getuid())"
        _ = run("/bin/launchctl", ["bootout", "\(domain)/\(Self.label)"])
        // Confirm launchd reaped the watchdog instead of relying on a fixed
        // sleep. An in-flight heartbeat must not recreate the cache after
        // store.clearAll().
        let deadline = Date().addingTimeInterval(2)
        while isLoaded && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard !isLoaded else { return false }
        try? fileManager.removeItem(at: launchAgentURL)
        try? fileManager.removeItem(at: helperURL)
        return true
    }

    public var isLoaded: Bool {
        let domain = "gui/\(getuid())"
        return run("/bin/launchctl", ["print", "\(domain)/\(Self.label)"]).status == 0
    }

    public func isHealthy(now: Date = Date(), maxAge: TimeInterval = 15) -> Bool {
        guard isLoaded else { return false }
        return isHeartbeatFresh(now: now, maxAge: maxAge)
    }

    /// Cheap check used by the UI every second. Reads the heartbeat file only;
    /// it does not spawn `launchctl`.
    public func isHeartbeatFresh(now: Date = Date(), maxAge: TimeInterval = 15) -> Bool {
        guard let health = try? store.loadHealth(),
              health.kind == "watchdog" else { return false }
        return health.bootID == SystemInfo.bootID &&
            HealthFreshness.isFresh(now: now, updatedAt: health.updatedAt, maxAge: maxAge)
    }

    private func launchAgentPlist() -> String {
        let arguments = [helperURL.path, "watchdog"]
        let escaped = arguments.map { xmlEscape($0) }.map { "<string>\($0)</string>" }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(Self.label)</string>
            <key>ProgramArguments</key><array>\(escaped)</array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
            <key>ThrottleInterval</key><integer>10</integer>
            <key>ProcessType</key><string>Background</string>
            <key>StandardOutPath</key><string>\(xmlEscape(logURL.path))</string>
            <key>StandardErrorPath</key><string>\(xmlEscape(logURL.path))</string>
        </dict>
        </plist>
        """
    }

    private func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private struct CommandResult {
        var status: Int32
        var stderr: String
    }

    private func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, stderr: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            stderr: String(data: data, encoding: .utf8) ?? ""
        )
    }
}
