import IslandCore

struct SettingsAgentRouteRequest: Equatable, Hashable {
    let source: String
    let id: UInt64

    var rowID: String { "settings-agent-\(source)" }
}

/// A navigation request survives initial diagnostics, then is consumed after
/// one reveal. Later connection refreshes cannot take over the user's scroll.
struct SettingsAgentRouteState: Equatable {
    private(set) var pending: SettingsAgentRouteRequest?
    private(set) var ready: SettingsAgentRouteRequest?
    private var lastRequestID: UInt64 = 0

    @discardableResult
    mutating func begin(source: String?, id: UInt64) -> Bool {
        guard id > lastRequestID, let source,
              LocalAgentRegistry.descriptor(for: source) != nil else { return false }
        lastRequestID = id
        pending = .init(source: source, id: id)
        ready = nil
        return true
    }

    mutating func markReady(_ request: SettingsAgentRouteRequest) {
        guard pending == request else { return }
        ready = request
    }

    mutating func complete(_ request: SettingsAgentRouteRequest) {
        guard pending == request, ready == request else { return }
        pending = nil
        ready = nil
    }

    /// A new inspection may regroup the target before its queued scroll runs.
    /// Keep the destination, but wait for the new layout to become ready.
    mutating func deferReveal() {
        ready = nil
    }

    mutating func cancel() {
        pending = nil
        ready = nil
    }
}
