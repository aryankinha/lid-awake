import Foundation

/// How a running app should reconcile its in-memory session with the lease on
/// disk. Extracted from AppModel so the destructive ownership decisions are
/// unit-tested.
public enum OwnershipState: Equatable, Sendable {
    case current
    case missing
    case corrupt
    case foreign
}

public enum OwnershipReconciler {
    public static func evaluate(
        lease: SessionLease?,
        loadFailed: Bool,
        owns: (SessionLease) -> Bool
    ) -> OwnershipState {
        if loadFailed { return .corrupt }
        guard let lease else { return .missing }
        return owns(lease) ? .current : .foreign
    }
}
