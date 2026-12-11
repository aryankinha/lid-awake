import Foundation

public struct LidFocusSettings: Equatable, Sendable {
    public var enabled: Bool
    public var dimDisplay: Bool
    public var muteSpeakers: Bool
    public var dimPercent: Int

    public init(
        enabled: Bool = true,
        dimDisplay: Bool = true,
        muteSpeakers: Bool = true,
        dimPercent: Int = 20
    ) {
        self.enabled = enabled
        self.dimDisplay = dimDisplay
        self.muteSpeakers = muteSpeakers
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

    public var isApplied: Bool { appliedSettings != nil }

    @discardableResult
    public func update(
        settings: LidFocusSettings,
        sessionActive: Bool,
        lidStateKnown: Bool,
        lidClosed: Bool
    ) -> String? {
        if !lidStateKnown {
            return nil
        }
        let shouldApply = settings.enabled &&
            sessionActive &&
            lidClosed &&
            (settings.dimDisplay || settings.muteSpeakers)

        if shouldApply {
            guard appliedSettings != settings else { return nil }
            appliedSettings = settings
            return effects.apply(settings)
        }

        guard appliedSettings != nil else { return nil }
        let error = effects.restore()
        if error == nil {
            appliedSettings = nil
        }
        return error
    }

    @discardableResult
    public func restore() -> String? {
        guard appliedSettings != nil else { return nil }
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
        guard appliedSettings != nil else { return nil }
        return effects.refresh()
    }
}
