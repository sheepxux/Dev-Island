import Foundation

/// Relocates discovery only. Named enables and conversation consent are never
/// manufactured by a storage operation.
enum OpenClawPluginPathEditor {
    struct Paths: Codable, Equatable, Hashable, Sendable {
        let nativePlugin: String
        let scannerParent: String
        let originalNativePlugin: String
        let nativeReferenced: Bool
        let scannerAdded: Bool
    }

    static func references(_ data: Data) throws -> (native: [String], scanners: [String]) {
        let root = try object(data)
        return (try strings(root, keys: ["plugins", "load", "paths"]),
                try strings(root, keys: ["hooks", "internal", "load", "extraDirs"]))
    }

    static func prepareMove(from data: Data, configURL: URL, source: URL,
                            nativePath: String, scannerParent: String) throws -> (Data, Paths) {
        var root = try object(data)
        var native = try strings(root, keys: ["plugins", "load", "paths"])
        var scanners = try strings(root, keys: ["hooks", "internal", "load", "extraDirs"])
        let original = source.path
        guard Set(native).count == native.count, Set(scanners).count == scanners.count,
              !native.contains(nativePath) else { throw ManagedPluginStorageError.destinationInUse }
        for value in native where value != original {
            let expanded = (value as NSString).expandingTildeInPath
            let candidate = URL(fileURLWithPath: expanded, relativeTo: configURL.deletingLastPathComponent())
                .resolvingSymlinksInPath().standardizedFileURL.path
            let old = source.resolvingSymlinksInPath().standardizedFileURL.path
            guard candidate != old, !candidate.hasPrefix(old + "/") else {
                throw ManagedPluginStorageError.unsupportedInstallation
            }
        }
        let referenced = native.contains(original)
        if let index = native.firstIndex(of: original) { native[index] = nativePath }
        let added = !scanners.contains(scannerParent)
        if added { scanners.append(scannerParent) }
        if referenced { set(native, keys: ["plugins", "load", "paths"], in: &root) }
        set(scanners, keys: ["hooks", "internal", "load", "extraDirs"], in: &root)
        return (try encode(root), Paths(nativePlugin: nativePath, scannerParent: scannerParent,
            originalNativePlugin: original, nativeReferenced: referenced, scannerAdded: added))
    }

    static func matches(_ data: Data, paths: Paths) throws -> Bool {
        let values = try references(data)
        return values.native.filter { $0 == paths.nativePlugin }.count == (paths.nativeReferenced ? 1 : 0)
            && !values.native.contains(paths.originalNativePlugin)
            && values.scanners.filter { $0 == paths.scannerParent }.count == 1
    }

    static func prepareResume(from data: Data, configURL: URL, paths: Paths) throws -> Data {
        if try matches(data, paths: paths) { return data }
        let (updated, prepared) = try prepareMove(from: data, configURL: configURL,
            source: URL(fileURLWithPath: paths.originalNativePlugin, isDirectory: true),
            nativePath: paths.nativePlugin, scannerParent: paths.scannerParent)
        guard prepared == paths else { throw ManagedPluginStorageError.configurationChanged }
        return updated
    }

    static func prepareRemoval(from data: Data, configURL: URL, paths: Paths) throws -> Data {
        guard try matches(data, paths: paths) else { throw ManagedPluginStorageError.configurationChanged }
        let nativeRemoved = try HookPackConfigEditor.preparedUninstall(from: data, at: configURL,
            hookName: OpenClawHookPack.hookName, nativePluginPath: paths.nativePlugin) ?? data
        var root = try object(nativeRemoved)
        if paths.scannerAdded {
            let scanners = try strings(root, keys: ["hooks", "internal", "load", "extraDirs"])
                .filter { $0 != paths.scannerParent }
            set(scanners, keys: ["hooks", "internal", "load", "extraDirs"], in: &root)
        }
        return try encode(root)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let root = try HookPackConfigEditor.strictJSONObject(data) as? [String: Any] else {
            throw ManagedPluginStorageError.unsupportedInstallation
        }
        return root
    }

    private static func strings(_ root: [String: Any], keys: [String]) throws -> [String] {
        var value: Any = root
        for key in keys {
            guard let parent = value as? [String: Any] else { throw ManagedPluginStorageError.unsupportedInstallation }
            guard let next = parent[key] else { return [] }
            value = next
        }
        guard let result = value as? [String], result.count <= 128,
              result.allSatisfy({ !$0.isEmpty && !$0.contains("\0") && $0.utf8.count <= 4_096 }) else {
            throw ManagedPluginStorageError.unsupportedInstallation
        }
        return result
    }

    private static func set(_ value: [String], keys: [String], in root: inout [String: Any]) {
        guard let first = keys.first else { return }
        if keys.count == 1 { root[first] = value; return }
        var child = root[first] as? [String: Any] ?? [:]
        set(value, keys: Array(keys.dropFirst()), in: &child)
        root[first] = child
    }

    private static func encode(_ root: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0a)
        guard data.count <= ManagedConfigFile.maximumConfigBytes else { throw ManagedPluginStorageError.unsupportedInstallation }
        return data
    }
}
