import Foundation

public struct LidFocusSettings: Equatable, Sendable {
    public var enabled: Bool
    public var dimDisplay: Bool
    /// Stop (freeze) processes with running output audio so playback decode
    /// actually halts, instead of merely muting the output.
    public var stopAudio: Bool
    public var dimPercent: Int

    public init(
        enabled: Bool = true,
        dimDisplay: Bool = true,
        stopAudio: Bool = true,
        dimPercent: Int = 20
    ) {
        self.enabled = enabled
        self.dimDisplay = dimDisplay
        self.stopAudio = stopAudio
        self.dimPercent = min(max(dimPercent, 10), 50)
    }
}

public protocol LidFocusEffectApplying: AnyObject {
    var isApplied: Bool { get }
    func apply(_ settings: LidFocusSettings) -> String?
    func restore() -> String?
    func refresh() -> String?
}

public extension LidFocusEffectApplying {
    func refresh() -> String? { nil }
}

/// Applies the lid-closed effects only during an app-owned session and while
/// the lid is known to be closed. Unknown lid state holds the current state;
/// ending the session or opening the lid restores.
public final class LidFocusController {
    private let effects: LidFocusEffectApplying
    private var appliedSettings: LidFocusSettings?

    public init(effects: LidFocusEffectApplying) {
        self.effects = effects
    }

    public var isApplied: Bool { appliedSettings != nil || effects.isApplied }

    @discardableResult
    public func update(
        settings: LidFocusSettings,
        sessionActive: Bool,
        lidStateKnown: Bool,
        lidClosed: Bool
    ) -> String? {
        let gate = settings.enabled && sessionActive
        if gate, !lidStateKnown {
            // Hold while the sensor is unknown; a gate-off still restores.
            return nil
        }
        let shouldApply = gate &&
            lidStateKnown &&
            lidClosed &&
            (settings.dimDisplay || settings.stopAudio)

        if shouldApply {
            guard appliedSettings != settings else { return nil }
            appliedSettings = settings
            return effects.apply(settings)
        }

        guard isApplied else { return nil }
        let error = effects.restore()
        if error == nil {
            appliedSettings = nil
        }
        return error
    }

    @discardableResult
    public func restore() -> String? {
        guard isApplied else { return nil }
        let error = effects.restore()
        if error == nil {
            appliedSettings = nil
        }
        return error
    }

    /// Re-check the current output device while engaged. Brightness is not
    /// re-applied here, so a user brightness key is not fought.
    @discardableResult
    public func refresh() -> String? {
        guard isApplied else { return nil }
        return effects.refresh()
    }
}
