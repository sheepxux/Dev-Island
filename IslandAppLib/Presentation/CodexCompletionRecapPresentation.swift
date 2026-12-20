import Foundation
import IslandCore

struct CodexCompletionRecapIdentity: Hashable {
    let taskIdentity: TaskIdentity
    let turnID: String
    let completedAt: Date

    init(_ recap: CodexCompletionRecap) {
        taskIdentity = recap.taskIdentity
        turnID = recap.turnID
        completedAt = recap.completedAt
    }
}

enum CodexCompletionRecapPresentation {
    static func preview(_ recap: CodexCompletionRecap) -> String {
        // Bounded literal text, not a second Markdown parser on the main
        // actor. SwiftUI's verbatim Text never turns URL-looking text into links.
        let prefix = recap.markdown.prefix(320)
        return prefix.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("```") }
            .prefix(2)
            .map { line in
                String(line).trimmingCharacters(in: CharacterSet(charactersIn: "#* \t"))
            }
            .joined(separator: " ")
    }

    static func identity(task: AgentTask, recap: CodexCompletionRecap?, now: Date) -> CodexCompletionRecapIdentity? {
        guard let recap, task.source == "codex", task.parentIdentity == nil,
              task.status == .completed, task.identity == recap.taskIdentity,
              task.updatedAt <= recap.completedAt,
              now >= recap.completedAt, now < recap.expiresAt else { return nil }
        return CodexCompletionRecapIdentity(recap)
    }

    /// Text-only rendering: every inline link attribute is removed, including
    /// custom schemes and local file URLs. PlanMarkdownView never loads images.
    static func removingLinks(from document: PlanMarkdownDocument) -> PlanMarkdownDocument {
        func plainLinks(_ text: AttributedString) -> AttributedString {
            var result = text
            result.link = nil
            return result
        }
        return PlanMarkdownDocument(blocks: document.blocks.map { block in
            switch block {
            case .heading(let level, let text): return .heading(level: level, text: plainLinks(text))
            case .paragraph(let text): return .paragraph(plainLinks(text))
            case .unorderedListItem(let text): return .unorderedListItem(plainLinks(text))
            case .orderedListItem(let marker, let text): return .orderedListItem(marker: marker, text: plainLinks(text))
            case .code: return block
            }
        }, isComplete: document.isComplete)
    }

    static func render(_ markdown: String) async -> PlanMarkdownDocument {
        await PlanMarkdownRenderingExecutor.run(priority: .userInitiated) {
            removingLinks(from: PlanMarkdownDocument.render(markdown))
        }
    }

    static func isVisible(_ frame: CGRect, in viewport: CGSize) -> Bool {
        let overlap = frame.intersection(CGRect(origin: .zero, size: viewport))
        return !overlap.isNull && overlap.width > 0 && overlap.height > 0
    }
}

/// Expansion and rendered text belong to one exact completion. New turns,
/// collapse and hiding invalidate in-flight delivery and release the document.
struct CodexCompletionRecapRenderingState: Equatable {
    private(set) var identity: CodexCompletionRecapIdentity?
    private(set) var isExpanded = false
    private(set) var operationID: UUID?
    private(set) var document: PlanMarkdownDocument?

    mutating func reconcile(_ identity: CodexCompletionRecapIdentity?) {
        guard self.identity != identity else { return }
        invalidate()
        self.identity = identity
    }

    mutating func toggle(_ identity: CodexCompletionRecapIdentity) {
        reconcile(identity)
        isExpanded.toggle()
        operationID = nil
        document = nil
    }

    mutating func begin(_ identity: CodexCompletionRecapIdentity) -> UUID? {
        guard self.identity == identity, isExpanded, document == nil else { return nil }
        let operation = UUID()
        operationID = operation
        return operation
    }

    @discardableResult
    mutating func accept(_ document: PlanMarkdownDocument, identity: CodexCompletionRecapIdentity,
                         operationID: UUID) -> Bool {
        guard self.identity == identity, isExpanded, self.operationID == operationID else { return false }
        self.document = CodexCompletionRecapPresentation.removingLinks(from: document)
        self.operationID = nil
        return true
    }

    mutating func invalidate() {
        identity = nil
        isExpanded = false
        operationID = nil
        document = nil
    }
}
