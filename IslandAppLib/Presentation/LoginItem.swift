import ServiceManagement

/// Launch at Login, as Settings and the Welcome tour both change it.
enum LoginItem {
    struct Outcome: Equatable {
        let isOn: Bool
        /// What to tell the user, as a localization key; nil when it worked.
        let message: String?
    }

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) -> Outcome {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            return outcome(wanted: enabled, failed: false, status: service.status)
        } catch {
            return outcome(wanted: enabled, failed: true, status: service.status)
        }
    }

    /// The switch always shows what macOS will do, never what was asked.
    /// macOS can accept the request and still wait for the user's OK in
    /// System Settings; it reports no error then.
    static func outcome(wanted: Bool, failed: Bool, status: SMAppService.Status) -> Outcome {
        let isOn = status == .enabled
        if isOn == wanted { return Outcome(isOn: isOn, message: nil) }
        if wanted, status == .requiresApproval {
            return Outcome(isOn: isOn, message: "Turn on Dev Island in System Settings › General › Login Items.")
        }
        if !wanted, status == .requiresApproval, !failed { return Outcome(isOn: isOn, message: nil) }
        return Outcome(isOn: isOn, message: "Couldn't update Login Items. Review Login Items in System Settings.")
    }
}
