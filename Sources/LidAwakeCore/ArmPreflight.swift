import Foundation

public enum ArmPreflightResult: Equatable, Sendable {
    case allowed
    case blocked(String)
}

/// Shared arm-time policy for the menu bar app and the CLI. It intentionally
/// covers only conditions that can be decided from a system snapshot; the app
/// adds watchdog/fallback/session checks around it.
public enum ArmPreflight {
    public static func evaluate(
        snapshot: SystemSnapshot,
        mode: SleepMode,
        batteryFloor: Int,
        thermalGuard: Bool
    ) -> ArmPreflightResult {
        if mode == .system {
            guard snapshot.sleepDisabledKnown else {
                return .blocked("Sleep state is unavailable, so All sleep mode can't be verified.")
            }
            if snapshot.sleepDisabled {
                return .blocked("Sleep is already off outside LidAwake. Clear it before using All sleep.")
            }
        }

        guard snapshot.batteryInfoKnown else {
            return .blocked(
                "The battery can't be read. For safety, LidAwake won't turn on without a battery reading."
            )
        }

        if !snapshot.onAC, !snapshot.charging {
            guard let percent = snapshot.batteryPercent else {
                return .blocked(
                    "The battery percentage can't be read. For safety, LidAwake won't turn on."
                )
            }
            if percent <= batteryFloor {
                return .blocked(
                    "Battery is at \(percent)%, at or below your \(batteryFloor)% limit."
                )
            }
        }

        if thermalGuard,
           snapshot.thermalState == .serious || snapshot.thermalState == .critical {
            return .blocked("The Mac is too hot to start. Let it cool, then try again.")
        }

        return .allowed
    }
}
