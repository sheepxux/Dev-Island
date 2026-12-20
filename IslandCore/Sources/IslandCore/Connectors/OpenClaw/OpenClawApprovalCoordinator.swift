import Foundation
import Observation

/// Owns the App opt-in, live socket generation and each explicit decision.
/// Observation, reconnection and expiry never send a decision.
@MainActor @Observable
public final class OpenClawApprovalCoordinator {
    public private(set) var entries: [OpenClawApprovalEntry] = []
    public private(set) var isEnabled = false
    public private(set) var connectionState: OpenClawApprovalConnectionState = .disabled
    @ObservationIgnored private let client: any OpenClawNativeApprovalClient
    @ObservationIgnored private var permit = OpenClawApprovalPermit()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var connectionEpoch = UUID()
    @ObservationIgnored private var capacityStopped = false
    @ObservationIgnored private var instance: String?
    @ObservationIgnored private var sequence: UInt64?
    @ObservationIgnored private var receivedSnapshot = false
    @ObservationIgnored private var nativeReady = false
    @ObservationIgnored private var requests: [String: OpenClawApprovalWireRequest] = [:]
    @ObservationIgnored private var attempted = Set<String>()
    @ObservationIgnored private var attemptOwners: [String: UUID] = [:]
    @ObservationIgnored private var pendingEligibleIDs = Set<String>()
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var stopping: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var writes: [String: Task<OpenClawApprovalSendResult, Never>] = [:]

