import Foundation
import IslandCore

/// Whether session rows show how fast the current turn was written, after
/// the model name. Off by default, as the number is for those who want it.
enum IslandOutputSpeed {
    static let preferenceKey = "island.appearance.showOutputSpeed"
    static let defaultValue = false

    /// "24 tok/s".
    static func text(_ speed: AgentOutputSpeed, language: DevIslandLanguage) -> String {
        L10n.format("%@ tok/s", language: language, speed.displayNumber)
    }

    /// "24 tokens per second", for VoiceOver.
    static func spokenText(_ speed: AgentOutputSpeed, language: DevIslandLanguage) -> String {
        L10n.format("%@ tokens per second", language: language, speed.displayNumber)
    }
}
