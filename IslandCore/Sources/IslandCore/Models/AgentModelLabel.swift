import Foundation

/// The model a session runs on, and how hard it is told to think, as the
/// Agent itself records it (Codex: the `model` and `effort` of each turn's
/// context). Shown on the session row; never stored or sent anywhere.
///
/// Both values come from a file another program writes, so only short,
/// plain identifiers are accepted. Anything else is no label at all.
public struct AgentModelLabel: Hashable, Sendable {
    public static let maximumModelCharacters = 48
    public static let maximumEffortCharacters = 16

    public let model: String
    public let effort: String?

    public init?(model: Any?, effort: Any? = nil) {
        guard let model = model as? String,
              let accepted = Self.accepted(model, maximum: Self.maximumModelCharacters,
                                           allowed: Self.modelCharacters) else { return nil }
        self.model = accepted
        // An effort Codex calls "none" says nothing worth showing.
        self.effort = (effort as? String).flatMap {
            Self.accepted($0, maximum: Self.maximumEffortCharacters, allowed: Self.effortCharacters)
        }.flatMap { $0.lowercased() == "none" ? nil : $0 }
    }

    /// "gpt-6.2-astra ultra": no separator of its own, since the row already
    /// separates its parts with dots.
    public var displayText: String {
        effort.map { "\(model) \($0)" } ?? model
    }

    private static let modelCharacters = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "._-:/+"))
        .subtracting(CharacterSet(charactersIn: "\u{0}"))
    private static let effortCharacters = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "_-"))

    private static func accepted(_ raw: String, maximum: Int, allowed: CharacterSet) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= maximum,
              trimmed.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }) else { return nil }
        return trimmed
    }
}
