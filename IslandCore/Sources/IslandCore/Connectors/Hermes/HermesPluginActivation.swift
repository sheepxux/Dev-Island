import Darwin
import Foundation
import Yams

/// A command result is not proof that a running Hermes session loaded the
/// observer. Callers must re-read installation state and await a Hook receipt.
public enum HermesPluginActivationResult: Equatable, Sendable {
    case commandSucceeded
    case executableUnavailable
    case timedOut
    case outputLimitExceeded
    case commandFailed
    case additionalConsentRequired
}

/// Invoked only by an explicit activation action. Hermes owns the enable
/// transaction and any capability consent; Dev Island supplies no answers.
public enum HermesPluginActivation {
    static let defaultTimeout: TimeInterval = 10
    static let outputLimitBytes = 16 * 1_024

    public static func enableDefaultProfile() -> HermesPluginActivationResult {
        enableDefaultProfile(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    // The fixture seam requires its own home, including an installed observer
    // and CLI. It can never fall back to the real user's Hermes installation.
    static func enableDefaultProfile(
        homeDirectory: URL,
        timeout: TimeInterval = defaultTimeout
    ) -> HermesPluginActivationResult {
        // A relocated Hermes home (for example on an external disk) is a
        // supported parent link. Resolve it once so preflight, HERMES_HOME,
        // and cwd describe the same directory; HOME still locates the user's
        // Dev Island authorization header through its original home path.
        guard let profile = canonicalURL(homeDirectory.appendingPathComponent(".hermes", isDirectory: true)) else {
            return .commandFailed
        }
        let source = profile.appendingPathComponent("hermes-agent", isDirectory: true)
        let config = profile.appendingPathComponent("config.yaml")
        guard HermesPluginInstaller.isInstalled(configURL: config),
              hasUnambiguousPlugin(profile: profile, source: source) else { return .commandFailed }
        guard let executable = executableURL(homeDirectory: homeDirectory) else { return .executableUnavailable }
        guard var result = BoundedChildProcess.run(
            executableURL: executable,
            arguments: ["--profile", "default", "plugins", "enable", HermesNativePlugin.pluginID],
            environment: [
                "HOME": homeDirectory.path,
                "HERMES_HOME": profile.path,
                "PATH": "\(executable.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin",
                "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
                "TERM": "dumb", "NO_COLOR": "1", "PYTHONDONTWRITEBYTECODE": "1",
            ],
            outputLimit: outputLimitBytes,
            timeout: timeout,
            currentDirectoryURL: profile
        ) else { return .commandFailed }
        defer {
            result.output.resetBytes(in: result.output.indices)
            result.output.removeAll(keepingCapacity: false)
        }
        // Hermes may commit its config before requesting a Desktop reload.
        // A timeout therefore never means that the enable write was rolled back.
        if result.timedOut { return .timedOut }
        if result.exceededOutputLimit { return .outputLimitExceeded }
        guard result.exitCode == 0 else { return .commandFailed }
        if result.output.range(of: Data("Non-interactive session: capabilities NOT granted".utf8)) != nil {
            return .additionalConsentRequired
        }
        return .commandSucceeded
    }

    /// Standard official source-install layouts only. Resolving a symlink is
    /// allowed, but an arbitrary PATH shim cannot select another plugin tree.
    /// These are local user-owned launchers, not signature-verified binaries.
    static func executableURL(homeDirectory: URL) -> URL? {
        guard let source = canonicalURL(homeDirectory.appendingPathComponent(".hermes/hermes-agent")) else { return nil }
        let candidates = [".hermes", ".venv", "venv"].map {
            source.appendingPathComponent("\($0)/bin/hermes")
        } + [homeDirectory.appendingPathComponent(".local/bin/hermes")]
        for candidate in candidates {
            guard let concrete = canonicalURL(candidate),
                  concrete.path.hasPrefix(source.path + "/") else { continue }
            var information = stat()
            guard Darwin.lstat(concrete.path, &information) == 0,
                  (information.st_mode & S_IFMT) == S_IFREG,
                  information.st_uid == 0 || information.st_uid == geteuid(),
                  (information.st_mode & 0o022) == 0,
                  (information.st_mode & 0o111) != 0 else { continue }
            return concrete
        }
        return nil
    }

    private static func canonicalURL(_ url: URL) -> URL? {
        guard url.isFileURL, url.path.hasPrefix("/"),
              !url.path.contains("\0"), url.path.utf8.count <= 4_096,
              let path = Darwin.realpath(url.path, nil) else { return nil }
        defer { Darwin.free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }

    /// Hermes 0.21.5 scans bundled, user, then entry-point manifests. User
    /// keys replace bundled keys; entry points never replace directory keys.
    /// Its CLI resolves the first matching manifest name OR key, so a nested
    /// same-name plugin can shadow an otherwise valid top-level installation.
    static func hasUnambiguousPlugin(profile: URL, source: URL, volumeInspector: @escaping HermesPluginStorageVolumeInspector = HermesPluginStorageVolume.live) -> Bool {
        // Compared as paths: a listed link to a directory carries a trailing
        // slash, which makes otherwise identical file URLs unequal.
        let managed = profile.appendingPathComponent("plugins/dev-island").standardizedFileURL.path
        var remaining = 512
        do {
            let location = try HermesPluginStorageLocation.resolve(configURL: profile.appendingPathComponent("config.yaml"), volumeInspector: volumeInspector)
            for (root, skips) in [
                (source.appendingPathComponent("plugins"), Set(["memory", "context_engine", "model-providers"])),
                (profile.appendingPathComponent("plugins"), Set<String>()),
            ] {
                guard try scanPlugins(root, managed: managed, location: location, skips: skips, depth: 0, remaining: &remaining) else { return false }
            }
            try location.validateReady()
            return true
        } catch { return false }
    }

    private enum PreflightError: Error { case unsupportedManifest }

    private static func scanPlugins(
        _ root: URL, managed: String, location: HermesPluginStorageLocation, skips: Set<String>, depth: Int, remaining: inout Int
    ) throws -> Bool {
        guard ManagedConfigFile.pathEntryExists(at: root) else { return true }
        var rootInfo = stat()
        guard Darwin.lstat(root.path, &rootInfo) == 0,
              (rootInfo.st_mode & S_IFMT) == S_IFDIR else { return false }
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        guard children.count <= remaining else { return false }
        remaining -= children.count
        for directory in children {
            if depth == 0 && skips.contains(directory.lastPathComponent) { continue }
            var information = stat()
            guard Darwin.lstat(directory.path, &information) == 0 else { return false }
            let candidate: URL
            let isManaged = directory.standardizedFileURL.path == managed
            if (information.st_mode & S_IFMT) == S_IFLNK {
                guard isManaged, location.isExternal else { return false }
                try location.validateReady()
                candidate = location.payloadURL
            } else {
                guard (information.st_mode & S_IFMT) == S_IFDIR else { continue }
                candidate = directory
            }
            if let name = try manifestName(in: candidate) {
                if name == HermesNativePlugin.pluginID, !isManaged { return false }
            } else if depth == 0 {
                guard try scanPlugins(directory, managed: managed, location: location, skips: [], depth: 1, remaining: &remaining) else { return false }
            }
        }
        return true
    }

    private static func manifestName(in directory: URL) throws -> String? {
        let yamlFiles = ["plugin.yaml", "plugin.yml"].map { directory.appendingPathComponent($0) }
            .filter { ManagedConfigFile.pathEntryExists(at: $0) }
        guard yamlFiles.count <= 1 else { throw PreflightError.unsupportedManifest }
        if let yaml = yamlFiles.first {
            guard let data = try ManagedConfigFile.snapshotIfExists(at: yaml, maximumBytes: 64 * 1_024)?.data,
                  let text = String(data: data, encoding: .utf8) else { throw PreflightError.unsupportedManifest }
            let parser = try Yams.Parser(yaml: text)
            guard let root = try parser.singleRoot(), let mapping = root.mapping else { throw PreflightError.unsupportedManifest }
            return try withExtendedLifetime(parser) {
                var keys = Set<String>()
                for (key, _) in mapping {
                    guard let name = key.string, name != "<<", keys.insert(name).inserted else { throw PreflightError.unsupportedManifest }
                }
                guard let name = root["name"] else { return directory.lastPathComponent }
                guard name.tag.rawValue == "tag:yaml.org,2002:str", let value = name.string else { throw PreflightError.unsupportedManifest }
                return value
            }
        }
        let portable = directory.appendingPathComponent("plugin.json")
        guard ManagedConfigFile.pathEntryExists(at: portable) else { return nil }
        guard let data = try ManagedConfigFile.snapshotIfExists(at: portable, maximumBytes: 64 * 1_024)?.data,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String else { throw PreflightError.unsupportedManifest }
        return name
    }
}
