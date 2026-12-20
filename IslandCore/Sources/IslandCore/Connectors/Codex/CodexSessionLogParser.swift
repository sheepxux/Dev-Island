import Foundation
import CoreFoundation

/// A read-only observation, never an approval request. The timestamp belongs
/// to the recorded event, so replaying a file cannot make old work look live.
struct CodexSessionObservation: Equatable, Sendable {
    /// Mutable only so a shown step can be dropped in place.
    var task: AgentTask
    let turnID: String?
    var completionRecap: CodexCompletionRecap? = nil
    var taskChecklist: CodexTaskChecklist? = nil
    /// The model and effort of the latest turn's context.
    var model: AgentModelLabel? = nil
    /// How fast the current turn's replies were written, once measured.
    var outputSpeed: AgentOutputSpeed? = nil
    /// Codex's desktop app started this session (its first record says so):
    /// it lives in that app, so it ends when the app quits.
    var isDesktopApp: Bool = false
    /// A question Codex asked the user in this session and that has not been
    /// answered yet (`request_user_input_async`). The monitor shows the
    /// session as waiting while it is fresh; it never becomes a request the
    /// island could answer.
    var asyncQuestion: CodexAsyncQuestion? = nil
}

/// A question Codex asked without stopping its turn. Codex Desktop shows it
/// in its own window; since 26.1120 the session log is the only place Dev
/// Island learns of it. It is answered in Codex, never from the island.
struct CodexAsyncQuestion: Equatable, Sendable {
    /// Answers name the question by this id.
    let callID: String
    /// The first question's title, bounded; nil when it has none.
    let title: String?
    /// When Codex asked, by the log's own clock.
    let askedAt: Date
    /// The turn it was asked in.
    let turnID: String?

    /// A question nobody answered is shown this long.
    static let retention: TimeInterval = 30 * 60
    static let toolName = "request_user_input_async"
    static let replyTag = "send_user_message_question_reply"

    /// Bounded like a session title; the first line only.
    static func title(fromArguments raw: Any?) -> String? {
        guard let raw = raw as? String, raw.utf8.count <= 16 * 1_024,
              let arguments = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let questions = arguments["questions"] as? [[String: Any]],
              let text = questions.first?["title"] as? String,
              let line = text.split(whereSeparator: \.isNewline).first else { return nil }
        let safe = String(String.UnicodeScalarView(line.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }))
        return AgentActionTextPolicy.boundedNonempty(safe, maximumCharacters: 120, maximumUTF8Bytes: 512)
    }

    /// The call ids a reply answers. Codex sends replies as a user message
    /// holding `<send_user_message_question_reply>[{"questionItemId": …}]`,
    /// where each id is the JSON text `["request_user_input_async", callID,
    /// index]`. Anything else answers nothing.
    static func answeredCallIDs(inUserText text: String) -> Set<String> {
        guard text.utf8.count <= 64 * 1_024,
              let open = text.range(of: "<\(replyTag)>"),
              let close = text.range(of: "</\(replyTag)>", range: open.upperBound..<text.endIndex),
              let replies = try? JSONSerialization.jsonObject(
                with: Data(text[open.upperBound..<close.lowerBound].utf8)) as? [[String: Any]]
        else { return [] }
        var ids: Set<String> = []
        for reply in replies.prefix(32) {
            guard let raw = reply["questionItemId"] as? String, raw.utf8.count <= 1_024,
                  let parts = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [Any],
                  parts.count == 3, parts[0] as? String == toolName,
                  let callID = parts[1] as? String, isCallID(callID) else { continue }
            ids.insert(callID)
        }
        return ids
    }

    static func isCallID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "_-.:".unicodeScalars.contains($0) }
    }
}

/// Consumes complete JSONL records into bounded task metadata. A separate,
/// default-off choice can transfer a bounded current root-turn final response;
/// the monitor clears that text after each pass instead of caching its body.
/// The file monitor owns framing, file limits, and stale filtering, and supplies
/// a reference date so future records are rejected before they change state.
struct CodexSessionLogParser {
    static let maximumLineBytes = 256 * 1_024
    static let maximumTitleCharacters = 120
    static let maximumTitleBytes = 512

    private(set) var observation: CodexSessionObservation?
    private(set) var isIgnoredSession = false
    private var sessionID: String?
    private var cwd: String?
    private var sessionCreatedAt: Date?
    private var modelLabel: AgentModelLabel?
    private var speedMeter = AgentOutputSpeedMeter()
    /// This Codex writes a usage record after each reply; its older
    /// `token_count` events then add nothing and are not read for speed.
    private var writesUsageRecords = false
    private var lastOutputTokenTotal: Int?
    private var humanTitle: String?
    /// The first line of the latest prompt the user wrote, for the card's
    /// "You: …" line. In memory only; unlike the title it never reaches
    /// history.
    private var latestPrompt: String?
    private var parentIdentity: TaskIdentity?
    /// The session's first record names the desktop app as its originator.
    private var isDesktopApp = false
    private var subagentTitle: String?
    private var retiredTurnIDs: [String] = []

