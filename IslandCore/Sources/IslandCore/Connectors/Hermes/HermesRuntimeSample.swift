import Foundation

public struct HermesRuntimeBackendIdentity: Hashable, Sendable {
    public let pid: Int32
    public let processStartMicroseconds: UInt64
    public let port: Int

    public init(pid: Int32, processStartMicroseconds: UInt64, port: Int) {
        self.pid = pid
        self.processStartMicroseconds = processStartMicroseconds
        self.port = port
    }

    public var processStartedAt: Double { Double(processStartMicroseconds) / 1_000_000 }
}

public struct HermesRuntimeIdentity: Hashable, Sendable {
    public let backend: HermesRuntimeBackendIdentity
    public let leaseID: String
    public let runtimeID: String
    public let sessionID: String

    public init(backend: HermesRuntimeBackendIdentity, leaseID: String, runtimeID: String, sessionID: String) {
        self.backend = backend
        self.leaseID = leaseID
        self.runtimeID = runtimeID
        self.sessionID = sessionID
    }
}

public struct HermesRuntimeObservation: Equatable, Sendable {
    public let identity: HermesRuntimeIdentity
    public let status: HermesDesktopRuntimeSession.Status

    public init(identity: HermesRuntimeIdentity, status: HermesDesktopRuntimeSession.Status) {
        self.identity = identity
        self.status = status
    }
}

/// One native read serves recovery and the stricter Hook-owned projection.
/// Only rows joined to the exact pre/post lease intersection appear in rows.
/// The legacy recovery projection retains its independent, existing scope.
public struct HermesRuntimeSample: Equatable, Sendable {
    public let backend: HermesRuntimeBackendIdentity
    public let rows: [HermesRuntimeObservation]
    public let stableLeaseIdentities: Set<HermesRuntimeIdentity>
    public let supportsHookReconciliation: Bool
    public let recoverySessions: [HermesDesktopRuntimeSession]

    public init(backend: HermesRuntimeBackendIdentity, rows: [HermesRuntimeObservation],
                stableLeaseIdentities: Set<HermesRuntimeIdentity>, supportsHookReconciliation: Bool,
                recoverySessions: [HermesDesktopRuntimeSession]) {
        self.backend = backend
        self.rows = rows
        self.stableLeaseIdentities = stableLeaseIdentities
        self.supportsHookReconciliation = supportsHookReconciliation
        self.recoverySessions = recoverySessions
    }
}
