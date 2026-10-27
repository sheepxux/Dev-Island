import CoreFoundation
import CryptoKit
import Foundation

public enum OpenClawQuestionSendResult: Equatable, Sendable {
    case confirmed, handledElsewhere, changed, unconfirmed, unavailable
}

/// No background service or automatic answer retry. The owning store refreshes
/// this client only while native questions are explicitly enabled.
public actor OpenClawQuestionClient {
    typealias Call = @Sendable (OpenClawQuestionMethod, Data) async throws -> Data
    private let call: Call
    private let now: @Sendable () -> Date
    private nonisolated let lifetime: OpenClawApprovalPermit
    private var generation = UUID()
    private var attempted = Set<String>()
    private var submitting = false

    public init() {
        let binding = OpenClawQuestionCommandBinding()
        let lifetime = OpenClawApprovalPermit()
        self.lifetime = lifetime
        call = { method, params in
            try await Task.detached(priority: .utility) {
                try lifetime.check()
                return try OpenClawQuestionCommand.run(method: method, params: params, binding: binding, lifetime: lifetime)
            }.value
        }
        now = { .now }
    }

    init(call: @escaping Call, now: @escaping @Sendable () -> Date = { .now }) {
        self.call = call; self.now = now; lifetime = OpenClawApprovalPermit()
    }

    public nonisolated func stop() { lifetime.revoke() }
    private var stopped: Bool {
        do { try lifetime.check(); return false } catch { return true }
    }

    public func refresh() async throws -> [OpenClawNativeQuestionRequest] {
        guard !stopped else { throw OpenClawQuestionFailure.unavailable }
        let epoch = generation
        let data = try await call(.list, Data("{}".utf8))
        guard !stopped, epoch == generation else { throw OpenClawQuestionFailure.unavailable }
        return try OpenClawQuestionProtocol.list(data, now: now())
    }

    public func submit(_ request: OpenClawNativeQuestionRequest,
                       answers: [String: [String]], resolutionID: UUID = UUID()) async -> OpenClawQuestionSendResult {
        guard !stopped, !submitting, attempted.count < 1_024, request.expiresAt > now() else { return .unavailable }
        let key = "\(request.id):\(request.createdAt.timeIntervalSince1970)"
        guard !attempted.contains(key) else { return .unconfirmed }
        let canonical: [String: [String]]
        do { canonical = try OpenClawQuestionProtocol.answers(answers, for: request) }
        catch { return .unavailable }
        let epoch = generation
        submitting = true
        defer { submitting = false }
        do {
            let data = try await call(.get, json(["id": request.id]))
            guard !stopped, epoch == generation, request.expiresAt > now() else { return .unavailable }
            let current = try OpenClawQuestionProtocol.get(data, now: now())
            guard current == request else { return .changed }
        } catch OpenClawQuestionFailure.notFound { return .handledElsewhere }
        catch OpenClawQuestionFailure.alreadyTerminal { return .handledElsewhere }
        catch { return .unavailable }

        guard !stopped, epoch == generation, request.expiresAt > now() else { return .unavailable }
        attempted.insert(key)
        do {
            _ = try await call(.resolve, json([
                "id": request.id, "answers": ["answers": canonical],
                "resolutionId": resolutionID.uuidString, "resolvedBy": "Dev Island",
            ]))
        } catch OpenClawQuestionFailure.notFound { return .handledElsewhere }
        catch OpenClawQuestionFailure.alreadyTerminal { return .handledElsewhere }
        catch OpenClawQuestionFailure.invalidAnswer { return .changed }
        catch { /* A lost resolve response may still have committed; query its native receipt. */ }
        guard !stopped, epoch == generation else { return .unconfirmed }
        do {
            let receipt = try await call(.waitAnswer, json([
                "id": request.id, "timeoutMs": 1, "includeResolutionId": true,
            ]))
            guard !stopped, epoch == generation else { return .unconfirmed }
            return OpenClawQuestionProtocol.confirms(receipt, resolutionID: resolutionID, answers: canonical)
                ? .confirmed : .unconfirmed
        } catch { return .unconfirmed }
    }

    private func json(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}

enum OpenClawQuestionMethod: String, Sendable {
    case list = "question.list", get = "question.get", resolve = "question.resolve", waitAnswer = "question.waitAnswer"
}

final class OpenClawQuestionCommandBinding: @unchecked Sendable {
    private let lock = NSLock()
    private var fingerprint: Data?

    func validate(_ value: Data, initialRead: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        if fingerprint == nil, initialRead { fingerprint = value }
        guard fingerprint == value else { throw OpenClawQuestionFailure.installationUnavailable }
    }
}

enum OpenClawQuestionCommand {
    /// Public SDK facade used by the official CLI, with explicit least-privilege
    /// scope and read-only client state. Answer bytes never enter argv or a file.
    static let source = #"""
    import { pathToFileURL } from "node:url";
    const method = process.env.DEV_ISLAND_QUESTION_METHOD;
    const params = JSON.parse(process.env.DEV_ISLAND_QUESTION_PARAMS);
    const sdkPath = process.env.DEV_ISLAND_QUESTION_SDK;
    delete process.env.DEV_ISLAND_QUESTION_METHOD;
    delete process.env.DEV_ISLAND_QUESTION_PARAMS;
    delete process.env.DEV_ISLAND_QUESTION_SDK;
    if (!["question.list", "question.get", "question.resolve", "question.waitAnswer"].includes(method)) process.exit(1);
    const { callGatewayFromCli } = await import(pathToFileURL(sdkPath).href);
    try {
      const result = await callGatewayFromCli(method, { timeout: "2500", json: true }, params,
        { scopes: ["operator.questions"], sharedStateMode: "read-only", progress: false });
      process.stdout.write(JSON.stringify({ ok: true, result }));
    } catch (error) {
      const reason = error?.details?.reason;
      const allowed = ["QUESTION_NOT_FOUND", "QUESTION_ALREADY_TERMINAL", "QUESTION_INVALID_ANSWER"];
      process.stdout.write(JSON.stringify({ ok: false, reason: allowed.includes(reason) ? reason : "unavailable" }));
      process.exitCode = 1;
    }
    """#

    static func run(method: OpenClawQuestionMethod, params: Data,
                    home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    systemBins: [URL] = ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) },
                    timeout: TimeInterval = 5,
                    binding: OpenClawQuestionCommandBinding? = nil,
                    lifetime: OpenClawApprovalPermit? = nil) throws -> Data {
        try lifetime?.check()
        guard params.count <= 65_536 else {
            throw method == .resolve ? OpenClawQuestionFailure.invalidAnswer : .unsupportedPayload
        }
        guard let paramsText = String(data: params, encoding: .utf8) else { throw OpenClawQuestionFailure.unsupportedPayload }
        let config = home.appendingPathComponent(".openclaw/openclaw.json")
        guard let profile = OpenClawGatewayRestart.canonicalURL(config.deletingLastPathComponent()),
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config),
              var initial = try? ManagedConfigFile.snapshotIfExists(at: config)?.data,
              let endpoint = OpenClawGatewayRestart.localEndpoint(from: initial),
              let root = try? OpenClawQuestionProtocol.object(initial),
              let gateway = root["gateway"] as? [String: Any],
              gateway["bind"] == nil || gateway["bind"] as? String == "loopback",
              gateway["remote"] == nil else { throw OpenClawQuestionFailure.installationUnavailable }
        defer { initial.resetBytes(in: initial.indices); initial.removeAll(keepingCapacity: false) }
        let launcher: URL
        switch OpenClawGatewayRestart.discoverLauncher(homeDirectory: home, systemBinDirectories: systemBins,
                                                       expectedVersion: OpenClawQuestionProtocol.version) {
        case .available(let value): launcher = value
        case .unavailable: throw OpenClawQuestionFailure.executableUnavailable
        case .unsupportedVersion: throw OpenClawQuestionFailure.unsupportedVersion
        }
        guard let node = OpenClawGatewayRestart.discoverNode(homeDirectory: home, systemBinDirectories: systemBins, launcher: launcher) else {
            throw OpenClawQuestionFailure.executableUnavailable
        }
        guard var environment = OpenClawGatewayRestart.authenticationEnvironment(from: initial) else {
            throw OpenClawQuestionFailure.authenticationUnavailable
        }
        defer { environment.removeAll(keepingCapacity: false) }
        let sdk = launcher.deletingLastPathComponent().appendingPathComponent("dist/plugin-sdk/gateway-runtime.js")
        guard let sdkData = try? ManagedConfigFile.snapshotIfExists(at: sdk, maximumBytes: 512 * 1_024)?.data,
              let packageData = try? ManagedConfigFile.snapshotIfExists(at: launcher.deletingLastPathComponent().appendingPathComponent("package.json"), maximumBytes: 512 * 1_024)?.data else {
            throw OpenClawQuestionFailure.executableUnavailable
        }
        var hasher = SHA256()
        for item in [Data(profile.path.utf8), Data(launcher.path.utf8), Data(node.path.utf8), initial, sdkData, packageData] {
            var length = UInt64(item.count).bigEndian
            withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
            hasher.update(data: item)
        }
        try binding?.validate(Data(hasher.finalize()), initialRead: method == .list)
        guard OpenClawGatewayRestart.canonicalURL(config.deletingLastPathComponent()) == profile,
              (try? ManagedConfigFile.snapshotIfExists(at: config)?.data) == initial,
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config) else {
            throw OpenClawQuestionFailure.installationUnavailable
        }
        environment.merge([
            "HOME": home.path, "OPENCLAW_STATE_DIR": profile.path, "OPENCLAW_CONFIG_PATH": config.path,
            "OPENCLAW_GATEWAY_URL": endpoint, "OPENCLAW_DEFER_SHELL_ENV_FALLBACK": "1",
            "PATH": "\(node.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1",
            "NODE_DISABLE_COMPILE_CACHE": "1", "DEV_ISLAND_QUESTION_SDK": sdk.path,
            "DEV_ISLAND_QUESTION_METHOD": method.rawValue, "DEV_ISLAND_QUESTION_PARAMS": paramsText,
        ]) { _, value in value }
        try lifetime?.check()
        guard var output = BoundedChildProcess.run(executableURL: node,
            arguments: ["--input-type=module", "--eval", source], environment: environment,
            outputLimit: OpenClawQuestionProtocol.maximumBytes, timeout: timeout, currentDirectoryURL: profile, maximumEnvironmentValueBytes: 65_536,
            isCancelled: { do { try lifetime?.check(); return false } catch { return true } }) else {
            throw OpenClawQuestionFailure.unavailable
        }
        defer { output.output.resetBytes(in: output.output.indices); output.output.removeAll(keepingCapacity: false) }
        guard !output.timedOut, !output.exceededOutputLimit,
              OpenClawGatewayRestart.canonicalURL(config.deletingLastPathComponent()) == profile,
              (try? ManagedConfigFile.snapshotIfExists(at: config)?.data) == initial,
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config) else {
            throw OpenClawQuestionFailure.unavailable
        }
        try lifetime?.check()
        let result = try OpenClawQuestionProtocol.object(output.output)
        if output.exitCode == 0, let ok = result["ok"] as? NSNumber,
           CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue,
           let payload = result["result"] as? [String: Any] {
            return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        }
        switch result["reason"] as? String {
        case "QUESTION_NOT_FOUND": throw OpenClawQuestionFailure.notFound
        case "QUESTION_ALREADY_TERMINAL": throw OpenClawQuestionFailure.alreadyTerminal
        case "QUESTION_INVALID_ANSWER": throw OpenClawQuestionFailure.invalidAnswer
        default: throw OpenClawQuestionFailure.unavailable
        }
    }
}
