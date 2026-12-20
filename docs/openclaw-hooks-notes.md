# OpenClaw Preview observer and native approvals contract

## Current runtime acceptance — October 7, 2026

Live OpenClaw is **2026.9.8 / fc23bc8** on **Node 24.21.0**, with Dev Island's
**3.3.0** pack installed through the normal App reconnect flow. The six official
npm plugins (Codex, DeepSeek, Perplexity, ZAI, Brave and Feishu) are pinned to
2026.9.8 and loaded. The physical profile is
`/Volumes/T7 Shield/MacMini/CodexFiles/OpenClaw`; `~/.openclaw` is its parent
directory symlink, while npm directories remain real. Conversation access retains
its existing grant; approval opt-in stays OFF and withdrawn local-source capability
consent remains withdrawn.

Gateway and Node use reviewed direct LaunchAgent definitions preserving the
effective arguments/environment. This avoids the external shell wrapper refused
by macOS's removable-volume policy without changing any privacy grant. Only Node's
standard system logs use `~/Library/Logs/openclaw`; code, plugins and state stay on
T7. Native `gateway/node install --force` recreates the refused wrapper, so routine
maintenance must preserve the direct definitions. Final health checks returned
HTTP 200 for health/readiness and passed authenticated health; the paired local
Node reports 2026.9.8 and is connected. Both services retained their first-start
PIDs without a restart. New memory dreaming and Skill Workshop autonomy are OFF.

The exact production `question.list` helper passed against the live Gateway with
zero pending questions. No real prompt, answer, approval or manual cron execution
was used to verify it. This proves transport, not user answer acceptance or an
updated observer activity receipt. Original scheduled jobs resumed naturally;
two repeated their existing errors and were disabled by native failure protection;
the third stays enabled. None was manually run or re-enabled.

The final data audit passed all 11 databases. The 2,415 baseline history rows
became 360 unchanged retained rows plus three new verified native tasks. Native
retention explains all 2,055 deletions (2,053 initially expired, two later time
boundary rows); no unexplained changes were found. Ten Workshop declarations are
disabled with no executions; dreaming has zero declarations. The complete fresh
T7 backup was rechecked against 90,062 entries and retained after deleting the
inactive internal profile copy (1,866,153,984 allocated bytes) and two incomplete
backup attempts. See `live-data-after-start.json` and `temporary-profile-cleanup.json`
in the live migration evidence directory.

At **11:39:41 UTC**, native config set `agents.defaults.heartbeat.target="none"`
restored the old scheduled-heartbeat no-delivery default. The 9.8 omitted `owner`
default had selected an unconfigured destination. Explicit `none` also suppresses
contextual delivery from old `turnSource` heartbeats; no exact old conditional
setting is available. Config validation and authenticated health passed afterward;
both services kept their original PIDs and run count 1. No task was triggered to
test delivery. The retired global 64K context cap has no guessed replacement.

The universal App installed at **11:49:58 UTC** includes the bounded 512 KiB
package-metadata fix and the nine-field 9.8 preflight adapter. The latter passed
25 affected tests and independent review; all 344 production inputs and 168
packaged files/links matched, and strict deep signing passed. Binary SHA-256:
`949d192570cd292e71702d7b05c5618305ef3f145c4b9fa591ff1a19e708fecc`.
The ordinary App's Settings check showed **“Gateway 可达，更新后的插件活动需要另行确认。”**
Approval remained OFF; no restart or current-plugin activity was inferred.
The final increment includes ordinary questions in the existing once-only reminder
with native expiry and independent request identity. Its 113 affected tests,
localization and independent reviews passed. Ordinary Settings confirmed external
profile storage, no duplicate move action, retained recovery and accurate
unconfirmed-activity guidance. Reminder preference remains OFF and macOS
notifications remain disabled; no real banner delivery is claimed. All superseded
App copies were deleted after UI verification; only the latest installed App and
candidate remain. See `build/openclaw-question-reminders/old-app-cleanup.json`.
Evidence: `build/openclaw-live-migration-20261007/`,
`build/openclaw-package-metadata/`, `build/openclaw-preflight-compatibility/` and
`build/openclaw-question-reminders/`.

