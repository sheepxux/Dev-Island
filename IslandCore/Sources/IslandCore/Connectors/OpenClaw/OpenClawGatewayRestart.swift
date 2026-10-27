import CoreFoundation
import Darwin
import Foundation

/// These are request outcomes, never proof of a restarted Gateway or a loaded
/// observer. A timeout can occur after the Gateway accepted the request.
public enum OpenClawGatewayRestartResult: Equatable, Sendable {
    case requestAccepted
    case deferredUntilIdle
    case alreadyPending
    case installationUnavailable
    case executableUnavailable
    case unsupportedVersion
    case authenticationUnavailable
    case timedOut
    case outputLimitExceeded
    case commandFailed
}

/// Reachability does not establish a restart or observer activity.
public enum OpenClawGatewayConnectionCheckResult: Equatable, Sendable {
    case reachable
    case installationUnavailable
    case executableUnavailable
    case unsupportedVersion
    case authenticationUnavailable
    case unconfirmed
}

/// The explicit in-app action uses OpenClaw's coordinated restart. It never
/// uses service-manager restart, --force, --skip-deferral or an automatic retry.
public enum OpenClawGatewayRestart {
    static let defaultTimeout: TimeInterval = 10
    static let outputLimitBytes = 16 * 1_024

    public static func requestDefaultProfile() -> OpenClawGatewayRestartResult {
        requestDefaultProfile(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
            systemBinDirectories: ["/opt/homebrew/bin", "/usr/local/bin"].map {
                URL(fileURLWithPath: $0, isDirectory: true)
            }, receiptStorage: .shared
        )
    }

    /// Fixture construction never falls back to the user's CLI, Node or home.
    static func requestDefaultProfile(
        homeDirectory: URL,
        systemBinDirectories: [URL] = [],
        timeout: TimeInterval = defaultTimeout,
        receiptStorage: OpenClawRestartReceiptStorage? = nil
    ) -> OpenClawGatewayRestartResult {
        executeDefaultProfile(.safeRestart, homeDirectory: homeDirectory,
            systemBinDirectories: systemBinDirectories, timeout: timeout,
            receiptStorage: receiptStorage,
            classify: classifyResponse, failure: { $0 })
    }

    /// One explicit read-only check. It cannot request a restart, repair config,
    /// resolve a pending request, or count as observer activity.
    public static func checkDefaultProfile() -> OpenClawGatewayConnectionCheckResult {
        checkDefaultProfile(homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
            systemBinDirectories: ["/opt/homebrew/bin", "/usr/local/bin"].map {
                URL(fileURLWithPath: $0, isDirectory: true)
            })
    }

    static func checkDefaultProfile(
        homeDirectory: URL,
        systemBinDirectories: [URL] = [],
        timeout: TimeInterval = 8
    ) -> OpenClawGatewayConnectionCheckResult {
        executeDefaultProfile(.readiness, homeDirectory: homeDirectory,
            systemBinDirectories: systemBinDirectories, timeout: timeout,
            classify: classifyConnectionCheck, failure: { result in
                switch result {
                case .installationUnavailable: return .installationUnavailable
                case .executableUnavailable: return .executableUnavailable
                case .unsupportedVersion: return .unsupportedVersion
                case .authenticationUnavailable: return .authenticationUnavailable
                default: return .unconfirmed
                }
            })
    }

    private enum Operation {
        case safeRestart, readiness

        var arguments: [String] {
            switch self {
            case .safeRestart:
                return ["gateway", "call", "gateway.restart.request",
                        "--params", #"{"reason":"gateway.restart.safe"}"#,
                        "--json", "--timeout", "8000"]
            case .readiness:
                return ["gateway", "call", "gateway.restart.preflight", "--json", "--timeout", "3000"]
            }
        }
    }

