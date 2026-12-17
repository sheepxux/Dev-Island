import Foundation
import Yams

struct YamlHookDefinition: Equatable, Sendable {
    let event: String
    let command: String
    let timeout: Int
}

/// Complete YAML validation followed by byte-preserving, explicitly owned
/// block edits. No YAML constructors are invoked. Ambiguous layouts, aliases,
/// custom tags, duplicate keys and user edits inside owned blocks fail closed.
/// Configurations outside the supported block layout are left untouched.
enum YamlHookConfigEditor {
    enum EditError: LocalizedError {
        case unsupportedConfig(URL)
        case unrecognizedManagedBlock(URL)

        var errorDescription: String? {
            switch self {
            case .unsupportedConfig(let url):
                return "\(url.path) needs valid block-style YAML with a single hooks mapping; aliases, custom tags and complex keys are not supported. No changes were made."
            case .unrecognizedManagedBlock(let url):
                return "\(url.path) contains an edited or unrecognized Dev Island Hermes Hook block. No changes were made."
            }
        }
    }

    static func isInstalled(at url: URL, definitions: [YamlHookDefinition], marker: String) -> Bool {
        guard let data = try? ManagedConfigFile.snapshotIfExists(at: url)?.data,
              let root = try? parse(data, at: url),
              let blocks = try? managedBlocks(in: data, at: url, marker: marker),
              let managed = try? managedDefinitions(root, marker: marker, at: url),
              managed.count == definitions.count,
              blocks.flatMap(\.definitions).count == managed.count else { return false }
        return definitions.allSatisfy { managed.contains($0) }
            && blocks.flatMap(\.definitions).allSatisfy { managed.contains($0) }
    }

    static func containsManagedEntries(at url: URL, marker: String) -> Bool {
        guard let data = ManagedConfigFile.boundedReadForManagedMarker(at: url) else { return false }
        guard data.range(of: Data(marker.utf8)) != nil else { return false }
        // The marker alone may be a user's own script path. Anything wearing
        // our comment, or that cannot be read for certain, still counts.
        if data.range(of: Data("# Dev Island Hermes ".utf8)) != nil { return true }
        guard let root = try? parse(data, at: url),
              let managed = try? managedDefinitions(root, marker: marker, at: url) else { return true }
        return !managed.isEmpty
    }

