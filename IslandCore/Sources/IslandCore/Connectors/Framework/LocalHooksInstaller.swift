import Darwin
import Foundation

/// Installs / removes the Dev Island hook entries for any registered local
/// agent, driven entirely by its `LocalAgentDescriptor`.
///
/// Every vendor line is the same fixed shape, so a definition the user has
/// reviewed (Codex trusts a Hook by the hash of its complete definition)
/// never changes between Dev Island versions:
///
///     "${HOME}/Library/Application Support/island-app/bin/dev-island-hook" \
///         --route /hooks/<source> --event <Event> --port 7824 || true
///
/// The launcher (`LocalHookLauncher`, rendered by `launcherScript`) forwards
/// the JSON payload an agent pipes on stdin to `LocalHookServer`. Hermes now
/// uses a native observer; its retired shell route is always neutral. Lifecycle
/// hooks are fire-and-forget (`-m 2`, output discarded). Verified action hooks
/// remain synchronous long enough for a decision and preserve the server's
/// stdout JSON for the agent.
///
/// Every line ends in `|| true`: if Dev Island is not running, or the launcher
/// is missing, the vendor sees no decision and falls back to its normal
/// approval UI instead of failing or blocking the turn.
///
/// The fixed protocol Header lives in the launcher, and the per-listener random
/// authorization value is read by curl from a current-user private Header
/// file, so neither configuration nor argv becomes a bearer credential.
///
/// JSON surgery is delegated to `HookConfigEditor`: existing user hooks and
/// unknown config keys are preserved, and our entries are recognized by the
/// `/hooks/<source>` route inside the command string, making install
/// idempotent and uninstall surgical — for launcher lines and for the legacy
/// inline curl lines they replace.
public struct LocalHooksInstaller: Sendable {

    /// Native observers need an explicit, informed grant before OpenClaw
    /// will deliver conversational lifecycle hooks to the plugin.
    public enum OpenClawAccessError: LocalizedError, Equatable, Sendable {
        case conversationAccessApprovalRequired
        case nativePluginPolicyBlocked
        case runtimeUpdateRequired

        public var errorDescription: String? {
            switch self {
            case .conversationAccessApprovalRequired:
                "OpenClaw conversation access needs approval. Review the native observer access before connecting."
            case .nativePluginPolicyBlocked:
                "OpenClaw plugin policy blocks Dev Island. Review the plugin settings in OpenClaw before connecting."
            case .runtimeUpdateRequired:
                "This connection requires OpenClaw 2026.9.8. Your existing connection has been kept."
            }
        }
    }

    /// The port `LocalHookServer` binds on 127.0.0.1.
    public static let defaultPort = 7824

    /// Every state-changing loopback Hook request must carry this exact
    /// non-simple header. It is not a same-user authentication secret; its
    /// purpose is to force browser fetches through CORS preflight and to make
    /// ordinary HTML form POSTs fail closed at the listener.
    static let requestHeaderName = "X-Dev-Island-Hook"
    static let requestHeaderValue = "v1"
    /// The launcher states which timeout mode it runs in. A passive catch-all
    /// observer can deliver the same payload a synchronous matcher-scoped
    /// group delivers; this header lets the listener keep that passive copy
    /// out of the decision path. The value only ever narrows what a request
    /// may do, so a forged `action` grants nothing.
    static let requestModeHeaderName = "X-Dev-Island-Hook-Mode"
    static let passiveRequestModeValue = "passive"
    static let actionRequestModeValue = "action"
    /// What a quitting Dev Island answers a decision Hook that is still
    /// waiting. Not a decision and never printed: the launcher waits for the
    /// app to listen again and asks the same question there.
    static let departureResponse = #"{"devIsland":"returning"}"#
    /// Seconds the launcher still has for this decision, minus a margin, so
    /// a request asked again expires on the island before its launcher
    /// gives up.
    static let decisionSecondsHeaderName = "X-Dev-Island-Decision-Seconds"

    public let descriptor: LocalAgentDescriptor

    public init(_ descriptor: LocalAgentDescriptor) {
        self.descriptor = descriptor
    }

    /// The lifecycle line for this agent's first passive event. Vendor
    /// wrappers and tests use it as the representative managed command.
    public func hookCommand(port: Int = Self.defaultPort) -> String {
        let event = descriptor.hookEvents.first { !descriptor.actionHookEvents.contains($0) }
            ?? descriptor.hookEvents.first
            ?? "SessionStart"
        return hookCommand(for: event, port: port)
    }

    /// One fixed line per event. Only the route, the event name and the port
    /// vary, and all three are stable contract constants; everything the
    /// listener needs at runtime lives in the launcher.
    public func hookCommand(for event: String, port: Int = Self.defaultPort) -> String {
        if let renderer = descriptor.hookCommandRenderer {
            return renderer(event, port)
        }
        return "\(LocalHookLauncher.shellPath) --route \(descriptor.endpointPath) --event \(event) --port \(port) || true"
    }

    /// Curl reads the random credential from a private header file. The value
    /// therefore never enters Agent configuration or the process argument
    /// list, while a missing/stale file preserves the existing fail-open turn.
    static let requestAuthorizationHeader =
        "-H \"@\(LocalHookAuthorizationStore.shellHeaderFilePath)\" "

