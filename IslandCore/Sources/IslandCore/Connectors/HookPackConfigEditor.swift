import Foundation

/// Edits the named internal hook and native observer plugin entries in a
/// vendor JSON config, preserving unrelated hooks and plugin settings.
///
/// OpenClaw's own loader accepts JSON5, but Dev Island re-serializes the
/// document through `JSONSerialization`, so a file that is not strict JSON
/// (comments, trailing commas, unquoted keys) is refused byte-for-byte
/// unchanged instead of being rewritten into a shape that silently drops
/// what the parser could not read. Every unrelated key survives the round
/// trip; key order and indentation follow the serializer, as they do for the
/// other JSON Hook configs. `hooks.internal.enabled` is never written: it
/// would opt the Gateway into every discovered hook, not just this pack.
enum HookPackConfigEditor {

    enum EditError: LocalizedError {
        case notStrictJSON(URL, Error)
        case invalidRoot(URL)
        case incompatibleContainer(URL, String)
        case internalHooksDisabled(URL)
        case installRollbackRequired([String])

        var errorDescription: String? {
            switch self {
            case .notStrictJSON(let url, let error):
                return "\(url.path) is not strict JSON (comments, trailing commas, duplicate keys and unquoted keys are not supported): \(error.localizedDescription)"
            case .invalidRoot(let url):
                return "\(url.path) must contain a JSON object"
            case .installRollbackRequired(let names):
                return "The hook install could not finish. Changed files were preserved; review \(names.joined(separator: ", ")) manually."
            case .internalHooksDisabled(let url):
                return "Internal hooks are disabled in \(url.path). Enable them in OpenClaw before connecting Dev Island."
            case .incompatibleContainer(let url, let path):
                return "The \(path) value in \(url.path) must be a JSON object"
            }
        }
    }

    /// True when the entry is present with a boolean `true`.
    static func isInstalled(at url: URL, hookName: String, nativePluginPath: String? = nil) -> Bool {
        guard let data = try? ManagedConfigFile.snapshotIfExists(at: url)?.data,
              let root = (try? strictJSONObject(data)) as? [String: Any],
              let entry = entry(in: root, hookName: hookName)
        else { return false }
        let hooks = root["hooks"] as? [String: Any]
        let internalHooks = hooks?["internal"] as? [String: Any]
        guard !isBooleanFalse(internalHooks?["enabled"]), isBooleanTrue(entry["enabled"]) else { return false }
        guard let nativePluginPath else { return true }
        guard let plugins = root["plugins"] as? [String: Any],
              (try? validatePluginPolicy(plugins, at: url, hookName: hookName)) != nil,
              let entries = plugins["entries"] as? [String: Any],
              let plugin = entries[hookName] as? [String: Any],
              isBooleanTrue(plugin["enabled"]),
              let hooks = plugin["hooks"] as? [String: Any],
              isBooleanTrue(hooks["allowConversationAccess"]),
              let load = plugins["load"] as? [String: Any],
              let paths = load["paths"] as? [String],
              paths.contains(nativePluginPath) else { return false }
        return true
    }

    /// A plugin entry or a load path is a collision unless native files, not
    /// merely the older internal hook files, independently establish ownership.
    static func containsNativePluginReference(from data: Data?, at url: URL,
                                              hookName: String, pluginPath: String) throws -> Bool {
        guard let root = try rootObject(from: data, at: url),
              let plugins = try object(root["plugins"], at: url, path: "plugins") else { return false }
        let entries = try object(plugins["entries"], at: url, path: "plugins.entries")
        if entries?[hookName] != nil { return true }
        let load = try object(plugins["load"], at: url, path: "plugins.load")
        let paths = try strings(load?["paths"], at: url, path: "plugins.load.paths") ?? []
        return paths.contains { isManagedPluginPath($0, pluginPath: pluginPath, configURL: url) }
    }

