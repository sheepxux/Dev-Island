import SwiftUI
import IslandCore

/// Display › Session Cards (contract v7.2.100): which of a session card's
/// details are shown. Everything is on until a switch is turned off, so a
/// card is what it was before the switches existed.
struct IslandSessionCardDetails: Equatable, Sendable {
    static let projectNameKey = "island.sessionCard.showProjectName"
    static let branchKey = "island.sessionCard.showBranch"
    static let modelKey = "island.sessionCard.showModel"
    static let effortKey = "island.sessionCard.showEffort"
    static let subagentsKey = "island.sessionCard.showSubagents"
    static let activityKey = "island.sessionCard.showActivity"
    static let terminalKey = "island.sessionCard.showTerminal"

    /// The project before the session's own title on the first line.
    var showsProjectName = true
    /// The branch of the checkout the session runs in.
    var showsBranch = true
    /// The model the session runs with.
    var showsModel = true
    /// The reasoning effort beside the model.
    var showsEffort = true
    /// The subagents a session started, listed under it.
    var showsSubagents = true
    /// The tool call in flight on a working session's third line.
    var showsActivity = true
    /// The app the session runs in, as its icon at the card's right end
    /// (contract v7.2.107, `SessionHostApp`).
    var showsTerminal = true

    static let standard = IslandSessionCardDetails()

    static func stored(in defaults: UserDefaults = .standard) -> IslandSessionCardDetails {
        func value(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
        return IslandSessionCardDetails(
            showsProjectName: value(projectNameKey), showsBranch: value(branchKey),
            showsModel: value(modelKey), showsEffort: value(effortKey),
            showsSubagents: value(subagentsKey), showsActivity: value(activityKey),
            showsTerminal: value(terminalKey))
    }

    /// The model and the effort as the card writes them: both, either, or
    /// nothing.
    func modelText(_ label: AgentModelLabel?) -> String? {
        guard let label else { return nil }
        switch (showsModel, showsEffort) {
        case (true, true): return label.displayText
        case (true, false): return label.model
        case (false, true): return label.effort
        case (false, false): return nil
        }
    }
}

private struct IslandSessionCardDetailsKey: EnvironmentKey {
    static let defaultValue = IslandSessionCardDetails.standard
}

extension EnvironmentValues {
    /// Which details the session cards in this island show.
    var islandSessionCardDetails: IslandSessionCardDetails {
        get { self[IslandSessionCardDetailsKey.self] }
        set { self[IslandSessionCardDetailsKey.self] = newValue }
    }
}
