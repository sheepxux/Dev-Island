import Foundation
import Yams

/// Reads the vendor's explicit plugin allow/deny lists and removes only our
/// id from those lists. No emitter rewrites the user's complete YAML file.
enum HermesPluginConfigEditor {
    enum EditError: Error { case unsupportedYAML }
    static let pluginID = "dev-island"

    static func isEnabled(_ data: Data) throws -> Bool {
        let root = try parse(data)
        let lists = try pluginLists(root)
        return lists.enabled?.contains(where: { $0.string == pluginID }) == true
            && lists.disabled?.contains(where: { $0.string == pluginID }) != true
    }

    static func containsPluginID(_ data: Data) throws -> Bool {
        let lists = try pluginLists(parse(data))
        return [lists.enabled, lists.disabled].compactMap { $0 }
            .contains { $0.contains { $0.string == pluginID } }
    }

    static func validate(_ data: Data) throws {
        _ = try pluginLists(parse(data))
    }

    static func removingPluginID(from data: Data) throws -> Data {
        let root = try parse(data)
        let lists = try pluginLists(root)
        let lines = lineRanges(data)
        var edits: [(Range<Int>, Data)] = []
        for sequence in [lists.enabled, lists.disabled].compactMap({ $0 }) {
            guard sequence.contains(where: { $0.string == pluginID }) else { continue }
            guard let mark = sequence.mark, lines.indices.contains(mark.line - 1),
                  let line = String(data: data[lines[mark.line - 1]], encoding: .utf8) else {
                throw EditError.unsupportedYAML
            }
            let prefix = String(line.unicodeScalars.prefix(mark.column - 1))
            let start = lines[mark.line - 1].lowerBound + prefix.utf8.count
            guard data.indices.contains(start) else { throw EditError.unsupportedYAML }
            // Read the exact syntax at the parser's mark. The emitter style
            // property is not a reliable record of the original flow token.
            if data[start] == 91 {
                let end = try flowEnd(in: data, start: start, limit: lines[mark.line - 1].upperBound)
                let kept = sequence.compactMap(\.string).filter { $0 != pluginID }
                let replacement = "[" + kept.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" }.joined(separator: ", ") + "]"
                edits.append((start..<end, Data(replacement.utf8)))
            } else {
                let removing = sequence.filter { $0.string == pluginID }
                for (index, node) in removing.enumerated() {
                    guard let mark = node.mark, lines.indices.contains(mark.line - 1),
                          let line = String(data: data[lines[mark.line - 1]], encoding: .utf8),
                          let expression = try? NSRegularExpression(pattern: #"^(\s*)-\s*(?:dev-island|'dev-island'|"dev-island")([ \t]*(?:#[^\r\n]*)?)(\r?\n)?$"#),
                          let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
                        throw EditError.unsupportedYAML
                    }
                    let ns = line as NSString
                    let indent = ns.substring(with: match.range(at: 1))
                    let comment = ns.substring(with: match.range(at: 2))
                    let ending = match.range(at: 3).location == NSNotFound ? "" : ns.substring(with: match.range(at: 3))
                    // Preserve comments; an empty block list needs a real []
                    // value rather than turning the vendor field into null.
                    let replacement: String
                    if sequence.count == removing.count && index == 0 {
                        // PyYAML emits indentless block sequences. A flow
                        // value must sit deeper than its mapping key even
                        // when the removed dash shared the key's indentation.
                        replacement = indent + "  []" + comment + ending
                    } else if comment.contains("#") {
                        replacement = indent + comment.trimmingCharacters(in: .whitespaces) + ending
                    } else { replacement = "" }
                    edits.append((lines[mark.line - 1], Data(replacement.utf8)))
                }
            }
        }
        var result = data
        for (range, replacement) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(range, with: replacement)
        }
        guard try !containsPluginID(result) else { throw EditError.unsupportedYAML }
        return result
    }

    private static func pluginLists(_ root: Node) throws -> (enabled: Node.Sequence?, disabled: Node.Sequence?) {
        guard let plugins = root["plugins"] else { return (nil, nil) }
        guard plugins.mapping != nil else { throw EditError.unsupportedYAML }
        func list(_ name: String) throws -> Node.Sequence? {
            guard let value = plugins[name] else { return nil }
            guard let sequence = value.sequence,
                  sequence.allSatisfy({ $0.tag.rawValue == "tag:yaml.org,2002:str" && $0.string != nil }) else {
                throw EditError.unsupportedYAML
            }
            return sequence
        }
        return try (list("enabled"), list("disabled"))
    }

    private static func parse(_ data: Data) throws -> Node {
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw EditError.unsupportedYAML
        }
        let parser: Yams.Parser
        let root: Node
        do {
            parser = try Yams.Parser(yaml: text)
            root = try parser.singleRoot() ?? Node([(Node, Node)]())
        } catch { throw EditError.unsupportedYAML }
        var remaining = 50_000
        try withExtendedLifetime(parser) { try validateNode(root, depth: 0, remaining: &remaining) }
        guard root.mapping != nil else { throw EditError.unsupportedYAML }
        return root
    }

    private static func validateNode(_ node: Node, depth: Int, remaining: inout Int) throws {
        remaining -= 1
        guard depth < 64, remaining >= 0, node.anchor == nil,
              ["str", "null", "bool", "int", "float", "timestamp", "map", "seq"]
                .contains(where: { node.tag.rawValue == "tag:yaml.org,2002:" + $0 }) else {
            throw EditError.unsupportedYAML
        }
        switch node {
        case .alias: throw EditError.unsupportedYAML
        case .mapping(let mapping):
            var keys = Set<String>()
            for (key, value) in mapping {
                guard key.tag.rawValue == "tag:yaml.org,2002:str", let name = key.string,
                      name != "<<", keys.insert(name).inserted else { throw EditError.unsupportedYAML }
                try validateNode(key, depth: depth + 1, remaining: &remaining)
                try validateNode(value, depth: depth + 1, remaining: &remaining)
            }
        case .sequence(let sequence):
            for child in sequence { try validateNode(child, depth: depth + 1, remaining: &remaining) }
        case .scalar: break
        }
    }

    private static func lineRanges(_ data: Data) -> [Range<Int>] {
        var result: [Range<Int>] = [], start = 0
        for index in data.indices where data[index] == 10 {
            result.append(start..<(index + 1)); start = index + 1
        }
        if start < data.count { result.append(start..<data.count) }
        return result
    }

    private static func flowEnd(in data: Data, start: Int, limit: Int) throws -> Int {
        guard data[start] == 91 else { throw EditError.unsupportedYAML }
        var quote: UInt8?, index = start + 1
        while index < limit {
            let byte = data[index]
            if let current = quote {
                if current == 34 && byte == 92 { index += 2; continue }
                if byte == current {
                    if current == 39 && index + 1 < limit && data[index + 1] == 39 { index += 2; continue }
                    quote = nil
                }
            } else if byte == 34 || byte == 39 { quote = byte }
            else if byte == 93 { return index + 1 }
            else if byte == 35 || byte == 91 || byte == 123 { throw EditError.unsupportedYAML }
            index += 1
        }
        throw EditError.unsupportedYAML
    }
}
