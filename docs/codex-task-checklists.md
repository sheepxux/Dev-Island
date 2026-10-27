# Codex task checklists

Dev Island can show the step list and progress reported by Codex's
`update_plan` tool underneath the owning session. The list starts collapsed,
shows the reported completed count and current step, and can be expanded for
the full bounded list. It is read-only. Finishing a response never marks an
unfinished checklist step complete.

The **Task checklists** setting is enabled with the existing Codex session
monitoring feature. Turning it off clears retained step text and restarts the
reader without checklist parsing. Session monitoring must also be enabled.

## Source contract

The implementation reviewed these upstream files at commit
[`28a264fbc766a59f2b550b8318f88e4a4b8dffe1`](https://github.com/openai/codex/tree/28a264fbc766a59f2b550b8318f88e4a4b8dffe1):

- [`plan_tool.rs`](https://github.com/openai/codex/blob/28a264fbc766a59f2b550b8318f88e4a4b8dffe1/codex-rs/protocol/src/plan_tool.rs)
  defines `plan` steps with `step` text and `pending`, `in_progress`, or
  `completed` status. The optional explanation is not retained by Dev Island.
- [`plan.rs`](https://github.com/openai/codex/blob/28a264fbc766a59f2b550b8318f88e4a4b8dffe1/codex-rs/core/src/tools/handlers/plan.rs)
  parses those arguments, emits `PlanUpdate`, then returns the exact text
  `Plan updated` as the function-call output. Rejected arguments return an
  error instead. The tool is a checklist and is not available in Plan mode.
- [`policy.rs`](https://github.com/openai/codex/blob/28a264fbc766a59f2b550b8318f88e4a4b8dffe1/codex-rs/rollout/src/policy.rs)
  classifies `PlanUpdate` as transient and does not persist it. Dev Island
  therefore does not depend on an invented `event_msg.plan_update` record.
- [`models.rs`](https://github.com/openai/codex/blob/28a264fbc766a59f2b550b8318f88e4a4b8dffe1/codex-rs/protocol/src/models.rs)
  serializes a textual `function_call_output.output` as a plain string. Newer
  response items can additionally stamp their turn in
  `internal_chat_message_metadata_passthrough.turn_id`.

The supported durable representation is a `response_item.function_call` named
`update_plan` in the built-in namespace, followed by the matching `call_id`
`function_call_output` with that exact success text. Invocations alone never
publish progress. Unrecognized output representations, arbitrary Markdown,
code-mode source, third-party tool namespaces and other tools are ignored.

Both records must occur under the same explicitly observed `task_started`
turn in one session file, with nondecreasing event times. An explicit turn
stamp must match. Legacy unstamped records are accepted only within that
uninterrupted, observed turn. A new turn, failure, malformed lifecycle
boundary, oversized record or skipped span invalidates the binding. Only the
latest pending invocation is retained, so an older result cannot replace a
newer update.

## Lifetime and bounds

The feature uses the existing Codex monitor's bounded session root, candidate
limit and read budget. It adds no file discovery, network connection or
permission write. A successful checklist can be restored on launch only if
the bounded read contains its explicit turn start and successful call/result
pair. A suffix without the start cannot manufacture progress.

Argument decoding is limited to 16 KiB, a checklist to 32 steps and 8 KiB of
retained step text, and each step to 240 characters / 512 UTF-8 bytes.
Controls and repeated whitespace are removed, graphemes remain intact, and
shortening is disclosed with an ellipsis on each affected step and preview.
Empty successful plans remove the previous list;
malformed or oversized plans are not partly applied.

The monitor retains one current checklist and at most one pending update per
tracked file in memory. The store retains no more than 64 current checklists
in a separate dictionary. `AgentTask`, task transitions, history,
notifications, diagnostic exports and persisted settings never contain the
step text. Settings persist only the enabled/disabled choice.

An incomplete file tail, unread appended bytes or deferred file read
withholds checklist text even if the cached file metadata previously looked
complete. Missing/unreadable files remove their observations. Failed turns
and new turns clear the prior checklist. Current work follows the monitor's
30-minute inactivity boundary; a completed response's last reported checklist
expires after five minutes. Disabling monitoring, disabling checklists and
shutdown release their retained text.

## Verification boundary

Parser tests cover call/result correlation, same-turn ownership, latest-call
ordering, terminal behavior, source timestamps, malformed lifecycle records,
namespace rejection, bounded Unicode and absence from task serialization.
Monitor tests cover partial tails, global read-budget deferral, oversized
records, disabled parsing and file removal. Store tests cover snapshot
replacement, expiry and lifecycle clearing. These fixtures establish the
implementation contract; they do not constitute real-user end-to-end
acceptance of every Codex rollout version.
