import Foundation

/// Metadata from an in-process observer. The sequence is assigned before
/// asynchronous transport, and is shared by starts, terminals and resets.
public struct LocalRunObservation: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case start, completed, cancelled, unobserved, reset
    }

    public let observerId: String
    public let sequence: Int64
    public let runId: String?
    public let kind: Kind

    public init?(observerId: String?, sequence: Int64?, runId: String?, kind: Kind) {
        guard let observerId = LocalAgentEvent.validSessionId(observerId),
              let sequence, sequence > 0, sequence <= 9_007_199_254_740_991
        else { return nil }
        let validatedRunId = LocalAgentEvent.validSessionId(runId)
        guard kind == .reset || validatedRunId != nil else { return nil }
        self.observerId = observerId
        self.sequence = sequence
        self.runId = validatedRunId
        self.kind = kind
    }
}

/// Fail closed when bounded bookkeeping fills: an untracked event cannot
/// finish, resurrect or evict a tracked run. Reset tombstones survive removal
/// of the displayed task. No elapsed duration is treated as run completion.
struct LocalRunObservationTable {
    static let maximumSessions = 1_024
    static let maximumRunsPerSession = 64
    static let maximumRetiredObservers = 64

    private struct Session {
        var sequence: Int64 = 0
        var runs: Set<String> = []
        var latestRun: String?
        var latestOutcome: LocalAgentEvent.Action?
        var hasUntrackedActivity = false
    }

    struct Resolution {
        var action: LocalAgentEvent.Action?
        var removeAllTasks = false
    }

    private var observerId: String?
    private var retiredObservers: Set<String> = []
    private var sessions: [String: Session] = [:]
    private struct PendingKey: Hashable {
        let observerId: String
        let sessionId: String
    }
    private var unseenTerminals: [PendingKey: Int64] = [:]

    func acceptsChildStart(observerId: String, parentSessionId: String, parentRunId: String,
                           sequence: Int64) -> Bool {
        guard self.observerId == observerId, let parent = sessions[parentSessionId] else { return false }
        return sequence > parent.sequence && parent.runs.contains(parentRunId) && !parent.hasUntrackedActivity
    }

    mutating func resolve(_ observation: LocalRunObservation, sessionId: String) -> Resolution {
        var resolution = Resolution()
        if observation.observerId != observerId {
            guard !retiredObservers.contains(observation.observerId),
                  retiredObservers.count < Self.maximumRetiredObservers
            else { return resolution }
            if observation.kind != .start && observation.kind != .reset {
                let key = PendingKey(observerId: observation.observerId, sessionId: sessionId)
                if unseenTerminals[key] != nil || unseenTerminals.count < Self.maximumSessions {
                    unseenTerminals[key] = max(unseenTerminals[key] ?? 0, observation.sequence)
                }
                return resolution
            }
            let pendingKey = PendingKey(observerId: observation.observerId, sessionId: sessionId)
            guard observation.sequence > (unseenTerminals[pendingKey] ?? 0),
                  unseenTerminals.count < Self.maximumSessions
            else { return resolution }
            if let observerId { retiredObservers.insert(observerId) }
            observerId = observation.observerId
            sessions.removeAll(keepingCapacity: true)
            for (key, sequence) in unseenTerminals where key.observerId == observerId {
                sessions[key.sessionId] = Session(sequence: sequence)
            }
            unseenTerminals = unseenTerminals.filter { !retiredObservers.contains($0.key.observerId) && $0.key.observerId != observerId }
            // A new Gateway observer cannot attest to the previous process's
            // active runs. Remove their cards without asserting completion.
            resolution.removeAllTasks = true
        }
        guard sessions[sessionId] != nil || sessions.count < Self.maximumSessions else {
            return resolution
        }
        var session = sessions[sessionId] ?? Session()
        guard observation.sequence > session.sequence else { return resolution }
        session.sequence = observation.sequence
        defer { sessions[sessionId] = session }

        switch observation.kind {
        case .reset:
            session.runs.removeAll()
            session.latestRun = nil
            session.latestOutcome = nil
            session.hasUntrackedActivity = false
            resolution.action = .sessionEnd
        case .start:
            guard let runId = observation.runId else { return resolution }
            guard session.runs.contains(runId) || session.runs.count < Self.maximumRunsPerSession else {
                session.hasUntrackedActivity = true
                return resolution
            }
            session.runs.insert(runId)
            session.latestRun = runId
            session.latestOutcome = nil
            resolution.action = .running
        case .completed, .cancelled, .unobserved:
            guard let runId = observation.runId, session.runs.remove(runId) != nil else {
                return resolution
            }
            if session.latestRun == runId {
                switch observation.kind {
                case .completed: session.latestOutcome = .completed(phase: nil)
                case .cancelled: session.latestOutcome = .completed(phase: "Stopped")
                default: session.latestOutcome = .sessionEnd
                }
            }
            resolution.action = session.runs.isEmpty
                ? (session.hasUntrackedActivity ? .sessionEnd : (session.latestOutcome ?? .sessionEnd))
                : .running
        }
        return resolution
    }
}
