import IslandCore

enum HermesApprovalSettingsPresentation {
    static func messageKey(_ state: HermesNativeApprovalConnectionState) -> String {
        switch state {
        case .disabled: return "Off · handle approvals in Hermes"
        case .idle: return "Enabled · waiting for a Hermes approval"
        case .checking: return "Checking Hermes approvals…"
        case .ready: return "Ready · allow once or deny on the island"
        case .unavailable: return "Approval connection unavailable · continue in Hermes"
        case .unsupportedVersion: return "This Hermes version needs its native approval window"
        }
    }
}
