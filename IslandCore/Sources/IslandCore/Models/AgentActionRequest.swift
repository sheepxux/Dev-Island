import Foundation

/// Unicode-safe display bound. `String.prefix(_:)` counts grapheme clusters;
/// one hostile cluster can contain hundreds of thousands of combining scalars.
/// Enforce both the product's visible-character budget and a real UTF-8 byte
/// budget before text is retained in the pending action queue.
enum AgentActionTextPolicy {
    static func bounded(
        _ value: String,
        maximumCharacters: Int,
        maximumUTF8Bytes: Int
    ) -> String {
        var result = ""
        result.reserveCapacity(min(maximumUTF8Bytes, value.utf8.count))
        var characterCount = 0
        var byteCount = 0

        for character in value {
            guard characterCount < maximumCharacters else { break }
            let fragment = String(character)
            let fragmentBytes = fragment.utf8.count
            guard byteCount + fragmentBytes <= maximumUTF8Bytes else { break }
            result.append(character)
            characterCount += 1
            byteCount += fragmentBytes
        }
        return result
    }

    static func boundedNonempty(
        _ value: String,
        maximumCharacters: Int,
        maximumUTF8Bytes: Int
    ) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let result = bounded(
            trimmed,
            maximumCharacters: maximumCharacters,
            maximumUTF8Bytes: maximumUTF8Bytes
        )
        return result.isEmpty ? nil : result
    }
}

/// One user decision that an agent is synchronously waiting to receive.
public struct AgentActionRequest: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case permission
        case question
        case planReview
    }

    public static let defaultTimeout: TimeInterval = 90
    public static let maximumTimeout: TimeInterval = 120
    public static let maximumTitleCharacters = 256
    public static let maximumTitleBytes = 1_024
    public static let maximumMessageCharacters = 1_024
    public static let maximumMessageBytes = 4_096
    /// What a card can show in full. A request whose text is longer is not
    /// offered on the island at all (see `PermissionRequestHookCodec`): the
    /// user must never allow a command whose end they were not shown.
    public static let maximumDetailCharacters = 16_384
    public static let maximumDetailBytes = 65_536
    public static let maximumDetailLines = 400
    public static let maximumQuestions = 4

    public let id: UUID
    public let source: String
    public let sessionId: String
    public let kind: Kind
    public let title: String
    public let message: String
    public let detail: String?
    /// What a file-editing tool would change, when the request is one. The
    /// card shows this instead of the raw tool input kept in `detail`.
    public let fileChange: AgentFileChange?
    /// An allow rule the Agent itself suggested for this request, which the
    /// user may accept instead of allowing once. See `AgentPermissionRule`.
    public let suggestedAllowRule: AgentPermissionRule?
    /// Structured choices for `.question` requests. Permission requests keep
    /// this empty so existing consumers do not need a parallel model.
    public let questions: [AgentQuestion]
    /// Full Markdown and the exact injected `ExitPlanMode` input that must be
    /// echoed back to Claude Code when the user approves the plan.
    public let planReview: AgentPlanReview?
    public let createdAt: Date
    public private(set) var expiresAt: Date

    public init(
        id: UUID = UUID(),
        source: String,
        sessionId: String,
        kind: Kind,
        title: String,
        message: String,
        detail: String? = nil,
        fileChange: AgentFileChange? = nil,
        suggestedAllowRule: AgentPermissionRule? = nil,
        questions: [AgentQuestion] = [],
        planReview: AgentPlanReview? = nil,
        createdAt: Date = .now,
        timeout: TimeInterval = Self.defaultTimeout
    ) {
        self.id = id
        self.source = source
        self.sessionId = sessionId
        self.kind = kind
        self.title = AgentActionTextPolicy.bounded(
            title,
            maximumCharacters: Self.maximumTitleCharacters,
            maximumUTF8Bytes: Self.maximumTitleBytes
        )
        self.message = AgentActionTextPolicy.bounded(
            message,
            maximumCharacters: Self.maximumMessageCharacters,
            maximumUTF8Bytes: Self.maximumMessageBytes
        )
        self.detail = detail.map {
            AgentActionTextPolicy.bounded(
                $0,
                maximumCharacters: Self.maximumDetailCharacters,
                maximumUTF8Bytes: Self.maximumDetailBytes
            )
        }
        self.fileChange = fileChange
        self.suggestedAllowRule = kind == .permission ? suggestedAllowRule : nil
        self.questions = Array(questions.prefix(Self.maximumQuestions))
        self.planReview = planReview
        let safeCreatedAt = createdAt.timeIntervalSinceReferenceDate.isFinite
            ? createdAt
            : .now
        let safeTimeout = timeout.isFinite
            ? min(max(1, timeout), Self.maximumTimeout)
            : Self.defaultTimeout
        self.createdAt = safeCreatedAt
        self.expiresAt = safeCreatedAt.addingTimeInterval(safeTimeout)
    }

    /// The same request with no more than `seconds` left from its arrival.
    /// A launcher asking again after Dev Island restarted has less time
    /// than a fresh request, and the island must give up first.
    public func limited(toSeconds seconds: TimeInterval) -> AgentActionRequest {
        guard seconds.isFinite else { return self }
        var limited = self
        limited.expiresAt = min(expiresAt, createdAt.addingTimeInterval(max(1, seconds)))
        return limited
    }

    /// Whether a card would show all of `detail`.
    static func showsInFull(_ detail: String) -> Bool {
        detail.utf8.count <= maximumDetailBytes
            && detail.count <= maximumDetailCharacters
            && detail.lazy.filter(\.isNewline).count < maximumDetailLines
    }

    public var taskIdentity: TaskIdentity {
        TaskIdentity(source: source, id: sessionId)
    }
}