    /// Collision detection only. A matching config name does not establish
    /// ownership: the installer must separately verify the managed pack.
    static func containsNamedEntry(at url: URL, hookName: String) -> Bool {
        guard let data = ManagedConfigFile.boundedReadForManagedMarker(at: url) else {
            return false
        }
        if let root = (try? strictJSONObject(data)) as? [String: Any] {
            let hooks = root["hooks"] as? [String: Any]
            let internalHooks = hooks?["internal"] as? [String: Any]
            let entries = internalHooks?["entries"] as? [String: Any]
            return entries?[hookName] != nil
        }
        return data.range(of: Data("\"\(hookName)\"".utf8)) != nil
    }

    /// The bytes an install would write, or `nil` when the entry is already
    /// enabled and the file needs no change. Validates before any file in
    /// the pack is touched, so a non-strict config stops the whole install.
    static func preparedInstall(
        from data: Data?,
        at url: URL,
        hookName: String,
        nativePluginPath: String? = nil,
        allowConversationAccessOptIn: Bool = false
    ) throws -> Data? {
        var root = try rootObject(from: data, at: url) ?? [:]
        var hooks = try object(root["hooks"], at: url, path: "hooks") ?? [:]
        var internalHooks = try object(hooks["internal"], at: url, path: "hooks.internal") ?? [:]
        guard !isBooleanFalse(internalHooks["enabled"]) else {
            throw EditError.internalHooksDisabled(url)
        }
        var entries = try object(internalHooks["entries"], at: url, path: "hooks.internal.entries") ?? [:]
        var entry = try object(entries[hookName], at: url, path: "hooks.internal.entries.\(hookName)") ?? [:]
        var changed = !isBooleanTrue(entry["enabled"])
        entry["enabled"] = true
        entries[hookName] = entry
        internalHooks["entries"] = entries
        hooks["internal"] = internalHooks
        root["hooks"] = hooks
        if let nativePluginPath {
            changed = try prepareNativePluginInstall(
                in: &root, at: url, hookName: hookName, pluginPath: nativePluginPath,
                allowsConversationAccessOptIn: allowConversationAccessOptIn
            ) || changed
        }
        if !changed, data != nil { return nil }
        return try serialized(root)
    }

    /// The bytes an uninstall would write, or `nil` when the file carries no
    /// Dev Island entry. Empty `entries` / `internal` / `hooks` objects left
    /// behind by the removal are dropped so the file returns to its
    /// pre-install shape.
    static func preparedUninstall(
        from data: Data,
        at url: URL,
        hookName: String,
        nativePluginPath: String? = nil
    ) throws -> Data? {
        let json: Any
        do {
            json = try strictJSONObject(data)
        } catch {
            guard data.range(of: Data("\"\(hookName)\"".utf8)) != nil else { return nil }
            throw EditError.notStrictJSON(url, error)
        }
        guard var root = json as? [String: Any] else { throw EditError.invalidRoot(url) }
        var changed = false
        if var hooks = try object(root["hooks"], at: url, path: "hooks"),
           var internalHooks = try object(hooks["internal"], at: url, path: "hooks.internal"),
           var entries = try object(internalHooks["entries"], at: url, path: "hooks.internal.entries"),
           var entry = try object(entries[hookName], at: url, path: "hooks.internal.entries.\(hookName)"),
           entry.removeValue(forKey: "enabled") != nil {
            changed = true
            // User-added per-hook options (such as env) are not Dev Island's.
            if entry.isEmpty {
                entries.removeValue(forKey: hookName)
            } else {
                entries[hookName] = entry
            }

            if entries.isEmpty {
                internalHooks.removeValue(forKey: "entries")
            } else {
                internalHooks["entries"] = entries
            }
            if internalHooks.isEmpty {
                hooks.removeValue(forKey: "internal")
            } else {
                hooks["internal"] = internalHooks
            }
            if hooks.isEmpty {
                root.removeValue(forKey: "hooks")
            } else {
                root["hooks"] = hooks
            }
        }
        if let nativePluginPath {
            changed = try prepareNativePluginUninstall(
                in: &root, at: url, hookName: hookName, pluginPath: nativePluginPath
            ) || changed
        }
        guard changed else { return nil }
        return try serialized(root)
    }

    // MARK: - Private

