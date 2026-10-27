import Foundation

public enum OpenClawApprovalKind: String, Codable, Sendable { case execution, plugin }
public enum OpenClawApprovalChoice: String, Codable, Sendable {
    case once = "allow-once", deny
}
public enum OpenClawApprovalConnectionState: Equatable, Sendable {
    case disabled, connecting, ready, unavailable, unsupported
}
public enum OpenClawApprovalState: Equatable, Sendable {
    case pending, sending, confirmed(OpenClawApprovalChoice)
    case handledElsewhere, expired, unconfirmed, unavailable
}

/// Memory-only projection of a reviewed native request. No command or decision
/// is persisted. The opaque revision is calculated in the Gateway runtime.
public struct OpenClawApprovalEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let nativeID: String
    public let revision: String
    public let kind: OpenClawApprovalKind
    public let sessionKey: String?
    public let command: String?
    public let host: String?
    public let nodeID: String?
    public let cwd: String?
    public let warningText: String?
    public let title: String?
    public let description: String?
    public let severity: String?
    public let toolName: String?
    public let choices: Set<OpenClawApprovalChoice>
    public let expiresAt: Date
    public internal(set) var state: OpenClawApprovalState

    public var taskIdentity: TaskIdentity? {
        guard let sessionKey, LocalAgentEvent.validSessionId(sessionKey) != nil else { return nil }
        return TaskIdentity(source: "openclaw", id: sessionKey)
    }
}

struct OpenClawApprovalWireRequest: Decodable, Equatable, Sendable {
    var bridgeInstance = ""
    let kind: OpenClawApprovalKind
    let id: String
    let revision: String
    let createdAtMs: Double
    let expiresAtMs: Double
    let choices: [OpenClawApprovalChoice]
    let sessionKey: String?
    let command: String?
    let host: String?
    let nodeID: String?
    let cwd: String?
    let warningText: String?
    let title: String?
    let description: String?
    let severity: String?
    let toolName: String?

    enum CodingKeys: String, CodingKey {
        case kind, id, revision, createdAtMs, expiresAtMs, choices, sessionKey
        case command, host, nodeID, cwd, warningText, title, description, severity, toolName
    }

    func binding(to instance: String) -> Self {
        var value = self; value.bridgeInstance = instance; return value
    }
    var entryID: String { "\(bridgeInstance):\(kind.rawValue):\(id)" }
    var decisionKey: String { "\(kind.rawValue):\(id)" }
    var expiresAt: Date { Date(timeIntervalSince1970: expiresAtMs / 1_000) }

    func validate() throws {
        func text(_ value: String?, maximum: Int, required: Bool = false) -> Bool {
            guard let value else { return !required }
            return (!required || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                && value.utf8.count <= maximum && !value.utf8.contains(0)
        }
        guard UUID(uuidString: bridgeInstance) != nil,
              text(id, maximum: 256, required: true), id == id.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              revision.utf8.count == 64,
              revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              createdAtMs.isFinite, expiresAtMs.isFinite,
              createdAtMs > 0, expiresAtMs > createdAtMs, expiresAtMs < 9_007_199_254_740_991,
              createdAtMs.rounded(.down) == createdAtMs, expiresAtMs.rounded(.down) == expiresAtMs,
              (1...2).contains(choices.count), Set(choices).count == choices.count,
              text(sessionKey, maximum: 256), sessionKey == sessionKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              text(command, maximum: 32_768),
              text(host, maximum: 128), text(nodeID, maximum: 512), text(cwd, maximum: 4_096),
              text(warningText, maximum: 16_384), text(title, maximum: 4_096),
              text(description, maximum: 32_768), text(severity, maximum: 128),
              text(toolName, maximum: 512)
        else { throw OpenClawApprovalFailure.invalidResponse }
        switch kind {
        case .execution:
            guard text(command, maximum: 32_768, required: true),
                  host == "gateway"
            else { throw OpenClawApprovalFailure.unsupported }
        case .plugin:
            guard text(title, maximum: 4_096, required: true),
                  text(description, maximum: 32_768, required: true)
            else { throw OpenClawApprovalFailure.unsupported }
        }
    }

    func entry(state: OpenClawApprovalState = .pending) -> OpenClawApprovalEntry {
        .init(id: entryID, nativeID: id, revision: revision, kind: kind, sessionKey: sessionKey,
              command: command, host: host, nodeID: nodeID, cwd: cwd, warningText: warningText,
              title: title, description: description, severity: severity, toolName: toolName,
              choices: Set(choices), expiresAt: expiresAt, state: state)
    }
}

enum OpenClawApprovalEvent: Sendable {
    case ready(instance: String)
    case snapshot(instance: String, sequence: UInt64, requests: [OpenClawApprovalWireRequest])
    case state(OpenClawApprovalConnectionState)
}
enum OpenClawApprovalSendResult: Sendable {
    case confirmed, handledElsewhere, changed, unconfirmed, unavailable
}
enum OpenClawApprovalFailure: Error { case unavailable, unsupported, invalidResponse }

final class OpenClawApprovalPermit: @unchecked Sendable {
    private let lock = NSLock()
    private var revoked = false
    func revoke() { lock.lock(); revoked = true; lock.unlock() }
    func check() throws {
        try whileValid {}
    }
    func whileValid<T>(_ operation: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if revoked || Task.isCancelled { throw CancellationError() }
        return try operation()
    }
}

protocol OpenClawNativeApprovalClient: Sendable {
    func run(permit: OpenClawApprovalPermit,
             receive: @escaping @Sendable (OpenClawApprovalEvent) async -> Void) async throws
    func refresh(permit: OpenClawApprovalPermit) async throws
    func respond(_ request: OpenClawApprovalWireRequest, submissionID: String,
                 choice: OpenClawApprovalChoice, permit: OpenClawApprovalPermit) async -> OpenClawApprovalSendResult
    func stopAndWait() async
}
