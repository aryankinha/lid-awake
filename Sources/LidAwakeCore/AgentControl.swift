import CoreGraphics
import Foundation

/// One-line, low-token status intended for agents. Keys are stable and
/// documented in AGENT_USAGE.md.
public struct BriefStatus: Codable, Equatable, Sendable {
    public var active: Bool
    public var stopping: Bool
    public var mode: String?
    public var remaining: Int?
    public var lid: String
    public var sleepBlocked: Bool
    public var battery: Int?
    public var power: String
    public var thermal: String
    public var watchdog: String
    /// Seconds since the last keyboard/mouse input (0 = user just active).
    /// Read on demand only; nothing about user activity is stored.
    public var idleSeconds: Int

    private enum CodingKeys: String, CodingKey {
        case active
        case stopping
        case mode
        case remaining
        case lid
        case sleepBlocked = "sleep_blocked"
        case battery
        case power
        case thermal
        case watchdog
        case idleSeconds = "idle_seconds"
    }

    public init(
        snapshot: SystemSnapshot,
        lease: SessionLease?,
        health: WatchdogHealth?,
        now: Date = Date(),
        idleSeconds: Int = BriefStatus.currentIdleSeconds()
    ) {
        self.idleSeconds = max(0, idleSeconds)
        active = lease != nil
        stopping = lease?.stopping ?? false
        mode = lease?.mode.rawValue
        if let deadline = lease?.deadline {
            remaining = max(0, Int(deadline.timeIntervalSince(now).rounded(.down)))
        } else {
            remaining = nil
        }

        if !snapshot.lidStateKnown {
            lid = "unknown"
        } else {
            lid = snapshot.lidClosed ? "closed" : "open"
        }

        if let lease {
            switch lease.mode {
            case .system:
                sleepBlocked = snapshot.sleepDisabledKnown && snapshot.sleepDisabled
            case .clamshell:
                sleepBlocked = snapshot.clamshellCausesSleepKnown &&
                    !snapshot.clamshellCausesSleep
            }
        } else {
            sleepBlocked = false
        }

        battery = snapshot.batteryPercent
        if !snapshot.batteryInfoKnown {
            power = "unknown"
        } else if snapshot.charging {
            power = "charging"
        } else if snapshot.onAC {
            power = "ac"
        } else {
            power = "battery"
        }

        switch snapshot.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }

        if let health,
           health.kind == "watchdog",
           health.bootID == SystemInfo.bootID,
           HealthFreshness.isFresh(now: now, updatedAt: health.updatedAt, maxAge: 15) {
            watchdog = "ok"
        } else if health != nil {
            watchdog = "stale"
        } else {
            watchdog = "missing"
        }
    }

    /// Seconds since last HID input, via the public CoreGraphics API.
    /// No permission required; synthetic agent keystrokes also count.
    public static func currentIdleSeconds() -> Int {
        let types: [CGEventType] = [
            .keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel
        ]
        let seconds = types
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? 0
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(seconds.rounded(.down))
    }
}

/// Small, pure URL builder for the agent `on` command.
public enum AgentControlURL {
    public static func on(
        minutes: Double,
        mode: SleepMode,
        tripMode: Bool
    ) -> URL {
        let capped = min(minutes, 480)
        let minuteText = capped == capped.rounded()
            ? String(Int(capped))
            : String(capped)
        var components = URLComponents()
        components.scheme = "lidawake"
        components.host = "on"
        components.queryItems = [
            URLQueryItem(name: "minutes", value: minuteText),
            URLQueryItem(name: "mode", value: mode.rawValue),
            URLQueryItem(name: "trip", value: tripMode ? "1" : "0")
        ]
        return components.url!
    }

    public static var off: URL {
        URL(string: "lidawake://off")!
    }
}
