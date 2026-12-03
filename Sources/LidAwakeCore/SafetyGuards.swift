import Foundation

public enum SafetyGuardResult: Equatable, Sendable {
    case ok
    case batteryUnknown
    case batteryFloor
    case thermal
}

/// Shared battery/thermal policy for the app tick and the watchdog. Keeping it
/// in one place prevents the two enforcement paths from drifting.
public enum SafetyGuards {
    public static func evaluate(
        snapshot: SystemSnapshot,
        batteryFloor: Int,
        thermalGuard: Bool
    ) -> SafetyGuardResult {
        if !snapshot.batteryInfoKnown {
            return .batteryUnknown
        }
        if !snapshot.onAC, snapshot.batteryPercent == nil {
            return .batteryUnknown
        }
        if !snapshot.onAC, !snapshot.charging,
           let percent = snapshot.batteryPercent, percent <= batteryFloor {
            return .batteryFloor
        }
        if thermalGuard,
           snapshot.thermalState == .serious || snapshot.thermalState == .critical {
            return .thermal
        }
        return .ok
    }
}