    private let completionRecapsEnabledSince: Date?
    private var recapTurnID: String?
    private var taskChecklistConfiguration: CodexTaskChecklistConfiguration
    private var checklistTurnID: String?
    private var pendingChecklist: PendingChecklist?
    /// The step the current turn is on (`CodexToolActivity`), and the call a
    /// started step waits on. In memory only; dropped when the turn ends.
    private var toolActivityEnabled: Bool
    private var toolActivity: AgentToolActivity?
    private var toolActivityCallID: String?
    /// The question Codex asked and nobody has answered yet (root sessions).
    private var asyncQuestion: CodexAsyncQuestion?

    private struct PendingChecklist {
        let callID: String
        let turnID: String
        let steps: [CodexTaskChecklist.Step]
        let calledAt: Date
    }

    init(taskChecklistsEnabled: Bool = true, completionRecapsEnabledSince: Date? = nil,
         taskChecklistConfiguration: CodexTaskChecklistConfiguration? = nil,
         toolActivityEnabled: Bool = true) {
        self.taskChecklistConfiguration = taskChecklistConfiguration
            ?? CodexTaskChecklistConfiguration(isEnabled: taskChecklistsEnabled)
        self.completionRecapsEnabledSince = completionRecapsEnabledSince
        self.toolActivityEnabled = toolActivityEnabled
    }

    /// Turning tool activity off drops the step at once; turning it back on
    /// shows the next step the session records.
    mutating func applyToolActivity(enabled: Bool) {
        guard enabled != toolActivityEnabled else { return }
        toolActivityEnabled = enabled
        clearToolActivity()
    }

    private mutating func clearToolActivity() {
        toolActivity = nil
        toolActivityCallID = nil
        observation?.task.currentActivity = nil
    }

    /// The monitor transfers final text once, then drops its own copy.
    mutating func clearCompletionRecap() { observation?.completionRecap = nil }

    /// Display reconfiguration clears bodies, not the explicit current-turn
    /// witness. Source uncertainty still uses invalidateTaskChecklist below.
    mutating func applyTaskChecklistConfiguration(_ configuration: CodexTaskChecklistConfiguration) {
        guard configuration != taskChecklistConfiguration else { return }
        taskChecklistConfiguration = configuration
        observation?.taskChecklist = nil
        pendingChecklist = nil
    }

    /// A skipped or malformed record may have crossed a turn boundary.
    mutating func invalidateTaskChecklist() {
        observation?.taskChecklist = nil
        checklistTurnID = nil
        pendingChecklist = nil
    }

    /// Also release the reader's copy; expiring only the visible store would
    /// leave completed step text in a cached, unchanged file parser.
    mutating func expireTaskChecklist(now: Date) {
        if let current = observation, let checklist = current.taskChecklist,
           !checklist.isCurrent(for: current.task, turnID: current.turnID, now: now) {
            observation?.taskChecklist = nil
        }
        if let pending = pendingChecklist, now.timeIntervalSince(pending.calledAt) >= 30 * 60 {
            pendingChecklist = nil
        }
    }

    var nextTaskChecklistExpiry: Date? {
        var deadlines: [Date] = []
        if let current = observation, current.taskChecklist != nil {
            let retention = current.task.status == .completed ? CodexTaskChecklist.completionRetention : 30 * 60
            deadlines.append(current.task.updatedAt.addingTimeInterval(retention))
        }
        if let pending = pendingChecklist { deadlines.append(pending.calledAt.addingTimeInterval(30 * 60)) }
        return deadlines.min()
    }

    /// The monitor deliberately skipped a span of records to stay within its
    /// read budget. A new turn may have begun in that gap: retain the session
    /// label, but do not apply the previous turn's ordering guard to its tail.
    mutating func resetAfterSkippedRecords() {
        observation = nil
        toolActivity = nil
        toolActivityCallID = nil
        speedMeter.reset()
        lastOutputTokenTotal = nil
        recapTurnID = nil
        checklistTurnID = nil
        pendingChecklist = nil
        // The skipped span may hold the answer: never keep a session orange
        // on a question that may already be answered.
        asyncQuestion = nil
        retiredTurnIDs.removeAll(keepingCapacity: true)
    }

