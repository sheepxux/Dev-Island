import Foundation

/// A bounded observation policy for accepted Desktop Hook Running rows.
/// Native idle withdraws only a projection: the Hook row remains authoritative
/// for status, timestamps, history and every eventual terminal transition.
struct HermesHookReconciliationPolicy {
    typealias Instant = ContinuousClock.Instant
    static let maximumCandidates = 16
    static let maximumLedgerEntries = 4_096
    static let maximumAttempts = 244
    static let maximumDuration: Duration = .seconds(7_200)
    static let minimumInterval: Duration = .seconds(15)
    static let workingInterval: Duration = .seconds(30)
    static let unavailableIntervals: [Duration] = [.seconds(15), .seconds(30), .seconds(60)]

    struct BudgetKey: Hashable {
        let identity: TaskIdentity
        let turnID: String
    }

    struct ReadTicket {
        let operationID: UUID
        let candidateID: UUID
        let identity: TaskIdentity
        let rowRevision: UInt64
        let rawSequence: UInt64
        let epoch: UInt64
        let startedAt: Instant
    }

    struct Overlay {
        let identity: TaskIdentity
        let turnID: String
        let rowRevision: UInt64
        let epoch: UInt64
        let runtime: HermesRuntimeIdentity
    }

    private struct Budget {
        let deadline: Instant
        var attempts: Int = 0
        var initialEnrollmentAttempts: Int = 0
        var hasEverWitnessed = false
    }

    private struct Idle {
        let operationID: UUID
        let completedAt: Instant
    }

    private struct Candidate {
        let id: UUID
        let key: BudgetKey
        let origin: LocalAgentRuntimeOrigin
        let epoch: UInt64
        var rowRevision: UInt64
        var rawSequence: UInt64
        var nextDue: Instant
        var runtime: HermesRuntimeIdentity?
        var witnessed = false
        var enrollmentAttempts = 0
        var recoveryAttempts: Int?
        var idle: Idle?
    }

    private var rows: [TaskIdentity: LocalAgentConnectorRow] = [:]
    private var candidates: [TaskIdentity: Candidate] = [:]
    private var ledger: [BudgetKey: Budget] = [:]
    private var sleepingIdentities: Set<TaskIdentity> = []
    private(set) var overlays: [TaskIdentity: Overlay] = [:]

    var hasCandidates: Bool { !candidates.isEmpty }
    var candidateCount: Int { candidates.count }
    var ledgerCount: Int { ledger.count }
    var overlaidIdentities: Set<TaskIdentity> { Set(overlays.keys) }

    func attempts(for identity: TaskIdentity, turnID: String) -> Int {
        ledger[BudgetKey(identity: identity, turnID: turnID)]?.attempts ?? 0
    }

    /// Raw receipt is an in-flight fence, not proof of an accepted generation.
    /// In particular, a rejected old event must not reveal an existing overlay.
    mutating func receiveRaw(for identity: TaskIdentity, sequence: UInt64) {
        guard var candidate = candidates[identity] else { return }
        candidate.rawSequence = sequence
        candidate.idle = nil
        candidates[identity] = candidate
    }

    /// Every row in this publication has matching accepted metadata. A newer
    /// full publication can therefore reconcile another event's delayed receipt.
    mutating func accept(_ publication: [LocalAgentConnectorRow], rawSequences: [TaskIdentity: UInt64],
                         epoch: UInt64, canEnroll: Bool, now: Instant,
                         eligibleIdentities: Set<TaskIdentity>? = nil) {
        let fresh = Dictionary(publication.prefix(LocalAgentConnector.maximumSessions).map {
            ($0.task.identity, $0)
        }, uniquingKeysWith: { first, _ in first })
        let live = Set(fresh.keys)
        candidates = candidates.filter { live.contains($0.key) }
        overlays = overlays.filter { live.contains($0.key) }
        sleepingIdentities.formIntersection(live)
        for (identity, row) in fresh where rows[identity]?.acceptedRevision != row.acceptedRevision {
            overlays.removeValue(forKey: identity)
            sleepingIdentities.remove(identity)
            let prior = candidates[identity]
            candidates.removeValue(forKey: identity)
            guard canEnroll, eligibleIdentities?.contains(identity) ?? true,
                  let turn = qualifyingTurn(row), let origin = row.runtimeOrigin else { continue }
            if var prior, prior.key.turnID == turn, prior.origin == origin, prior.epoch == epoch,
               available(prior.key, now: now) {
                prior.rowRevision = row.acceptedRevision
                prior.rawSequence = rawSequences[identity] ?? 0
                prior.idle = nil
                candidates[identity] = prior
            } else {
                enroll(row, rawSequence: rawSequences[identity] ?? 0, epoch: epoch, now: now)
            }
        }
        rows = fresh
        expire(now: now)
    }

