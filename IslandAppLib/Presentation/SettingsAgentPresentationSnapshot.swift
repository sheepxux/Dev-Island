import IslandCore

/// Last inspected values keep the Agents page stable when the user returns
/// from another pane. This is presentation only: each mounted row still owns
/// a fresh installation operation state and rechecks before enabling changes.
struct SettingsAgentPresentationSnapshot {
    var connectionStates: [String: LocalAgentHookConnectionState] = [:]
    var detectedSources: Set<String> = []
    var feedback: [String: LocalAgentConnectionFeedback] = [:]
    private var installationStates: [String: LocalAgentInstallationState] = [:]

    init(connectionStates: [String: LocalAgentHookConnectionState] = [:]) {
        self.connectionStates = connectionStates
    }

    func installationState(
        for source: String,
        current: LocalAgentInstallationState
    ) -> LocalAgentInstallationState {
        current == .checking ? installationStates[source] ?? .checking : current
    }

    mutating func recordInstallation(_ state: LocalAgentInstallationState, for source: String) {
        guard state != .checking else { return }
        installationStates[source] = state
    }
}
