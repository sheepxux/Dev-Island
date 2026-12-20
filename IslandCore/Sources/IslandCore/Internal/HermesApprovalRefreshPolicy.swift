import Foundation

/// Hermes may deliver pre_approval_request before registering its native
/// Waiting item. Only that event gets bounded follow-up reads, never a poller.
@MainActor
enum HermesApprovalRefreshPolicy {
    static func containsNewRequest(for sessionID: String, excluding knownIDs: Set<String>,
                                   entries: [HermesNativeApprovalEntry]) -> Bool {
        entries.contains {
            $0.taskIdentity.id == sessionID && !knownIDs.contains($0.id)
                && ($0.state == .pending || $0.state == .sending)
        }
    }

    static func run(
        afterWaitingHook: Bool,
        refresh: () async -> Void,
        canContinue: () -> Bool,
        needsFollowup: () -> Bool,
        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        guard !Task.isCancelled, canContinue() else { return }
        await refresh()
        guard afterWaitingHook else { return }
        for delay in [Duration.milliseconds(150), .milliseconds(500)] {
            guard !Task.isCancelled, canContinue(), needsFollowup() else { return }
            do { try await wait(delay) } catch { return }
            guard !Task.isCancelled, canContinue(), needsFollowup() else { return }
            await refresh()
        }
    }
}
