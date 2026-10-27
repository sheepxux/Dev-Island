import Foundation

/// Optional process provenance supplied by a reviewed observer. This is
/// transient correlation metadata, never a native permission or stored task.
public struct LocalAgentRuntimeOrigin: Hashable, Sendable, Decodable {
    public enum Surface: String, Sendable, Decodable { case desktop }

    public let surface: Surface
    public let pid: Int32
    public let processStartMicroseconds: UInt64

    public init(surface: Surface = .desktop, pid: Int32, processStartMicroseconds: UInt64) {
        self.surface = surface
        self.pid = pid
        self.processStartMicroseconds = processStartMicroseconds
    }

    public func matches(_ backend: HermesRuntimeBackendIdentity) -> Bool {
        guard pid > 0, pid == backend.pid, processStartMicroseconds > 0,
              backend.processStartMicroseconds > 0 else { return false }
        let lower = min(processStartMicroseconds, backend.processStartMicroseconds)
        let upper = max(processStartMicroseconds, backend.processStartMicroseconds)
        return upper - lower < 1_000
    }

    private enum CodingKeys: String, CodingKey { case surface, pid, processStartTime }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let surface = try values.decode(Surface.self, forKey: .surface)
        let pid = try values.decode(Int32.self, forKey: .pid)
        let start = try values.decode(Double.self, forKey: .processStartTime)
        guard pid > 0, let microseconds = Self.microseconds(start) else {
            throw DecodingError.dataCorruptedError(forKey: .processStartTime, in: values,
                                                   debugDescription: "Invalid process identity")
        }
        self.init(surface: surface, pid: pid, processStartMicroseconds: microseconds)
    }

    static func microseconds(_ seconds: Double) -> UInt64? {
        // Bound before conversion; timestamps far beyond the supported
        // calendar are not process identities and must not trap UInt64().
        guard seconds.isFinite, seconds > 0, seconds < 253_402_300_800 else { return nil }
        let value = (seconds * 1_000_000).rounded()
        guard value >= 1 else { return nil }
        return UInt64(value)
    }
}
