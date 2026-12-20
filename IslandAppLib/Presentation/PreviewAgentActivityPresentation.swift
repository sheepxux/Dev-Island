import IslandCore

/// These two passive decoders emit fixed status text, never vendor content.
/// Keep translation scoped to their allowlist so user-authored phases from
/// other connectors are preserved verbatim.
enum PreviewAgentActivityPresentation {
    static func text(
        _ text: String?,
        source: String,
        language: DevIslandLanguage = .current
    ) -> String? {
        guard let text else { return nil }
        let keys: Set<String>
        switch source {
        case "hermes":
            keys = ["Needs approval", "Interrupted", "Turn failed", "Approval needed in Hermes Agent"]
        case "openclaw":
            keys = ["Message sent", "Delivery failed", "Stopped"]
        default:
            return text
        }
        return keys.contains(text) ? L10n.string(text, language: language) : text
    }
}