    public convenience init() { self.init(client: OpenClawApprovalConnection()) }
    init(client: any OpenClawNativeApprovalClient) { self.client = client }

    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        _ = beginStopAndWait(); isEnabled = enabled; capacityStopped = false
        connectionState = enabled ? .connecting : .disabled
    }

    public func suspend() {
        permit.revoke(); permit = OpenClawApprovalPermit(); generation = UUID(); connectionEpoch = UUID()
        running?.cancel(); running = nil
        expiry?.cancel(); expiry = nil
        for write in writes.values { write.cancel() }
        writes.removeAll(); entries.removeAll(); requests.removeAll()
        pendingEligibleIDs.removeAll()
        instance = nil; sequence = nil; receivedSnapshot = false; nativeReady = false
        connectionState = isEnabled ? .unavailable : .disabled
    }

    public func beginStopAndWait() -> Task<Void, Never> {
        let previousStop = stopping, previous = running, oldWrites = Array(writes.values), client = client
        suspend()
        let operation = Task {
            await previousStop?.value
            await client.stopAndWait()
            await previous?.value
            for write in oldWrites { _ = await write.value }
        }
        stopping = operation
        return operation
    }

    public func refresh() async {
        guard isEnabled, !Task.isCancelled else { return }
        guard !capacityStopped else { return }
        guard attempted.count < 1_024 else { stopForCapacity(); return }
        if running != nil {
            guard instance != nil else { return }
            let current = generation, epoch = connectionEpoch
            do { try await client.refresh(permit: permit) }
            catch {
                guard generation == current, connectionEpoch == epoch else { return }
                invalidatePending(); connectionState = .unavailable
            }
            return
        }
        let current = generation, permit = permit, client = client, previousStop = stopping
        connectionState = .connecting
        running = Task { @MainActor [weak self] in
            await previousStop?.value
            var delay: UInt64 = 1
            while !Task.isCancelled {
                guard let self, self.isEnabled, self.generation == current else { return }
                let epoch = UUID()
                self.connectionEpoch = epoch
                do {
                    try permit.check()
                    try await client.run(permit: permit, receive: { [weak self] event in
                        await self?.accept(event, generation: current, epoch: epoch)
                    })
                    guard self.generation == current, !Task.isCancelled else { break }
                    self.connectionState = .unavailable; self.invalidatePending()
                } catch OpenClawApprovalFailure.unsupported {
                    guard self.generation == current else { break }
                    self.connectionEpoch = UUID()
                    self.instance = nil; self.nativeReady = false
                    self.connectionState = .unsupported
                    self.invalidatePending()
                    break
                } catch {
                    guard !Task.isCancelled, self.generation == current else { break }
                    self.connectionState = .unavailable; self.invalidatePending()
                }
                guard !Task.isCancelled, self.generation == current else { break }
                self.connectionEpoch = UUID()
                self.instance = nil; self.sequence = nil; self.nativeReady = false
                // A storage fence retires this permit permanently. Only an
                // explicit new coordinator generation may acquire another one.
                do { try permit.check() } catch { break }
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
                catch { break }
                delay = min(delay * 2, 15)
            }
            if let self, self.generation == current { self.running = nil }
        }
    }

    private func accept(_ event: OpenClawApprovalEvent, generation current: UUID, epoch: UUID) {
        guard isEnabled, generation == current, connectionEpoch == epoch else { return }
        do { try permit.check() } catch {
            instance = nil; sequence = nil; nativeReady = false
            connectionState = .unavailable; invalidatePending(); return
        }
        switch event {
        case .ready(let next):
            guard UUID(uuidString: next) != nil else { return }
            // A new socket requires a fresh authoritative snapshot. Unknown
            // attempted IDs remain fenced across every socket generation.
            instance = next; sequence = nil; receivedSnapshot = false; nativeReady = false
            invalidatePending(); connectionState = .connecting
        case .state(let state):
            if state == .ready {
                nativeReady = true
                if receivedSnapshot { publishReady() }
            } else {
                nativeReady = false
                connectionState = state; invalidatePending()
            }
        case .snapshot(let source, let incomingSequence, let incoming):
            guard attempted.count < 1_024 else { stopForCapacity(); return }
            guard source == instance, incoming.count <= 64,
                  sequence.map({ incomingSequence > $0 }) ?? true,
                  incoming.allSatisfy({ $0.bridgeInstance == source && (try? $0.validate()) != nil }),
                  Set(incoming.map(\.decisionKey)).count == incoming.count else {
                connectionState = .unavailable; invalidatePending(); return
            }
            sequence = incomingSequence; receivedSnapshot = true
            pendingEligibleIDs = Set(incoming.filter { !attempted.contains($0.decisionKey) }.map(\.entryID))
            let present = Set(incoming.map(\.entryID))
            for index in entries.indices where !present.contains(entries[index].id) {
                if entries[index].state == .pending || entries[index].state == .unavailable
                    || entries[index].state == .unconfirmed {
                    entries[index].state = .handledElsewhere
                    requests.removeValue(forKey: entries[index].id)
                }
            }
            for request in incoming {
                let state: OpenClawApprovalState = request.expiresAt <= .now ? .expired
                    : attempted.contains(request.decisionKey) ? .unconfirmed : nativeReady ? .pending : .unavailable
                if let index = entries.firstIndex(where: { $0.id == request.entryID }) {
                    guard entries[index].state != .sending else { continue }
                    if attempted.contains(request.decisionKey), entries[index].state != .unavailable { continue }
                    entries[index] = request.entry(state: state)
                } else {
                    if entries.count >= 128, let retired = entries.firstIndex(where: {
                        switch $0.state { case .confirmed, .handledElsewhere, .expired: return true; default: return false }
                    }) { requests.removeValue(forKey: entries[retired].id); entries.remove(at: retired) }
                    guard entries.count < 128 else { stopForCapacity(); return }
                    entries.append(request.entry(state: state))
                }
                requests[request.entryID] = request
            }
            connectionState = nativeReady ? .ready : .connecting
            scheduleExpiry()
        }
    }

    private func invalidatePending() {
        for index in entries.indices where entries[index].state == .pending { entries[index].state = .unavailable }
        receivedSnapshot = false
        pendingEligibleIDs.removeAll()
    }

    private func publishReady() {
        connectionState = .ready
        for index in entries.indices where pendingEligibleIDs.contains(entries[index].id)
            && entries[index].state == .unavailable {
            entries[index].state = entries[index].expiresAt <= .now ? .expired : .pending
        }
        scheduleExpiry()
    }

    private func stopForCapacity() {
        guard !capacityStopped else { return }
        var receipts = entries
        for index in receipts.indices {
            if receipts[index].state == .pending { receipts[index].state = .unavailable }
            if receipts[index].state == .sending { receipts[index].state = .unconfirmed }
        }
        _ = beginStopAndWait()
        entries = receipts
        capacityStopped = true
        connectionState = .unavailable
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        guard let date = entries.filter({ $0.state == .pending }).map(\.expiresAt).min() else { return }
        let current = generation
        let delay = min(max(date.timeIntervalSinceNow, 0), 86_400)
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, self.generation == current, !Task.isCancelled else { return }
            for index in self.entries.indices where self.entries[index].state == .pending
                && self.entries[index].expiresAt <= .now { self.entries[index].state = .expired }
            self.scheduleExpiry()
        }
    }

    public func respond(entryID: String, revision: String, choice: OpenClawApprovalChoice) async {
        guard attempted.count < 1_024 else { stopForCapacity(); return }
        guard isEnabled, connectionState == .ready, !Task.isCancelled,
              let index = entries.firstIndex(where: { $0.id == entryID }),
              entries[index].state == .pending, entries[index].revision == revision,
              entries[index].expiresAt > .now, entries[index].choices.contains(choice),
              let request = requests[entryID], request.revision == revision,
              request.bridgeInstance == instance, attempted.insert(request.decisionKey).inserted else { return }
        entries[index].state = .sending
        pendingEligibleIDs.remove(entryID)
        let attemptOwner = UUID()
        attemptOwners[request.decisionKey] = attemptOwner
        let current = generation, permit = permit, client = client
        let operation = Task { await client.respond(request, submissionID: UUID().uuidString,
                                                    choice: choice, permit: permit) }
        writes[entryID] = operation
        let result = await withTaskCancellationHandler { await operation.value } onCancel: { operation.cancel() }
        switch result {
        case .changed, .unavailable:
            if attemptOwners[request.decisionKey] == attemptOwner {
                attempted.remove(request.decisionKey)
                attemptOwners.removeValue(forKey: request.decisionKey)
            }
        default: break
        }
        guard isEnabled, generation == current,
              let index = entries.firstIndex(where: { $0.id == entryID }), entries[index].revision == revision else { return }
        writes.removeValue(forKey: entryID)
        switch result {
        case .confirmed: entries[index].state = .confirmed(choice)
        case .handledElsewhere: entries[index].state = .handledElsewhere
        case .changed, .unavailable: entries[index].state = .unavailable
        case .unconfirmed: entries[index].state = .unconfirmed
        }
        if attempted.count >= 1_024 { stopForCapacity() }
    }

    public func dismiss(entryID: String) {
        guard let entry = entries.first(where: { $0.id == entryID }),
              entry.state != .pending, entry.state != .sending else { return }
        entries.removeAll { $0.id == entryID }; requests.removeValue(forKey: entryID)
    }
}