    /// Installed = every event we need carries our command.
    public func isInstalled(configURL: URL? = nil) -> Bool {
        let url = configURL ?? descriptor.configURL
        if case .hermesNativePlugin = descriptor.hookEntryStyle {
            return HermesPluginInstaller.isInstalled(configURL: url)
        }
        if case .standaloneJavaScriptPlugin = descriptor.hookEntryStyle {
            return StandalonePluginFileEditor.isInstalled(
                at: url,
                expected: standalonePluginData(),
                marker: managedFileMarker
            )
        }
        if case .managedHookPack = descriptor.hookEntryStyle {
            if descriptor.source == "openclaw", OpenClawPluginStorageLocation.hasExternalReference(configURL: url) {
                guard let location = try? OpenClawPluginStorageLocation.resolve(configURL: url),
                      let binding = location.binding, location.files.mapValues(\.data) == OpenClawPluginStorageLocation.rendered() else { return false }
                return HookPackConfigEditor.isInstalled(at: url, hookName: OpenClawHookPack.hookName,
                    nativePluginPath: binding.paths.nativePlugin)
            }
            let pack = managedHookPack()
            return managedHookPackFiles(pack, configURL: url).allSatisfy { file in
                StandalonePluginFileEditor.isInstalled(
                    at: file.url,
                    expected: file.data,
                    marker: managedFileMarker
                )
            } && HookPackConfigEditor.isInstalled(
                at: url, hookName: pack.directoryName,
                nativePluginPath: nativePluginPath(configURL: url)
            ) && (try? requireUnshadowedNativePlugin(configURL: url)) != nil
        }
        if case .tomlArrayOfTables = descriptor.hookEntryStyle {
            return TomlHookConfigEditor.isInstalled(
                at: url,
                definitions: tomlDefinitions(),
                marker: descriptor.endpointPath
            )
        }
        if case .yamlEventLists = descriptor.hookEntryStyle {
            return YamlHookConfigEditor.isInstalled(
                at: url,
                definitions: yamlDefinitions(),
                marker: descriptor.endpointPath
            )
        }
        let requiredRootValues: [String: Any]
        if case .flatVersioned = descriptor.hookEntryStyle {
            requiredRootValues = ["version": 1]
        } else {
            requiredRootValues = [:]
        }
        let expectedHandlers = descriptor.hookEvents.map { event in
            let isAction = descriptor.actionHookEvents.contains(event)
            return HookConfigEditor.ExpectedHandler(
                event: event,
                command: hookCommand(for: event),
                matcher: descriptor.hookMatchersByEvent[event],
                timeout: isAction ? actionHandlerTimeout : nil,
                statusMessage: isAction ? Self.actionStatusMessage : nil
            )
        } + descriptor.passiveHookGroups.map { group in
            HookConfigEditor.ExpectedHandler(
                event: group.event,
                command: hookCommand(for: group.launcherEvent),
                matcher: group.matcher
            )
        }
        return HookConfigEditor.isInstalled(
            at: url,
            expectedHandlers: expectedHandlers,
            requiredRootValues: requiredRootValues,
            marker: descriptor.endpointPath
        )
    }

    /// Vendor-side handler timeout for a synchronous decision hook: the
    /// island's decision budget plus slack for the launcher round trip.
    private var actionHandlerTimeout: Int {
        descriptor.actionHookTimeoutUnit.encoded(seconds: Int(AgentActionRequest.defaultTimeout) + 10)
    }

    private static let actionStatusMessage = "Waiting for Dev Island"

    /// True when Dev Island owns entries in this config, but they no longer
    /// match the current command set (for example, an older passive approval
    /// hook that needs the verified synchronous response command).
    public func requiresUpdate(configURL: URL? = nil) -> Bool {
        let url = configURL ?? descriptor.configURL
        return hasManagedEntries(configURL: url) && !isInstalled(configURL: url)
    }

    /// Any Dev Island endpoint marker, including a stale command version or
    /// an entry inside a malformed file. Used by bulk maintenance so Settings
    /// never declares "all disconnected" while a managed Hook remains.
    public func hasManagedEntries(configURL: URL? = nil) -> Bool {
        let url = configURL ?? descriptor.configURL
        if descriptor.source == "openclaw", OpenClawPluginStorageLocation.hasExternalReference(configURL: url) { return true }
        if case .hermesNativePlugin = descriptor.hookEntryStyle {
            return HermesPluginInstaller.hasManagedEntries(configURL: url)
        }
        if case .standaloneJavaScriptPlugin = descriptor.hookEntryStyle {
            return StandalonePluginFileEditor.containsManagedEntries(
                at: url,
                marker: managedFileMarker
            )
        }
        if case .managedHookPack = descriptor.hookEntryStyle {
            let pack = managedHookPack()
            return managedHookPackFiles(pack, configURL: url).contains { file in
                StandalonePluginFileEditor.containsManagedEntries(
                    at: file.url,
                    marker: managedFileMarker
                )
            }
        }
        if case .tomlArrayOfTables = descriptor.hookEntryStyle {
            return TomlHookConfigEditor.containsManagedEntries(
                at: url,
                marker: descriptor.endpointPath
            )
        }
        if case .yamlEventLists = descriptor.hookEntryStyle {
            return YamlHookConfigEditor.containsManagedEntries(
                at: url,
                marker: descriptor.endpointPath
            )
        }
        return HookConfigEditor.containsManagedEntries(at: url, marker: descriptor.endpointPath)
    }

    public struct InstallationResult: Equatable, Sendable {
        /// Hermes checks its loaded source and activation marker identities.
        /// Only a change to those files invalidates its existing observer.
        public let runtimeFilesChanged: Bool
    }

