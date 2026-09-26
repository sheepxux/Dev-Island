import IslandCore

/// Connection verification is local to one Agent. Only a real receipt in the
/// current listener/configuration cycle proves activity; historical tasks do not.
enum OnboardingConnectionVerification: Equatable, Sendable {
    case checking
    case notConnected
    case needsUpdate
    case needsAuthorization
    case listenerStarting
    case listenerUnavailable
    case waitingForActivity
    case activityReceived

    static func resolve(
        state: LocalAgentHookConnectionState?,
        listener: LocalHookServiceStatus,
        hasReceivedActivity: Bool
    ) -> Self {
        switch state {
        case nil: return .checking
        case .disconnected: return .notConnected
        case .updateRequired: return .needsUpdate
        case .configured: return .needsAuthorization
        case .connected:
            switch listener {
            case .listening:
                return hasReceivedActivity ? .activityReceived : .waitingForActivity
            case .starting, .retrying:
                return .listenerStarting
            case .stopped, .unavailable:
                return .listenerUnavailable
            }
        }
    }

    var statusKey: String {
        switch self {
        case .checking: return "Checking…"
        case .notConnected: return "Not connected"
        case .needsUpdate: return "Needs update"
        case .needsAuthorization: return "Needs authorization"
        case .listenerStarting: return "The local listener is starting…"
        case .listenerUnavailable: return "Local listener unavailable"
        case .waitingForActivity: return "Waiting for activity"
        case .activityReceived: return "Activity received"
        }
    }
}

/// Finishing onboarding alone is not a request for system notification access.
enum OnboardingCompletionPolicy {
    static func requestsNotificationAuthorization(
        userSelectedNotifications: Bool,
        attentionRequired: Bool,
        completions: Bool
    ) -> Bool {
        userSelectedNotifications && (attentionRequired || completions)
    }
}