    mutating func consume(line: Data, referenceDate: Date? = nil,
                          allowsTaskChecklistExtraction: Bool = true) {
        guard !isIgnoredSession else { return }
        guard !line.isEmpty, line.count <= Self.maximumLineBytes,
              let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = record["type"] as? String,
              let payload = record["payload"] as? [String: Any] else {
            invalidateTaskChecklist()
            return
        }

        if type == "session_meta" {
            consumeMetadata(payload, timestamp: Self.date(record["timestamp"]))
            return
        }
        guard let sessionID else { return }
        guard let date = Self.date(record["timestamp"]) else {
            if type == "event_msg" { invalidateTaskChecklist() }
            return
        }
        // Reject before mutation: filtering only the resulting snapshot would
        // leave a far-future updatedAt that rejects every subsequent real event.
        if let referenceDate, date.timeIntervalSince(referenceDate) > 5 * 60 { return }
        if let rawThreadID = payload["thread_id"], !(rawThreadID is NSNull) {
            guard let threadID = rawThreadID as? String,
                  LocalAgentEvent.validSessionId(threadID) == threadID else {
                invalidateTaskChecklist()
                return
            }
            if threadID != sessionID { return }
        }
        if let previous = observation, date < previous.task.updatedAt { return }

        if type == "turn_context" {
            // Each turn records the model and effort it runs with. A value
            // that is not a short plain identifier is ignored, not shown.
            if let label = AgentModelLabel(model: payload["model"], effort: payload["effort"]) {
                modelLabel = label
                observation?.model = label
            }
            return
        }

        if type == "token_usage_record" {
            consumeUsageRecord(payload, at: date)
            return
        }

        if type == "response_item" {
            consumeQuestionResponse(payload, at: date)
            timeReply(payload, at: date)
            if allowsTaskChecklistExtraction { consumeChecklistResponse(payload, at: date) }
            if toolActivityEnabled { consumeToolResponse(payload, at: date) }
            return
        }
        guard type == "event_msg" else { return }
        guard let event = payload["type"] as? String else {
            invalidateTaskChecklist()
            return
        }

        let turnID = LocalAgentEvent.validSessionId(payload["turn_id"] as? String)
        // A present but malformed ID must not become an unscoped event.
        if payload["turn_id"] != nil, turnID == nil {
            invalidateTaskChecklist()
            return
        }
        if let turnID, retiredTurnIDs.contains(turnID) { return }

        switch event {
        case "task_started":
            beginTurn(turnID, at: date)
            if observation?.task.status == .running,
               observation?.turnID == turnID, let turnID {
                checklistTurnID = turnID
            }
            if let since = completionRecapsEnabledSince, date >= since,
               observation?.task.status == .running, observation?.turnID == turnID,
               let turnID, parentIdentity == nil {
                recapTurnID = turnID
            }
        case "user_message":
            speedMeter.input(at: date)
            guard parentIdentity == nil else { return }
            consumeUserMessage(payload["message"] as? String, turnID: turnID, at: date)
        case "token_count":
            consumeTokenCount(payload, at: date)
        case "task_complete", "task_completed", "turn_complete":
            // TurnCompleteEvent can carry a terminal error. Retain only its
            // presence, never the error message or its diagnostic details.
            let failed = payload["error"] != nil && !(payload["error"] is NSNull)
            finishTurn(turnID, at: date, status: failed ? .failed : .completed,
                       phase: failed ? CodexSessionPhase.responseFailed : CodexSessionPhase.responseFinished)
            if !failed, let turnID, turnID == recapTurnID, parentIdentity == nil,
               observation?.turnID == turnID, observation?.task.status == .completed,
               observation?.task.updatedAt == date,
               let text = payload["last_agent_message"] as? String,
               let referenceDate, date <= referenceDate,
               referenceDate.timeIntervalSince(date) < CodexCompletionRecap.retention {
                observation?.completionRecap = CodexCompletionRecap(
                    taskIdentity: TaskIdentity(source: "codex", id: sessionID),
                    turnID: turnID, markdown: text, completedAt: date)
            }
            recapTurnID = nil
        case "turn_aborted":
            finishTurn(turnID, at: date, status: .failed, phase: CodexSessionPhase.interrupted)
        case "task_failed", "turn_failed":
            finishTurn(turnID, at: date, status: .failed, phase: CodexSessionPhase.responseFailed)
        case "item_started", "item_completed":
            consumeItem(payload["item"] as? [String: Any], turnID: turnID, at: date)
        default:
            break
        }
    }

