import Foundation

struct HermesNativeApprovalService: HermesNativeApprovalClient {
    private let discover: @Sendable () -> HermesDesktopRuntimeProbe.ApprovalRuntime?
    private let compatible: @Sendable (HermesDesktopRuntimeProbe.Backend) -> Bool
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        discover = { HermesDesktopRuntimeProbe(homeDirectory: home).approvalRuntime() }
        compatible = { HermesNativeApprovalCompatibility.supports($0, home: home) }
    }
    init(discover: @escaping @Sendable () -> HermesDesktopRuntimeProbe.ApprovalRuntime?,
         compatible: @escaping @Sendable (HermesDesktopRuntimeProbe.Backend) -> Bool) {
        self.discover = discover; self.compatible = compatible
    }

    func pending(waitingSessionIDs: Set<String>?, permit: HermesApprovalPermit) async throws -> [HermesNativeApprovalRequest] {
        try permit.check()
        guard let runtime = discover() else { throw HermesNativeApprovalFailure.unavailable }
        guard runtime.candidates.allSatisfy({ $0.observerFingerprint == runtime.observerFingerprint }) else {
            throw HermesNativeApprovalFailure.unavailable
        }
        guard compatible(runtime.backend) else { throw HermesNativeApprovalFailure.unsupported }
        guard !runtime.candidates.isEmpty else { throw HermesNativeApprovalFailure.noActiveSessions }
        let filtered = runtime.candidates.filter { waitingSessionIDs?.contains($0.sessionID) ?? true }
        if filtered.isEmpty { return [] }
        return try await HermesNativeApprovalTransport.perform(backend: runtime.backend, permit: permit) { connection in
            try await pending(on: connection, candidates: filtered, permit: permit)
        }
    }

    func pending(on connection: any HermesNativeApprovalRPCConnection, candidates: [HermesApprovalIdentity],
                 permit: HermesApprovalPermit) async throws -> [HermesNativeApprovalRequest] {
        guard let first = candidates.first else { return [] }
        let rows = try await connection.exchange(method: "session.active_list", params: HermesNativeApprovalWire.emptyParams,
            permit: permit, decision: nil, validate: { try verify(first, permit: permit) })
        try verify(first, permit: permit)
        let waiting = try HermesNativeApprovalWire.waiting(rows, candidates: candidates)
        guard waiting.count <= 16 else { throw HermesNativeApprovalFailure.unavailable }
        var requests: [HermesNativeApprovalRequest] = []
        for identity in waiting {
            let bytes = try await connection.exchange(method: "approval.pending",
                params: HermesNativeApprovalWire.sessionParams(identity), permit: permit, decision: nil,
                validate: { try verify(identity, permit: permit) })
            try verify(identity, permit: permit)
            requests += try HermesNativeApprovalWire.pending(bytes, identity: identity)
            guard requests.count <= 64 else { throw HermesNativeApprovalFailure.invalidResponse }
        }
        return requests
    }

    func respond(to request: HermesNativeApprovalRequest, choice: HermesNativeApprovalChoice,
                 permit: HermesApprovalPermit) async -> HermesNativeApprovalSendResult {
        let attempt = HermesNativeApprovalTransport.Attempt()
        do {
            try verify(request.identity, permit: permit)
            return try await HermesNativeApprovalTransport.perform(backend: request.identity.backend, permit: permit) { connection in
                try await send(request, choice: choice, on: connection, permit: permit, attempt: attempt)
            }
        } catch { return attempt.didEnqueue ? .unconfirmed : .unavailable }
    }

    // The same preflight/send implementation is exercised by isolated RPC
    // fixtures; fixtures never need a vendor process or a real native request.
    func respond(to request: HermesNativeApprovalRequest, choice: HermesNativeApprovalChoice,
                 on connection: any HermesNativeApprovalRPCConnection,
                 permit: HermesApprovalPermit) async -> HermesNativeApprovalSendResult {
        let attempt = HermesNativeApprovalTransport.Attempt()
        do { return try await send(request, choice: choice, on: connection, permit: permit, attempt: attempt) }
        catch { return attempt.didEnqueue ? .unconfirmed : .unavailable }
    }

    private func send(_ request: HermesNativeApprovalRequest, choice: HermesNativeApprovalChoice,
                      on connection: any HermesNativeApprovalRPCConnection, permit: HermesApprovalPermit,
                      attempt: HermesNativeApprovalTransport.Attempt) async throws -> HermesNativeApprovalSendResult {
        try verify(request.identity, permit: permit)
        guard request.choices.contains(choice) else { return .changed }
        let rows = try await connection.exchange(method: "session.active_list", params: HermesNativeApprovalWire.emptyParams,
            permit: permit, decision: nil, validate: { try verify(request.identity, permit: permit) })
        try verify(request.identity, permit: permit)
        guard try HermesNativeApprovalWire.waiting(rows, candidates: [request.identity]) == [request.identity] else {
            return .handledElsewhere
        }
        let pending = try await connection.exchange(method: "approval.pending",
            params: HermesNativeApprovalWire.sessionParams(request.identity), permit: permit, decision: nil,
            validate: { try verify(request.identity, permit: permit) })
        try verify(request.identity, permit: permit)
        let current = try HermesNativeApprovalWire.pending(pending, identity: request.identity)
        guard let exact = current.first(where: { $0.requestID == request.requestID }) else { return .handledElsewhere }
        guard exact == request, exact.choices.contains(choice) else { return .changed }
        let receipt = try await connection.exchange(method: "approval.respond",
            params: HermesNativeApprovalWire.sessionParams(request.identity, request: exact, choice: choice),
            permit: permit, decision: (request.id, attempt),
            validate: { try verify(request.identity, permit: permit) })
        // The correlated response belongs to the same socket we validated
        // before sending. A quick successful command may legitimately close
        // its lease before this receipt arrives; do not downgrade that receipt.
        try permit.check()
        return try HermesNativeApprovalWire.resolved(receipt) == 1 ? .confirmed : .handledElsewhere
    }

    private func verify(_ identity: HermesApprovalIdentity, permit: HermesApprovalPermit) throws {
        try permit.check()
        guard let runtime = discover(), runtime.observerFingerprint == identity.observerFingerprint,
              runtime.candidates.contains(identity) else {
            throw HermesNativeApprovalFailure.unavailable
        }
        guard compatible(identity.backend) else {
            throw HermesNativeApprovalFailure.unsupported
        }
        try permit.check()
    }
}
