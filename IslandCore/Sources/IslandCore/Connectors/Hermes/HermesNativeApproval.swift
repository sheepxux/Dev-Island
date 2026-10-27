import CryptoKit
import Foundation

public enum HermesNativeApprovalChoice: String, Sendable, Equatable, CaseIterable {
    case once, deny
}

public enum HermesNativeApprovalState: Sendable, Equatable {
    case pending, sending, handledElsewhere, unconfirmed, unavailable
    case confirmed(HermesNativeApprovalChoice)
}

public enum HermesNativeApprovalConnectionState: String, Sendable, Equatable {
    case disabled, idle, checking, ready, unavailable, unsupportedVersion
}

/// Presentation only. Constructing this value never grants native write authority.
/// Commands and descriptions are deliberately neither Codable nor persisted.
public struct HermesNativeApprovalEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let revision: String
    public let taskIdentity: TaskIdentity
    public let command: String
    public let detail: String
    public let choices: [HermesNativeApprovalChoice]
    public var state: HermesNativeApprovalState

    public init(id: String, revision: String, taskIdentity: TaskIdentity, command: String,
                detail: String, choices: [HermesNativeApprovalChoice], state: HermesNativeApprovalState) {
        self.id = id; self.revision = revision; self.taskIdentity = taskIdentity
        self.command = command; self.detail = detail; self.choices = choices; self.state = state
    }
}

struct HermesApprovalIdentity: Hashable, Sendable {
    let pid: Int32
    let startedAt: Double
    let port: Int
    let leaseID: String
    let runtimeID: String
    let sessionID: String
    /// Exact configuration, managed payload, and storage location admitted
    /// when this request was discovered; a later valid replacement differs.
    let observerFingerprint: HermesPluginInstaller.ReadCompatibleObserverFingerprint

    var backend: HermesDesktopRuntimeProbe.Backend {
        .init(pid: pid, startedAt: startedAt, port: port)
    }
}

struct HermesNativeApprovalRequest: Equatable, Sendable {
    let identity: HermesApprovalIdentity
    let requestID: String
    let id: String
    let revision: String
    let command: String
    let detail: String
    let choices: [HermesNativeApprovalChoice]

    func entry(state: HermesNativeApprovalState = .pending) -> HermesNativeApprovalEntry {
        .init(id: id, revision: revision, taskIdentity: .init(source: "hermes", id: identity.sessionID),
              command: command, detail: detail, choices: choices, state: state)
    }

    static func decode(_ value: [String: Any], identity: HermesApprovalIdentity) throws -> Self {
        // This pinned backend's approval.pending returns the raw queue entry.
        // Its native _approval_request_payload adds once/deny when choices is
        // absent (server.py:722); no wider grant is synthesized here. All calls
        // to this decoder sit behind that exact source compatibility gate.
        let offered: [String]
        if value["choices"] == nil { offered = ["once", "deny"] }
        else if let explicit = value["choices"] as? [String] { offered = explicit }
        else { throw HermesNativeApprovalFailure.unsupported }
        guard let requestID = value["request_id"] as? String,
              requestID.count == 32, requestID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let command = value["command"] as? String, !command.isEmpty, command.utf8.count <= 32_768,
              let detail = value["description"] as? String, detail.utf8.count <= 8_192,
              !offered.isEmpty, offered.count <= 8,
              Set(offered).count == offered.count,
              offered.allSatisfy({ ["once", "deny", "session", "always"].contains($0) }),
              !command.contains("\0"), !detail.contains("\0") else {
            throw HermesNativeApprovalFailure.unsupported
        }
        // Retain a digest of the entire bounded native payload, including fields
        // not rendered here. A changed policy or command invalidates a stale click.
        let canonical = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        guard canonical.count <= 65_536 else { throw HermesNativeApprovalFailure.invalidResponse }
        let key: [String: Any] = ["pid": identity.pid, "start": identity.startedAt, "port": identity.port,
            "lease": identity.leaseID, "runtime": identity.runtimeID,
            "session": identity.sessionID, "request": requestID]
        let id = digest(try JSONSerialization.data(withJSONObject: key, options: [.sortedKeys]))
        let choices = offered.compactMap(HermesNativeApprovalChoice.init(rawValue:))
        guard !choices.isEmpty else { throw HermesNativeApprovalFailure.unsupported }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var revisionBytes = try encoder.encode(identity.observerFingerprint)
        revisionBytes.append(0)
        revisionBytes.append(canonical)
        // Keep the native request ID stable for attempted-write tombstones,
        // but reject a click captured before a valid installation replacement.
        return Self(identity: identity, requestID: requestID, id: id, revision: digest(revisionBytes),
                    command: command, detail: detail, choices: choices)
    }

    private static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

enum HermesNativeApprovalFailure: Error, Equatable { case unavailable, unsupported, invalidResponse, revoked, noActiveSessions }
enum HermesNativeApprovalSendResult: Sendable {
    case confirmed, handledElsewhere, changed, unavailable, unconfirmed
}

/// A revocation fence shared by the coordinator and the final socket send.
/// The send is enqueued while holding this lock; revocation can therefore
/// prevent a future write, but cannot claim to undo one already enqueued.
final class HermesApprovalPermit: @unchecked Sendable {
    private let lock = NSLock()
    private var valid = true
    private var attempted = Set<String>()

    func revoke() { lock.lock(); valid = false; lock.unlock() }
    func check() throws {
        lock.lock(); let allowed = valid; lock.unlock()
        if !allowed || Task.isCancelled { throw HermesNativeApprovalFailure.revoked }
    }
    func enqueueOnce(requestID: String, _ body: () -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard valid, !Task.isCancelled, attempted.insert(requestID).inserted else {
            throw HermesNativeApprovalFailure.revoked
        }
        body()
    }
    func enqueueRead(_ body: () -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard valid, !Task.isCancelled else { throw HermesNativeApprovalFailure.revoked }
        body()
    }
}

protocol HermesNativeApprovalClient: Sendable {
    func pending(waitingSessionIDs: Set<String>?, permit: HermesApprovalPermit) async throws -> [HermesNativeApprovalRequest]
    func respond(to request: HermesNativeApprovalRequest, choice: HermesNativeApprovalChoice,
                 permit: HermesApprovalPermit) async -> HermesNativeApprovalSendResult
}
