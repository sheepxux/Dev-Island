import Foundation

/// The only transient wire representation is a fixed 32-byte digest. Invalid
/// values retain no peer text and do not invalidate compatible lifecycle data.
struct OpenClawPluginBuildLabel: Decodable, Equatable, Sendable {
    let digest: [UInt8]?

    init(_ raw: String) {
        let bytes = Array(raw.utf8.prefix(65))
        guard bytes.count == 64,
              bytes.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            digest = nil
            return
        }
        func nibble(_ byte: UInt8) -> UInt8 { byte <= 57 ? byte - 48 : byte - 87 }
        digest = stride(from: 0, to: 64, by: 2).map { nibble(bytes[$0]) * 16 + nibble(bytes[$0 + 1]) }
    }

    init(from decoder: any Decoder) throws {
        self.init((try? decoder.singleValueContainer().decode(String.self)) ?? "")
    }
}

/// This bounded category reaches delivery. The digest never enters a task,
/// history, preference, log, or stored receipt.
enum OpenClawPluginBuildStatus: Equatable, Sendable {
    case unversioned
    case current
    case other
}