All dated sections below describe their recorded checkpoint. Earlier versions,
restoration results and pending migration statements do not describe the current
runtime. Wider alignment limits remain in [vibe-core-experience.md](vibe-core-experience.md):
Codex downstream receipts, Claude active-turn cold recovery, Hermes exact early
failure termination, the historical security receipt gate and real four-vendor
decision acceptance are still unproven.

## Runtime acceptance — October 6, 2026 (historical)

The installed Gateway remains **2026.6.6**, with the existing **3.2.0** managed
plugin. The 2026.9.8 migration passed all five database schema checks, but the
native Doctor then refused an unresolved legacy channel/account and reported
missing provider/plugin migrations. It did not reach Gateway-token repair.
After proving no new task or cron work had arrived, the original configuration,
state and runtime were restored. Gateway health passed and both services resumed.
The original approval opt-in remains off; no credential was rotated or new grant
issued. See `build/openclaw-v9-runtime-preparation/verified-runtime-restoration.json`.

The 3.3.0 adapter and ordinary-question implementation are built and tested, but
are **not active on this Gateway**. Updating the default-profile connection now
checks the exact installed runtime before any write. An incompatible or missing
runtime leaves the existing plugin intact and shows a localized explanation.
This is not a claim of native question-list or answer acceptance.

## Adapter implementation — October 6, 2026 (historical checkpoint)

The managed plugin is now **3.3.0**, reviewed for official OpenClaw
**2026.9.8 / fc23bc8**. Its native approval manager is asynchronous; the adapter
awaits the public commit guard rather than treating a Promise as acceptance.
The previous installed pack is recognized only by an exact seven-file hash
manifest for migration. Historical 2026.6.6 findings below describe earlier builds.

Ordinary text/single/multiple-selection questions use the official public SDK's
question.list/get/resolve/waitAnswer methods and operator.questions scope. The
existing island form retains drafts. A fresh full-record fingerprint precedes
one explicit answer; only its own resolution ID and complete answer receipt
confirm delivery. Secret-store/external URL/unknown forms retain native handoff.
No prompt, synthetic user question, new daemon or persistent answer store is added.

This runtime requires Node 24.16+ (<25) or 26.1+. Helper discovery honors the
verified Gateway LaunchAgent's exact Node executable, including the existing
env-wrapper layout, while leaving global Node links alone. Unknown/writable
service definitions fail closed. Source/SDK evidence and migration conditions are
under `build/remaining-openclaw/`; actual installation is recorded separately in
`build/native-completion/` and `build/openclaw-v9-runtime-preparation/`.


