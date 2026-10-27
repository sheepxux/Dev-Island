import Foundation
import Observation

/// An explicit, memory-only opt-in. No timer, filesystem write, trust change,
/// native session attachment or decision occurs when this owner is created.
@MainActor @Observable
public final class HermesNativeApprovalCoordinator {
    public private(set) var entries: [HermesNativeApprovalEntry] = []
    public private(set) var isEnabled = false
    public private(set) var connectionState: HermesNativeApprovalConnectionState = .disabled
    @ObservationIgnored private let client: any HermesNativeApprovalClient
    @ObservationIgnored private var permit = HermesApprovalPermit()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var refreshID = UUID()
    @ObservationIgnored private var requests: [String: HermesNativeApprovalRequest] = [:]
    @ObservationIgnored private var attempted = Set<String>()
    @ObservationIgnored private var refreshTask: Task<[HermesNativeApprovalRequest], Error>?
    @ObservationIgnored private var sendTasks: [String: Task<HermesNativeApprovalSendResult, Never>] = [:]

    public convenience init() { self.init(client: HermesNativeApprovalService()) }
    init(client: any HermesNativeApprovalClient) { self.client = client }

    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        invalidate()
        isEnabled = enabled
        entries.removeAll(); requests.removeAll()
        connectionState = enabled ? .idle : .disabled
    }

    /// Sleep/disconnect keeps the preference, clears sensitive content, and
    /// invalidates callbacks. A subsequent explicit refresh can reconnect.
    public func suspend() {
        invalidate()
        entries.removeAll(); requests.removeAll()
        connectionState = isEnabled ? .unavailable : .disabled
    }

    /// Captures joins before synchronous revocation clears the task registry.
    /// Call this in the owner's shutdown prefix, then await the returned handle.
    public func beginStopAndWait() -> Task<Void, Never> {
        let read = refreshTask
        let writes = Array(sendTasks.values)
        suspend()
        return Task {
            _ = try? await read?.value
            for write in writes { _ = await write.value }
        }
    }

    public func stopAndWait() async { await beginStopAndWait().value }

    private func invalidate() {
        permit.revoke(); permit = HermesApprovalPermit(); generation = UUID(); refreshID = UUID()
        refreshTask?.cancel(); refreshTask = nil
        for task in sendTasks.values { task.cancel() }
        sendTasks.removeAll()
        // Retain sent IDs across disconnect/re-enable. A lost receipt must
        // never become a second write merely because the UI was reopened.
    }

    /// nil discovers only native Waiting rows joined to verified local leases.
    /// A supplied set narrows that discovery; it never authorizes arbitrary IDs.
    public func refresh(waitingSessionIDs: Set<String>? = nil) async {
        guard isEnabled, !Task.isCancelled else { return }
        guard attempted.count < 1_024 else { connectionState = .unavailable; return }
        let currentGeneration = generation
        let id = UUID(); refreshID = id
        refreshTask?.cancel()
        connectionState = .checking
        let client = client, permit = permit
        let operation = Task { try await client.pending(waitingSessionIDs: waitingSessionIDs, permit: permit) }
        refreshTask = operation
        do {
            let incoming = try await withTaskCancellationHandler { try await operation.value }
                onCancel: { operation.cancel() }
            guard isEnabled, generation == currentGeneration, refreshID == id, !Task.isCancelled else { return }
            guard incoming.count <= 64, Set(incoming.map(\.id)).count == incoming.count else {
                throw HermesNativeApprovalFailure.invalidResponse
            }
            let present = Set(incoming.map(\.id))
            for request in incoming {
                if let index = entries.firstIndex(where: { $0.id == request.id }) {
                    guard entries[index].state != .sending else { continue }
                    if attempted.contains(request.id) {
                        // An earlier result may be unknown; no refresh permits replay.
                        continue
                    }
                    entries[index] = request.entry()
                } else {
                    if entries.count >= 128, let retired = entries.firstIndex(where: {
                        if case .confirmed = $0.state { return true }
                        return $0.state == .handledElsewhere
                    }) {
                        // A hidden panel may not have run receipt timers. Keep
                        // old receipts from starving a new actionable request.
                        // Attempted IDs remain fenced even after presentation
                        // is reclaimed; active/unknown entries are never evicted.
                        requests.removeValue(forKey: entries[retired].id)
                        entries.remove(at: retired)
                    }
                    guard entries.count < 128 else { continue }
                    entries.append(request.entry(state: attempted.contains(request.id) ? .unconfirmed : .pending))
                }
                requests[request.id] = request
            }
            for index in entries.indices where !present.contains(entries[index].id)
                && (waitingSessionIDs?.contains(entries[index].taskIdentity.id) ?? true) {
                if entries[index].state == .pending || entries[index].state == .unavailable
                    || entries[index].state == .unconfirmed {
                    // A fresh empty view establishes only that this request is
                    // no longer actionable here, never that Hermes completed it.
                    // The attempted tombstone survives to prevent a replay.
                    entries[index].state = .handledElsewhere
                    requests.removeValue(forKey: entries[index].id)
                }
            }
            connectionState = .ready
        } catch {
            guard isEnabled, generation == currentGeneration, refreshID == id, !Task.isCancelled else { return }
            switch error as? HermesNativeApprovalFailure {
            case .noActiveSessions: connectionState = .idle
            case .unsupported: connectionState = .unsupportedVersion
            default: connectionState = .unavailable
            }
            for index in entries.indices where entries[index].state == .pending { entries[index].state = .unavailable }
        }
        if refreshID == id { refreshTask = nil }
    }

    public func respond(entryID: String, revision: String, choice: HermesNativeApprovalChoice) async {
        guard isEnabled, !Task.isCancelled, attempted.count < 1_024,
              let index = entries.firstIndex(where: { $0.id == entryID }),
              entries[index].state == .pending, entries[index].revision == revision,
              let request = requests[entryID], request.revision == revision, request.choices.contains(choice),
              attempted.insert(entryID).inserted else { return }
        entries[index].state = .sending
        let currentGeneration = generation, permit = permit, client = client
        let operation = Task { await client.respond(to: request, choice: choice, permit: permit) }
        sendTasks[entryID] = operation
        let result = await withTaskCancellationHandler { await operation.value } onCancel: { operation.cancel() }
        // These results guarantee no decision was enqueued. A later user click
        // may retry only after a fresh snapshot shows the reviewed payload.
        switch result {
        case .changed, .unavailable: attempted.remove(entryID)
        default: break
        }
        guard isEnabled, generation == currentGeneration,
              let currentIndex = entries.firstIndex(where: { $0.id == entryID }),
              entries[currentIndex].revision == revision else { return }
        sendTasks.removeValue(forKey: entryID)
        switch result {
        case .confirmed: entries[currentIndex].state = .confirmed(choice)
        case .handledElsewhere: entries[currentIndex].state = .handledElsewhere
        case .unconfirmed: entries[currentIndex].state = .unconfirmed
        case .changed, .unavailable: entries[currentIndex].state = .unavailable
        }
    }

    public func dismiss(entryID: String) {
        guard let entry = entries.first(where: { $0.id == entryID }),
              entry.state != .pending, entry.state != .sending else { return }
        entries.removeAll { $0.id == entryID }; requests.removeValue(forKey: entryID)
    }
}