    /// A production install (no explicit `configURL`) first makes sure the
    /// launcher every line points at is present and current. Tests and
    /// fixtures pass their own config URL and manage the launcher themselves.
    @discardableResult
    public func install(
        configURL: URL? = nil,
        port: Int = Self.defaultPort,
        allowOpenClawConversationAccess: Bool = false
    ) throws -> InstallationResult {
        let url = configURL ?? descriptor.configURL
        if descriptor.source == "openclaw",
           url.standardizedFileURL == descriptor.configURL.standardizedFileURL
            || OpenClawGatewayRestart.canonicalURL(url).map({ $0 == OpenClawGatewayRestart.canonicalURL(descriptor.configURL) }) == true {
            try Self.requireOpenClawRuntime(
                homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
                systemBinDirectories: ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) })
        }
        if case .hermesNativePlugin = descriptor.hookEntryStyle {
            return InstallationResult(runtimeFilesChanged:
                try HermesPluginInstaller.install(configURL: url, port: port))
        }
        if descriptor.source == "openclaw", OpenClawPluginStorageLocation.hasExternalReference(configURL: url) {
            try installManagedHookPack(configURL: url, port: port,
                allowOpenClawConversationAccess: allowOpenClawConversationAccess)
            return InstallationResult(runtimeFilesChanged: true)
        }
        if configURL == nil {
            try LocalHookLauncher.ensureInstalled()
        }
        if case .standaloneJavaScriptPlugin = descriptor.hookEntryStyle {
            try StandalonePluginFileEditor.install(
                at: url,
                expected: standalonePluginData(port: port),
                marker: managedFileMarker
            )
            return InstallationResult(runtimeFilesChanged: false)
        }
        if case .managedHookPack = descriptor.hookEntryStyle {
            try installManagedHookPack(
                configURL: url, port: port,
                allowOpenClawConversationAccess: allowOpenClawConversationAccess
            )
            return InstallationResult(runtimeFilesChanged: false)
        }
        if case .tomlArrayOfTables = descriptor.hookEntryStyle {
            try TomlHookConfigEditor.install(
                at: url,
                definitions: tomlDefinitions(port: port),
                marker: descriptor.endpointPath
            )
            return InstallationResult(runtimeFilesChanged: false)
        }
        if case .yamlEventLists = descriptor.hookEntryStyle {
            try YamlHookConfigEditor.install(
                at: url,
                definitions: yamlDefinitions(port: port),
                marker: descriptor.endpointPath
            )
            return InstallationResult(runtimeFilesChanged: false)
        }
        var rootDefaults: [String: Any] = [:]
        if case .flatVersioned = descriptor.hookEntryStyle {
            rootDefaults = ["version": 1]
        }

        var groupListsByEvent = Dictionary(uniqueKeysWithValues: descriptor.hookEvents.map { event in
            (event, [hookGroup(for: event, port: port)])
        })
        for group in descriptor.passiveHookGroups {
            groupListsByEvent[group.event, default: []].append(passiveHookGroup(group, port: port))
        }

        try HookConfigEditor.install(
            at: url,
            groupListsByEvent: groupListsByEvent,
            marker: descriptor.endpointPath,
            rootDefaults: rootDefaults
        )
        return InstallationResult(runtimeFilesChanged: false)
    }

    static func requireOpenClawRuntime(homeDirectory: URL, systemBinDirectories: [URL]) throws {
        guard case .available = OpenClawGatewayRestart.discoverLauncher(
            homeDirectory: homeDirectory, systemBinDirectories: systemBinDirectories) else {
            throw OpenClawAccessError.runtimeUpdateRequired
        }
    }

    public func uninstall(configURL: URL? = nil) throws {
        let url = configURL ?? descriptor.configURL
        if case .hermesNativePlugin = descriptor.hookEntryStyle {
            try LocalAgentHookMaintenance.removeAllManagedHooks(
                descriptors: [descriptor], configURLsBySource: [descriptor.source: url]
            )
            return
        }
        if case .standaloneJavaScriptPlugin = descriptor.hookEntryStyle {
            try StandalonePluginFileEditor.uninstall(
                at: url,
                marker: managedFileMarker
            )
        } else if case .managedHookPack = descriptor.hookEntryStyle {
            // Reuse the preflight/rollback transaction even for one connector.
            // A same-named foreign hook never establishes ownership.
            try LocalAgentHookMaintenance.removeAllManagedHooks(
                descriptors: [descriptor],
                configURLsBySource: [descriptor.source: url]
            )
        } else if case .tomlArrayOfTables = descriptor.hookEntryStyle {
            try TomlHookConfigEditor.uninstall(at: url, marker: descriptor.endpointPath)
        } else if case .yamlEventLists = descriptor.hookEntryStyle {
            try YamlHookConfigEditor.uninstall(at: url, marker: descriptor.endpointPath)
        } else {
            try HookConfigEditor.uninstall(at: url, marker: descriptor.endpointPath)
        }
    }

    /// Build uninstall bytes without writing. Disconnect All uses this common
    /// entry point so JSON and TOML configs participate in the same
    /// prepare-first, compare-before-write, rollback-safe transaction.
    func preparedUninstall(
        from data: Data,
        at url: URL
    ) throws -> PreparedHookUninstall {
        if case .hermesNativePlugin = descriptor.hookEntryStyle {
            return try HermesPluginInstaller.preparedConfigurationRemoval(from: data, at: url)
                .map(PreparedHookUninstall.replace) ?? .unchanged
        }
        if case .standaloneJavaScriptPlugin = descriptor.hookEntryStyle {
            return try StandalonePluginFileEditor.shouldRemoveManagedFile(
                from: data,
                at: url,
                marker: managedFileMarker
            ) ? .removeFile : .unchanged
        }
        if case .managedHookPack = descriptor.hookEntryStyle {
            if descriptor.source == "openclaw", let location = try OpenClawPluginStorageLocation.externalLocation(configURL: url),
               let binding = location.binding {
                return .replace(try OpenClawPluginPathEditor.prepareRemoval(from: data, configURL: url, paths: binding.paths))
            }
            // Only the config edit is prepared here; the owned pack files
            // join the same transaction through `managedHookPackFileURLs`.
            guard try hasRemovableManagedHookPack(configURL: url) else { return .unchanged }
            return try HookPackConfigEditor.preparedUninstall(
                from: data,
                at: url,
                hookName: managedHookPack().directoryName,
                nativePluginPath: hasOwnedNativePlugin(configURL: url) ? nativePluginPath(configURL: url) : nil
            ).map(PreparedHookUninstall.replace) ?? .unchanged
        }
        if case .tomlArrayOfTables = descriptor.hookEntryStyle {
            return try TomlHookConfigEditor.preparedUninstall(
                from: data,
                at: url,
                marker: descriptor.endpointPath
            ).map(PreparedHookUninstall.replace) ?? .unchanged
        }
        if case .yamlEventLists = descriptor.hookEntryStyle {
            return try YamlHookConfigEditor.preparedUninstall(
                from: data,
                at: url,
                marker: descriptor.endpointPath
            ).map(PreparedHookUninstall.replace) ?? .unchanged
        }
        return try HookConfigEditor.preparedUninstall(
            from: data,
            at: url,
            marker: descriptor.endpointPath
        ).map(PreparedHookUninstall.replace) ?? .unchanged
    }

    /// A passive observer beside the main group of the same event. It is
    /// rendered exactly like every other lifecycle handler: no vendor timeout
    /// key, no status message, and a launcher token outside the synchronous
    /// set so the two-second fail-open curl applies.
    private func passiveHookGroup(_ group: LocalAgentPassiveHookGroup, port: Int) -> [String: Any] {
        guard case .nestedWithEmptyMatcher = descriptor.hookEntryStyle else {
            preconditionFailure("Passive hook groups need a matcher-keyed nested config")
        }
        return [
            "matcher": group.matcher,
            "hooks": [["type": "command", "command": hookCommand(for: group.launcherEvent, port: port)]],
        ]
    }

    private func hookGroup(for event: String, port: Int) -> [String: Any] {
        let command = hookCommand(for: event, port: port)
        switch descriptor.hookEntryStyle {
        case .nestedWithEmptyMatcher:
            var handler: [String: Any] = ["type": "command", "command": command]
            if descriptor.actionHookEvents.contains(event) {
                handler["timeout"] = actionHandlerTimeout
                handler["statusMessage"] = Self.actionStatusMessage
            }
            return [
                "matcher": descriptor.hookMatchersByEvent[event] ?? "",
                "hooks": [handler],
            ]
        case .nested:
            var handler: [String: Any] = ["type": "command", "command": command]
            if descriptor.actionHookEvents.contains(event) {
                handler["timeout"] = actionHandlerTimeout
                handler["statusMessage"] = Self.actionStatusMessage
            }
            return ["hooks": [handler]]
        case .flatVersioned:
            return ["command": command]
        case .tomlArrayOfTables:
            preconditionFailure("TOML Hooks are rendered by TomlHookConfigEditor")
        case .yamlEventLists:
            preconditionFailure("YAML Hooks are rendered by YamlHookConfigEditor")
        case .hermesNativePlugin:
            preconditionFailure("Hermes native plugins have no command Hook group")
        case .standaloneJavaScriptPlugin:
            preconditionFailure("Standalone plugins are rendered by their descriptor")
        case .managedHookPack:
            preconditionFailure("Hook packs are rendered by their descriptor")
        }
    }

    private func tomlDefinitions(port: Int = Self.defaultPort) -> [TomlHookDefinition] {
        descriptor.hookEvents.map { event in
            TomlHookDefinition(
                event: event,
                matcher: descriptor.hookMatchersByEvent[event],
                command: hookCommand(for: event, port: port),
                timeout: 5
            )
        }
    }

    /// Hermes clamps `timeout` to 1…300 s and defaults to 60; five seconds
    /// comfortably covers the launcher's two-second passive curl.
    private func yamlDefinitions(port: Int = Self.defaultPort) -> [YamlHookDefinition] {
        descriptor.hookEvents.map { event in
            YamlHookDefinition(
                event: event,
                command: hookCommand(for: event, port: port),
                timeout: 5
            )
        }
    }

    /// Ownership marker every file-owned surface (standalone plugin, hook
    /// pack file) must carry before Dev Island will replace or remove it.
    var managedFileMarker: String {
        "Dev Island managed local plugin: \(descriptor.source)"
    }

    private func standalonePluginData(port: Int = Self.defaultPort) -> Data {
        guard let renderer = descriptor.standalonePluginRenderer else {
            preconditionFailure("Standalone plugin renderer is missing")
        }
        return renderer(port)
    }

    // MARK: - Managed hook pack

    /// The pack directory lives beside the config file that enables it:
    /// `<config dir>/hooks/<name>/`. Deriving it from the config URL keeps
    /// one injection point for production and temporary-directory tests.
    func managedHookPackDirectoryURL(configURL: URL? = nil) -> URL {
        let config = configURL ?? descriptor.configURL
        if descriptor.source == "openclaw", let location = try? OpenClawPluginStorageLocation.externalLocation(configURL: config) {
            return location.payload.url
        }
        return managedHookPackDirectory(
            for: managedHookPack(),
            configURL: config
        )
    }

    /// Owned pack files in write order, for Disconnect All's cross-file
    /// transaction.
    func managedHookPackFileURLs(configURL: URL? = nil) -> [URL] {
        let directory = managedHookPackDirectoryURL(configURL: configURL)
        return managedHookPack().files.map { directory.appendingPathComponent($0.name) }
    }

    /// `rmdir` removes only an empty directory and never follows a link, so
    /// anything the user put inside the pack directory survives.
    /// OpenClaw's approval bridge keeps its socket in `runtime/` there and
    /// leaves the directory when the gateway stops; emptied, it goes first.
    func removeManagedHookPackDirectoryIfEmpty(configURL: URL? = nil) {
        let directory = managedHookPackDirectoryURL(configURL: configURL)
        if descriptor.source == "openclaw" {
            _ = directory.appendingPathComponent(Self.bridgeRuntimeDirectoryName).path.withCString { path in rmdir(path) }
        }
        _ = directory.path.withCString { path in rmdir(path) }
    }

    static let bridgeRuntimeDirectoryName = "runtime"

    /// What a disconnect leaves of ours in OpenClaw's pack directory once the
    /// gateway has run: the bridge's own private directory. A link, a file or
    /// another user's directory of that name is not it.
    private func isBridgeRuntimeDirectory(_ name: String, in directory: URL) -> Bool {
        guard descriptor.source == "openclaw", name == Self.bridgeRuntimeDirectoryName else { return false }
        var info = stat()
        return lstat(directory.appendingPathComponent(name).path, &info) == 0
            && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o022 == 0
    }

    /// A matching config name alone is not ownership. At least one marked
    /// file must remain, and every other existing pack file must be ours.
    /// Reject mixed ownership before changing either config or pack bytes.
    func hasRemovableManagedHookPack(configURL: URL) throws -> Bool {
        if descriptor.source == "openclaw", let location = try OpenClawPluginStorageLocation.externalLocation(configURL: configURL) {
            try location.validateReady(); return true
        }
        let files = managedHookPackFileURLs(configURL: configURL)
        guard files.contains(where: {
            StandalonePluginFileEditor.containsManagedEntries(at: $0, marker: managedFileMarker)
        }) else { return false }
        for url in files {
            try StandalonePluginFileEditor.requireAvailable(at: url, marker: managedFileMarker)
        }
        return true
    }

    func installManagedHookPack(
        configURL: URL,
        port: Int,
        allowOpenClawConversationAccess: Bool = false,
        volumeInspector: @escaping ManagedPluginVolumeInspector = ManagedPluginStorageVolume.live,
        beforeWrite: ((_ url: URL, _ index: Int) throws -> Void)? = nil
    ) throws {
        if descriptor.source == "openclaw", let location = try OpenClawPluginStorageLocation.externalLocation(
            configURL: configURL, volumeInspector: volumeInspector) {
            guard port == Self.defaultPort else { throw OpenClawPluginStorageError.unsupportedInstallation }
            try OpenClawPluginStorageUpdate.install(location, allowConversationAccess: allowOpenClawConversationAccess, beforeWrite: beforeWrite)
            return
        }
        let pack = managedHookPack(port: port)
        // The config is validated before any pack file exists, so a
        // non-strict config stops the install with nothing to clean up.
        let original = try ManagedConfigFile.snapshotIfExists(at: configURL)
        let ownsPack = try hasRemovableManagedHookPack(configURL: configURL)
        let directory = managedHookPackDirectory(for: pack, configURL: configURL)
        if let pluginPath = nativePluginPath(configURL: configURL) {
            try requireUnshadowedNativePlugin(configURL: configURL)
            if !hasOwnedNativePlugin(configURL: configURL),
               try HookPackConfigEditor.containsNativePluginReference(
                    from: original?.data, at: configURL,
                    hookName: pack.directoryName, pluginPath: pluginPath
               ) {
                throw StandalonePluginFileEditor.EditError.occupied(configURL)
            }
        }
        if !ownsPack {
            if HookPackConfigEditor.containsNamedEntry(at: configURL, hookName: pack.directoryName) {
                throw StandalonePluginFileEditor.EditError.occupied(configURL)
            }
            if FileManager.default.fileExists(atPath: directory.path),
               !(try FileManager.default.contentsOfDirectory(atPath: directory.path))
                    .allSatisfy({ isBridgeRuntimeDirectory($0, in: directory) }) {
                throw StandalonePluginFileEditor.EditError.occupied(directory)
            }
        }
        let plannedConfig = try HookPackConfigEditor.preparedInstall(
            from: original?.data,
            at: configURL,
            hookName: pack.directoryName,
            nativePluginPath: nativePluginPath(configURL: configURL),
            allowConversationAccessOptIn: allowOpenClawConversationAccess
        )
        let files = managedHookPackFiles(pack, configURL: configURL)
        // Every pack path must be free or already ours before the first
        // write, so an unowned handler beside an owned manifest cannot leave
        // a half-written pack behind.
        for file in files {
            try StandalonePluginFileEditor.requireValidGeneratedFile(file.data, marker: managedFileMarker)
            try StandalonePluginFileEditor.requireAvailable(at: file.url, marker: managedFileMarker)
        }
        let originals = try files.map {
            try ManagedConfigFile.snapshotIfExists(at: $0.url, maximumBytes: StandalonePluginFileEditor.maximumPluginBytes)
        }
        for (index, original) in originals.enumerated() {
            if let original, original.data.range(of: Data(managedFileMarker.utf8)) == nil {
                throw StandalonePluginFileEditor.EditError.occupied(files[index].url)
            }
        }
        var written: [(url: URL, original: ManagedConfigFile.Snapshot?, committed: ManagedConfigFile.Snapshot)] = []
        do {
            for (index, file) in files.enumerated() {
                try beforeWrite?(file.url, index)
                try requireUnshadowedNativePlugin(configURL: configURL)
                let committed = try HookConfigEditor.writeData(
                    file.data,
                    to: file.url,
                    expecting: originals[index].map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent,
                    permissions: StandalonePluginFileEditor.installedPermissions,
                    maximumBytes: StandalonePluginFileEditor.maximumPluginBytes
                )
                written.append((file.url, originals[index], committed))
            }
            try beforeWrite?(configURL, files.count)
            try requireUnshadowedNativePlugin(configURL: configURL)
            // Even when the named entries need no edit, an external revoke
            // or policy change during file repair must abort the upgrade.
            guard let plannedConfig else {
                let current = try ManagedConfigFile.snapshotIfExists(at: configURL)
                guard current?.data == original?.data,
                      current?.permissions == original?.permissions else {
                    throw ManagedConfigFile.FileError.configurationChanged(configURL)
                }
                return
            }
            try HookConfigEditor.writeData(
                plannedConfig,
                to: configURL,
                expecting: original.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent
            )
        } catch {
            var conflicts: [String] = []
            for file in written.reversed() {
                do {
                    if let previous = file.original {
                        try HookConfigEditor.writeData(
                            previous.data,
                            to: file.url,
                            expecting: .snapshot(file.committed),
                            permissions: previous.permissions,
                            maximumBytes: StandalonePluginFileEditor.maximumPluginBytes
                        )
                    } else {
                        try ManagedConfigFile.remove(
                            at: file.url,
                            expecting: file.committed,
                            maximumBytes: StandalonePluginFileEditor.maximumPluginBytes
                        )
                    }
                } catch {
                    conflicts.append(file.url.lastPathComponent)
                }
            }
            if !conflicts.isEmpty {
                throw HookPackConfigEditor.EditError.installRollbackRequired(conflicts)
            }
            removeManagedHookPackDirectoryIfEmpty(configURL: configURL)
            throw error
        }
    }

    private func nativePluginPath(configURL: URL) -> String? {
        descriptor.source == "openclaw" ? managedHookPackDirectoryURL(configURL: configURL).path : nil
    }

    /// Legacy HOOK.md / handler.js markers do not grant ownership over a
    /// native plugin with the same id. One native entry file must be ours.
    private func hasOwnedNativePlugin(configURL: URL) -> Bool {
        guard descriptor.source == "openclaw" else { return false }
        let directory = managedHookPackDirectoryURL(configURL: configURL)
        return ["index.js", "openclaw.plugin.json"].contains {
            StandalonePluginFileEditor.containsManagedEntries(
                at: directory.appendingPathComponent($0), marker: managedFileMarker
            )
        }
    }

    /// OpenClaw may prefer another entry over index.js, or let package.json
    /// redirect discovery. Such user files cannot be safely adopted.
    private func requireUnshadowedNativePlugin(configURL: URL) throws {
        guard descriptor.source == "openclaw" else { return }
        let directory = managedHookPackDirectoryURL(configURL: configURL)
        for name in ["package.json", "index.ts", "index.mjs", "index.cjs"] {
            let url = directory.appendingPathComponent(name)
            if StandalonePluginFileEditor.pathEntryExists(at: url) {
                throw StandalonePluginFileEditor.EditError.occupied(url)
            }
        }
    }

    private func managedHookPack(port: Int = Self.defaultPort) -> ManagedHookPack {
        guard let renderer = descriptor.managedHookPackRenderer else {
            preconditionFailure("Hook pack renderer is missing")
        }
        return renderer(port)
    }

    private func managedHookPackDirectory(for pack: ManagedHookPack, configURL: URL) -> URL {
        configURL.deletingLastPathComponent()
            .appendingPathComponent("hooks", isDirectory: true)
            .appendingPathComponent(pack.directoryName, isDirectory: true)
    }

    private func managedHookPackFiles(
        _ pack: ManagedHookPack,
        configURL: URL
    ) -> [(url: URL, data: Data)] {
        let directory = managedHookPackDirectory(for: pack, configURL: configURL)
        return pack.files.map { (directory.appendingPathComponent($0.name), $0.data) }
    }
}