/// A bounded Claude Code plan-review document. `originalInputJSON` preserves
/// the complete vendor-injected `tool_input` object so approval can echo it
/// back without dropping fields that a future Claude Code version adds.
public struct AgentPlanReview: Hashable, Sendable {
    public static let maximumMarkdownCharacters = 65_536
    public static let maximumMarkdownBytes = 262_144
    public static let maximumInputBytes = 262_144

    public let markdown: String
    public let originalInputJSON: Data

    public init?(markdown: String, originalInputJSON: Data) {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              markdown.count <= Self.maximumMarkdownCharacters,
              markdown.utf8.count <= Self.maximumMarkdownBytes,
              !originalInputJSON.isEmpty,
              originalInputJSON.count <= Self.maximumInputBytes else {
            return nil
        }
        self.markdown = markdown
        self.originalInputJSON = originalInputJSON
    }
}

/// One documented AskUserQuestion prompt. Question text is the vendor's wire
/// key for the eventual answers object, so decoders reject duplicates before
/// constructing an action request.
public struct AgentQuestion: Identifiable, Hashable, Sendable {
    public static let maximumQuestionCharacters = 512
    public static let maximumQuestionBytes = 2_048
    public static let maximumHeaderCharacters = 64
    public static let maximumHeaderBytes = 256
    public static let maximumOptions = 8

    public let question: String
    public let header: String
    public let options: [AgentQuestionOption]
    public let allowsMultipleSelection: Bool

    public init(
        question: String,
        header: String,
        options: [AgentQuestionOption],
        allowsMultipleSelection: Bool = false
    ) {
        self.question = AgentActionTextPolicy.bounded(
            question,
            maximumCharacters: Self.maximumQuestionCharacters,
            maximumUTF8Bytes: Self.maximumQuestionBytes
        )
        self.header = AgentActionTextPolicy.bounded(
            header,
            maximumCharacters: Self.maximumHeaderCharacters,
            maximumUTF8Bytes: Self.maximumHeaderBytes
        )
        self.options = Array(options.prefix(Self.maximumOptions))
        self.allowsMultipleSelection = allowsMultipleSelection
    }

    public var id: String { question }
}

public struct AgentQuestionOption: Identifiable, Hashable, Sendable {
    public static let maximumLabelCharacters = 128
    public static let maximumLabelBytes = 512
    public static let maximumDescriptionCharacters = 512
    public static let maximumDescriptionBytes = 2_048

    public let label: String
    public let description: String?

    public init(label: String, description: String? = nil) {
        self.label = AgentActionTextPolicy.bounded(
            label,
            maximumCharacters: Self.maximumLabelCharacters,
            maximumUTF8Bytes: Self.maximumLabelBytes
        )
        self.description = description.map {
            AgentActionTextPolicy.bounded(
                $0,
                maximumCharacters: Self.maximumDescriptionCharacters,
                maximumUTF8Bytes: Self.maximumDescriptionBytes
            )
        }
    }

