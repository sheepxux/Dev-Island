# OpenClaw Preview observer contract

Reviewed against OpenClaw **2026.6.6**, commit
[`8c802aa683510c7f7503597b54c3021733245e59`](https://github.com/openclaw/openclaw/commit/8c802aa683510c7f7503597b54c3021733245e59).
The upstream source and documentation were reviewed on 2026-09-24–25.
Schema 2 observes native user-run lifecycle metadata. Installing this observer
requires a separate explicit conversation-access grant. Its real Gateway
loading, no-delivery completion, exact-run cancellation and QA reset were
verified on 2026-09-26 after that grant. Heartbeat exclusion remains covered
only by synthetic tests; Preview status and release gates are unchanged.

## Upstream evidence and host permission

- The public plugin API supplies `before_agent_run` context with `runId`,
  `sessionKey`, `sessionId`, `workspaceDir` and `trigger`. The observer reads
  these fields only. It does not inspect the hook's prompt/history payload.
- The public `api.agent.events.registerAgentEventSubscription` API supplies
  lifecycle events keyed by run ID, with source sequence numbers and terminal
  categories. `agent_end` can describe an individual attempt before fallback,
  so it is not used as proof of whole-run completion.
- OpenClaw gates `before_agent_run` behind
  `plugins.entries.dev-island.hooks.allowConversationAccess`. This host grant
  allows the plugin's hooks to receive prompts and conversation history even
  though Dev Island ignores that payload. Metadata filtering does not remove
  the need for informed consent to the host permission.
- [Internal hook event types](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/src/hooks/internal-hooks.ts)
  provide native `command:new` / `command:reset` observation. Bootstrap and
  delivery hooks do not distinguish ordinary-key heartbeats or prove run end.
- [Gateway restart documentation](https://github.com/openclaw/openclaw/blob/8c802aa683510c7f7503597b54c3021733245e59/docs/cli/gateway.md)
  defines `openclaw gateway restart --safe`. It preflights active work and waits
  for it to drain. Dev Island displays this command and never runs it automatically.

## Observable behavior

| Native observation | Dev Island behavior |
| --- | --- |
| `before_agent_run`, `trigger === "user"`, valid conversation key and run ID | `run:start`; track that run as Running |
| Heartbeat, cron, hook, subagent, unknown/missing trigger | No new task, including a heartbeat sharing the ordinary main key |
| Accepted lifecycle end for the tracked run, without abort/replay/liveness ambiguity | `run:end`; complete that run |
| Lifecycle end with explicit cancelled status and `aborted: true` | `run:cancelled`; end that run as stopped |
| Lifecycle error or ambiguous end | `run:unobserved`; remove that run without claiming success or failure |
| Native `command:new` / `command:reset` | Remove conversation state and retain reset protection against late old-run events |
| Schema-1 bootstrap, received/sent message, stop, new or reset packet | Receipt only; never creates or changes a task |

A run can retry after an error. The observer may observe a later classified
start again, but never guesses finality from an error, elapsed time, or message
delivery. Missing starts and unknown terminal run IDs do not invent a task or
complete a different run. Concurrent runs remain independently tracked; ending
one run cannot end another active run in the same conversation. Source ordering,
observer identity, run identity and reset protection reject stale observations.

The task identity is the Gateway **session key**. `session_id` identifies the
transcript and is never used as a run ID. Only `agent:<id>:<conversation>` keys
are accepted; explicit cron, hook, subagent and heartbeat keys are also rejected
by the Swift decoder. OpenClaw remains Preview and lifecycle-only: there are no
Allow/Deny controls, tool-progress claims, terminal fallback or exact-conversation
jump guarantee. Queue loss or a process exit can lose observations; an observed
Running card is not an independently polled Gateway liveness claim.

## Explicit access review, installation and ownership

Connect or Update first attempts installation without a new access grant. If
OpenClaw conversation access has not already been granted to the owned native
plugin, Settings explains that the host can deliver prompts/history and that the
observer reads only metadata. **Allow and connect** retries the original operation
with the explicit opt-in. Cancel, dismissal or leaving Settings releases the
operation without writing connector configuration. Merely opening Settings,
refreshing status, updating or reconnecting never silently expands access. While
the review is open, both the row and the Agent Connections surface retain the
same exclusive mutation owner; other connection edits cannot interleave.

The installer API defaults `allowOpenClawConversationAccess` to `false` and
reports `conversationAccessApprovalRequired` or `nativePluginPolicyBlocked` as
specific errors. An already owned explicit grant can be retained on update.
The installer does not enable globally disabled plugins or hooks, remove deny
entries, or expand restrictive plugin allowlists. Such policies must be reviewed
in OpenClaw by the operator.

The one managed directory remains `~/.openclaw/hooks/dev-island/`. It contains
five marked files: `HOOK.md`, `handler.js`, `openclaw.plugin.json`, `index.js` and
`observer.mjs`. The internal hook subscribes only to new/reset; the native plugin
and internal handler share the observer runtime. Installation owns only:

- `hooks.internal.entries.dev-island.enabled`;
- the exact managed directory entry in `plugins.load.paths`;
- `plugins.entries.dev-island.enabled`;
- `plugins.entries.dev-island.hooks.allowConversationAccess`, after approval.

All files and these configuration edits share preflight, snapshot comparison,
write and rollback. New directories use `0700`; pack files and a new config use
`0600`, while an existing config keeps its mode. Unambiguous strict JSON is
required; comments, trailing commas, duplicate/escaped-equivalent keys and
incompatible containers are refused without rewriting them. Unrelated values
and user-added entry options survive; edited JSON formatting/key order may change.

A same-name entry is not ownership. Legacy hook markers cannot claim an existing
native plugin configuration; a marked native entry is required for that claim.
Foreign managed-file collisions and shadowing native plugin directories are
refused. Update, single-source uninstall and Disconnect All preserve extra files
and unrelated options. Removal deletes only owned files and exact managed keys
and paths. Concurrent changes survive and are surfaced for manual review.

The Gateway must load the observer after an operator-chosen safe restart. Exact
on-disk configuration initially means **Configured**; authenticated decoded
receipt establishes activity for the current listener cycle. Installation,
update, disconnect or listener renewal clears prior receipt evidence. Receipt
does not prove the loaded module version: an old in-memory schema-1 handler can
still report until the Gateway restarts, but it cannot create new task state.
The CLI has no process observation and remains Configured.

## Privacy and transport

Schema 2 contains only `schema_version`, `event`, `session_key`, `observer_id`,
`event_sequence`, and optional `run_id`, `session_id`, `cwd`. Trigger is checked
inside the Gateway and is not transmitted. The session key can itself contain
provider/conversation identifiers and may enter local normalized task history.
Prompt/history payloads, messages, sender/recipient fields, config, bootstrap
files, tool arguments and raw error text are neither inspected nor forwarded by
the observer. It never changes vendor events, prompts, tools, replies or approvals.

The only destination is the authenticated fixed
`http://127.0.0.1:<port>/hooks/openclaw` endpoint. The private authorization header
is descriptor-read with no final-symlink following, regular-file checks and a
fixed-size buffer. Missing, unsafe, malformed or oversized credentials produce
no request. Redirects are refused, so credentials cannot leave for another host.

Vendor callbacks never await credential I/O or HTTP. Only copied primitives enter
the per-session ordered queue, capped at 64 HTTP envelopes. Every accepted start
reserves a terminal slot. Up to 256 reset-only events can be coalesced per session
while queued, retaining their source-time sequence. A later start cannot be
accepted while its session reset is deferred; the gap policy below applies. Each HTTP request
has a one-second abort, never a run-completion timeout. The shared runtime caps
run records at 512 and retains active/reset protection instead of evicting it to
accept new activity. Reset tombstones identify known old run IDs; a new run does
not require a changed transcript ID because a soft reset can preserve it.

If a valid user start cannot be accepted because its queue/run registry is full
or its reset is still deferred, the observer withdraws already tracked active
runs in the same session with `run:unobserved`. That session then suppresses new
starts until a native reset, so completion of a remaining known run cannot imply
completion of an unobserved concurrent run. The gap-session set holds at most
1,024 session keys. A valid native new/reset clears its session gap immediately;
a start arriving while that reset remains deferred creates a gap again.
If another gap would exceed the cap, the observer withdraws
all known active runs and stops accepting all starts until a fresh observer is
loaded by a Gateway restart. A session reset does not clear that global gap.
These bounds trade observation coverage for bounded
state; there is no timer-based completion or hidden polling.

## Verification boundary

Synthetic tests use isolated configuration directories and execute generated
JavaScript against real loopback HTTP. They exercise the metadata-only callback,
user/heartbeat separation, terminal and ambiguous outcomes, retries, run identity,
reset ordering, credentials, transport bounds, privacy filtering, plugin policy,
explicit opt-in, ownership, rollback and uninstall. UI tests cover exclusive
review, cancellation/invalidation and bilingual disclosure. These tests do not
write the user's OpenClaw configuration or restart a real Gateway.

The earlier 2026-09-25 **schema-1** live check safely restarted the Gateway,
verified a changed PID, healthy RPC and one effective internal handler. An
isolated `deliver: false` run produced a Running card and receipt status; native
`sessions.reset` removed the QA card. The Gateway `chat.send` `/stop` path did not
emit `command:stop`. A separate ordinary-main card remained while all activity
counters were zero. That demonstrated the coarse contract's missing heartbeat
classification and missing no-delivery completion; it did not establish the
latest trigger of that unrelated session. No unrelated identity/content was
retained. This historical schema-1 evidence does not validate schema 2.

On 2026-09-26, explicit conversation-access approval installed the five-file
schema-2 pack. The official safe restart produced Gateway PID 51344 with healthy
RPC. Fresh synthetic QA user runs used `deliver: false`, `channel: "webchat"`
and `disableMessageTool: true`. Read-only sampling of each exact QA task row
observed Running → Completed at 7,671 → 9,137 ms in the completion run, and
Running → completed/Stopped at 7,401 → 10,613 ms in the cancellation run.
These are elapsed observation times from each QA command, not performance
benchmarks. Cancellation was confirmed by native `chat.abort` with the exact
session/run IDs and `aborted: true`; the original agent call's final `timeout`
response is not completion evidence. Native `sessions.reset` succeeded for
both QA sessions, and GUI checks confirmed both cards disappeared while
unrelated cards remained. Reset removes live state, not retained task history.

Sanitized evidence is under
`/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/openclaw-native-live-20260926/`.
The observed native task transitions establish activation in the restarted
Gateway; a generic hook receipt alone still cannot prove loaded-code version.
No real heartbeat was triggered for this acceptance. Its exclusion remains
synthetic-test coverage only. OpenClaw remains Preview, and this scoped live
acceptance does not establish overall release readiness or change release gates.