// MARK: - Launcher template

extension LocalHooksInstaller {
    /// Seconds a verified action Hook may wait for the island's decision.
    static let launcherActionTimeoutSeconds = Int(AgentActionRequest.defaultTimeout) + 5
    /// The island gives up this much before the launcher does.
    static let launcherDecisionMarginSeconds = 5
    /// Seconds a launcher told that Dev Island is restarting waits for it
    /// to listen again. An update relaunches in a few seconds; a quit and
    /// reopen by hand takes longer. After this the Agent asks in its own
    /// way, as it does when Dev Island is not running at all.
    static let launcherReturnWindowSeconds = 12
    /// Seconds a lifecycle Hook may spend before it is abandoned fail-open.
    static let launcherPassiveTimeoutSeconds = 2
    /// Seconds a per-tool-call activity Hook may spend. A healthy listener
    /// answers in a few milliseconds; this only bounds what a frozen one can
    /// cost the Agent on every single tool call.
    static let launcherActivityTimeoutSeconds = "0.5"
    /// Seconds Claude Code's status line may wait for the island. Claude
    /// Code shows nothing until the command exits.
    static let statusLineTimeoutSeconds = 1
    /// The island's answer is a line such as `5h 24% | 7d 41%`.
    static let statusLineMaximumOutputBytes = 120
    /// Every environment variable the launcher copies into a header.
    static let launcherHintVariables = [
        "__CFBundleIdentifier", "TERM_PROGRAM", "TERM", "TMUX", "TMUX_PANE",
        "ITERM_SESSION_ID", "WARP_FOCUS_URL", "WEZTERM_PANE", "WEZTERM_UNIX_SOCKET",
        "KITTY_WINDOW_ID", "KITTY_LISTEN_ON", "KITTY_PID",
    ]

