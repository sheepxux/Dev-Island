import Foundation
import IslandCore

/// A tool call in words the island's language can carry. The Claude Code
/// and Codex readers write a call's result as a fixed English fragment
/// ("741 lines", "3 matches", "2 files", "interrupted", "failed"); the
/// island shows those in the user's language and anything else ("+3 −1")
/// as it came.
enum ToolActivityPresentation {
    static func detail(_ detail: String, language: DevIslandLanguage = .current) -> String {
        if detail == "interrupted" { return L10n.string("Interrupted", language: language) }
        if detail == "failed" { return L10n.string("Failed", language: language) }
        let parts = detail.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let count = Int64(parts[0]) else { return detail }
        let key: String
        switch parts[1] {
        case "line": key = "%lld line"
        case "lines": key = "%lld lines"
        case "match": key = "%lld match"
        case "matches": key = "%lld matches"
        case "file": key = "%lld file"
        case "files": key = "%lld files"
        default: return detail
        }
        return L10n.format(key, language: language, count)
    }

    /// "Read sidebar.tsx · 741 lines", the result in the island's language.
    static func summary(_ activity: AgentToolActivity, language: DevIslandLanguage = .current) -> String {
        activity.detail.map { "\(activity.headline) · \(detail($0, language: language))" } ?? activity.headline
    }
}
