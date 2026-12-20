import Foundation
import Observation

/// Explicit notification diagnostics, independent of provider quota data and
/// real alert deduplication. An accepted request is not proof of a visible banner.
@MainActor
@Observable
final class UsageNotificationTestController {
    enum Authorization: Sendable {
        case allowed
        case notDetermined
        case denied
    }

    enum State: Equatable {
        case idle
        case checkingPermission
        case sending
        case needsPermission
        case needsSettings
        case accepted
        case opened
        case failed
        case unavailable
    }

    @MainActor
    struct Dependencies {
        var isAvailable: @MainActor () -> Bool
        var authorization: @MainActor () async throws -> Authorization
        var post: @MainActor (String) async throws -> Void
        var remove: @MainActor ([String]) -> Void
    }

    nonisolated static let identifierPrefix = "usage-test-"
    private(set) var state: State = .idle
    private(set) var isInFlight = false

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var currentIdentifier: String?

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    /// Repeated clicks coalesce until the previous operation really finishes,
    /// even if an authorization/daemon callback ignores cancellation. No quota
    /// observation, preference change or permission request is performed here.
    func send() async {
        guard !isInFlight else { return }
        guard dependencies.isAvailable(), !Task.isCancelled else {
            invalidate()
            state = .unavailable
            return
        }

        clearCurrentIdentifier()
        generation = UUID()
        let token = generation
        let identifier = Self.identifierPrefix + UUID().uuidString
        currentIdentifier = identifier
        isInFlight = true
        state = .checkingPermission
        defer { isInFlight = false }

        do {
            let authorization = try await dependencies.authorization()
            guard mayContinue(token: token, identifier: identifier) else {
                discardLateResult(token: token, identifier: identifier)
                return
            }
            switch authorization {
            case .notDetermined:
                state = .needsPermission
                return
            case .denied:
                state = .needsSettings
                return
            case .allowed:
                break
            }

            state = .sending
            try await dependencies.post(identifier)
            guard mayContinue(token: token, identifier: identifier) else {
                discardLateResult(token: token, identifier: identifier)
                return
            }
            // A foreground banner can be clicked before add's completion is
            // delivered. Never downgrade that genuine click to merely accepted.
            if state == .opened {
                dependencies.remove([identifier])
            } else {
                state = .accepted
            }
        } catch {
            guard mayContinue(token: token, identifier: identifier) else {
                discardLateResult(token: token, identifier: identifier)
                return
            }
            // A real click is stronger evidence than a late daemon error.
            // Retire the exact attempt without erasing that observed receipt.
            let wasOpened = state == .opened
            clearCurrentIdentifier()
            if !wasOpened { state = .failed }
        }
    }

    /// Called for sleep, termination and explicit lifecycle withdrawal. A late
    /// completion can only remove its own unique ID and cannot restore state.
    func invalidate() {
        generation = UUID()
        clearCurrentIdentifier()
        state = .idle
    }

    /// The owner's existing preference-cleanup callback can use this without
    /// making a manual test depend on the separate automatic-alert switch.
    func invalidateIfUnavailable() {
        if !dependencies.isAvailable() { invalidate() }
    }

    func isCurrent(identifier: String) -> Bool {
        currentIdentifier == identifier
    }

    /// The foreground delegate calls this immediately before presentation.
    func permitsPresentation(identifier: String) -> Bool {
        isCurrent(identifier: identifier) && dependencies.isAvailable()
            && (state == .sending || state == .accepted)
    }

    /// This is a receipt for the current explicit test only. The app's click
    /// router may still open Usage for a tagged older notification after launch.
    @discardableResult
    func recordOpened(identifier: String) -> Bool {
        guard permitsPresentation(identifier: identifier) else { return false }
        state = .opened
        dependencies.remove([identifier])
        return true
    }

    private func mayContinue(token: UUID, identifier: String) -> Bool {
        token == generation && isCurrent(identifier: identifier)
            && dependencies.isAvailable() && !Task.isCancelled
    }

    private func discardLateResult(token: UUID, identifier: String) {
        dependencies.remove([identifier])
        guard token == generation, isCurrent(identifier: identifier) else { return }
        currentIdentifier = nil
        state = dependencies.isAvailable() ? .idle : .unavailable
    }

    private func clearCurrentIdentifier() {
        guard let identifier = currentIdentifier else { return }
        currentIdentifier = nil
        dependencies.remove([identifier])
    }
}