    private mutating func consumeMetadata(_ payload: [String: Any], timestamp: Date?) {
        let id = LocalAgentEvent.validSessionId(payload["id"] as? String)
        let alternateID = LocalAgentEvent.validSessionId(payload["session_id"] as? String)
        guard let validID = id ?? alternateID else { return }
        let relationship = Self.relationship(in: payload, childID: id)
        if case .ignored = relationship {
            isIgnoredSession = true
            observation = nil
            pendingChecklist = nil
            return
        }
        let parent: TaskIdentity?
        let childTitle: String?
        switch relationship {
        case .root:
            if let id, let alternateID, id != alternateID { return }
            parent = nil
            childTitle = nil
        case .child(let parentID, let title):
            // Modern session_id identifies the root of a session tree. It is
            // neither this child's id nor necessarily its immediate parent.
            if let rawSessionID = payload["session_id"], !(rawSessionID is NSNull) {
                guard let alternateID, UUID(uuidString: alternateID) != nil else { return }
            }
            parent = TaskIdentity(source: "codex", id: parentID)
            childTitle = title
        case .ignored:
            return
        }
        if let sessionID, sessionID != validID { return }
        if sessionID != nil, parentIdentity != parent {
            // A second header cannot move an already observed task into
            // another family or promote a child back into a main session.
            isIgnoredSession = true
            observation = nil
            pendingChecklist = nil
            return
        }
        sessionID = validID
        parentIdentity = parent
        subagentTitle = subagentTitle ?? childTitle
        // Reuse the hook boundary's absolute-path and control-character checks.
        cwd = LocalAgentEvent(
            sessionId: validID, cwd: payload["cwd"] as? String, action: .ignored
        ).cwd
        sessionCreatedAt = sessionCreatedAt ?? Self.date(payload["timestamp"]) ?? timestamp
        isDesktopApp = payload["originator"] as? String == HostAppExitPolicy.codexDesktopOriginator
    }

    /// A question Codex asked, and the reply that answers it. Only a root
    /// session's own records count: a subagent's rollout repeats its
    /// parent's history.
    private mutating func consumeQuestionResponse(_ payload: [String: Any], at date: Date) {
        guard parentIdentity == nil, observation != nil else { return }
        switch payload["type"] as? String {
        case "function_call":
            guard payload["name"] as? String == CodexAsyncQuestion.toolName,
                  let callID = payload["call_id"] as? String, CodexAsyncQuestion.isCallID(callID) else { return }
            if let namespace = payload["namespace"], !(namespace is NSNull),
               namespace as? String != "functions" { return }
            asyncQuestion = CodexAsyncQuestion(callID: callID,
                title: CodexAsyncQuestion.title(fromArguments: payload["arguments"]),
                askedAt: date, turnID: observation?.turnID)
            observation?.asyncQuestion = asyncQuestion
        case "message":
            guard payload["role"] as? String == "user", let pending = asyncQuestion else { return }
            let parts = (payload["content"] as? [[String: Any]] ?? []).prefix(32)
            let answered = parts.contains { part in
                guard let text = part["text"] as? String else { return false }
                return CodexAsyncQuestion.answeredCallIDs(inUserText: text).contains(pending.callID)
            }
            if answered { clearAsyncQuestion() }
        default:
            return
        }
    }

    private mutating func clearAsyncQuestion() {
        asyncQuestion = nil
        observation?.asyncQuestion = nil
    }

    private mutating func beginTurn(_ turnID: String?, at date: Date) {
        // A new turn starts from something the user sent: the question is
        // behind them.
        if let pending = asyncQuestion, pending.turnID != turnID { clearAsyncQuestion() }
        if let turnID, let previous = observation, previous.turnID == turnID,
           previous.task.status != .running { return }
        // A new turn is measured on its own.
        if observation?.turnID != turnID || observation?.task.status != .running {
            speedMeter.reset()
        }
        speedMeter.input(at: date)
        retirePreviousTurn(replacingWith: turnID)
        update(at: date, turnID: turnID, status: .running, phase: nil)
    }