    private static func prepareNativePluginInstall(
        in root: inout [String: Any], at url: URL, hookName: String,
        pluginPath: String, allowsConversationAccessOptIn: Bool
    ) throws -> Bool {
        var plugins = try object(root["plugins"], at: url, path: "plugins") ?? [:]
        try validatePluginPolicy(plugins, at: url, hookName: hookName)
        var entries = try object(plugins["entries"], at: url, path: "plugins.entries") ?? [:]
        var entry = try object(entries[hookName], at: url, path: "plugins.entries.\(hookName)") ?? [:]
        var hooks = try object(entry["hooks"], at: url, path: "plugins.entries.\(hookName).hooks") ?? [:]
        let granted = isBooleanTrue(hooks["allowConversationAccess"])
        guard granted || allowsConversationAccessOptIn else { throw LocalHooksInstaller.OpenClawAccessError.conversationAccessApprovalRequired }
        var load = try object(plugins["load"], at: url, path: "plugins.load") ?? [:]
        var paths = try strings(load["paths"], at: url, path: "plugins.load.paths") ?? []
        let changed = !granted || !isBooleanTrue(entry["enabled"]) || !paths.contains(pluginPath)
        if !paths.contains(pluginPath) { paths.append(pluginPath) }
        hooks["allowConversationAccess"] = true
        entry["enabled"] = true
        entry["hooks"] = hooks
        entries[hookName] = entry
        load["paths"] = paths
        plugins["entries"] = entries
        plugins["load"] = load
        root["plugins"] = plugins
        return changed
    }

    private static func prepareNativePluginUninstall(
        in root: inout [String: Any], at url: URL, hookName: String, pluginPath: String
    ) throws -> Bool {
        guard var plugins = try object(root["plugins"], at: url, path: "plugins") else { return false }
        var changed = false
        if var entries = try object(plugins["entries"], at: url, path: "plugins.entries"),
           var entry = try object(entries[hookName], at: url, path: "plugins.entries.\(hookName)") {
            changed = entry.removeValue(forKey: "enabled") != nil
            if var hooks = try object(entry["hooks"], at: url, path: "plugins.entries.\(hookName).hooks"),
               hooks.removeValue(forKey: "allowConversationAccess") != nil {
                changed = true
                entry["hooks"] = hooks.isEmpty ? nil : hooks
            }
            entries[hookName] = entry.isEmpty ? nil : entry
            plugins["entries"] = entries.isEmpty ? nil : entries
        }
        if var load = try object(plugins["load"], at: url, path: "plugins.load"),
           let paths = try strings(load["paths"], at: url, path: "plugins.load.paths") {
            // Only the exact value this installer appends is ours to remove.
            // Other spellings and unrelated paths remain user-owned.
            let remaining = paths.filter { $0 != pluginPath }
            if remaining.count != paths.count {
                changed = true
                load["paths"] = remaining.isEmpty ? nil : remaining
                plugins["load"] = load.isEmpty ? nil : load
            }
        }
        if changed { root["plugins"] = plugins.isEmpty ? nil : plugins }
        return changed
    }

    private static func validatePluginPolicy(_ plugins: [String: Any], at url: URL, hookName: String) throws {
        if let enabled = plugins["enabled"] {
            guard isBooleanTrue(enabled) || isBooleanFalse(enabled) else {
                throw EditError.incompatibleContainer(url, "plugins.enabled")
            }
            if isBooleanFalse(enabled) { throw LocalHooksInstaller.OpenClawAccessError.nativePluginPolicyBlocked }
        }
        let allow = try strings(plugins["allow"], at: url, path: "plugins.allow")
        let deny = try strings(plugins["deny"], at: url, path: "plugins.deny") ?? []
        if let allow, !allow.isEmpty, !allow.contains(hookName) { throw LocalHooksInstaller.OpenClawAccessError.nativePluginPolicyBlocked }
        if deny.contains(hookName) { throw LocalHooksInstaller.OpenClawAccessError.nativePluginPolicyBlocked }
    }

