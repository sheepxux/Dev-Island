# Codex question cards: integration findings

Status: native Desktop route implemented as a development preview on 2026-09-26.
The ordinary Dev Island App connects automatically through the existing Codex
monitor, displays real native questions, and supports choices and custom text.
The production Swift reader and the running SwiftUI form have both observed a
real question from the current chat. Explicit async submission is enabled only
for the exact reviewed Desktop pairs in the [version evidence](codex-desktop-ipc-notes.md),
including 26.930.61225 / 13232 and 26.1002.52244 / 13536, reviewed through
2026-10-07. Those exact builds also
supports user-initiated blocking replies and ordinary command/file approvals, with
full request details and a fresh identity check. Its optimistic response remains
unconfirmed; disappearing requests are withdrawn, never reported as successful.
A real user answer has been confirmed in the native answered state. Its originating
UI is awaiting user confirmation; the complete island route is not release-qualified.
See the [interaction and architecture design](design/codex-native-questions.md)
and [protocol evidence](codex-desktop-ipc-notes.md).

## Requested experience

Show Codex questions in Dev Island, with suggested choices, custom text,
explicit submission, and delivery back to the originating conversation.
Keep one ordinary App: no separate downloaded or manually opened launcher.

## Native question paths are different

The originally inspected OpenAI-signed desktop application embeds
`codex-cli 0.158.0-alpha.2`. Its generated App Server schema contains two
different question mechanisms:

- `item/tool/requestUserInput` is a server request. Its response maps stable
  question IDs to arrays of answers. Requests carry thread, turn, and item
  identity and can indicate whether input is blocking.
- `request_user_input_async` emits an `agentMessage` with `questions` and
  returns immediately. The official TUI sends the answer as ordinary user
  input using the Desktop-compatible `send_user_message_question_reply`
  envelope. `questionItemId` binds the tool name, item ID, and question index.
  This is the path represented by the user's screenshot.

Observing a question in a rollout file does not establish a live reply channel.
The existing Codex log monitor remains a read-only state projection.

## Official transport findings (not a product feasibility verdict)

The inspected running desktop App Server uses its private stdio transport.
There was no named Unix or TCP listener to which Dev Island could attach.
The official App Server supports independently started Unix/WebSocket servers,
but starting one does not attach to the existing desktop runtime. Do not
resume, fork, steal, or inject items into a real conversation to simulate a
successful answer. The documented deep links navigate to chats or prepare a
new-chat draft; none documents submitting an answer to an existing question.

This is a finding about the inspected official transport, not proof that a
desktop companion cannot answer questions. Desktop UI integration is a
separate path. The initial investigation did not evaluate that path, and the
user-facing statement that native questions could not be supported was too
broad; the Vibe Island evidence below corrects it.

## Why the Claude Hook cannot be copied

Claude's documented AskUserQuestion input accepts answers through
`PreToolUse.updatedInput`. Codex's async question input does not.

Codex PreToolUse covers the async question tool, but blocking it returns a
tool error and prevents the native question from being created. A PostToolUse
replacement can provide model-visible feedback after creation, but cannot
undo the emitted card or mark it answered. Neither is a complete native
question/answer round trip. Do not present either as a successful native reply.

## Vibe Island evidence and next direction

The user requested a Vibe Island comparison before choosing another question
mechanism. Its official [v1.0.44 release (2026-08-05)](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.44)
explicitly advertises "answer Codex Desktop questions without switching apps".
[v1.0.43](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.43)
also advertises custom multiline answers and drafts that survive collapsing
the panel, without spelling out each agent's coverage for that change.

The author's [earlier July 21 reply](https://github.com/vibeislandapp/vibe-island/issues/74#issuecomment-5033622706)
said `request_user_input` was surfaced in v1.0.41 but still answered in Codex.
That is historical behavior, superseded by the later feature announcement.
The July approval guide also still describes Codex as one-way; do not use that
older guide to dismiss the August release. Neither public statement separately
establishes compatibility with the newer `request_user_input_async` card.

The public update and community repositories contain no application source.
An Accessibility unminimize fix proves use of macOS UI integration, but by
itself does not prove the question response mechanism. The local installed
copy is v1.0.30 and is too old to assess the announced question feature.

