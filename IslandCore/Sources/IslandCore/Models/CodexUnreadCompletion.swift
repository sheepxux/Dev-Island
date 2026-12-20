import Foundation

/// Conversation unread state gates a witnessed completion; it is not a
/// per-turn read receipt. No response text or account context is retained.
public struct CodexCompletionReadProjection: Sendable, Equatable {
    public enum Phase: String, Sendable { case inProgress, completed, failed, interrupted, unknown }
    public let turnID: String?
    public let phase: Phase
    public let hasUnreadTurn: Bool?
    public let hasPendingWork: Bool
    public let authoritative: Bool

    public init(turnID: String?, phase: Phase, hasUnreadTurn: Bool?,
                hasPendingWork: Bool = false, authoritative: Bool = true) {
        self.turnID = turnID; self.phase = phase; self.hasUnreadTurn = hasUnreadTurn
        self.hasPendingWork = hasPendingWork; self.authoritative = authoritative
    }
}

public struct CodexUnreadCompletionCandidate: Sendable, Equatable, Identifiable {
    public var id: UUID { generation }
    public let taskIdentity: TaskIdentity
    public let turnID: String
    public let binding: CodexQuestionBinding
    public let generation: UUID
    public let firstEligibleUptime: TimeInterval

    public init(taskIdentity: TaskIdentity, turnID: String, binding: CodexQuestionBinding,
                generation: UUID = UUID(), firstEligibleUptime: TimeInterval) {
        self.taskIdentity = taskIdentity; self.turnID = turnID; self.binding = binding
        self.generation = generation; self.firstEligibleUptime = firstEligibleUptime
    }
}

public struct CodexCompletionEmissionClaim: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let candidate: CodexUnreadCompletionCandidate
    public init(id: UUID = UUID(), candidate: CodexUnreadCompletionCandidate) {
        self.id = id; self.candidate = candidate
    }
}

/// A bounded evidence ledger. Clearing live records never clears terminal
/// identities, so reconnecting or marking an old conversation unread cannot
/// create another reminder for a previously handled completion.
struct CodexUnreadCompletionPolicy {
    static let maximumRoots = 16
    static let maximumTerminalIdentities = 4_096
    static let hintInterval: TimeInterval = 5
    static let maximumHints = 4
    static let retentionInterval: TimeInterval = 15 * 60

    private struct Identity: Hashable { let thread: String; let turn: String }
    private enum Phase: Equatable { case running, eligible, claimed, retired }
    private struct Record {
        var turnID: String
        var binding: CodexQuestionBinding
        var revision: Int
        var phase: Phase
        var candidate: CodexUnreadCompletionCandidate?
        var claim: CodexCompletionEmissionClaim?
        var suspended = false
        var observationToken = UUID()
        var confirmationAttempted = false
        var confirmationAccepted = false
        var hintCount = 0
        var lastHint: TimeInterval?
    }

    private(set) var enabled = false
    private var scope: Set<String> = []
    private var records: [String: Record] = [:]
    private var terminal: Set<Identity> = []

    var candidates: [CodexUnreadCompletionCandidate] {
        records.values.filter { $0.phase == .eligible }.compactMap(\.candidate)
            .sorted { $0.firstEligibleUptime < $1.firstEligibleUptime }
    }