    private static func strings(_ value: Any?, at url: URL, path: String) throws -> [String]? {
        guard let value else { return nil }
        guard let strings = value as? [String] else { throw EditError.incompatibleContainer(url, path) }
        return strings
    }

    private static func isManagedPluginPath(_ path: String, pluginPath: String, configURL: URL) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        let resolved = URL(fileURLWithPath: expanded, relativeTo: configURL.deletingLastPathComponent()).standardizedFileURL
        let managed = URL(fileURLWithPath: pluginPath).standardizedFileURL
        // A load path can select any JavaScript entry inside the directory.
        // Adding our manifest would also change discovery of that user path.
        return [resolved, resolved.resolvingSymlinksInPath()].contains { candidate in
            [managed, managed.resolvingSymlinksInPath()].contains { directory in
                candidate.path == directory.path || candidate.path.hasPrefix(directory.path + "/")
            }
        }
    }

    private static func entry(in root: [String: Any], hookName: String) -> [String: Any]? {
        guard let hooks = root["hooks"] as? [String: Any],
              let internalHooks = hooks["internal"] as? [String: Any],
              let entries = internalHooks["entries"] as? [String: Any]
        else { return nil }
        return entries[hookName] as? [String: Any]
    }

    /// `JSONSerialization` bridges `1` and `true` to the same `NSNumber`, so
    /// the type is checked explicitly: only a JSON boolean counts as enabled.
    private static func isBooleanFalse(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return !number.boolValue
    }

    private static func isBooleanTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    private static func rootObject(from data: Data?, at url: URL) throws -> [String: Any]? {
        guard let data else { return nil }
        let json: Any
        do {
            json = try strictJSONObject(data)
        } catch {
            throw EditError.notStrictJSON(url, error)
        }
        guard let root = json as? [String: Any] else { throw EditError.invalidRoot(url) }
        return root
    }

    private static func object(_ value: Any?, at url: URL, path: String) throws -> [String: Any]? {
        guard let value else { return nil }
        guard let object = value as? [String: Any] else {
            throw EditError.incompatibleContainer(url, path)
        }
        return object
    }

    /// Foundation accepts trailing commas and silently collapses duplicate
    /// keys. Validate their absence before any rewrite can lose user data.
    private static func strictJSONObject(_ data: Data) throws -> Any {
        let object = try JSONSerialization.jsonObject(with: data)
        var scanner = StrictJSONScanner(bytes: Array(data))
        try scanner.value()
        scanner.skipWhitespace()
        guard scanner.index == scanner.bytes.count else { throw StrictJSONScanner.Invalid.syntax }
        return object
    }

    private struct StrictJSONScanner {
        enum Invalid: Error { case syntax, duplicateKey }
        let bytes: [UInt8]
        var index = 0

        mutating func skipWhitespace() {
            while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
        }

        mutating func consume(_ byte: UInt8) -> Bool {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }

        mutating func string() throws -> String {
            skipWhitespace()
            let start = index
            guard consume(34) else { throw Invalid.syntax }
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                if byte == 92 { index += 1 }
                if byte == 34 {
                    return try JSONDecoder().decode(String.self, from: Data(bytes[start..<index]))
                }
            }
            throw Invalid.syntax
        }

        mutating func value() throws {
            skipWhitespace()
            guard index < bytes.count else { throw Invalid.syntax }
            switch bytes[index] {
            case 123:
                index += 1
                if consume(125) { return }
                var keys: Set<String> = []
                while true {
                    guard keys.insert(try string()).inserted else { throw Invalid.duplicateKey }
                    guard consume(58) else { throw Invalid.syntax }
                    try value()
                    if consume(125) { return }
                    guard consume(44) else { throw Invalid.syntax }
                }
            case 91:
                index += 1
                if consume(93) { return }
                while true {
                    try value()
                    if consume(93) { return }
                    guard consume(44) else { throw Invalid.syntax }
                }
            case 34:
                _ = try string()
            default:
                let start = index
                while index < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) {
                    index += 1
                }
                guard index > start else { throw Invalid.syntax }
            }
        }
    }

    private static func serialized(_ root: [String: Any]) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }
}