The latest official v1.0.51 DMG was downloaded for read-only inspection,
not installed or launched. Its SHA-256 matches the GitHub asset digest:
`3034a45bb3129c509bda69f67cd583b441a485cdd1f45198a6cb7a69f0e7cdb6`.
The bundle reports v1.0.51; strict/deep signature verification passes with
Developer ID team `CU3QC9CXTJ`.

Read-only string/symbol inspection of that signed bundle found dedicated
`CodexDesktopPrivateIPCConnection`, `CodexDesktopPrivateQuestionTransport`,
`CodexDesktopQuestionAnswerScript`, `CodexDesktopQuestionAnswerer`, and
`CodexRequestUserInputPromptTracker` components. Relevant protocol strings
include `thread-follower-submit-user-input`, `item/tool/requestUserInput`, and
`com.vibeisland.codex-question-transport`; a submission signature includes
thread ID, item ID, questions, answers, and desktop PID. These are concrete
evidence of a Desktop-private IPC question path, separate from an independently
started official App Server. They do not establish its full protocol or prove
a runtime round trip on the user's current Codex version.

The shared UI contains custom text, multi-question submission, and return to
agent/terminal fallback copy. Its `settings.labs.codexApproval.help` explicitly
describes Accessibility scanning for approval detection. Do not extend that
statement to claim all question replies are sent through AX.

The inspected binaries contain `request_user_input` and
`item/tool/requestUserInput`, but the inspected literal strings do not include
`request_user_input_async`, `questionItemId`, or
`send_user_message_question_reply`. Absence of those literals is not proof of
missing support; the newer async question must be verified separately.
No competitor implementation was executed, disassembled, or copied into the
project. These observations establish architecture, not reusable source code.

Prioritize independent investigation of the existing Desktop IPC question path. Do not
replace the user's requested native question experience with a different MCP
tool merely because an official App Server attachment was unavailable.
First establish compatibility with the current Desktop and exact question
identity; then validate native answer/resolution, duplicate submission,
already-answered cards, and connection loss before exposing island controls.

## Optional alternative, not selected

An App-bundled MCP question tool can return the user's real answer to the
originating tool call. This is an alternative for future questions made through
that tool, not automatic mirroring of Codex's built-in question cards.
The user selected the native Desktop integration direction after the Vibe
investigation. This optional MCP alternative is not part of the selected design.

The current `dev-island-hook` is a shell relay. The signed, bundled
`IslandHookPayload` executable is a possible home for a separate stdio mode,
without a new visible application or external runtime. This requires a
dedicated question codec and local route; MCP requests must not be decoded as
Codex permission events. Configuration should use the existing safe writer and
an explicit in-app connection action, preserving unrelated Codex settings.

Before shipping, prove tool discovery, call cancellation, listener failure,
bounded input, connection identity, and an actual answer round trip. The
existing option-only UI additionally needs stable question IDs, custom text,
source-correct labels, and submission/expiry handling. Native questions must
continue to work when the optional tool is unavailable.

## Evidence

- [Official Hooks: PreToolUse](https://learn.chatgpt.com/docs/hooks#pretooluse)
- [Official Hooks: PostToolUse](https://learn.chatgpt.com/docs/hooks#posttooluse)
- [Official App Server transport and lifecycle](https://learn.chatgpt.com/docs/app-server)
- [Official desktop deep links](https://learn.chatgpt.com/docs/reference/commands#deep-links)
- [Pinned async tool implementation](https://github.com/openai/codex/blob/06f97622f8529feef0d230fc37519c36c6bb2eeb/codex-rs/core/src/tools/handlers/request_user_input_async.rs)
- [Pinned native answer envelope](https://github.com/openai/codex/blob/06f97622f8529feef0d230fc37519c36c6bb2eeb/codex-rs/context-fragments/src/answered_question.rs)

The initial investigation did not alter the user's Codex configuration, answer
a real question, or start a model turn. The subsequent implementation adds the
native question service and form to Dev Island; it does not require another
launcher or a replacement question tool. No answer was submitted by the agent.
