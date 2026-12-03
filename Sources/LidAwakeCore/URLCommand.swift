import Foundation

/// A validated `lidawake://` command. Parsing is pure so URL behaviour can be
/// tested without launching the menu bar app.
public enum LidAwakeURLCommand: Equatable, Sendable {
    case arm(ArmURLRequest)
    case off
    case toggle
    case status
    case quit
    case render(showAdvanced: Bool, light: Bool)
    case invalid(String)
    case unknown
}

public struct ArmURLRequest: Equatable, Sendable {
    public enum Duration: Equatable, Sendable {
        case useDefault
        case unlimited
        case minutes(Double)
    }

    public var duration: Duration
    public var mode: SleepMode?
    public var tripMode: Bool?

    public init(
        duration: Duration = .useDefault,
        mode: SleepMode? = nil,
        tripMode: Bool? = nil
    ) {
        self.duration = duration
        self.mode = mode
        self.tripMode = tripMode
    }
}

public enum LidAwakeURLParser {
    public static func parse(_ url: URL) -> LidAwakeURLCommand {
        guard url.scheme?.lowercased() == "lidawake" else { return .unknown }
        guard let rawHost = url.host?.lowercased() else { return .unknown }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            (components?.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { _, last in last }
        )

        switch rawHost {
        case "on", "arm":
            var request = ArmURLRequest()
            if let rawMinutes = query["minutes"] {
                guard let minutes = Double(rawMinutes),
                      minutes.isFinite,
                      minutes >= 0 else {
                    return .invalid("Enter a valid number of minutes for this session.")
                }
                request.duration = minutes == 0
                    ? .unlimited
                    : .minutes(min(minutes, 480))
            }
            if let rawMode = query["mode"] {
                guard let mode = SleepMode(rawValue: rawMode) else {
                    return .invalid("Use clamshell or system for the session mode.")
                }
                request.mode = mode
            }
            if let rawTrip = query["trip"] {
                guard rawTrip == "0" || rawTrip == "1" else {
                    return .invalid("Use 0 or 1 for Trip Mode.")
                }
                request.tripMode = rawTrip == "1"
            }
            return .arm(request)
        case "off", "disarm":
            return .off
        case "toggle":
            return .toggle
        case "status", "diagnostics":
            return .status
        case "quit", "exit":
            return .quit
        case "render":
            return .render(
                showAdvanced: query["advanced"] == "1",
                light: query["light"] == "1"
            )
        default:
            return .unknown
        }
    }
}