    /// PlanUpdate is transient in Codex's rollout policy. The durable pair is
    /// update_plan's function call and its exact successful output. A proposed
    /// argument list alone is not progress, and no Markdown is interpreted.
    private mutating func consumeChecklistResponse(_ payload: [String: Any], at date: Date) {
        guard taskChecklistConfiguration.isEnabled, let current = observation,
              current.task.status == .running, let turnID = current.turnID,
              checklistTurnID == turnID else { return }
        // Newer rollouts stamp the owning turn in passthrough metadata. Older
        // rollouts use ordered records under task_started; both need a start
        // observed without a skipped span in this parser.
        if let metadata = payload["internal_chat_message_metadata_passthrough"], !(metadata is NSNull) {
            guard let metadata = metadata as? [String: Any] else { return }
            if let rawTurn = metadata["turn_id"], !(rawTurn is NSNull) {
                guard let scoped = rawTurn as? String, scoped == turnID else { return }
            }
        }
        if let rawTurn = payload["turn_id"], !(rawTurn is NSNull) {
            guard let scoped = rawTurn as? String, scoped == turnID else { return }
        }
        let kind = payload["type"] as? String
        if kind == "function_call", payload["name"] as? String == "update_plan" {
            // A different tool namespace cannot impersonate the built-in.
            if let namespace = payload["namespace"], !(namespace is NSNull),
               namespace as? String != "functions" { return }
            pendingChecklist = nil
            guard taskChecklistConfiguration.earliestPlanCallAt.map({ date >= $0 }) ?? true else { return }
            guard let callID = LocalAgentEvent.validSessionId(payload["call_id"] as? String),
                  let raw = payload["arguments"] as? String,
                  raw.utf8.count <= 16 * 1_024,
                  let arguments = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  Set(arguments.keys).isSubset(of: ["plan", "explanation"]),
                  let plan = arguments["plan"] as? [[String: Any]],
                  plan.count <= CodexTaskChecklist.maximumSteps else { return }
            if let explanation = arguments["explanation"], !(explanation is NSNull), !(explanation is String) { return }
            var steps: [CodexTaskChecklist.Step] = []
            for row in plan {
                guard Set(row.keys) == ["step", "status"],
                      let text = row["step"] as? String,
                      let rawStatus = row["status"] as? String,
                      let status = CodexTaskChecklist.Status(rawValue: rawStatus),
                      let step = CodexTaskChecklist.Step(text: text, status: status) else { return }
                steps.append(step)
            }
            guard steps.reduce(0, { $0 + $1.text.utf8.count }) <= CodexTaskChecklist.maximumUTF8Bytes else { return }
            pendingChecklist = PendingChecklist(callID: callID, turnID: turnID, steps: steps, calledAt: date)
        } else if kind == "function_call_output", let pending = pendingChecklist,
                  payload["call_id"] as? String == pending.callID,
                  pending.turnID == turnID, date >= pending.calledAt {
            pendingChecklist = nil
            guard payload["output"] as? String == "Plan updated" else { return }
            update(at: date, turnID: turnID, status: .running, phase: nil)
            observation?.taskChecklist = CodexTaskChecklist(taskIdentity: current.task.identity,
                turnID: turnID, steps: pending.steps, updatedAt: date)
        }
    }

    private mutating func consumeUserMessage(_ text: String?, turnID: String?, at date: Date) {
        guard let message = Self.humanMessage(text) else { return }
        // Anything the user wrote after the question puts it behind them;
        // a reply names it and clears it the same way.
        if let pending = asyncQuestion, date >= pending.askedAt { clearAsyncQuestion() }
        if let current = observation?.turnID, let turnID, current != turnID { return }
        humanTitle = humanTitle ?? Self.safeHumanTitle(message.text)
        if let line = AgentSessionTitle(prompt: message.text)?.text { latestPrompt = line }
        if let previous = observation, previous.task.status != .running,
           turnID != nil, previous.turnID == turnID { return }
        retirePreviousTurn(replacingWith: turnID ?? activeTurnID)
        update(at: date, turnID: turnID ?? activeTurnID, status: .running, phase: nil)
    }

    private mutating func consumeItem(_ item: [String: Any]?, turnID: String?, at date: Date) {
        guard let item, let type = item["type"] as? String else { return }
        if type == "UserMessage" || type == "user_message" {
            guard parentIdentity == nil else { return }
            let content = item["content"] as? [[String: Any]] ?? []
            // Metadata can be a separate text part; never use it as a title.
            let messages = content.prefix(32).compactMap { part -> HumanMessage? in
                guard let kind = part["type"] as? String,
                      kind == "text" || kind == "input_text" else { return nil }
                return Self.humanMessage(part["text"] as? String)
            }
            let message = messages.first(where: \.hasExplicitRequest) ?? messages.first
            consumeUserMessage(message?.text, turnID: turnID, at: date)
            return
        }
        let activityTypes: Set<String> = [
            "AgentMessage", "Reasoning", "CommandExecution", "McpToolCall",
            "FileChange", "WebSearch", "ImageView", "CollabAgentToolCall",
            "agent_message", "reasoning", "command_execution", "mcp_tool_call",
            "file_change", "web_search"
        ]
        guard activityTypes.contains(type), matchesCurrentTurn(turnID) else { return }
        // An individual tool can fail and the agent can recover. Neither its
        // failure nor its completion establishes the outcome of the response.
        if let previous = observation, previous.task.status != .running { return }
        if toolActivityEnabled {
            if CodexToolActivity.isRefused(item: item) {
                // A declined step never ran; the next step will say what runs.
                toolActivity = nil
                toolActivityCallID = nil
            } else if let step = CodexToolActivity.finished(item: item) {
                toolActivity = step
                toolActivityCallID = nil
            }
        }
        update(at: date, turnID: turnID ?? activeTurnID, status: .running, phase: nil)
    }