Reviewed against OpenClaw **2026.6.6**, commit
[`8c802aa683510c7f7503597b54c3021733245e59`](https://github.com/openclaw/openclaw/commit/8c802aa683510c7f7503597b54c3021733245e59).
The upstream source and documentation were reviewed on 2026-09-24–25.
Schema 2 observes native user-run lifecycle metadata. Installing this observer
requires a separate explicit conversation-access grant. Its real Gateway
loading, no-delivery completion, exact-run cancellation and QA reset were
verified on 2026-09-26 after that grant. Heartbeat exclusion remains covered
only by synthetic tests; Preview status and release gates are unchanged.

The 2026-09-29 source adds an independently enabled native approvals bridge to
the same managed plugin (manifest 3.0.0). It has isolated protocol, real temporary
Unix socket, and public-SDK loader coverage. **Real Gateway approval delivery and
a user-clicked native decision have not yet been verified.** This new work does
not inherit the observer's earlier live acceptance.

## Current-plugin activity receipt — 2026-10-05, App installed; provider loading pending

Generic authenticated activity remains compatible with old observers. It no
longer confirms that an updated managed plugin reported: only a separate scoped
receipt from an eligible schema-2 native callback may establish that fact. The
optional `plugin_build` identifies the canonical seven-artifact template build,
including the configured port. Explicit placeholder slots avoid self-hashing;
compiled module stamps and per-invocation eligibility prevent old retained or
mixed modules from borrowing a new observer's label. Reset-only and legacy
packets never establish current-plugin evidence. Malformed optional metadata
must not discard otherwise compatible task activity.

The listener captures a private revocable permit after authentication and before
body suspension, carrying the actual serve incarnation and independent activation
scope. Coalescing replaces the event and permit together. Receipt admission and
projection check the same synchronous authority; delayed body, queue, MainActor
or status callbacks cannot repopulate a retired scope. Every token replacement,
including retry within one epoch, invalidates the prior serve. Configuration
operations and accepted noncurrent installation scans invalidate activation.

The single receipt stays in memory, separate from task/history and the existing
persisted restart-request receipt. Settings, onboarding and diagnostics use the
explicit `hasReceivedCurrentOpenClawPluginActivity` fact. Raw activity remains
available through `localHookEventSources`. Accepted restart and reachable Gateway
results cannot create build evidence. UI copy says activity was received from the
current plugin; it does not claim current liveness, completed restart, all old
handlers unloaded, or same-UID code attestation. That receipt increment introduced no new timer, heartbeat, endpoint
or event-time package scan. The subsequent storage slice below adds local
validation; this historical result does not cover it.

The ordinary universal App is installed after 2,044 tests, five stability
wrappers, 20 repetitions of the local HTTP fixture and independent review.
All 409 build inputs matched through packaging. Design, review and installation
evidence: T7 QA `vibe-openclaw-loaded-build-20261005/verification.md`.
The actual vendor plugin still needs its update and normal loading. Real
slow-body timing and a forced same-epoch automatic-retry race were not exercised;
those paths have source/mechanism coverage only. This section does not inherit
the previous observer's live acceptance or establish current-version human
approval receipts.

## External plugin storage — 2026-10-05, installed; real migration pending

The new location resolver supports a real external seven-file pack and dedicated
scanner parent while retaining the original short internal approval socket.
Migration stages the current renderer and preserves existing consent. Durable
recovery finishes source retirement and the atomic two-path edit; updates and
removal resolve the same location. A malformed or unavailable external reference
must never silently recreate a local plugin.

Activity and ready protocol 2 carry the module-evaluation build/profile/generation.
Swift checks live ownership and full storage identity at admission, after actor
work and at actual socket sends. A shared one-second local check maintains idle
observations. JS permanently retires on source/binding drift it observes, but
standard Node APIs do not independently inspect Darwin noowners. After a
Swift-only volume failure, later events require full fresh validation. No offline
transient-volume guarantee or recall of already sent decisions is claimed.

The prior installed App and vendor evidence above remain separate. This slice
has not yet completed integrated tests, packaging or actual Gateway acceptance.
Evidence is tracked in T7 QA `vibe-openclaw-external-storage-20261005`.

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
  for it to drain. Dev Island can submit this request after the user explicitly
  chooses the safe-restart action in the app. It never restarts automatically.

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
by the Swift decoder. The observer remains Preview and lifecycle-only. Separate, explicitly enabled
native approvals are described below; the observer still makes no tool-progress
claim and has no terminal fallback. Queue loss or a process exit can lose observations; an observed
Running card is not an independently polled Gateway liveness claim.

On an explicit task click, a supported default local profile opens the official
Control UI at `/chat?session=<percent-encoded native session key>`, preserving the
configured port and ordinary `controlUi.basePath`. The URL contains no credentials
and starts no agent request. The managed installation and bounded strict JSON
configuration must still be valid. Disabled Control UI, TLS, remote/custom nonlocal
binds, unknown binds, includes, endpoint environment overrides and dotenv profiles
keep the existing app-activation fallback; Dev Island does not guess runtime
endpoints or alter certificate trust. Inert tests/previews do not read the user's
OpenClaw configuration through this jump path. This does not establish a native
desktop exact-chat URL or prove that the Control UI is currently reachable.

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
seven marked files: `HOOK.md`, `handler.js`, `openclaw.plugin.json`, `index.js`,
`observer.mjs`, `approvals-protocol.mjs` and `approvals.mjs`. The last two files
implement native approvals independently of schema-2 lifecycle HTTP. The internal
hook subscribes only to new/reset; the native plugin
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
on-disk configuration initially means **Configured**. Generic authenticated
receipt establishes lifecycle-channel activity only; the 2026-10-05 increment
above requires its separate scoped current-plugin receipt for connection
confirmation. Installation changes and every listener serve replacement revoke
that evidence. Old in-memory handlers can still report and remain compatible,
but schema-1 activity cannot create tasks or current-build evidence. Even a new
build receipt does not prove all handlers unloaded or ongoing Gateway liveness.
The CLI has no in-process receipt and remains Configured.

## Native approvals: separate explicit opt-in

The App preference is off by default. Enabling it explains that command/plugin
approval details will be displayed on this Mac and that only the user's explicit
**Allow once** or **Deny** is returned. The existing conversation-access grant is
not consent to make decisions. Updating the source files does not enable this
preference; the updated plugin must first be loaded through the operator's
existing safe-restart action. No launcher, extra process, browser extension,
public TCP endpoint, copied Gateway credential, or additional device identity is
introduced.

The plugin registers a passive service only in the host's `full` registration
mode. It listens at `~/.openclaw/hooks/dev-island/runtime/approvals.sock`, under
same-user, non-symlink `0700` directories with a `0600` socket. The runtime socket
is not part of the seven-file source transaction. A second App cannot take over
a connected owner. App hello is required before the official
`createOperatorApprovalsGatewayClient` is created or started. Disconnect, stop,
missing heartbeat, unsupported data or source replacement withdraws that native
approval client. Startup and late factory work are fenced and joined on cleanup.

The App checks the four permission-bearing source files against their exact
rendered bytes, verifies the socket's kernel UID/PID and process start identity,
and checks the reviewed local Gateway installation. Source/directory/socket and
peer identity are rechecked before writes. Node does not expose public peer-UID
inspection on Unix sockets; its side relies on private path/socket permissions.
This is a same-user trust boundary, not isolation from hostile software running
with the user's full credentials.

The bridge uses BE32-length-prefixed UTF-8 JSON (protocol 1). A complete snapshot
contains at most 64 entries and fits one 256 KiB frame. Each accepted App gets a
fresh instance UUID; monotonically increasing snapshots completely replace the
current queue. Both `exec` and `plugin` approval lists are reconciled so a helper
cannot silently consume one kind without displaying it. Requested/resolved events
and sequence gaps invalidate an in-flight list pair. Expiry removes clickability
without claiming success.

Only display fields cross the socket: full native ID, kind, session key when
present, revision, times and offered once/deny choices; execution command, host,
node identifier, cwd and warning; or plugin title, description, severity and tool
name. Commands are the native sanitized representation. Raw argv, environment,
source routing and arbitrary request objects are not forwarded, persisted or
logged. A bounded canonical digest covers the complete native request in memory,
including undisplayed policy fields, so an old click cannot authorize a changed
request. The bridge does not offer persistent `allow-always` grants.

A decision first reconciles both lists, then arms one short-lived opaque
submission UUID. The official helper calls the namespaced
`dev-island.approvals.resolve` method registered at `operator.approvals`. The
handler accepts only its own helper connection and the live App generation,
consumes the one-use permit, and uses the **public typed**
`GatewayRequestHandlerOptions.context` manager methods. On 2026.9.8,
`getLocalSnapshot(fullID)` rechecks the complete revision and choice before awaiting
`resolve(fullID, choice, resolvedBy, { guard })`. The public native-compatibility
guard rechecks the exact record, revision, expiry, App generation and connection
authority at the asynchronous persistence boundary. Only a true resolved result,
followed by the bridge's event handling, can confirm; a Promise alone cannot.
It avoids the ordinary resolve RPC's prefix lookup entirely and broadcasts the
native resolved event to the native eligible clients.
No private module or unrestricted RPC forwarding is used.

Receipt states distinguish confirmed, handled elsewhere, changed, unconfirmed
and unavailable. A disappearing record is not evidence that this App's submission
succeeded; confirmation is not evidence the underlying command ran successfully.
Timeout/drop after a possible native call is unconfirmed. Attempts retain bounded
tombstones across App reconnects and are never automatically replayed.

The current reviewed scope is **OpenClaw 2026.9.8, default local/loopback profile** and
execution requests explicitly targeting `host=gateway`. Remote/overridden/TLS
profiles, node or unspecified execution hosts, enabled `approvals.exec/plugin`
forwarding, unknown/unrenderable data or capacity overflow withdraw the helper
and return the user to OpenClaw. No automatic denial is sent. The native channel
forwarder and iOS extra resolved callbacks are private SDK callbacks; this bridge
does not claim all private side effects are equivalent. Ordinary questions use
the separate official `question.*` path described above. Secret, external and
unknown forms retain native fallback; `chat.send` never manufactures an answer.

Isolated Node fixtures cover projection/revision privacy and bounds, exact-ID
versus longer-ID collisions, both approval types, eligibility, one-use permits,
wrong-helper calls, framed partial/coalesced input, single owner, confirmed and
lost replies, no replay across reconnect, late factory and startup cleanup,
list/event races, sequence gaps, unsupported hosts, source replacement and
preservation of foreign endpoints. The generated entry statically imports the
public SDK before injecting helper functions: a lazy import was found to bypass
the host's alias after native entry loading and has been corrected. An isolated
smoke loaded the actual public SDK with the installed Jiti and host-equivalent
options and registered the passive service/method; it never started the service,
helper or Gateway client. Full real Gateway loading and explicit user-clicked
approval acceptance remain separate pending checks.

## Explicit safe-restart action

The following 2026.6.6 checks are historical. The current 2026.9.8 runtime,
512 KiB metadata limit and nine-field preflight adaptation are recorded in the
October 7 checkpoint above; their verified read-only connection result does not
establish a new safe-restart or activity receipt.

The in-app action invokes the reviewed official CLI with the fixed arguments
`gateway call gateway.restart.request --params '{"reason":"gateway.restart.safe"}' --json --timeout 8000`.
This reaches the same native safe coordinator as `gateway restart --safe`, with
the same least-privilege `operator.admin` scope and no deferral bypass. The
installed 2026.6.6 implementation was
re-read on 2026-09-29: `src/cli/daemon-cli/lifecycle.ts` submits
`gateway.restart.request`; `src/infra/restart-coordinator.ts` returns
`scheduled`, `deferred` or `coalesced`. This is a restart **request**, not a
completed restart or plugin-load acknowledgement. Busy work remains owned by
OpenClaw's drain logic. Dev Island does not use `--force`, `--skip-deferral`,
plain service-manager restart, synthesized terminal input or automatic retry.

The worker rechecks the owned seven-file plugin, its existing access grant and
plugin policy before execution. Only the default local, non-TLS Gateway profile
is supported for this action; remote/custom-TLS configurations remain an
operator-owned native workflow. Its WebSocket destination is pinned to local
loopback and the validated configured port. Default profile and config paths
are explicit, inherited profile/URL/Node options are not passed, and shell-env
fallback is disabled. OpenClaw's explicit URL override intentionally ignores
config credentials. For this one local command, Dev Island copies the matching
inline token or password from the same verified default configuration into the
isolated child's native credential environment variable. Credentials never enter
arguments, logs, diagnostics or a new file. Secret references, environment
placeholders and unsupported authentication modes remain native-managed; the App
reports authentication unavailable before sending a restart request.

CLI discovery is limited to standard user npm and Homebrew bin locations. The
resolved launcher must be a user/root-owned non-group/world-writable executable
`openclaw.mjs` beside a strict package manifest naming `openclaw`, its expected
bin entry and the exact reviewed `2026.6.6` version. Node is independently
resolved from standard local/Homebrew locations. These are local user-owned
executables, not signature-verified binaries; arbitrary PATH shims are not run.
An unknown version stops the in-app action rather than trying another install.

The child has closed stdin, discarded stderr, a 16 KiB stdout bound and a
10-second process deadline with process-group cleanup. Strict JSON results are
reduced to categorical outcomes; raw preflight output can contain task titles
and is never logged or displayed. Scheduled, deferred and coalesced outcomes
remain awaiting actual hook activity. Timeout, output overflow and malformed
results can occur after a request was accepted, so they must not be described
as proof that no restart was scheduled. Leaving the UI does not cancel a
request already owned by the Gateway. The UI re-reads installation state and
only new authenticated hook receipt can establish reporting activity.

Isolated regression fixtures exercise exact arguments, profile/environment
isolation, closed input, native request outcome mapping, package/version
discovery, revoked access, local-only target checks, relocated profiles,
timeouts and output limits. The fixtures do not execute the user's CLI or
restart the real Gateway. This new button does not add another launcher or
change the existing live schema-2 acceptance boundary below.

On 2026-09-29 the new wrapper's first read-only native preflight exposed an
authentication compatibility issue: `OPENCLAW_GATEWAY_URL` intentionally makes
the official CLI ignore credentials in config. The wrapper now selects the
matching inline credential from the same validated config snapshot and supplies
it only in the isolated child environment. Fifteen Core and 42 affected AppLib
tests passed. A linked probe reused the production authentication helper and
bounded process runner for one official `gateway.restart.preflight` call against
the real 2026.6.6 default Gateway: exit 0, safe true, no blockers and all five
activity counts zero at that sample. Only categorical/count evidence was
retained in `qa/vibe-experience-20260929/openclaw-production-preflight-verification.json`
under the T7 QA root. It did not invoke restart or establish observer reload.

The user's subsequent App action exposed a separate 2026.6.6 CLI output issue:
the lifecycle command routes its successful JSON through console logging to
stderr in JSON mode. The bounded runner deliberately discards that diagnostic
channel, so the UI showed an unknown result although native restart handoff
metadata aligned with the action and the replacement Gateway was healthy.
The App now calls the same official `gateway.restart.request` method through
`gateway call`, whose `writeJson` path writes directly to stdout, and decodes its
native `status` field. This preserves strict JSON and discarded diagnostics.
Eight isolated official-CLI cases compared scheduled/deferred/coalesced and
connection-loss behavior for both command paths; params and `operator.admin`
scope matched. The updated 50-test run passed. No retry is made after a lost
response. See T7 `qa/openclaw-cli-restart-output-20260929/verification.md`.

The repaired ordinary App then passed one real in-app request check: the UI
showed “Safe restart requested. Activity will confirm the connection.”, and
read-only native status confirmed Gateway PID 81256 → 84730, version 2026.6.6,
loaded/running and RPC healthy at 2026-09-29T13:49:04Z. No automatic retry or
synthetic model conversation was used. The row correctly remained awaiting
actual observer activity rather than claiming the integration was reporting.

## Privacy and transport

Schema 2 contains only `schema_version`, `event`, `session_key`, `observer_id`,
`event_sequence`, and optional `run_id`, `session_id`, `cwd`. The manifest-3.1
child packets additionally carry `parent_session_key` and `parent_run_id`;
they contain no working-directory, task-text or child-label field. Trigger is checked
inside the Gateway and is not transmitted. The session key can itself contain
provider/conversation identifiers and may enter local normalized task history.
Prompt/history payloads, messages, sender/recipient fields, config, bootstrap
files, tool arguments and raw error text are neither inspected nor forwarded by
the observer. It never changes vendor events, prompts, tools, replies or approvals.

The observer's only destination is the authenticated fixed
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

## Explicit user-spawn activity (2026-10-05, manifest 3.1.0)

The generated plugin now observes a narrow subset of direct subagents using
public SDK contracts in the installed official OpenClaw 2026.6.6 package:

- `dist/plugin-sdk/hook-types-BG29kyNq.d.ts`, `PluginHookSubagentSpawnedEvent`
  and `PluginHookSubagentContext`: `event.childSessionKey`, `event.runId` and
  `context.requesterSessionKey` identify child run and direct parent session.
  The context's `runId` is the child run, not the parent run.
- `dist/openclaw-tools-C0nKaVVY.js`, the `spawnSubagentDirect` call site:
  post-launch `subagent_spawned` is followed by an accepted `sessions_spawn`
  result containing the same child session key and run ID in `result.details`.
- `dist/selection-BP0T9R9I.js` and `dist/hook-helpers-B1pwlijz.js` dispatch
  `after_tool_call` with the actual caller's run ID and session key. The
  sanitizer preserves the accepted result's categorical status and identities.
- `dist/subagent-registry-BeWX0MLH.js` dispatches `subagent_ended` with exact
  child run/session identity, parent session identity and categorical outcome.
  The public hooks documentation names spawned/ended as observation hooks.

An existing parent card alone is insufficient evidence: heartbeat work can
share an ordinary main session key. The observer joins the native spawn with
the accepted tool result using child run, child key and parent key. It then
requires the exact parent run to still be an admitted, active `trigger=user`
run. Swift repeats observer, active-parent-run and source-sequence admission.
No title, directory, key substring or timing heuristic establishes parentage.
The child-key shape check only rejects malformed native keys.

The three additional registrations are `subagent_spawned`, `after_tool_call`
and `subagent_ended`. They return no hook mutation. Although the host passes
complete tool event objects, the handler reads only tool name, run/session
identities, `result.details.status`, `result.details.childSessionKey` and
`result.details.runId`; it ignores params, content, labels, errors and all
channel/model fields. The existing host conversation-access grant is unchanged;
these three hooks are not in the SDK's conversation-hook gate list. No new
plugin configuration field, network destination or decision method is added.

The process-local admitted-child cache has 128 entries and never evicts active
children or terminal tombstones. A separate unjoined staging cache has 128
entries. Background-only hooks without an active user root consume no staging
capacity. Staging eviction can lose an early terminal, so it disables new joins
for every known parent turn in that session, including inactive retryable turns;
a fresh user turn can recover after old
staging is released. This loss never turns an ended child into Running. Root
run records carrying this loss guard cannot be evicted by the bounded root
registry; otherwise an old run retry could lose the guard under pressure. Root
reset frees that owner's join slots while native root-run reset tombstones
reject old results. Every
published child start reserves its terminal queue slot, and children share
the parent's ordered HTTP queue. Swift uses a separate 128-entry table capped
at 32 children per owner; child pressure cannot evict root sessions. Invisible
terminal/expiry tombstones remain until their owner disappears. The displayed
child ID is its actual native session key, so an independently observed native
approval retains its identity and remains reachable outside family disclosure.
Parent relations and child activity are transient and never become a history
parent relation.

`outcome=ok` means this response ended and displays **Response finished**;
`error`/`timeout` displays failure without retaining native error text.
Other outcomes withdraw activity without claiming success. Root reset,
unobserved root removal and observer replacement retire attached children.
An unobserved run retires only its own children when another user run is
concurrently active in the same parent session; reset and coverage gaps apply
to the whole affected session.
Terminals do not mutate the parent's status or create an unseen child.

Coverage is intentionally limited to the initial run of a directly spawned
subagent whose parent user run remains active when the join is admitted.
Direct `/subagents` commands, nested spawns, ACP sessions, reused child-session
runs, joins arriving after the parent ends, and reset/delete notices without
an exact run identity are not promoted into new activity. Capacity or delivery
loss can omit activity and is never completion evidence.

`OpenClawNativeObserverTests` provides isolated Node fixtures for metadata-only
reading, exact joins, same-key heartbeat exclusion, source identity mismatch,
out-of-order completion, reset, queue ordering and cache saturation.
`OpenClawSubagentObservationTests` covers Swift identity, independent status,
ordering, bounds, expiry and reconnect handling. These are synthetic checks;
the 3.1 plugin has not been installed or restarted in the user's Gateway by
this implementation step, and no new real subagent acceptance is claimed.