    /// The launcher is a deterministic `sh` program. Its managed implementation
    /// can be upgraded while the vendor's already-reviewed command stays fixed.
    /// The registry decides which route/event pairs wait for a decision and
    /// which routes carry terminal hints.
    static func launcherScript(registry: [LocalAgentDescriptor] = LocalAgentRegistry.all) -> String {
        let commandDescriptors = registry.filter(\.installsCommandHooks)
        let actionPatterns = commandDescriptors.flatMap { descriptor in
            descriptor.actionHookEvents.sorted().map { "\(descriptor.endpointPath)/\($0)" }
        }.sorted()
        let plainRoutes = commandDescriptors
            .filter { !$0.usesTerminalFallback }
            .map(\.endpointPath)
            .sorted()
        let activityPatterns = commandDescriptors.flatMap { descriptor in
            descriptor.activityHookEvents.sorted().map { "\(descriptor.endpointPath)/\($0)" }
        }.sorted()
        let actionCase = actionPatterns.isEmpty ? "''" : actionPatterns.joined(separator: "|")
        let activityCase = activityPatterns.isEmpty ? "''" : activityPatterns.joined(separator: "|")
        let plainCase = plainRoutes.isEmpty ? "''" : plainRoutes.joined(separator: "|")
        let terminalHeaders = "-H \"X-Dev-Island-Terminal-Bundle: ${__CFBundleIdentifier:-}\" "
            + "-H \"X-Dev-Island-Terminal-Program: ${TERM_PROGRAM:-}\" "
            + "-H \"X-Dev-Island-TTY: $(/bin/ps -o tty= -p $$ | /usr/bin/tr -d '[:space:]')\" "
            + "-H \"X-Dev-Island-Tmux: ${TMUX:-}\" "
            + "-H \"X-Dev-Island-Tmux-Pane: ${TMUX_PANE:-}\" "
            + "-H \"X-Dev-Island-Agent-PID: ${PPID:-}\" "
            // What the terminal itself calls this tab or pane, for jumping
            // back to exactly it. Each is unset outside its own terminal.
            + "-H \"X-Dev-Island-ITerm-Session: ${ITERM_SESSION_ID:-}\" "
            + "-H \"X-Dev-Island-Warp-Focus: ${WARP_FOCUS_URL:-}\" "
            + "-H \"X-Dev-Island-WezTerm-Pane: ${WEZTERM_PANE:-}\" "
            + "-H \"X-Dev-Island-WezTerm-Socket: ${WEZTERM_UNIX_SOCKET:-}\" "
            + "-H \"X-Dev-Island-Kitty-Window: ${KITTY_WINDOW_ID:-}\" "
            + "-H \"X-Dev-Island-Kitty-Listen: ${KITTY_LISTEN_ON:-}\" "
            + "-H \"X-Dev-Island-Kitty-PID: ${KITTY_PID:-}\" "
            // kitty sets no TERM_PROGRAM; its TERM is how it is known.
            + "-H \"X-Dev-Island-Term: ${TERM:-}\" "
            // GNU screen and Zellij, like tmux, keep the environment of the
            // tab their server was started in. Only a fixed word leaves the
            // shell, never the session or socket name.
            + "-H \"X-Dev-Island-Multiplexer: ${STY:+screen}${ZELLIJ:+zellij}\" "
        // curl sends -H text byte for byte, so a hint holding a line break
        // could end the header block and start a request of its own. Any
        // hint with a control character is dropped before it is used. The
        // names are constants and no process is spawned.
        let hintGuards = Self.launcherHintVariables
            .map { "case \"${\($0):-}\" in *[[:cntrl:]]*) \($0)= ;; esac" }
            .joined(separator: "\n")
        let commonHeaders = "-H 'Content-Type: application/json' "
            + "-H '\(requestHeaderName): \(requestHeaderValue)' "
            + "-H \"\(requestModeHeaderName): ${MODE}\" "
            + "-H \"\(decisionSecondsHeaderName): ${DECIDE}\" "
            + requestAuthorizationHeader
        return """
        #!/bin/sh
        # Dev Island local Hook launcher. Managed by Dev Island; do not edit.
        # Native Hermes replaces its retired shell route; other Agent payloads
        # retain their existing transport. Fail-open:
        # a stopped or missing Dev Island never fails the Agent's turn.
        ROUTE=""; EVENT=""; PORT=""
        while [ $# -gt 0 ]; do
          case "$1" in
            --route) shift; [ $# -gt 0 ] && { ROUTE="$1"; shift; } ;;
            --event) shift; [ $# -gt 0 ] && { EVENT="$1"; shift; } ;;
            --port) shift; [ $# -gt 0 ] && { PORT="$1"; shift; } ;;
            *) shift ;;
          esac
        done
        DECIDE=""
        # A status line (Claude Code's, the Antigravity CLI's): its JSON
        # goes to the island, which answers with one short line of the
        # limits. Only printable ASCII and at most \(statusLineMaximumOutputBytes) bytes of the
        # answer are printed, whoever answered.
        STATUS_LINE=0
        case "$ROUTE" in \(StatusLineCommandInstaller.routes.joined(separator: "|"))) STATUS_LINE=1 ;; esac
        if [ "$STATUS_LINE" = 1 ]; then
          case "$EVENT" in \(StatusLineCommandInstaller.event)) ;; *) exit 0 ;; esac
          case "$PORT" in ""|*[!0-9]*) exit 0 ;; esac
          MODE=\(passiveRequestModeValue)
          /usr/bin/curl -q --noproxy 127.0.0.1 -sf -m \(statusLineTimeoutSeconds) -X POST "http://127.0.0.1:${PORT}${ROUTE}" \(commonHeaders)--data-binary @- 2>/dev/null | LC_ALL=C /usr/bin/tr -cd ' -~' | /usr/bin/head -c \(statusLineMaximumOutputBytes)
          exit 0
        fi
        case "$ROUTE" in /hooks/) exit 0 ;; /hooks/*[!a-z0-9-]*) exit 0 ;; /hooks/*) ;; *) exit 0 ;; esac
        case "$EVENT" in ""|*[!A-Za-z0-9_-]*) exit 0 ;; esac
        case "$PORT" in ""|*[!0-9]*) exit 0 ;; esac
        MODE=\(passiveRequestModeValue)
        DECIDE=""
        case "$ROUTE/$EVENT" in \(actionCase)) MODE=\(actionRequestModeValue) ;; esac
        ACTIVITY=0
        case "$ROUTE/$EVENT" in \(activityCase)) ACTIVITY=1 ;; esac
        TERMINAL=1
        case "$ROUTE" in \(plainCase)) TERMINAL=0 ;; esac
        \(hintGuards)
        send() {
          if [ "$TERMINAL" = 1 ]; then
            /usr/bin/curl -q --noproxy 127.0.0.1 -sf -m "$1" -X POST "http://127.0.0.1:${PORT}${ROUTE}" \(commonHeaders)\(terminalHeaders)--data-binary @-
          else
            /usr/bin/curl -q --noproxy 127.0.0.1 -sf -m "$1" -X POST "http://127.0.0.1:${PORT}${ROUTE}" \(commonHeaders)--data-binary @-
          fi
        }
        # The native observer replaces Hermes shell Hooks. Old vendor
        # processes can retain callbacks after YAML migration or disconnect;
        # permanently neutralize their fixed launcher route without stdin I/O.
        if [ "$ROUTE" = /hooks/hermes ]; then
          exit 0
        elif [ "$MODE" = \(actionRequestModeValue) ]; then
          # The request is read once: a restarting Dev Island asks for it
          # again. The trailing dot keeps a final line break.
          PAYLOAD=$(/bin/cat; printf .)
          PAYLOAD=${PAYLOAD%.}
          END=$(( $(/bin/date +%s) + \(launcherActionTimeoutSeconds) ))
          RETURN_BY=0
          while :; do
            LEFT=$(( END - $(/bin/date +%s) ))
            DECIDE=$(( LEFT - \(launcherDecisionMarginSeconds) ))
            [ "$DECIDE" -ge 1 ] || exit 0
            ANSWER=$(printf '%s' "$PAYLOAD" | send "$LEFT" 2>/dev/null)
            STATUS=$?
            if [ "$STATUS" = 0 ] && [ "$ANSWER" != '\(departureResponse)' ]; then
              printf '%s' "$ANSWER"
              exit 0
            fi
            # Only a Dev Island that said it is coming back is waited for,
            # and only while it is not listening yet. A Dev Island that is
            # not running, or any other failure, leaves the Agent to ask in
            # its own way at once, as before.
            if [ "$STATUS" = 0 ]; then
              [ "$RETURN_BY" -gt 0 ] || RETURN_BY=$(( $(/bin/date +%s) + \(launcherReturnWindowSeconds) ))
            elif [ "$STATUS" != 7 ] || [ "$RETURN_BY" = 0 ]; then
              exit 0
            fi
            [ "$(/bin/date +%s)" -lt "$RETURN_BY" ] || exit 0
            /bin/sleep 0.25
          done
        elif [ "$ACTIVITY" = 1 ]; then
          send \(launcherActivityTimeoutSeconds) >/dev/null 2>&1 || true
        else
          send \(launcherPassiveTimeoutSeconds) >/dev/null 2>&1 || true
        fi
        exit 0

        """
    }
}

enum PreparedHookUninstall {
    case unchanged
    case replace(Data)
    case removeFile
}