    /// The CLI records a shell call or a patch when it is issued and its
    /// result when it returns. Only the running turn's calls count.
    private mutating func consumeToolResponse(_ payload: [String: Any], at date: Date) {
        guard let current = observation, current.task.status == .running,
              let kind = payload["type"] as? String else { return }
        if let metadata = payload["internal_chat_message_metadata_passthrough"], !(metadata is NSNull) {
            guard let metadata = metadata as? [String: Any] else { return }
            if let rawTurn = metadata["turn_id"], !(rawTurn is NSNull) {
                guard let scoped = rawTurn as? String, scoped == current.turnID else { return }
            }
        }
        if let rawTurn = payload["turn_id"], !(rawTurn is NSNull) {
            guard let scoped = rawTurn as? String, scoped == current.turnID else { return }
        }
        let callID = LocalAgentEvent.validSessionId(payload["call_id"] as? String)
        let step: AgentToolActivity?
        switch kind {
        case "function_call":
            step = CodexToolActivity.started(functionCall: payload["name"] as? String,
                namespace: payload["namespace"], arguments: payload["arguments"])
        case "custom_tool_call":
            step = CodexToolActivity.started(customToolCall: payload["name"] as? String,
                input: payload["input"])
        case "function_call_output", "custom_tool_call_output":
            guard let callID, callID == toolActivityCallID, let started = toolActivity else { return }
            step = CodexToolActivity.finished(started, output: payload["output"])
            toolActivity = step
            toolActivityCallID = nil
            update(at: date, turnID: current.turnID, status: .running, phase: nil)
            return
        default:
            return
        }
        guard let step else { return }
        toolActivity = step
        toolActivityCallID = callID
        update(at: date, turnID: current.turnID, status: .running, phase: nil)
    }

    private mutating func finishTurn(
        _ turnID: String?, at date: Date, status: TaskStatus, phase: String
    ) {
        guard matchesCurrentTurn(turnID) else { return }
        // Once interrupted/failed, a duplicate generic completion must not
        // turn that response green. A subsequent task_started opens a new turn.
        if observation?.task.status == .failed, status == .completed { return }
        update(at: date, turnID: turnID ?? activeTurnID, status: status, phase: phase)
        if status == .failed { recapTurnID = nil }
    }

    private var activeTurnID: String? {
        observation?.task.status == .running ? observation?.turnID : nil
    }

    private func matchesCurrentTurn(_ turnID: String?) -> Bool {
        guard let current = observation?.turnID else { return true }
        // Modern records always carry a turn ID. An unscoped terminal/item
        // event cannot safely finish or refresh a known modern turn.
        return turnID == current
    }

    private mutating func retirePreviousTurn(replacingWith turnID: String?) {
        guard let previous = observation?.turnID, previous != turnID else { return }
        retiredTurnIDs.append(previous)
        if retiredTurnIDs.count > 32 { retiredTurnIDs.removeFirst() }
    }

    private mutating func update(at date: Date, turnID: String?, status: TaskStatus, phase: String?) {
        guard let sessionID else { return }
        let checklist = observation?.turnID == turnID && status != .failed ? observation?.taskChecklist : nil
        if observation?.turnID != turnID || status != .running {
            pendingChecklist = nil
            checklistTurnID = nil
            // A step belongs to its turn and is shown only while it runs.
            if observation != nil {
                toolActivity = nil
                toolActivityCallID = nil
            }
        }
        let url = cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let fallback = url?.lastPathComponent ?? "Codex session"
        let title = subagentTitle ?? humanTitle ?? AgentActionTextPolicy.boundedNonempty(
            fallback, maximumCharacters: Self.maximumTitleCharacters,
            maximumUTF8Bytes: Self.maximumTitleBytes
        ) ?? "Codex session"
        var task = AgentTask(
            id: sessionID, source: "codex", title: title,
            status: status, currentPhase: phase,
            createdAt: observation?.task.createdAt ?? min(sessionCreatedAt ?? date, date),
            updatedAt: date, taskURL: url?.absoluteString ?? "",
            parentIdentity: parentIdentity,
            currentActivity: status == .running && toolActivityEnabled ? toolActivity : nil,
            latestPrompt: parentIdentity == nil ? latestPrompt : nil
        )
        // The log's own record of when the session was created.
        task.sessionStartedAt = sessionCreatedAt
        observation = CodexSessionObservation(
            task: task,
            turnID: turnID,
            taskChecklist: checklist,
            model: modelLabel,
            outputSpeed: speedMeter.speed,
            isDesktopApp: isDesktopApp,
            asyncQuestion: parentIdentity == nil ? asyncQuestion : nil
        )
    }

    // MARK: - Output speed