    func isWithdrawn(_ task: AgentTask, epoch: UInt64) -> Bool {
        guard task.status == .running, let row = rows[task.identity], let overlay = overlays[task.identity] else { return false }
        return overlay.epoch == epoch && overlay.rowRevision == row.acceptedRevision
            && overlay.turnID == row.generationID && overlay.identity == task.identity
    }

    mutating func nextDue(now: Instant, excluding pending: Set<TaskIdentity> = []) -> Instant? {
        expire(now: now)
        return candidates.filter { !pending.contains($0.key) }.values.map(\.nextDue).min()
    }

    /// Attributed attempts are charged before transport, including unavailable,
    /// cancelled and subsequently superseded reads. One operation fans out to
    /// only the scopes that were due at its start.
    mutating func beginRead(operationID: UUID, now: Instant,
                            pending: Set<TaskIdentity>, blocked: Set<TaskIdentity>) -> [ReadTicket] {
        expire(now: now)
        var tickets: [ReadTicket] = []
        for identity in Array(candidates.keys) {
            guard var candidate = candidates[identity], candidate.nextDue <= now else { continue }
            if blocked.contains(identity) {
                candidates.removeValue(forKey: identity)
                continue
            }
            guard !pending.contains(identity), var budget = ledger[candidate.key],
                  available(candidate.key, now: now), hasPhaseBudget(candidate) else { continue }
            budget.attempts += 1
            if !budget.hasEverWitnessed { budget.initialEnrollmentAttempts += 1 }
            ledger[candidate.key] = budget
            if !candidate.witnessed { candidate.enrollmentAttempts += 1 }
            if let attempts = candidate.recoveryAttempts { candidate.recoveryAttempts = attempts + 1 }
            candidate.nextDue = now.advanced(by: Self.minimumInterval)
            candidates[identity] = candidate
            tickets.append(ReadTicket(operationID: operationID, candidateID: candidate.id,
                identity: identity, rowRevision: candidate.rowRevision, rawSequence: candidate.rawSequence,
                epoch: candidate.epoch, startedAt: now))
        }
        return tickets
    }

    mutating func apply(_ sample: HermesRuntimeSample?, tickets: [ReadTicket],
                        rawSequences: [TaskIdentity: UInt64], pending: Set<TaskIdentity>,
                        blocked: Set<TaskIdentity>, epoch: UInt64, now: Instant) {
        for ticket in tickets {
            guard var candidate = candidates[ticket.identity], candidate.id == ticket.candidateID,
                  candidate.epoch == epoch, ticket.epoch == epoch,
                  candidate.rowRevision == ticket.rowRevision,
                  let budget = ledger[candidate.key], now < budget.deadline else { continue }
            if blocked.contains(ticket.identity) {
                candidates.removeValue(forKey: ticket.identity)
                continue
            }
            guard candidate.rawSequence == ticket.rawSequence,
                  (rawSequences[ticket.identity] ?? 0) == ticket.rawSequence,
                  !pending.contains(ticket.identity) else {
                candidate.idle = nil
                candidate.nextDue = now.advanced(by: Self.minimumInterval)
                candidates[ticket.identity] = candidate
                continue
            }
            guard let sample else {
                candidate.witnessed = false
                candidate.idle = nil
                if candidate.runtime == nil {
                    finishEnrollmentAttempt(candidate, now: now)
                } else {
                    if candidate.recoveryAttempts == nil { candidate.recoveryAttempts = 0 }
                    finishEnrollmentAttempt(candidate, now: now)
                }
                continue
            }
            // A successful sample of another backend or unsupported owner is
            // never a new baseline for the old Hook candidate.
            guard sample.supportsHookReconciliation, candidate.origin.matches(sample.backend),
                  candidate.runtime == nil || candidate.runtime?.backend == sample.backend else {
                candidates.removeValue(forKey: ticket.identity)
                continue
            }
            let observations = sample.rows.filter { $0.identity.sessionID == ticket.identity.id }
            guard observations.count == 1, let observation = observations.first,
                  sample.stableLeaseIdentities.contains(observation.identity) else {
                if candidate.runtime == nil, observations.isEmpty {
                    finishEnrollmentAttempt(candidate, now: now)
                } else {
                    candidates.removeValue(forKey: ticket.identity)
                }
                continue
            }
            guard candidate.runtime == nil || candidate.runtime == observation.identity else {
                candidates.removeValue(forKey: ticket.identity)
                continue
            }
            switch observation.status {
            case .working, .starting:
                ledger[candidate.key]?.hasEverWitnessed = true
                candidate.runtime = observation.identity
                candidate.witnessed = true
                candidate.enrollmentAttempts = 0
                candidate.recoveryAttempts = nil
                candidate.idle = nil
                candidate.nextDue = now.advanced(by: Self.workingInterval)
                candidates[ticket.identity] = candidate
            case .waiting:
                candidates.removeValue(forKey: ticket.identity)
            case .idle:
                guard candidate.witnessed, let runtime = candidate.runtime else {
                    finishEnrollmentAttempt(candidate, now: now)
                    continue
                }
                if let first = candidate.idle, first.operationID != ticket.operationID,
                   ticket.startedAt >= first.completedAt.advanced(by: Self.minimumInterval) {
                    overlays[ticket.identity] = Overlay(identity: ticket.identity, turnID: candidate.key.turnID,
                        rowRevision: candidate.rowRevision, epoch: epoch, runtime: runtime)
                    candidates.removeValue(forKey: ticket.identity)
                } else {
                    candidate.idle = Idle(operationID: ticket.operationID, completedAt: now)
                    candidate.nextDue = now.advanced(by: Self.minimumInterval)
                    candidates[ticket.identity] = candidate
                }
            }
        }
        expire(now: now)
    }

