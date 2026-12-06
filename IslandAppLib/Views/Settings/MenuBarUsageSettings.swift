import IslandCore
import SwiftUI

/// Display › usage in the menu bar (`MenuBarUsage`, contract v7.2.105):
/// the switch, then a row for each provider with its tick and what its
/// item looks like now. Vibe Island's settings have the same rows (the
/// owner's capture, 1.0.57); the words are this project's own.
struct MenuBarUsageSettings: View {
    @AppStorage(MenuBarUsage.preferenceKey) private var isOn = MenuBarUsage.defaultValue
    @AppStorage(MenuBarUsage.providerKey("codex")) private var showsCodex = true
    @AppStorage(MenuBarUsage.providerKey("claude-code")) private var showsClaude = true
    @AppStorage(MenuBarUsage.providerKey("antigravity")) private var showsAntigravity = true
    @AppStorage(UsagePreferences.alertThresholdKey) private var threshold = UsagePreferences.defaultThreshold
    @AppStorage(UsageValueMode.preferenceKey) private var valueModeRaw = UsageValueMode.defaultValue.rawValue
    @State private var codex = AgentUsageController.shared
    @State private var claude = ClaudeUsageController.shared
    @State private var antigravity = StatusLineUsageController.antigravity
    @Environment(\.devIslandLanguage) private var language
    /// Deterministic override for previews/tests, by provider. Production
    /// leaves this nil and reads the opt-in controllers.
    var rowStatesOverride: [String: RowState]? = nil

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(L10n.string("Show Usage in the Menu Bar", language: language))
            Text(L10n.string(
                "One item for each provider, its windows one above the other. Click it to open the island. Needs a provider turned on in Usage & Limits.",
                language: language))
        }
        .toggleStyle(.switch)
        if isOn {
            let readings = IslandBarUsage.readings(codex: codex, claude: claude, antigravity: antigravity)
            row(source: "codex", name: "Codex", isEnabled: codex.isEnabled, isShown: $showsCodex, readings: readings)
            row(source: "claude-code", name: "Claude Code", isEnabled: claude.isEnabled, isShown: $showsClaude,
                readings: readings)
            row(source: "antigravity", name: "Antigravity", isEnabled: antigravity.isEnabled,
                isShown: $showsAntigravity, readings: readings)
        }
    }

    private func row(source: String, name: String, isEnabled: Bool, isShown: Binding<Bool>,
                     readings: [IslandBarUsage.Reading]) -> some View {
        let state = rowStatesOverride?[source]
            ?? Self.rowState(source: source, isEnabled: isEnabled, readings: readings, threshold: threshold,
                             mode: UsageValueMode.stored(valueModeRaw))
        let isOff = state == .providerOff
        // The tick first, then the mark and the name, as Vibe Island's
        // rows have them; centred, so a two-row preview sits level.
        return HStack(spacing: 8) {
            Toggle(isOn: isShown) { Text(verbatim: name) }
                .labelsHidden()
                .toggleStyle(.checkbox)
            AgentLogoBadge(source: source, size: 18, ink: isOff ? Color.secondary : Color.primary, badge: nil)
            Text(verbatim: name).foregroundStyle(isOff ? Color.secondary : Color.primary)
            Spacer(minLength: 12)
            switch state {
            case .providerOff:
                Text(L10n.string("Off in Usage & Limits", language: language)).foregroundStyle(.secondary)
            case .noReading:
                Text(L10n.string("No reading yet", language: language)).foregroundStyle(.secondary)
            case .item(let usage):
                MenuBarUsageLabel(usage: usage)
                    .frame(height: Self.previewHeight)
                    .padding(.horizontal, 4)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .environment(\.colorScheme, .dark)
                    .opacity(isShown.wrappedValue ? 1 : 0.45)
                    .accessibilityElement()
                    .accessibilityLabel(usage.summary)
            }
        }
        .disabled(isOff)
    }

    /// The preview is as tall as the menu bar's items.
    static let previewHeight: CGFloat = 22

    enum RowState: Equatable {
        /// The provider's usage is not turned on in Usage & Limits.
        case providerOff
        /// On, with nothing that can be shown as a number.
        case noReading
        case item(MenuBarUsage)
    }

    static func rowState(source: String, isEnabled: Bool, readings: [IslandBarUsage.Reading],
                         threshold: Int, mode: UsageValueMode = .used) -> RowState {
        guard isEnabled else { return .providerOff }
        guard let reading = readings.first(where: { $0.source == source }),
              let usage = MenuBarUsage.item(reading, threshold: threshold, mode: mode) else { return .noReading }
        return .item(usage)
    }
}
