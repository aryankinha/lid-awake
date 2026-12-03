import Foundation

public enum ManualDisarmOutcome: Equatable, Sendable {
    case noSession
    case disarmed(forced: Bool)
    case refusedLiveOwner(pid: Int32)
}

/// Explicit user-initiated disarm used by `lidawake-ctl disarm`.
///
/// Unlike the watchdog, this path has no implicit ownership record beyond the
/// lease file. It therefore refuses to break a live foreign session unless the
/// caller passes `--force`, and it re-checks the lease under the store lock
/// before restoring so a new session cannot be clobbered.
public struct ManualDisarmService {
    public let store: LeaseStoring
    public let system: SystemControlling
    public let bootID: String
    public let pid: Int32
    public let now: () -> Date
    public let processAlive: (Int32) -> Bool
    public let isHelperProcess: (Int32) -> Bool
    public let killHelper: (Int32) -> Void

    public init(
        store: LeaseStoring,
        system: SystemControlling,
        bootID: String = SystemInfo.bootID,
        pid: Int32 = SystemInfo.processID,
        now: @escaping () -> Date = Date.init,
        processAlive: @escaping (Int32) -> Bool = SystemInfo.processIsAlive,
        isHelperProcess: @escaping (Int32) -> Bool = WatchdogRunner.isCaffeinate,
        killHelper: @escaping (Int32) -> Void = { kill($0, SIGTERM) }
    ) {
        self.store = store
        self.system = system
        self.bootID = bootID
        self.pid = pid
        self.now = now
        self.processAlive = processAlive
        self.isHelperProcess = isHelperProcess
        self.killHelper = killHelper
    }

    public func run(force: Bool = false) throws -> ManualDisarmOutcome {
        let lease: SessionLease
        do {
            guard let loaded = try store.load() else {
                if force {
                    // No ownership record: clear only the private clamshell
                    // bit, never the system-wide flag.
                    try system.setClamshellOverride(false)
                    try? store.setClamshellOwnedMarker(false)
                    return .disarmed(forced: true)
                }
                return .noSession
            }
            lease = loaded
        }

        let liveOwner = lease.bootID == bootID &&
            !lease.stopping &&
            lease.pid != pid &&
            processAlive(lease.pid)
        if liveOwner && !force {
            return .refusedLiveOwner(pid: lease.pid)
        }

        do {
            var restored = false
            try store.update { latest in
                // A nil latest means the file disappeared, not that a newer
                // session owns the state. A different lease means a new owner
                // won the race; do not touch it.
                guard latest == lease || latest == nil else {
                    throw LidAwakeError.invalidLease("session changed during disarm")
                }

                switch lease.mode {
                case .clamshell:
                    try system.setClamshellOverride(false)
                case .system:
                    if lease.ownsPmset {
                        try system.setSystemSleepDisabled(false)
                        let after = system.snapshot()
                        guard after.sleepDisabledKnown && !after.sleepDisabled else {
                            throw LidAwakeError.pmsetFailed(
                                -1,
                                "pmset did not restore normal sleep (state unknown or still on)"
                            )
                        }
                    }
                }

                if let helperPID = lease.helperPID,
                   helperPID > 0,
                   lease.bootID == bootID,
                   isHelperProcess(helperPID) {
                    killHelper(helperPID)
                }

                latest = nil
                restored = true
            }
            guard restored else {
                throw LidAwakeError.invalidLease("session changed during disarm")
            }
            switch lease.mode {
            case .clamshell:
                try? store.setClamshellOwnedMarker(false)
            case .system:
                if lease.ownsPmset { try? store.setPmsetOwnedMarker(false) }
            }
            store.appendLog("CLI DISARM forced=\(force) mode=\(lease.mode.rawValue)")
            return .disarmed(forced: force)
        } catch {
            // Keep the lease recoverable and make the watchdog retry. Do not
            // overwrite a newer session that appeared during the attempt.
            try? store.update { latest in
                guard var current = latest, current == lease else { return }
                current.stopping = true
                current.updatedAt = now()
                latest = current
            }
            throw error
        }
    }
}
