import IslandCore

enum OpenClawApprovalSettingsPresentation {
    static func messageKey(_ state: OpenClawApprovalConnectionState) -> String {
        switch state {
        case .disabled: return "Off · handle approvals in OpenClaw"
        case .connecting: return "Connecting OpenClaw approvals…"
        case .ready: return "Ready · allow once or deny on the island"
        case .unavailable: return "Approval connection unavailable · check the Gateway connection"
        case .unsupported: return "This OpenClaw setup needs its native approval window"
        }
    }
}
