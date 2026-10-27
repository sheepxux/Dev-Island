import Foundation

/// What the local handoff attempt established. Neither a Launch Services
/// acceptance nor app activation proves that the target session was reached.
public enum TaskNavigationResult: Equatable, Sendable {
    case handoffRequested
    case fallbackOpened
    case unavailable
    /// The requesting presentation or a newer navigation retired this attempt.
    /// No recovery alert or another destination should follow it.
    case cancelled
}

/// Shared by the main-actor navigation owner and its bounded process worker.
/// Carries no task, path or vendor state. Cancellation cannot be reversed.
final class TaskNavigationCancellation: @unchecked Sendable {
    let id = UUID()
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// An inert seam for routing-result tests. Production construction always
/// resolves the existing reviewed destination and host policies.
@MainActor
struct TaskNavigationDependencies {
    var sessionDeepLink: (AgentTask) -> URL?
    var activateHost: (AgentTask) -> Bool
    var activateHostAwaitingHandoff: @MainActor (AgentTask, TaskNavigationCancellation) async -> Bool

    init(
        sessionDeepLink: @escaping (AgentTask) -> URL?,
        activateHost: @escaping (AgentTask) -> Bool,
        activateHostAwaitingHandoff: (@MainActor (AgentTask, TaskNavigationCancellation) async -> Bool)? = nil
    ) {
        self.sessionDeepLink = sessionDeepLink
        self.activateHost = activateHost
        self.activateHostAwaitingHandoff = activateHostAwaitingHandoff ?? { task, cancellation in
            guard !cancellation.isCancelled, !Task.isCancelled else { return false }
            return activateHost(task)
        }
    }

    static let live = Self(
        sessionDeepLink: { task in
            guard let host = SourceAppResolver.resolvedHostBundleIdentifier(for: task) else { return nil }
            return SessionDeepLinkPolicy.deepLink(for: task, hostBundleIdentifier: host)
        },
        activateHost: { SourceAppResolver.activateApp(for: $0) },
        activateHostAwaitingHandoff: {
            await SourceAppResolver.activateAppAwaitingHandoff(for: $0, cancellation: $1)
        }
    )

    static let inert = Self(sessionDeepLink: { _ in nil }, activateHost: { _ in false })
}
