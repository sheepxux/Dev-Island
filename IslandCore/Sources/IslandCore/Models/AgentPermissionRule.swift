import Foundation

/// A permission rule Claude Code itself suggested for one request, which
/// the user may accept from the island as "Always allow".
///
/// Dev Island never writes a rule and never composes one. Claude Code sends
/// `permission_suggestions` with its `PermissionRequest`; when the user picks
/// Always allow, the island returns exactly one of those entries unchanged as
/// `updatedPermissions`, and Claude Code applies it to the destination the
/// entry names. Only an entry that adds allow rules qualifies: an entry that
/// changes the permission mode (which can mean bypassing every prompt),
/// removes or replaces rules, or adds directories is never offered.
///
/// Source of truth (verified 2026-11-07, SHA-256 55757f0f…b906):
/// https://code.claude.com/docs/en/hooks.md#permission-update-entries
public struct AgentPermissionRule: Hashable, Sendable {
    public enum Destination: String, Hashable, Sendable {
        /// In memory, until the Claude Code session ends.
        case session
        /// `.claude/settings.local.json` in the project.
        case localSettings
        /// `.claude/settings.json` in the project, often committed.
        case projectSettings
        /// `~/.claude/settings.json`, every project.
        case userSettings
    }

    public struct Rule: Hashable, Sendable {
        public let toolName: String
        /// `nil` matches every use of the tool.
        public let ruleContent: String?

        /// The rule as Claude Code writes it: `Bash(npm run lint:*)`, or
        /// the bare tool name for a whole-tool rule.
        public var displayText: String {
            ruleContent.map { "\(toolName)(\($0))" } ?? toolName
        }
    }

    public static let maximumRules = 8
    public static let maximumToolNameCharacters = 128
    public static let maximumRuleContentCharacters = 512
    public static let maximumEntryBytes = 4_096

    public let rules: [Rule]
    public let destination: Destination
    /// The suggestion exactly as received, re-encoded with sorted keys, so
    /// the response echoes it without dropping a field a future Claude Code
    /// adds.
    let entryJSON: Data

    /// "Bash(npm run lint:*)", several joined by commas.
    public var displayText: String {
        rules.map(\.displayText).joined(separator: ", ")
    }

    /// The first suggestion that only adds allow rules, or `nil`.
    static func firstAllowRule(in suggestions: HookJSONValue?) -> AgentPermissionRule? {
        guard case .array(let entries)? = suggestions else { return nil }
        for entry in entries.prefix(32) {
            if let rule = AgentPermissionRule(suggestion: entry) { return rule }
        }
        return nil
    }

    init?(suggestion: HookJSONValue) {
        guard let object = suggestion.objectValue,
              object["type"]?.stringValue == "addRules",
              object["behavior"]?.stringValue == "allow",
              let destination = object["destination"]?.stringValue.flatMap(Destination.init(rawValue:)),
              case .array(let rawRules)? = object["rules"],
              (1...Self.maximumRules).contains(rawRules.count) else { return nil }

        var rules: [Rule] = []
        for rawRule in rawRules {
            guard let rule = rawRule.objectValue,
                  let toolName = rule["toolName"]?.stringValue,
                  Self.isDisplayable(toolName, maximumCharacters: Self.maximumToolNameCharacters) else { return nil }
            let content: String?
            switch rule["ruleContent"] {
            case nil, .null?:
                content = nil
            case .string(let value)?:
                guard Self.isDisplayable(value, maximumCharacters: Self.maximumRuleContentCharacters) else { return nil }
                content = value
            default:
                return nil
            }
            rules.append(Rule(toolName: toolName, ruleContent: content))
        }

        guard let data = try? JSONSerialization.data(withJSONObject: suggestion.jsonObject, options: [.sortedKeys]),
              data.count <= Self.maximumEntryBytes else { return nil }
        self.rules = rules
        self.destination = destination
        self.entryJSON = data
    }

    /// The entry to place in `updatedPermissions`.
    var entryObject: Any? {
        try? JSONSerialization.jsonObject(with: entryJSON)
    }

    /// A rule the user is shown must be shown exactly, so anything that
    /// could hide or reshape text is refused rather than cleaned up.
    private static func isDisplayable(_ value: String, maximumCharacters: Int) -> Bool {
        !value.isEmpty && value.count <= maximumCharacters
            && value.unicodeScalars.allSatisfy { scalar in
                !CharacterSet.controlCharacters.contains(scalar)
                    && !(0x200B...0x200F).contains(scalar.value)
                    && !(0x202A...0x202E).contains(scalar.value)
                    && !(0x2066...0x2069).contains(scalar.value)
            }
    }
}