    static func install(at url: URL, definitions: [YamlHookDefinition], marker: String) throws {
        let snapshot = try ManagedConfigFile.snapshotIfExists(at: url)
        let original = snapshot?.data ?? Data()
        let base = try preparedUninstall(from: original, at: url, marker: marker) ?? original
        let root = try parse(base, at: url)
        let lines = lineRanges(base)
        var edits: [(Int, Data)] = []
        if let hooks = root["hooks"] {
            guard let mapping = hooks.mapping,
                  let key = root.mapping?.first(where: { $0.key.string == "hooks" })?.key,
                  key.mark?.column == 1,
                  let keyLine = key.mark?.line,
                  let hookLine = String(data: base[lines[keyLine - 1]], encoding: .utf8),
                  hookLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    .range(of: #"^(hooks|'hooks'|"hooks"):\s*(#.*)?$"#, options: .regularExpression) != nil
            else { throw EditError.unsupportedConfig(url) }
            for definition in definitions {
                if let event = hooks[definition.event] {
                    guard let sequence = event.sequence,
                          let first = sequence.first, let line = first.mark?.line,
                          let eventKey = mapping.first(where: { $0.key.string == definition.event })?.key,
                          eventKey.mark?.column == 3,
                          let eventLine = eventKey.mark?.line, line > eventLine,
                          let text = String(data: base[lines[line - 1]], encoding: .utf8),
                          text.hasPrefix("    - ") else { throw EditError.unsupportedConfig(url) }
                    edits.append((lines[line - 1].lowerBound, block(
                        scope: "item:\(definition.event)", definitions: [definition], marker: marker
                    )))
                } else {
                    edits.append((lines[keyLine - 1].upperBound, block(
                        scope: "event:\(definition.event)", definitions: [definition], marker: marker
                    )))
                }
            }
        } else {
            // Appending after a YAML document-end marker would be a second
            // document. Inserting before it is intentionally unsupported.
            let ownsNewline = !base.isEmpty && base.last != 0x0A
            var addition = ownsNewline ? Data([0x0A]) : Data()
            addition.append(block(scope: ownsNewline ? "root-newline" : "root",
                                  definitions: definitions, marker: marker))
            edits.append((base.count, addition))
        }
        var result = base
        // Preserve descriptor order when several insertions share an offset.
        for edit in edits.enumerated().sorted(by: {
            $0.element.0 == $1.element.0 ? $0.offset > $1.offset : $0.element.0 > $1.element.0
        }) {
            result.insert(contentsOf: edit.element.1, at: edit.element.0)
        }
        let updated = try parse(result, at: url)
        let actual = try managedDefinitions(updated, marker: marker, at: url)
        guard actual.count == definitions.count,
              definitions.allSatisfy({ actual.contains($0) }) else {
            throw EditError.unrecognizedManagedBlock(url)
        }
        _ = try managedBlocks(in: result, at: url, marker: marker)
        try HookConfigEditor.writeData(result, to: url,
            expecting: snapshot.map(ManagedConfigFile.ExpectedState.snapshot) ?? .absent)
    }

    static func uninstall(at url: URL, marker: String) throws {
        guard let original = try ManagedConfigFile.snapshotIfExists(at: url),
              let updated = try preparedUninstall(from: original.data, at: url, marker: marker) else { return }
        try HookConfigEditor.writeData(updated, to: url, expecting: .snapshot(original))
    }

    static func preparedUninstall(from data: Data, at url: URL, marker: String) throws -> Data? {
        let root: Node
        do { root = try parse(data, at: url) }
        catch {
            guard data.range(of: Data(marker.utf8)) != nil else { return nil }
            throw error
        }
        let definitions = try managedDefinitions(root, marker: marker, at: url)
        let blocks = try managedBlocks(in: data, at: url, marker: marker)
        guard !blocks.isEmpty || !definitions.isEmpty else { return nil }
        let owned = blocks.flatMap(\.definitions)
        guard definitions.count == owned.count,
              definitions.allSatisfy({ expected in owned.filter { $0 == expected }.count == 1 }) else {
            throw EditError.unrecognizedManagedBlock(url)
        }
        var result = data
        for block in blocks.reversed() { result.removeSubrange(block.range) }
        let updated = try parse(result, at: url)
        guard try managedDefinitions(updated, marker: marker, at: url).isEmpty else {
            throw EditError.unrecognizedManagedBlock(url)
        }
        return result
    }

    // MARK: Complete document validation

    private static func parse(_ data: Data, at url: URL) throws -> Node {
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw EditError.unsupportedConfig(url)
        }
        let root: Node
        let parser: Yams.Parser
        do {
            parser = try Yams.Parser(yaml: text)
            root = try parser.singleRoot() ?? Node([(Node, Node)]())
        } catch { throw EditError.unsupportedConfig(url) }
        // Yams nodes weakly reference anchors owned by Parser. Keep it alive
        // until anchor rejection finishes; compose() releases it too early.
        var remaining = 50_000
        try withExtendedLifetime(parser) {
            try validate(root, depth: 0, remaining: &remaining, at: url)
        }
        guard root.mapping != nil else { throw EditError.unsupportedConfig(url) }
        return root
    }

    private static func validate(_ node: Node, depth: Int, remaining: inout Int, at url: URL) throws {
        remaining -= 1
        let permittedTags = ["tag:yaml.org,2002:str", "tag:yaml.org,2002:null",
            "tag:yaml.org,2002:bool", "tag:yaml.org,2002:int", "tag:yaml.org,2002:float",
            "tag:yaml.org,2002:timestamp", "tag:yaml.org,2002:map", "tag:yaml.org,2002:seq"]
        guard depth < 64, remaining >= 0, node.anchor == nil,
              permittedTags.contains(node.tag.rawValue) else { throw EditError.unsupportedConfig(url) }
        switch node {
        case .alias:
            throw EditError.unsupportedConfig(url)
        case .scalar(let scalar):
            // Marker-like lines inside a scalar are content, never ownership.
            guard !scalar.string.contains("# Dev Island Hermes ") else {
                throw EditError.unrecognizedManagedBlock(url)
            }
        case .mapping(let mapping):
            var keys = Set<String>()
            for (key, value) in mapping {
                guard key.tag.rawValue == "tag:yaml.org,2002:str",
                      let name = key.string, name != "<<", keys.insert(name).inserted else {
                    throw EditError.unsupportedConfig(url)
                }
                try validate(key, depth: depth + 1, remaining: &remaining, at: url)
                try validate(value, depth: depth + 1, remaining: &remaining, at: url)
            }
        case .sequence(let sequence):
            for value in sequence { try validate(value, depth: depth + 1, remaining: &remaining, at: url) }
        }
    }

