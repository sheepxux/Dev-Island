import Foundation

/// Edits the one config key that switches a `.managedHookPack` on:
/// `hooks.internal.entries.<name>.enabled` in a vendor JSON config.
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
    static func isInstalled(at url: URL, hookName: String) -> Bool {
        guard let data = try? ManagedConfigFile.snapshotIfExists(at: url)?.data,
              let root = (try? strictJSONObject(data)) as? [String: Any],
              let entry = entry(in: root, hookName: hookName)
        else { return false }
        let hooks = root["hooks"] as? [String: Any]
        let internalHooks = hooks?["internal"] as? [String: Any]
        return !isBooleanFalse(internalHooks?["enabled"]) && isBooleanTrue(entry["enabled"])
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
        hookName: String
    ) throws -> Data? {
        var root = try rootObject(from: data, at: url) ?? [:]
        var hooks = try object(root["hooks"], at: url, path: "hooks") ?? [:]
        var internalHooks = try object(hooks["internal"], at: url, path: "hooks.internal") ?? [:]
        guard !isBooleanFalse(internalHooks["enabled"]) else {
            throw EditError.internalHooksDisabled(url)
        }
        var entries = try object(internalHooks["entries"], at: url, path: "hooks.internal.entries") ?? [:]
        var entry = try object(entries[hookName], at: url, path: "hooks.internal.entries.\(hookName)") ?? [:]
        if isBooleanTrue(entry["enabled"]), data != nil {
            return nil
        }
        entry["enabled"] = true
        entries[hookName] = entry
        internalHooks["entries"] = entries
        hooks["internal"] = internalHooks
        root["hooks"] = hooks
        return try serialized(root)
    }

    /// The bytes an uninstall would write, or `nil` when the file carries no
    /// Dev Island entry. Empty `entries` / `internal` / `hooks` objects left
    /// behind by the removal are dropped so the file returns to its
    /// pre-install shape.
    static func preparedUninstall(
        from data: Data,
        at url: URL,
        hookName: String
    ) throws -> Data? {
        let json: Any
        do {
            json = try strictJSONObject(data)
        } catch {
            guard data.range(of: Data("\"\(hookName)\"".utf8)) != nil else { return nil }
            throw EditError.notStrictJSON(url, error)
        }
        guard var root = json as? [String: Any] else { throw EditError.invalidRoot(url) }
        guard let hooksValue = root["hooks"] else { return nil }
        guard var hooks = hooksValue as? [String: Any] else {
            throw EditError.incompatibleContainer(url, "hooks")
        }
        guard let internalValue = hooks["internal"] else { return nil }
        guard var internalHooks = internalValue as? [String: Any] else {
            throw EditError.incompatibleContainer(url, "hooks.internal")
        }
        guard let entriesValue = internalHooks["entries"] else { return nil }
        guard var entries = entriesValue as? [String: Any] else {
            throw EditError.incompatibleContainer(url, "hooks.internal.entries")
        }
        guard var entry = entries[hookName] as? [String: Any],
              entry.removeValue(forKey: "enabled") != nil else { return nil }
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
        return try serialized(root)
    }

    // MARK: - Private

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