    /// Disconnect/config replacement requires a future accepted Running Hook.
    /// Keep the process-lifetime budget ledger, never evict it to reopen work.
    mutating func invalidate() {
        candidates.removeAll()
        overlays.removeAll()
        sleepingIdentities.removeAll()
    }

    mutating func block(_ identities: Set<TaskIdentity>) {
        for identity in identities {
            candidates.removeValue(forKey: identity)
            overlays.removeValue(forKey: identity)
            sleepingIdentities.remove(identity)
        }
    }

    mutating func sleep() {
        sleepingIdentities = Set(candidates.keys)
        candidates.removeAll()
        overlays.removeAll()
    }

    mutating func wake(epoch: UInt64, rawSequences: [TaskIdentity: UInt64], canEnroll: Bool, now: Instant) {
        let eligible = sleepingIdentities
        sleepingIdentities.removeAll()
        guard canEnroll else { return }
        for identity in eligible {
            guard let row = rows[identity] else { continue }
            enroll(row, rawSequence: rawSequences[identity] ?? 0, epoch: epoch, now: now)
        }
    }

    /// Legacy unscoped snapshots carry no accepted provenance.
    mutating func clearRows() {
        invalidate()
        rows.removeAll()
    }

    private func qualifyingTurn(_ row: LocalAgentConnectorRow) -> String? {
        guard row.task.source == "hermes", row.task.status == .running,
              row.task.parentIdentity == nil, case .running = row.action,
              row.runtimeOrigin != nil, let turn = row.generationID, !turn.isEmpty else { return nil }
        return turn
    }

    private mutating func enroll(_ row: LocalAgentConnectorRow, rawSequence: UInt64, epoch: UInt64, now: Instant) {
        guard candidates.count < Self.maximumCandidates, let turn = qualifyingTurn(row), let origin = row.runtimeOrigin else { return }
        let key = BudgetKey(identity: row.task.identity, turnID: turn)
        if ledger[key] == nil {
            guard ledger.count < Self.maximumLedgerEntries else { return }
            ledger[key] = Budget(deadline: now.advanced(by: Self.maximumDuration))
        }
        guard available(key, now: now) else { return }
        candidates[row.task.identity] = Candidate(id: UUID(), key: key, origin: origin, epoch: epoch,
            rowRevision: row.acceptedRevision, rawSequence: rawSequence, nextDue: now)
    }

    private func available(_ key: BudgetKey, now: Instant) -> Bool {
        guard let budget = ledger[key] else { return false }
        return budget.attempts < Self.maximumAttempts && now < budget.deadline
            && (budget.hasEverWitnessed || budget.initialEnrollmentAttempts < 3)
    }

    private mutating func finishEnrollmentAttempt(_ candidate: Candidate, now: Instant) {
        if let attempts = candidate.recoveryAttempts {
            guard attempts < Self.unavailableIntervals.count else {
                candidates.removeValue(forKey: candidate.key.identity)
                return
            }
            var next = candidate
            next.nextDue = now.advanced(by: Self.unavailableIntervals[attempts])
            next.idle = nil
            candidates[candidate.key.identity] = next
            return
        }
        guard candidate.enrollmentAttempts < 3 else {
            candidates.removeValue(forKey: candidate.key.identity)
            return
        }
        var next = candidate
        next.nextDue = now.advanced(by: Self.minimumInterval)
        next.idle = nil
        candidates[candidate.key.identity] = next
    }

    private mutating func expire(now: Instant) {
        candidates = candidates.filter { available($0.value.key, now: now) && hasPhaseBudget($0.value) }
    }

    /// Admission is checked at read start, independently of which result path
    /// the previous attempt took. Superseded/cancelled reads spend the same
    /// phase allowance as unavailable or idle reads.
    private func hasPhaseBudget(_ candidate: Candidate) -> Bool {
        if let attempts = candidate.recoveryAttempts { return attempts < Self.unavailableIntervals.count }
        return candidate.witnessed || candidate.enrollmentAttempts < 3
    }
}
