import Foundation
import IslandCore

/// An app launch may finish after the user has navigated to another question.
/// Only the presentation that requested it may close or show its error.
struct NativeAppHandoffState {
    enum PresentationOutcome: Equatable {
        case ignore, handOff, showFailure
    }
    struct Request: Equatable {
        let id: UUID
        let generation: UUID
    }
    private var generation = UUID()
    private var pending: Request?
    private var operation: (request: Request, task: Task<Void, Never>)?

    mutating func begin() -> Request? {
        guard pending == nil else { return nil }
        let request = Request(id: UUID(), generation: generation)
        pending = request
        return request
    }

    /// A different presentation can navigate immediately, even if the old
    /// app launch is still awaiting Launch Services. Its caller releases the
    /// returned request's collapse hold at the same time.
    @discardableResult
    mutating func invalidatePresentation() -> Request? {
        let invalidated = pending
        operation?.task.cancel()
        operation = nil
        pending = nil
        generation = UUID()
        return invalidated
    }

    func isCurrent(_ request: Request) -> Bool {
        pending == request && request.generation == generation
    }

    /// Attach before yielding the main actor. Invalidation cancels the caller
    /// as well as retiring its presentation, reaching the Core process token.
    mutating func attach(_ task: Task<Void, Never>, to request: Request) {
        guard isCurrent(request), operation == nil else { task.cancel(); return }
        operation = (request, task)
    }

    mutating func finish(_ request: Request) -> Bool {
        guard pending == request else { return false }
        pending = nil
        operation = nil
        return request.generation == generation
    }

    mutating func finish(_ request: Request, result: TaskNavigationResult) -> PresentationOutcome {
        guard finish(request) else { return .ignore }
        switch result {
        case .handoffRequested, .fallbackOpened: return .handOff
        case .unavailable: return .showFailure
        case .cancelled: return .ignore
        }
    }
}
