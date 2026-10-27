import CoreFoundation
import Foundation

/// OpenClaw 2026.6.6's Control UI owns the passive `/chat?session=` route.
/// Its `openclaw://agent` route starts work and must never be used for a jump.
/// Only the installed default local profile supplies the origin; task URLs,
/// credentials and conversation text cannot shape it. Unsupported profiles
/// return nil so TaskStore retains its existing app-activation fallback.
enum OpenClawSessionURLPolicy {
    private static let endpointEnvironmentKeys: Set<String> = [
        "OPENCLAW_GATEWAY_PORT", "OPENCLAW_GATEWAY_URL", "OPENCLAW_STATE_DIR",
        "OPENCLAW_CONFIG_PATH", "OPENCLAW_PROFILE", "OPENCLAW_HOME",
    ]
    private static let unreserved = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
    )

    /// Called only by the user's jump action. No network request, config edit,
    /// shell, authentication lookup or session-creation operation is involved.
    static func defaultProfileURL(
        for task: AgentTask,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        guard let sessionKey = validSessionKey(for: task) else { return nil }
        return defaultProfileURL(sessionKey: sessionKey, homeDirectory: homeDirectory, environment: environment)
    }

    static func defaultProfileURL(
        sessionKey: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        guard LocalAgentEvent.validSessionId(sessionKey) == sessionKey,
              OpenClawSessionKeyPolicy.isConversation(sessionKey)
        else { return nil }
        return defaultURL(sessionKey: sessionKey, homeDirectory: homeDirectory, environment: environment)
    }

    static func defaultControlUIURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        defaultURL(sessionKey: nil, homeDirectory: homeDirectory, environment: environment)
    }

    private static func defaultURL(
        sessionKey: String?, homeDirectory: URL, environment: [String: String]
    ) -> URL? {
        guard !endpointEnvironmentKeys.contains(where: { environment[$0]?.isEmpty == false })
        else { return nil }
        let profile = homeDirectory.appendingPathComponent(".openclaw", isDirectory: true)
        let config = profile.appendingPathComponent("openclaw.json")
        // Only the exact default-profile relocation file is endpoint-neutral.
        // Other dotenv files keep the existing app-activation fallback.
        guard !ManagedConfigFile.pathEntryExists(at: homeDirectory.appendingPathComponent(".env")),
              allowsProfileDotEnv(homeDirectory: homeDirectory),
              LocalHooksInstaller(.openClaw).isInstalled(configURL: config),
              var data = try? ManagedConfigFile.snapshotIfExists(at: config)?.data
        else { return nil }
        defer { data.resetBytes(in: data.indices) }
        return url(sessionKey: sessionKey, configuration: data)
    }

    /// A fixed native dotenv format, not a parser for user-provided variables.
    static func defaultProfileDotEnv(homeDirectory: URL) -> Data? {
        guard homeDirectory.isFileURL else { return nil }
        let profile = homeDirectory.standardizedFileURL.appendingPathComponent(".openclaw", isDirectory: true)
        guard let physical = OpenClawGatewayRestart.canonicalURL(profile) else { return nil }
        let config = physical.appendingPathComponent("openclaw.json")
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\\\"'`$"))
        guard [profile.path, config.path].allSatisfy({
            $0.hasPrefix("/") && $0.rangeOfCharacter(from: forbidden) == nil
        }) else { return nil }
        let data = Data(("OPENCLAW_STATE_DIR=\"\(profile.path)\"\n"
            + "OPENCLAW_CONFIG_PATH=\"\(config.path)\"\n").utf8)
        return data.count <= 4_096 ? data : nil
    }

    private static func allowsProfileDotEnv(homeDirectory: URL) -> Bool {
        // Native 2026.9.8 uses this HOME-relative fallback, not XDG_CONFIG_HOME.
        guard !ManagedConfigFile.pathEntryExists(at: homeDirectory.appendingPathComponent(".config/openclaw/gateway.env"))
        else { return false }
        let dotenv = homeDirectory.appendingPathComponent(".openclaw/.env")
        guard ManagedConfigFile.pathEntryExists(at: dotenv) else { return true }
        guard let expected = defaultProfileDotEnv(homeDirectory: homeDirectory),
              let snapshot = try? ManagedConfigFile.snapshotIfExists(at: dotenv, maximumBytes: 4_096),
              snapshot.permissions & 0o022 == 0 else { return false }
        return snapshot.data == expected
    }

    /// Pure policy entry point: only the caller's protected default-profile
    /// snapshot is accepted in production. Fixtures can exercise it offline.
    static func url(for task: AgentTask, configuration data: Data) -> URL? {
        guard let sessionKey = validSessionKey(for: task) else { return nil }
        return url(sessionKey: sessionKey, configuration: data)
    }

    static func controlUIURL(configuration data: Data) -> URL? {
        url(sessionKey: nil, configuration: data)
    }

    private static func url(sessionKey: String?, configuration data: Data) -> URL? {
        guard
              let root = (try? HookPackConfigEditor.strictJSONObject(data)) as? [String: Any],
              !containsInclude(root), !hasEndpointEnvironment(root["env"]),
              let gateway = root["gateway"] as? [String: Any],
              gateway["mode"] as? String == "local",
              supportsLoopback(gateway) else { return nil }

        // TLS may require custom trust/fingerprints. Never downgrade it to
        // HTTP or invent an HTTPS trust policy for this navigation fallback.
        if let value = gateway["tls"] {
            guard let tls = value as? [String: Any],
                  tls["enabled"] == nil || boolean(tls["enabled"]) == false else { return nil }
        }
        let controlUI: [String: Any]
        if let value = gateway["controlUi"] {
            guard let object = value as? [String: Any] else { return nil }
            controlUI = object
        } else {
            controlUI = [:]
        }
        if let enabled = controlUI["enabled"], boolean(enabled) != true { return nil }

        let port: Int
        if let value = gateway["port"] {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.rounded() == number.doubleValue,
                  (1.0...65_535.0).contains(number.doubleValue) else { return nil }
            port = number.intValue
        } else {
            port = 18_789
        }
        guard let basePath = normalizedBasePath(controlUI["basePath"]) else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        if let sessionKey {
            guard let encodedKey = sessionKey.addingPercentEncoding(withAllowedCharacters: unreserved)
            else { return nil }
            components.path = basePath + "/chat"
            // URLQueryItem leaves '+' literal; browser URLSearchParams would turn
            // it into a space. Encode the exact native key as one opaque value.
            components.percentEncodedQuery = "session=" + encodedKey
        } else {
            components.path = basePath + "/"
        }
        return components.url
    }

    private static func validSessionKey(for task: AgentTask) -> String? {
        guard task.source == "openclaw",
              let key = LocalAgentEvent.validSessionId(task.id), key == task.id,
              OpenClawSessionKeyPolicy.isConversation(key) else { return nil }
        return key
    }

    private static func supportsLoopback(_ gateway: [String: Any]) -> Bool {
        guard let value = gateway["bind"] else { return true }
        guard let bind = value as? String else { return false }
        switch bind {
        case "loopback", "lan": return true
        case "custom": return gateway["customBindHost"] as? String == "127.0.0.1"
        default: return false
        }
    }

    private static func normalizedBasePath(_ value: Any?) -> String? {
        guard let value else { return "" }
        guard let raw = value as? String, raw.utf8.count <= 1_024 else { return nil }
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty || path == "/" { return "" }
        if !path.hasPrefix("/") { path = "/" + path }
        if path.hasSuffix("/") { path.removeLast() }
        // Follow the native prefix normalization for ordinary route paths;
        // ambiguous escapes, URL syntax and traversal keep app-level fallback.
        guard path.unicodeScalars.allSatisfy({ unreserved.contains($0) || $0 == "/" }),
              path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return path
    }

    private static func containsInclude(_ value: Any) -> Bool {
        if let object = value as? [String: Any] {
            return object["$include"] != nil || object.values.contains(where: containsInclude)
        }
        if let array = value as? [Any] { return array.contains(where: containsInclude) }
        return false
    }

    private static func hasEndpointEnvironment(_ value: Any?) -> Bool {
        guard let value else { return false }
        guard let object = value as? [String: Any] else { return true }
        if !endpointEnvironmentKeys.isDisjoint(with: object.keys) { return true }
        guard let variables = object["vars"] else { return false }
        guard let variables = variables as? [String: Any] else { return true }
        return !endpointEnvironmentKeys.isDisjoint(with: variables.keys)
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
        else { return nil }
        return number.boolValue
    }
}
