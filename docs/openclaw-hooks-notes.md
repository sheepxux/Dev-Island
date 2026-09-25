# OpenClaw Preview hook contract

Reviewed against OpenClaw **2026.6.6**, commit
[`8c802aa683510c7f7503597b54c3021733245e59`](https://github.com/openclaw/openclaw/commit/8c802aa683510c7f7503597b54c3021733245e59).
The upstream source and documentation were read on 2026-09-24. On 2026-09-25,
a bounded live Gateway check verified a safe restart, handler loading,
running activity reaching Dev Island and removal after a native session reset.
This remains a Preview contract;
successful or failed real message delivery has not been verified.

## Upstream evidence

- [Hook event types](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/src/hooks/internal-hooks.ts): event `type`, `action`, `sessionKey`, and event-specific `context`; bootstrap has `workspaceDir`, optional `sessionId` and `agentId`; message delivery has a boolean `success`.
- [Hook discovery and loading](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/src/hooks/loader.ts) and [configured-hook policy](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/src/hooks/configured.ts): the Gateway imports a discovered handler and registers declared event names; a named entry enables only the configured names unless a separate broad-discovery option was already enabled. `hooks.internal.enabled=false` disables discovery even when a named entry is enabled.
- [Operator hook documentation](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/docs/automation/hooks.md): managed hooks live under `~/.openclaw/hooks`, with `HOOK.md` frontmatter and a handler; coarse internal hooks are distinct from richer plugin hooks and Gateway approval events.
- [Gateway restart documentation](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/docs/cli/gateway.md): `openclaw gateway restart --safe` preflights active work and defers restart until it drains. Dev Island shows this operator command and never runs it automatically.

## Observable behavior

These mappings apply when the named internal Hook event is emitted; they do
not imply that every Gateway surface emits every event.

| Internal hook | Dev Island behavior |
| --- | --- |
| `agent:bootstrap`, `message:received` | Running session activity |
| `message:sent`, `success: true` | Completed with phase `Message sent` |
| `message:sent`, `success: false` | Failed with phase `Delivery failed` |
| `message:sent`, missing success | Ignored; an absent outcome cannot establish completion |
| `command:stop` | Completed with phase `Stopped` |
| `command:new`, `command:reset` | Remove the conversation task |

The identity is the Gateway **session key**, not its per-transcript session ID.
Delivery success proves a message was sent; it does not prove an entire agent turn
finished. Multiple output messages can produce multiple delivery events. No generic
turn-end, tool progress, or permission-request contract is claimed. OpenClaw is
Preview and lifecycle-only; there are no Allow/Deny controls or terminal fallback.
Opening its candidate macOS application is not an exact-conversation jump guarantee.

Only `agent:<id>:<conversation>` keys are accepted. Explicit cron, hook, subagent,
and heartbeat keys are dropped before transit and again in the Swift decoder.
A heartbeat or other background activity can share the main session key; the coarse
hook context does not reliably distinguish it from conversational work. The filter
therefore does not guarantee removal of all background activity.

## Installation and ownership

Explicit connect writes two marked files, `hooks/dev-island/HOOK.md` and
`hooks/dev-island/handler.js`, beside `~/.openclaw/openclaw.json`, plus the single
`hooks.internal.entries.dev-island.enabled` boolean. New directories use mode 0700,
managed files and a new config use 0600, and an existing config retains its mode.
No broad discovery flag is changed. A globally disabled internal-hook setting
causes a clear refusal instead of being silently enabled.

The config editor accepts unambiguous strict JSON only. It refuses comments,
unquoted keys, trailing commas, duplicate keys (including escaped equivalent keys),
and incompatible containers without rewriting them. Unrelated JSON values remain;
formatting and key order can change when an edit is necessary. OpenClaw itself
supports JSON5, so a JSON5 configuration needs user review before this installer
can modify it.

A name match alone does not prove ownership. A preexisting same-name config entry
without marked files, or a nonempty foreign hook directory, blocks installation.
Updates/removal require at least one owned file and no unowned collision at either
managed file path. If both files were removed externally, a remaining same-name
config entry is left for manual review rather than claimed as Dev Island's.
Uninstall removes only the enabled key and owned files; user-added entry options,
other hooks, and extra files inside the directory survive. Single-source uninstall
and Disconnect All share preflight, snapshot-checked writes, and rollback. Install
also rolls back earlier file writes on failure. Concurrent external changes are
preserved and surfaced for manual review.

The running Gateway must load the pack after the operator chooses a safe restart.
Exact on-disk bytes initially mean **Configured**. A received hook can establish
activation for the current listener cycle; successful install/update/disconnect
or a new listener cycle clears old activation evidence. A packet proves channel activity, not the version of code
already loaded in the Gateway. An old in-memory handler can still report after
an update or uninstall until the Gateway restarts, so safe restart is required
for those operations to take effect there. The CLI has no process observation
and remains Configured.

## Privacy and transport

The allowlisted envelope contains `schema_version`, `event`, `session_key`, and
optional `session_id`, `agent_id`, `channel_id`, `cwd`, `success`. A session key can
itself contain provider/conversation identifiers. No message content, sender labels,
provider metadata, configuration, bootstrap file content, or delivery error text is
forwarded. The decoder only uses the session key, workspace path, event, and outcome.

The handler sends to the fixed `http://127.0.0.1:<port>/hooks/openclaw` endpoint with
the existing local hook marker and authorization header. The authorization file is
opened without following its final symlink, checked as a regular file, and read
into a fixed-size buffer; absent, malformed, oversized, FIFO, and linked credentials
produce no request. HTTP redirects are refused so credentials cannot follow a
listener response to another destination.

The Gateway hook call never waits for credential I/O or HTTP. Deliveries are
ordered per session, with at most 64 pending envelopes across the handler. Each
HTTP request is aborted after one second; this is an HTTP deadline, not a deadline
for credential reads or the entire queue. Queue overflow drops observation events.
Handler errors are contained and no replies or vendor event state are mutated.

## Verification boundary

Tests install only into isolated directories and execute the generated JavaScript
with Node, using synthetic vendor-shaped events and actual loopback HTTP. They
cover every supported event, privacy allowlisting, absent/malformed/unsafe
credentials, event ordering, offline delivery, stalled-request abort, redirect
refusal, registry route decoding, ownership collisions, strict JSON refusal,
read-only diagnostics, partial installations, rollback, and concurrent edits.
These tests do not start or restart a real OpenClaw Gateway, modify the user's
OpenClaw configuration, or constitute a real-agent acceptance receipt.

The separate 2026-09-25 live check used the official
`openclaw gateway restart --safe` flow. The Gateway PID changed, its RPC health
check passed, and one effective `dev-island` handler was loaded. An isolated
real Gateway agent run with `deliver: false` produced a visible Running card
and Settings showed received activity. The QA session's subsequent
`sessions.reset` succeeded and emitted the native `command:reset` event. Its
replacement transcript held only an empty header, with zero messages and no
new bootstrap. UI observation and source-scoped snapshot replacement confirmed
that the QA card was removed. This verifies native bootstrap, transport
receipt and reset observation without sending an external message; it does
not establish real delivery success/failure, Webchat lifecycle coverage,
every event, or full-turn completion semantics.

A native Gateway `chat.send` request containing `/stop` returned
`aborted: false` and left the card unchanged. That Gateway path calls abort
directly without emitting `command:stop`, so it is not a verified stop-Hook
path. The table describes the receiver's event mapping, not a guarantee that
this RPC command can produce that event.

A separate ordinary-main card remained after QA reset, from activity already
present before that reset. All five Gateway preflight activity counters were
zero at the final check. There were heartbeat indications, but the latest
trigger was not established. This illustrates the known limit: background
activity sharing an ordinary main key cannot reliably be excluded, and a
Running card can remain when no delivery terminal event is emitted, including
with `deliver: false`. A Running card alone therefore does not prove that the
Gateway is still executing work. No identity or content from that unrelated
session is retained in this acceptance note.
