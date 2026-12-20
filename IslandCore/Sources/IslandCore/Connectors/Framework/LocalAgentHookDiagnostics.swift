import Foundation

/// Read-only health of the Dev Island entries inside one local Agent's
/// configuration. This is intentionally separate from `LocalHookServiceStatus`:
/// a Hook can be installed while the loopback listener is offline, and the
/// listener can be healthy while no Agent has been connected yet.
public enum LocalAgentHookConnectionState: String, Equatable, Sendable {
    case connected
    /// The exact managed definition is present, but the vendor has a separate
    /// activation/trust gate that Dev Island cannot verify from config alone.
    case configured
    case updateRequired = "update-required"
    case disconnected
}

/// Low-cardinality, privacy-safe status for one registry entry.
///
/// Config paths and file contents are deliberately absent so this value can
/// be shown in Support diagnostics without exposing a username or workspace.
public struct LocalAgentHookConnection: Equatable, Sendable {
    public let source: String
    public let displayName: String
    public let state: LocalAgentHookConnectionState

    public init(
        source: String,
        displayName: String,
        state: LocalAgentHookConnectionState
    ) {
        self.source = source
        self.displayName = displayName
        self.state = state
    }
}

/// One point-in-time, read-only view of all local Agent Hook connections.
public struct LocalAgentHookHealthSnapshot: Equatable, Sendable {
    public let agents: [LocalAgentHookConnection]

    public init(agents: [LocalAgentHookConnection]) {
        self.agents = agents
    }

    public var connectedCount: Int {
        agents.count { $0.state == .connected }
    }

    public var configuredCount: Int {
        agents.count { $0.state == .configured }
    }

    public var updateRequiredCount: Int {
        agents.count { $0.state == .updateRequired }
    }

    public var disconnectedCount: Int {
        agents.count { $0.state == .disconnected }
    }
}

/// Registry-driven Hook diagnostics used by the CLI, Welcome Tour, and
/// privacy-safe Support report. Evaluation only reads the known config files;
/// it never creates, repairs, logs, or rewrites them.
public enum LocalAgentHookDiagnostics {
    public static func snapshot() -> LocalAgentHookHealthSnapshot {
        snapshot(
            descriptors: LocalAgentRegistry.all,
            configURLsBySource: [:],
            verifiedActivatedSources: []
        )
    }

    /// Resolves vendor-owned activation gates through documented, read-only
    /// protocol surfaces. Any unavailable executable, timeout, schema drift,
    /// parse error, disabled Hook, or non-trusted definition stays
    /// conservatively `configured`.
    ///
    /// `hookEventSources` are the sources that already delivered a Hook
    /// event to this process. Hermes also requires its owned native plugin to
    /// remain enabled; a receipt cannot override a later vendor-side revoke. Desktop
    /// recovery and historical tasks are not Hook receipts. OpenClaw uses the
    /// separate, scoped current-plugin activity fact: generic old-handler
    /// activity cannot confirm an update. Neither fact attests code against
    /// same-UID callers or claims continuing Gateway liveness. The CLI has no
    /// in-process current receipt and stays at `configured`.
    public static func snapshotResolvingVendorActivation(
        hookEventSources: Set<String> = [],
        hasReceivedCurrentOpenClawPluginActivity: Bool = false
    ) -> LocalAgentHookHealthSnapshot {
        var verified: Set<String> = []
        let codexInstaller = LocalHooksInstaller(.codex)
        if codexInstaller.isInstalled(), CodexHookTrustProbe().verifiesCurrentInstall() {
            verified.insert(LocalAgentDescriptor.codex.source)
        }
        return snapshot(
            descriptors: LocalAgentRegistry.all,
            configURLsBySource: [:],
            verifiedActivatedSources: verified,
            hookEventSources: hookEventSources,
            hasReceivedCurrentOpenClawPluginActivity: hasReceivedCurrentOpenClawPluginActivity
        )
    }

    // Internal injection keeps tests hermetic without putting filesystem
    // paths into the public diagnostic model.
    static func snapshot(
        descriptors: [LocalAgentDescriptor],
        configURLsBySource: [String: URL],
        verifiedActivatedSources: Set<String> = [],
        hookEventSources: Set<String> = [],
        hasReceivedCurrentOpenClawPluginActivity: Bool = false
    ) -> LocalAgentHookHealthSnapshot {
        // Receipt-based activation is limited to these observer integrations.
        // Codex still requires its independent read-only trust verification.
        let observedSources = hookEventSources.intersection(["hermes"])
        let agents = descriptors.map { descriptor in
            let installer = LocalHooksInstaller(descriptor)
            let configURL = configURLsBySource[descriptor.source]
            let state: LocalAgentHookConnectionState

            if installer.isInstalled(configURL: configURL) {
                switch descriptor.hookActivationRequirement {
                case .none:
                    state = .connected
                case .reviewInAgent:
                    let activationAllowed = descriptor.source != "hermes"
                        || HermesPluginInstaller.isEnabled(configURL: configURL)
                    let activated = descriptor.source == "openclaw"
                        ? hasReceivedCurrentOpenClawPluginActivity
                        : verifiedActivatedSources.contains(descriptor.source) || observedSources.contains(descriptor.source)
                    state = activationAllowed && activated
                        ? .connected
                        : .configured
                }
            } else if installer.requiresUpdate(configURL: configURL) {
                state = .updateRequired
            } else {
                state = .disconnected
            }

            return LocalAgentHookConnection(
                source: descriptor.source,
                displayName: descriptor.displayName,
                state: state
            )
        }
        return LocalAgentHookHealthSnapshot(agents: agents)
    }
}