    private static func managedDefinitions(_ root: Node, marker: String, at url: URL) throws -> [YamlHookDefinition] {
        guard let hooks = root["hooks"] else { return [] }
        guard let mapping = hooks.mapping else { throw EditError.unsupportedConfig(url) }
        var result: [YamlHookDefinition] = []
        for (key, value) in mapping {
            // Hermes reserves these non-event sections; they are user-owned.
            guard let event = key.string else { throw EditError.unsupportedConfig(url) }
            guard let entries = value.sequence else { continue }
            for entry in entries {
                guard let command = entry["command"]?.string,
                      HookConfigEditor.isManagedCommand(command, marker: marker) else { continue }
                guard let fields = entry.mapping, fields.count == 2,
                      let timeout = entry["timeout"]?.int,
                      entry["timeout"]?.tag.rawValue == "tag:yaml.org,2002:int",
                      entry["command"]?.tag.rawValue == "tag:yaml.org,2002:str" else {
                    throw EditError.unrecognizedManagedBlock(url)
                }
                result.append(YamlHookDefinition(event: event, command: command, timeout: timeout))
            }
        }
        return result
    }

    // MARK: Strict owned block representation

    private struct ManagedBlock {
        let range: Range<Int>
        let definitions: [YamlHookDefinition]
    }

    private static func block(scope: String, definitions: [YamlHookDefinition], marker: String) -> Data {
        let indent = scope.hasPrefix("item:") ? "    " : (scope.hasPrefix("event:") ? "  " : "")
        var lines = ["\(indent)# Dev Island Hermes begin \(marker) \(scope)"]
        if scope.hasPrefix("root") { lines.append("hooks:") }
        for definition in definitions {
            if !scope.hasPrefix("item:") { lines.append("  \(definition.event):") }
            lines.append("    - command: '\(definition.command.replacingOccurrences(of: "'", with: "''"))'")
            lines.append("      timeout: \(definition.timeout)")
        }
        lines.append("\(indent)# Dev Island Hermes end \(marker)")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private static func managedBlocks(in data: Data, at url: URL, marker: String) throws -> [ManagedBlock] {
        let lines = lineRanges(data)
        let begin = "# Dev Island Hermes begin \(marker) "
        let end = "# Dev Island Hermes end \(marker)"
        var result: [ManagedBlock] = []
        var open: (start: Int, scope: String)?
        for (index, range) in lines.enumerated() {
            let line = String(decoding: data[range], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix(begin) {
                guard open == nil else { throw EditError.unrecognizedManagedBlock(url) }
                open = (index, String(line.dropFirst(begin.count)))
            } else if line == end {
                guard let current = open else { throw EditError.unrecognizedManagedBlock(url) }
                let scope = current.scope
                guard scope == "root" || scope == "root-newline" || scope.hasPrefix("event:") || scope.hasPrefix("item:") else {
                    throw EditError.unrecognizedManagedBlock(url)
                }
                let body = Data(data[lines[current.start].upperBound..<range.lowerBound])
                var wrapped = Data()
                if scope.hasPrefix("item:") {
                    wrapped.append(Data("hooks:\n  \(scope.dropFirst(5)):\n".utf8))
                } else if scope.hasPrefix("event:") { wrapped.append(Data("hooks:\n".utf8)) }
                wrapped.append(body)
                let node = try parse(wrapped, at: url)
                let definitions = try managedDefinitions(node, marker: marker, at: url)
                guard !definitions.isEmpty,
                      (scope.hasPrefix("root") || (definitions.count == 1 && definitions[0].event == String(scope.dropFirst(scope.hasPrefix("item:") ? 5 : 6)))),
                      definitions.allSatisfy(validOwnedDefinition) else { throw EditError.unrecognizedManagedBlock(url) }
                let generated = block(scope: scope, definitions: definitions, marker: marker)
                var fullRange = lines[current.start].lowerBound..<range.upperBound
                guard data[fullRange] == generated else { throw EditError.unrecognizedManagedBlock(url) }
                if scope == "root-newline" {
                    guard fullRange.lowerBound > 0, data[fullRange.lowerBound - 1] == 0x0A else {
                        throw EditError.unrecognizedManagedBlock(url)
                    }
                    fullRange = (fullRange.lowerBound - 1)..<fullRange.upperBound
                }
                result.append(ManagedBlock(range: fullRange, definitions: definitions))
                open = nil
            } else if line.contains("# Dev Island Hermes ") && line.contains(marker) {
                throw EditError.unrecognizedManagedBlock(url)
            }
        }
        guard open == nil else { throw EditError.unrecognizedManagedBlock(url) }
        return result
    }

    private static func validOwnedDefinition(_ definition: YamlHookDefinition) -> Bool {
        guard LocalAgentDescriptor.hermes.hookEvents.contains(definition.event), definition.timeout == 5,
              let portText = definition.command.components(separatedBy: " --port ").last?.components(separatedBy: " ").first,
              let port = Int(portText),
              (1...65_535).contains(port) else { return false }
        return definition.command == LocalAgentDescriptor.hermesHookCommand(event: definition.event, port: port)
    }

    private static func lineRanges(_ data: Data) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        for index in data.indices where data[index] == 0x0A {
            result.append(start..<(index + 1))
            start = index + 1
        }
        if start < data.count { result.append(start..<data.count) }
        return result
    }
}