    public var id: String { label }
}

/// One answer is either selected labels or the user's own text. The two
/// initializers keep those modes exclusive without treating text as a label.
public struct AgentQuestionAnswer: Hashable, Sendable {
    public static let maximumFreeTextCharacters = 4_096
    public static let maximumFreeTextBytes = 16_384

    public let question: String
    public let selectedLabels: [String]
    public let freeText: String?

    public init(question: String, selectedLabels: [String]) {
        self.question = question
        self.selectedLabels = selectedLabels
        self.freeText = nil
    }

    public init(question: String, freeText: String) {
        self.question = question
        self.selectedLabels = []
        self.freeText = freeText
    }

    /// Shared by the pending-request boundary and the Hook encoder. Free text
    /// is never trimmed, split on commas or silently truncated before sending.
    public func canonicalized(for question: AgentQuestion) -> AgentQuestionAnswer? {
        guard self.question == question.question else { return nil }
        if let freeText {
            guard freeText.utf8.count <= Self.maximumFreeTextBytes,
                  freeText.count <= Self.maximumFreeTextCharacters,
                  !freeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return self
        }

        let selected = Set(selectedLabels)
        guard !selected.isEmpty,
              selected.count == selectedLabels.count,
              question.allowsMultipleSelection || selected.count == 1,
              selected.isSubset(of: Set(question.options.map(\.label))) else {
            return nil
        }
        return AgentQuestionAnswer(
            question: question.question,
            selectedLabels: question.options.map(\.label).filter(selected.contains)
        )
    }

    public var wireValue: String { freeText ?? selectedLabels.joined(separator: ", ") }
}

public struct AgentQuestionSubmission: Hashable, Sendable {
    public let questions: [AgentQuestion]
    public let answers: [AgentQuestionAnswer]

    public init(questions: [AgentQuestion], answers: [AgentQuestionAnswer]) {
        self.questions = questions
        self.answers = answers
    }
}

public enum AgentActionDecision: String, Hashable, Sendable {
    case allow
    case deny
}

/// What the user wrote when turning a request down, for the Agent to read
/// so it can try another way. It is sent once with that one decision and is
/// never stored, logged or shown anywhere else.
public struct AgentDenialReason: Hashable, Sendable {
    public static let maximumCharacters = 1_000
    public static let maximumUTF8Bytes = 4_000

    public let text: String

    /// `nil` for a reason that is empty once outer whitespace is removed,
    /// longer than the limits (refused, never cut short), or that carries a
    /// control code other than a line break or tab. Format characters are
    /// ordinary text here: emoji sequences and several scripts are written
    /// with them. What the user cannot see must not travel as their words,
    /// though, so a reason needs a visible character and may not carry tag
    /// characters outside a flag.
    public init?(_ raw: String) {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              // Something must be there to read: a draft of only zero-width,
              // joiner or direction characters is as empty as one of spaces.
              text.unicodeScalars.contains(where: {
                  !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint
              }),
              text.count <= Self.maximumCharacters,
              text.utf8.count <= Self.maximumUTF8Bytes,
              text.unicodeScalars.allSatisfy({ scalar in
                  scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control
              }),
              // Tag characters are invisible and can spell text of their
              // own. They belong only in a flag sequence, after its flag.
              text.allSatisfy({ character in
                  let scalars = character.unicodeScalars
                  return scalars.first?.value == 0x1F3F4
                      || !scalars.contains { (0xE0000...0xE007F).contains($0.value) }
              }) else { return nil }
        self.text = text
    }
}

/// Vendor-neutral result returned by the island. Permission decisions and
/// structured answers intentionally cannot be confused at compile time.
public enum AgentActionResponse: Hashable, Sendable {
    case permission(AgentActionDecision)
    /// Allow, and accept the request's own `suggestedAllowRule`.
    case permissionAllowingRule(AgentPermissionRule)
    /// Deny, telling the Agent why.
    case permissionDeniedWithReason(AgentDenialReason)
    case question(AgentQuestionSubmission)
    case planReview(AgentActionDecision, AgentPlanReview)
    /// Reject the plan, telling Claude Code what to change.
    case planRejectedWithReason(AgentPlanReview, AgentDenialReason)
}