    mutating func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        records.removeAll()
    }

    mutating func setScope(_ threads: Set<String>) {
        scope = Set(threads.filter { UUID(uuidString: $0) != nil }.sorted().prefix(Self.maximumRoots))
        records = records.filter { scope.contains($0.key) }
    }

    mutating func disconnect() { records.removeAll() }

    mutating func observeTurnBoundary(thread: String, turnID: String?) -> Bool {
        guard turnID == nil || records[thread]?.turnID != turnID else { return false }
        // Positive new-work evidence is stronger than a transport gap: the
        // old running turn must not be rearmed by delayed native echoes.
        if let old = records[thread] { remember(.init(thread: thread, turn: old.turnID)) }
        records.removeValue(forKey: thread)
        return true
    }

    mutating func invalidate(_ thread: String, continuous: Bool) {
        guard var record = records[thread] else { return }
        if continuous {
            record.suspended = true
            record.observationToken = UUID()
            record.confirmationAccepted = false
            records[thread] = record
        } else { records.removeValue(forKey: thread) }
    }

    mutating func apply(_ snapshot: CodexQuestionSnapshot, now: TimeInterval) {
        let thread = snapshot.conversationID
        guard enabled, snapshot.hostID == "local", scope.contains(thread), snapshot.revision >= 0 else { return }
        var previous = records[thread]
        if previous?.binding != snapshot.binding { previous = nil; records.removeValue(forKey: thread) }
        if let previous, snapshot.revision < previous.revision { return }
        guard let projection = snapshot.completionRead, projection.authoritative,
              let turn = projection.turnID, !turn.isEmpty,
              turn.utf8.count <= CodexNativeQuestionLimits.maximumIdentityBytes else {
            records.removeValue(forKey: thread)
            return
        }
        let identity = Identity(thread: thread, turn: turn)
        if previous?.turnID != turn { previous = nil }
        var record = previous ?? Record(turnID: turn, binding: snapshot.binding,
                                        revision: snapshot.revision, phase: .retired)
        record.revision = snapshot.revision
        switch projection.phase {
        case .inProgress:
            // Only a genuinely new running observation can establish a live
            // baseline. A terminal tombstone wins over late source echoes.
            guard !terminal.contains(identity) else { records.removeValue(forKey: thread); return }
            record.phase = .running
            record.candidate = nil; record.claim = nil
            record.suspended = false
        case .completed:
            if record.phase == .running, !terminal.contains(identity),
               terminal.count < Self.maximumTerminalIdentities {
                terminal.insert(identity)
                if projection.hasUnreadTurn == true, !projection.hasPendingWork {
                    record.phase = .eligible
                    record.candidate = .init(taskIdentity: .init(source: "codex", id: thread),
                        turnID: turn, binding: snapshot.binding, firstEligibleUptime: now)
                } else { record.phase = .retired }
            } else if record.phase != .eligible && record.phase != .claimed {
                remember(identity)
                record.phase = .retired
            }
            if projection.hasUnreadTurn != true || projection.hasPendingWork
                || record.candidate.map({ now - $0.firstEligibleUptime >= Self.retentionInterval }) == true {
                record.phase = .retired; record.candidate = nil; record.claim = nil
            }
            record.suspended = false
        case .failed, .interrupted, .unknown:
            remember(identity)
            record.phase = .retired; record.candidate = nil; record.claim = nil
            record.suspended = false
        }
        records[thread] = record
    }

    private mutating func remember(_ identity: Identity) {
        if terminal.count < Self.maximumTerminalIdentities { terminal.insert(identity) }
    }

    mutating func retire(_ candidate: CodexUnreadCompletionCandidate) {
        let thread = candidate.taskIdentity.id
        guard var record = records[thread], record.candidate == candidate else { return }
        record.phase = .retired; record.candidate = nil; record.claim = nil
        record.observationToken = UUID()
        records[thread] = record
    }

    mutating func beginConfirmation(_ candidate: CodexUnreadCompletionCandidate) -> UUID? {
        let thread = candidate.taskIdentity.id
        guard enabled, var record = records[thread], record.phase == .eligible,
              record.candidate == candidate, !record.confirmationAttempted else { return nil }
        record.confirmationAttempted = true
        records[thread] = record
        return record.observationToken
    }

    mutating func finishConfirmation(_ candidate: CodexUnreadCompletionCandidate, token: UUID,
                                     receivedSnapshot: Bool) -> CodexUnreadCompletionCandidate? {
        let thread = candidate.taskIdentity.id
        guard receivedSnapshot, enabled, var record = records[thread], record.phase == .eligible,
              record.candidate == candidate, !record.suspended,
              record.observationToken == token else { retire(candidate); return nil }
        record.confirmationAccepted = true
        records[thread] = record
        return candidate
    }

    mutating func claim(_ candidate: CodexUnreadCompletionCandidate) -> CodexCompletionEmissionClaim? {
        let thread = candidate.taskIdentity.id
        guard enabled, var record = records[thread], record.phase == .eligible,
              record.candidate == candidate, record.confirmationAccepted, !record.suspended else { return nil }
        let claim = CodexCompletionEmissionClaim(candidate: candidate)
        record.phase = .claimed; record.claim = claim
        records[thread] = record
        return claim
    }

    func isCurrent(_ claim: CodexCompletionEmissionClaim) -> Bool {
        guard enabled, let record = records[claim.candidate.taskIdentity.id] else { return false }
        return record.phase == .claimed && !record.suspended && record.claim == claim
    }

    mutating func admitHint(thread: String, now: TimeInterval) -> Bool {
        guard enabled, var record = records[thread],
              record.phase == .eligible || record.phase == .claimed,
              let candidate = record.candidate,
              now - candidate.firstEligibleUptime < Self.retentionInterval,
              record.hintCount < Self.maximumHints,
              record.lastHint.map({ now - $0 >= Self.hintInterval }) ?? true else { return false }
        record.hintCount += 1; record.lastHint = now
        records[thread] = record
        invalidate(thread, continuous: true)
        return true
    }
}

/// Context has no authoritative reference available to this follower. Check
/// its reviewed shape, then discard it; only an owner snapshot makes a fact.
enum CodexCompletionReadHintPolicy {
    static func conversationID(in message: CodexIPCValue, tracked: Set<String>) -> String? {
        guard message["type"]?.stringValue == "broadcast",
              message["method"]?.stringValue == "thread-read-state-changed",
              message["version"]?.integerValue == 3,
              bounded(message["sourceClientId"]?.stringValue, limit: 256),
              let params = message["params"], params["hostId"]?.stringValue == "local",
              let thread = params["conversationId"]?.stringValue,
              UUID(uuidString: thread) != nil, tracked.contains(thread),
              params["hasUnreadTurn"]?.boolValue != nil,
              let context = params["context"],
              bounded(context["executionHostKey"]?.stringValue, limit: 4_096),
              let identity = context["identity"] else { return nil }
        switch identity["kind"]?.stringValue {
        case "chatgpt":
            guard bounded(identity["accountId"]?.stringValue, limit: 256),
                  bounded(identity["userId"]?.stringValue, limit: 256) else { return nil }
        case "execution-storage":
            guard bounded(identity["authMode"]?.stringValue, limit: 256) else { return nil }
        default: return nil
        }
        return thread
    }

    private static func bounded(_ value: String?, limit: Int) -> Bool {
        guard let value else { return false }
        return !value.isEmpty && value.utf8.count <= limit
    }
}
