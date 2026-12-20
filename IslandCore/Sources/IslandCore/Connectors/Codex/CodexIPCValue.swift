import Foundation

/// Lossless JSON request IDs matter: the native API distinguishes 12 from "12".
public enum CodexIPCValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([CodexIPCValue])
    case object([String: CodexIPCValue])

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let result = try? value.decode(Bool.self) { self = .bool(result) }
        else if let result = try? value.decode(Int64.self) { self = .integer(result) }
        else if let result = try? value.decode(Double.self) { self = .number(result) }
        else if let result = try? value.decode(String.self) { self = .string(result) }
        else if let result = try? value.decode([CodexIPCValue].self) { self = .array(result) }
        else { self = .object(try value.decode([String: CodexIPCValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let result): try value.encode(result)
        case .integer(let result): try value.encode(result)
        case .number(let result): try value.encode(result)
        case .string(let result): try value.encode(result)
        case .array(let result): try value.encode(result)
        case .object(let result): try value.encode(result)
        }
    }

    public subscript(_ key: String) -> CodexIPCValue? { objectValue?[key] }
    public var objectValue: [String: CodexIPCValue]? {
        if case .object(let value) = self { return value }; return nil
    }
    public var arrayValue: [CodexIPCValue]? {
        if case .array(let value) = self { return value }; return nil
    }
    public var stringValue: String? {
        if case .string(let value) = self { return value }; return nil
    }
    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }; return nil
    }
    public var integerValue: Int64? {
        if case .integer(let value) = self { return value }; return nil
    }
}