    private static func executeDefaultProfile<Result>(
        _ operation: Operation,
        homeDirectory: URL,
        systemBinDirectories: [URL],
        timeout: TimeInterval,
        receiptStorage: OpenClawRestartReceiptStorage? = nil,
        classify: (Data) -> Result,
        failure: (OpenClawGatewayRestartResult) -> Result
    ) -> Result {
        let config = homeDirectory.appendingPathComponent(".openclaw/openclaw.json")
        guard let profile = canonicalURL(config.deletingLastPathComponent()),
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config),
              var initialConfig = try? ManagedConfigFile.snapshotIfExists(at: config)?.data,
              let endpoint = localEndpoint(from: initialConfig) else {
            return failure(.installationUnavailable)
        }
        defer {
            initialConfig.resetBytes(in: initialConfig.indices)
            initialConfig.removeAll(keepingCapacity: false)
        }
        let launcher: URL
        switch discoverLauncher(homeDirectory: homeDirectory, systemBinDirectories: systemBinDirectories) {
        case .available(let url): launcher = url
        case .unavailable: return failure(.executableUnavailable)
        case .unsupportedVersion: return failure(.unsupportedVersion)
        }
        guard let node = discoverNode(homeDirectory: homeDirectory, systemBinDirectories: systemBinDirectories, launcher: launcher) else {
            return failure(.executableUnavailable)
        }
        // Re-read after discovery so a changed grant, profile or endpoint does
        // not inherit an earlier UI/preflight decision. No config is written.
        guard canonicalURL(config.deletingLastPathComponent()) == profile,
              (try? ManagedConfigFile.snapshotIfExists(at: config)?.data) == initialConfig,
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config) else {
            return failure(.installationUnavailable)
        }
        guard var environment = authenticationEnvironment(from: initialConfig) else {
            return failure(.authenticationUnavailable)
        }
        defer { environment.removeAll(keepingCapacity: false) }
        environment.merge([
            "HOME": homeDirectory.path,
            "OPENCLAW_STATE_DIR": profile.path,
            "OPENCLAW_CONFIG_PATH": config.path,
            // An env URL override intentionally makes the official CLI ignore
            // config credentials. Supply only this same profile's verified
            // inline credential through its supported child-local env input.
            "OPENCLAW_GATEWAY_URL": endpoint,
            "OPENCLAW_DEFER_SHELL_ENV_FALLBACK": "1",
            "PATH": "\(node.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
            "TERM": "dumb", "NO_COLOR": "1", "NODE_DISABLE_COMPILE_CACHE": "1",
        ]) { _, value in value }
        // The CLI routes `gateway restart --safe --json`'s successful
        // console output to stderr. The official RPC CLI reaches the same
        // safe coordinator but writes its JSON directly to stdout, keeping
        // diagnostics separate and avoiding any parsing of vendor log text.
        var receipt: OpenClawRestartReceipt?
        var receiptOutcome = OpenClawRestartReceipt.Outcome.unknown
        if case .safeRestart = operation, let receiptStorage {
            guard let identity = OpenClawRestartInstallationIdentity.capture(
                home: homeDirectory, expectedConfiguration: initialConfig),
                  let pending = receiptStorage.begin(installation: identity) else {
                return failure(.installationUnavailable)
            }
            receipt = pending
        }
        defer {
            if let receipt { receiptStorage?.finish(receipt, outcome: receiptOutcome, home: homeDirectory) }
        }
        guard var result = BoundedChildProcess.run(
            executableURL: node,
            arguments: [launcher.path] + operation.arguments,
            environment: environment,
            outputLimit: outputLimitBytes,
            timeout: timeout,
            currentDirectoryURL: profile
        ) else { return failure(.commandFailed) }
        defer {
            // Vendor preflight can include task titles. Only the categorical
            // outcome leaves this worker; raw stdout is never logged or shown.
            result.output.resetBytes(in: result.output.indices)
            result.output.removeAll(keepingCapacity: false)
        }
        if result.timedOut { return failure(.timedOut) }
        if result.exceededOutputLimit { return failure(.outputLimitExceeded) }
        guard result.exitCode == 0 else { return failure(.commandFailed) }
        if case .readiness = operation {
            guard canonicalURL(config.deletingLastPathComponent()) == profile,
                  (try? ManagedConfigFile.snapshotIfExists(at: config)?.data) == initialConfig,
                  LocalHooksInstaller(.openClaw).isInstalled(configURL: config) else {
                return failure(.installationUnavailable)
            }
        }
        if case .safeRestart = operation {
            switch classifyResponse(result.output) {
            case .requestAccepted, .deferredUntilIdle, .alreadyPending: receiptOutcome = .accepted
            default: break
            }
        }
        return classify(result.output)
    }

    static func classifyResponse(_ data: Data) -> OpenClawGatewayRestartResult {
        guard data.count <= outputLimitBytes,
              let root = (try? HookPackConfigEditor.strictJSONObject(data)) as? [String: Any],
              isTrue(root["ok"]),
              let status = root["status"] as? String,
              let preflight = root["preflight"] as? [String: Any],
              let safe = boolean(preflight["safe"]),
              preflight["blockers"] is [Any],
              root["restart"] is [String: Any] else { return .commandFailed }
        switch status {
        case "scheduled" where safe: return .requestAccepted
        case "deferred" where !safe: return .deferredUntilIdle
        case "coalesced": return .alreadyPending
        default: return .commandFailed
        }
    }

    static func classifyConnectionCheck(_ data: Data) -> OpenClawGatewayConnectionCheckResult {
        guard data.count <= outputLimitBytes,
              let root = (try? HookPackConfigEditor.strictJSONObject(data)) as? [String: Any],
              let safe = boolean(root["safe"]), root["blockers"] is [Any],
              let counts = root["counts"] as? [String: Any] else { return .unconfirmed }
        var total = 0
        for key in ["queueSize", "pendingReplies", "embeddedRuns", "cronRuns", "backgroundExecSessions",
                    "rootRequests", "agentRuns", "acpRuns", "mediaRuns"] {
            guard let count = connectionCount(counts[key]) else { return .unconfirmed }
            total += count
        }
        guard connectionCount(counts["totalActive"]) == total, safe == (total == 0) else {
            return .unconfirmed
        }
        return .reachable
    }

    private static func connectionCount(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.rounded() == number.doubleValue,
              (0...Double(Int32.max)).contains(number.doubleValue) else { return nil }
        return number.intValue
    }

    /// Only the same snapshot that established the default local endpoint may
    /// supply its shared credential. Never resolve remote credentials, includes,
    /// shell environment, .env files or SecretRef providers in the app process.
    /// The returned values must stay in a bounded child's environment, never in
    /// argv, diagnostics or persisted state.
    static func authenticationEnvironment(from data: Data) -> [String: String]? {
        guard let root = (try? HookPackConfigEditor.strictJSONObject(data)) as? [String: Any],
              !containsInclude(root),
              !hasAuthenticationEnvironmentOverrides(root["env"]),
              let gateway = root["gateway"] as? [String: Any],
              gateway["mode"] as? String == "local",
              let auth = gateway["auth"] as? [String: Any] else { return nil }
        let field: String
        if let mode = auth["mode"] {
            guard let mode = mode as? String, mode == "token" || mode == "password" else { return nil }
            field = mode
        } else {
            // An explicit single local credential is unambiguous. Leave mixed
            // implicit-mode or indirect configurations to OpenClaw itself.
            switch (auth["token"] != nil, auth["password"] != nil) {
            case (true, false): field = "token"
            case (false, true): field = "password"
            default: return nil
            }
        }
        guard let raw = auth[field] as? String else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !value.isEmpty, value.utf8.count <= 4_096, !value.contains("\0"),
              !value.contains("${"),
              !value.hasPrefix("secretref-env:"), !value.hasPrefix("__env__:"),
              value.range(of: #"^\$[A-Z][A-Z0-9_]{0,127}$"#, options: .regularExpression) == nil else { return nil }
        // Existing keys, including empty ones, prevent the native dotenv loader
        // from importing another credential. Its config.env loader can replace
        // empty values, so that indirect auth source is rejected above as well.
        return [
            "OPENCLAW_GATEWAY_TOKEN": field == "token" ? value : "",
            "OPENCLAW_GATEWAY_PASSWORD": field == "password" ? value : "",
        ]
    }

    private static func containsInclude(_ value: Any) -> Bool {
        if let object = value as? [String: Any] {
            return object["$include"] != nil || object.values.contains(where: containsInclude)
        }
        if let array = value as? [Any] { return array.contains(where: containsInclude) }
        return false
    }

    private static func hasAuthenticationEnvironmentOverrides(_ value: Any?) -> Bool {
        guard let value else { return false }
        guard let environment = value as? [String: Any] else { return true }
        var keys = Array(environment.keys)
        if let variables = environment["vars"] {
            guard let variables = variables as? [String: Any] else { return true }
            keys.append(contentsOf: variables.keys)
        }
        return keys.contains { key in
            let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            return normalized == "OPENCLAW_GATEWAY_TOKEN" || normalized == "OPENCLAW_GATEWAY_PASSWORD"
        }
    }

    static func localEndpoint(from data: Data) -> String? {
        guard let root = (try? HookPackConfigEditor.strictJSONObject(data)) as? [String: Any],
              let gateway = root["gateway"] as? [String: Any],
              gateway["mode"] as? String == "local" else { return nil }
        // A TLS Gateway may need a custom trust/fingerprint flow. Keep that
        // operator-owned rather than overriding its certificate policy here.
        if let tlsValue = gateway["tls"] {
            guard let tls = tlsValue as? [String: Any] else { return nil }
            if let enabled = tls["enabled"], boolean(enabled) != false { return nil }
        }
        let port: Int
        if let value = gateway["port"] {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.rounded() == number.doubleValue,
                  (1...65_535).contains(number.intValue) else { return nil }
            port = number.intValue
        } else {
            port = 18_789
        }
        return "ws://127.0.0.1:\(port)"
    }

    enum LauncherDiscovery {
        case available(URL)
        case unavailable
        case unsupportedVersion
    }

    static func discoverLauncher(homeDirectory: URL, systemBinDirectories: [URL],
                                 expectedVersion: String = OpenClawHookPack.pinnedVersion) -> LauncherDiscovery {
        let candidates = [".local/npm/bin", ".npm-global/bin", ".local/bin"].map {
            homeDirectory.appendingPathComponent($0, isDirectory: true)
        } + systemBinDirectories
        for directory in candidates {
            let candidate = directory.appendingPathComponent("openclaw")
            guard ManagedConfigFile.pathEntryExists(at: candidate) else { continue }
            // The first installed candidate owns the selection. Never skip a
            // broken/newer candidate and silently restart through another CLI.
            guard let launcher = canonicalURL(candidate),
                  launcher.lastPathComponent == "openclaw.mjs",
                  safeRegularFile(launcher, executable: true),
                  let packageData = try? ManagedConfigFile.snapshotIfExists(
                    at: launcher.deletingLastPathComponent().appendingPathComponent("package.json"),
                    maximumBytes: 512 * 1_024
                  )?.data,
                  let package = (try? HookPackConfigEditor.strictJSONObject(packageData)) as? [String: Any],
                  package["name"] as? String == "openclaw",
                  (package["bin"] as? [String: String])?["openclaw"] == "openclaw.mjs" else {
                return .unavailable
            }
            guard package["version"] as? String == expectedVersion else {
                return .unsupportedVersion
            }
            return .available(launcher)
        }
        return .unavailable
    }

    static func discoverNode(homeDirectory: URL, systemBinDirectories: [URL], launcher: URL) -> URL? {
        let service = homeDirectory.appendingPathComponent("Library/LaunchAgents/ai.openclaw.gateway.plist")
        if ManagedConfigFile.pathEntryExists(at: service) {
            // The installed Gateway owns its runtime selection. Never execute
            // its wrapper, read its environment file, or guess across argv.
            guard let snapshot = try? ManagedConfigFile.snapshotIfExists(at: service, maximumBytes: 131_072),
                  snapshot.permissions & 0o022 == 0,
                  let plist = (try? PropertyListSerialization.propertyList(from: snapshot.data, options: [], format: nil)) as? [String: Any],
                  plist["Label"] as? String == "ai.openclaw.gateway",
                  let arguments = plist["ProgramArguments"] as? [String],
                  (3...32).contains(arguments.count),
                  arguments.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= 4_096 }),
                  plist["Program"] == nil || plist["Program"] as? String == arguments[0] else { return nil }
            let wrapper = homeDirectory.appendingPathComponent(".openclaw/service-env/ai.openclaw.gateway-env-wrapper.sh")
            let environment = homeDirectory.appendingPathComponent(".openclaw/service-env/ai.openclaw.gateway.env")
            let offset: Int
            if arguments[0].hasPrefix("/"), URL(fileURLWithPath: arguments[0]).lastPathComponent == "node" {
                offset = 0
            } else if arguments.count >= 5,
                      matchesServicePath(arguments[0], expected: wrapper),
                      matchesServicePath(arguments[1], expected: environment) {
                offset = 2
            } else { return nil }
            let nodePath = arguments[offset], entryPath = arguments[offset + 1]
            guard nodePath.hasPrefix("/"), entryPath.hasPrefix("/"), arguments[offset + 2] == "gateway",
                  URL(fileURLWithPath: nodePath).lastPathComponent == "node",
                  let entry = canonicalURL(URL(fileURLWithPath: entryPath)),
                  entry == canonicalURL(launcher.deletingLastPathComponent().appendingPathComponent("dist/index.js")),
                  safeRegularFile(entry, executable: false),
                  let node = canonicalURL(URL(fileURLWithPath: nodePath)),
                  safeRegularFile(node, executable: true) else { return nil }
            return node
        }
        let candidates = [".local/node/bin", ".local/bin"].map {
            homeDirectory.appendingPathComponent($0, isDirectory: true)
        } + systemBinDirectories
        for directory in candidates {
            let candidate = directory.appendingPathComponent("node")
            guard ManagedConfigFile.pathEntryExists(at: candidate) else { continue }
            guard let node = canonicalURL(candidate), safeRegularFile(node, executable: true) else { return nil }
            return node
        }
        return nil
    }

    private static func matchesServicePath(_ path: String, expected: URL) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        if url == expected.standardizedFileURL { return true }
        guard let actual = canonicalURL(url), let expected = canonicalURL(expected) else { return false }
        return actual == expected
    }

    private static func safeRegularFile(_ url: URL, executable: Bool) -> Bool {
        var information = stat()
        guard Darwin.lstat(url.path, &information) == 0,
              (information.st_mode & S_IFMT) == S_IFREG,
              information.st_uid == 0 || information.st_uid == geteuid(),
              (information.st_mode & 0o022) == 0 else { return false }
        return !executable || (information.st_mode & 0o111) != 0
    }

    static func canonicalURL(_ url: URL) -> URL? {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0"),
              url.path.utf8.count <= 4_096, let path = Darwin.realpath(url.path, nil) else { return nil }
        defer { Darwin.free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func isTrue(_ value: Any?) -> Bool { boolean(value) == true }
}
