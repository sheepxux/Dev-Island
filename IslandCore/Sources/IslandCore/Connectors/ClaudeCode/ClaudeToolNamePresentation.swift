import Foundation

/// Presentation only; raw tool identity and permission responses stay intact.
enum ClaudeToolNamePresentation {
    static func displayName(_ toolName: String) -> String {
        let prefix = "mcp__"
        guard toolName.hasPrefix(prefix) else { return toolName }
        let body = String(toolName.dropFirst(prefix.count))
        // Three adjacent underscores make the server/tool boundary ambiguous.
        guard !body.contains("___") else { return toolName }
        let components = body.components(separatedBy: "__")
        guard components.count == 2,
              components.allSatisfy(isValidComponent) else { return toolName }
        return "\(components[0]): \(components[1])"
    }

    private static func isValidComponent(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { byte in
            switch byte {
            case 65...90, 97...122, 48...57, 95, 45, 46: return true
            default: return false
            }
        }
    }
}