    /// Each reply is timed from what the model read last to its last item.
    /// Only the item's kind and time are looked at, never its content.
    private mutating func timeReply(_ payload: [String: Any], at date: Date) {
        guard let kind = payload["type"] as? String else { return }
        let role = payload["role"] as? String
        if Self.replyItemKinds.contains(kind) || (kind == "message" && role == "assistant") {
            speedMeter.output(at: date)
        } else if kind.hasSuffix("_output") || kind == "message" {
            speedMeter.input(at: date)
        }
    }

    private static let replyItemKinds: Set<String> = [
        "reasoning", "agent_message", "function_call", "custom_tool_call", "local_shell_call",
        "web_search_call", "tool_search_call", "image_generation_call",
    ]

    /// Newer Codex: the output tokens of the reply just written, scoped to
    /// its turn.
    private mutating func consumeUsageRecord(_ payload: [String: Any], at date: Date) {
        writesUsageRecords = true
        if payload["turn_id"] != nil {
            guard let turnID = LocalAgentEvent.validSessionId(payload["turn_id"] as? String),
                  observation?.turnID == turnID else { return }
        }
        guard let usage = payload["usage"] as? [String: Any],
              let tokens = Self.tokenCount(usage["output_tokens"]) else { return }
        recordUsage(outputTokens: tokens, at: date)
    }

    /// Older Codex: the last reply's usage, repeated unchanged at times, so
    /// a running total that did not move is no new reply.
    private mutating func consumeTokenCount(_ payload: [String: Any], at date: Date) {
        guard !writesUsageRecords, let info = payload["info"] as? [String: Any] else { return }
        let total = (info["total_token_usage"] as? [String: Any]).flatMap { Self.tokenCount($0["output_tokens"]) }
        if let total {
            guard total != lastOutputTokenTotal else { return }
            lastOutputTokenTotal = total
        }
        guard let last = info["last_token_usage"] as? [String: Any],
              let tokens = Self.tokenCount(last["output_tokens"]) else { return }
        recordUsage(outputTokens: tokens, at: date)
    }

    private mutating func recordUsage(outputTokens: Int, at date: Date) {
        speedMeter.usage(outputTokens: outputTokens, at: date)
        observation?.outputSpeed = speedMeter.speed
    }

    /// A whole, non-negative JSON number; never a Boolean.
    static func tokenCount(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0, double <= Double(Int32.max),
              double.rounded(.towardZero) == double else { return nil }
        return number.intValue
    }

    private struct HumanMessage {
        let text: String
        let hasExplicitRequest: Bool
    }

    private static func humanMessage(_ raw: String?) -> HumanMessage? {
        guard let raw else { return nil }
        guard var text = withoutLeadingContext(raw) else { return nil }
        let metadataPrefixes = ["# agents.md", "you are codex", "you are an ai assistant"]
        guard !metadataPrefixes.contains(where: text.prefix(128).lowercased().hasPrefix) else { return nil }

        // Desktop attachment/browser context may precede the actual user request
        // in the same text item. A marker inside a stripped context block cannot win.
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let requestMarkers: Set<String> = ["## my request:", "# my request:", "my request:"]
        let requestIndex = lines.firstIndex {
            requestMarkers.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        if let requestIndex {
            guard let request = withoutLeadingContext(lines.dropFirst(requestIndex + 1).joined(separator: "\n")) else { return nil }
            text = request
        }
        let lower = text.prefix(128).lowercased()
        guard !metadataPrefixes.contains(where: lower.hasPrefix),
              !lower.hasPrefix("# files mentioned by the user:") else { return nil }
        return HumanMessage(text: text, hasExplicitRequest: requestIndex != nil)
    }

    private static func withoutLeadingContext(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = [
            "in-app-browser-context", "instructions", "environment_context", "permissions",
            "collaboration_mode", "app-context", "app_context", "user_instructions",
            "system", "developer", "recommended_plugins", "skills_instructions", "turn_aborted"
        ]
        for _ in 0..<16 {
            guard !text.isEmpty else { return nil }
            let lower = text.prefix(128).lowercased()
            guard let tag = tags.first(where: { tag in
                let prefix = "<" + tag
                guard lower.hasPrefix(prefix) else { return false }
                let suffix = lower.dropFirst(prefix.count)
                return suffix.isEmpty || suffix.first == ">" || suffix.first?.isWhitespace == true
            }) else { return text }
            // A partial wrapper is metadata too; do not expose its inner lines.
            guard let end = text.range(of: "</\(tag)>", options: .caseInsensitive) else { return nil }
            text = String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func safeHumanTitle(_ text: String) -> String? {
        // A continuation is activity, but should keep the existing title or cwd fallback.
        // Native question replies are also activity, not session titles.
        guard !text.lowercased().hasPrefix("<send_user_message_question_reply>"),
              !["continue", "continue.", "继续", "继续。"].contains(text.lowercased()),
              let firstLine = text.split(whereSeparator: \.isNewline).first else { return nil }
        let safe = String(String.UnicodeScalarView(firstLine.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }))
        return AgentActionTextPolicy.boundedNonempty(
            safe, maximumCharacters: maximumTitleCharacters, maximumUTF8Bytes: maximumTitleBytes
        )
    }

    private enum SessionRelationship {
        case root
        case child(parentID: String, title: String)
        case ignored
    }

    /// Only the official direct-parent fields establish a delegated child.
    /// Fork ancestry, a shared root session id, paths and titles never do.
    private static func relationship(in payload: [String: Any], childID: String?) -> SessionRelationship {
        let sources = [payload["source"], payload["thread_source"], payload["originator"]]
        guard !sources.contains(where: { isHelperSource($0, includeSubagents: false) }) else {
            return .ignored
        }
        let source = payload["source"] as? [String: Any]
        let subagent = source?["subagent"] as? [String: Any]
        let spawn = subagent?["thread_spawn"] as? [String: Any]
        if let kind = source?["subagent"] as? String,
           ["review", "compact"].contains(kind) { return .ignored }

        let rawParent = payload["parent_thread_id"]
        let rawSpawnParent = spawn?["parent_thread_id"]
        let hasParent = rawParent != nil && !(rawParent is NSNull)
        let hasSpawnParent = rawSpawnParent != nil && !(rawSpawnParent is NSNull)
        guard hasParent || hasSpawnParent else {
            return sources.contains(where: { isHelperSource($0) }) ? .ignored : .root
        }
        guard let childID, payload["id"] as? String == childID,
              let childUUID = UUID(uuidString: childID) else { return .ignored }
        func exactThreadID(_ raw: Any?) -> String? {
            guard let value = raw as? String,
                  LocalAgentEvent.validSessionId(value) == value,
                  UUID(uuidString: value) != nil else { return nil }
            return value
        }
        let parent = exactThreadID(rawParent)
        let spawnParent = exactThreadID(rawSpawnParent)
        if hasParent, parent == nil { return .ignored }
        if hasSpawnParent, spawnParent == nil { return .ignored }
        if let parent, let spawnParent, parent != spawnParent { return .ignored }
        guard let parentID = parent ?? spawnParent, let parentUUID = UUID(uuidString: parentID),
              parentUUID != childUUID else { return .ignored }
        if !hasParent {
            // The legacy nested form is accepted only in its documented
            // thread_spawn shape, including a positive integral depth.
            guard let number = spawn?["depth"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let depth = spawn?["depth"] as? Int, depth > 0,
                  depth <= Int(Int32.max) else { return .ignored }
        }
        let role = (payload["agent_role"] as? String) ?? (spawn?["agent_role"] as? String)
        let title: String
        switch role {
        case "explorer": title = "Explorer"
        case "worker": title = "Worker"
        default: title = "Codex subagent"
        }
        return .child(parentID: parentID, title: title)
    }

    private static func isHelperSource(_ value: Any?, depth: Int = 0, includeSubagents: Bool = true) -> Bool {
        guard depth < 5 else { return false }
        if let text = value as? String {
            let lower = text.lowercased()
            return (includeSubagents && lower.contains("subagent"))
                || lower.contains("memory") || lower.contains("chronicle")
        }
        if let dictionary = value as? [String: Any] {
            return dictionary.contains { key, value in
                // A real delegated role/nickname is not a source classifier.
                // Its known parent structure is validated separately above.
                if !includeSubagents, key == "thread_spawn" { return false }
                return isHelperSource(key, depth: depth + 1, includeSubagents: includeSubagents)
                    || isHelperSource(value, depth: depth + 1, includeSubagents: includeSubagents)
            }
        }
        return false
    }

    /// Shared formatters: one allocation per process instead of two per
    /// record. Parsing happens inside the monitor actor, so they are never
    /// used concurrently.
    private static let fractionalSecondsFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let wholeSecondsFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, text.utf8.count <= 64 else { return nil }
        if let date = fractionalSecondsFormatter.date(from: text) { return date }
        if let date = wholeSecondsFormatter.date(from: text) { return date }
        guard let normalized = normalizedFractionalSeconds(text) else { return nil }
        return fractionalSecondsFormatter.date(from: normalized)
    }

    /// Codex writes three fractional digits today. Trim or zero-pad any other
    /// count to three so a vendor change cannot silently drop every event.
    static func normalizedFractionalSeconds(_ text: String) -> String? {
        guard let dot = text.firstIndex(of: "."),
              let end = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else { return nil }
        let digits = text[text.index(after: dot)..<end]
        guard !digits.isEmpty, digits.count != 3, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let fixed = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
        return text[..<dot] + "." + fixed + text[end...]
    }
}
