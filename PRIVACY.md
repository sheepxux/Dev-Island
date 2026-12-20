# Dev Island Privacy Notice

> Engineering-verified draft for owner and legal review. This file is not a
> substitute for legal advice and has not been published as a new policy.

Last updated: December 17, 2026

Dev Island is a local-first macOS application. The Dev Island maintainers do
not operate an account system, advertising network, product-analytics service,
or developer-controlled crash-reporting backend for the app. Some features do,
however, communicate with services that the user chooses to connect. This
notice distinguishes local processing from those third-party connections.

## 1. Data processed on your Mac

Dev Island may process:

- agent and session identifiers;
- task titles, status, phase, timestamps, and source URLs;
- waiting messages and progress messages;
- permission-request details, including the allow rule Claude Code suggests
  for a request, Claude Code questions, options, answers, and
  `ExitPlanMode` plan Markdown;
- bounded terminal host, TTY, and tmux pane hints used only to return to an
  active local CLI session and to notice when that terminal no longer runs it;
- optional Codex rate-limit percentages, window lengths, reset times, and the
  provider event timestamp when you enable **Local Usage Insights**;
- optional Claude Code rate-limit percentages and reset times, received as
  Claude Code's status line command, when you enable **Claude Code Usage**;
- optional Antigravity quota percentages and reset times, received as the
  Antigravity CLI's status line command, when you enable **Antigravity Usage**;
- transient Codex Hook metadata returned by the on-device official App Server
  while Dev Island checks whether its exact Hooks are enabled and trusted;
- when you explicitly run the engineering readiness command, bounded local
  Claude Code/Codex version output and an ephemeral loopback challenge used
  only to report low-cardinality readiness states;
- connector configuration state and notification preferences; and
- two local Boolean launch-health markers recording only whether a prior
  process started and reached AppKit's normal termination callback; and
- app version, macOS version, architecture, and aggregate session counts when
  you explicitly copy or save a diagnostic summary.

Local Claude Code, Codex, Cursor, preview Gemini CLI, preview Qwen Code,
preview GitHub Copilot CLI, preview Kimi Code CLI, and preview Hermes Agent
hooks send data only to Dev Island's loopback
server at `127.0.0.1`. These CLIs may supply the Hook command with a complete
forward-extensible event payload, which may momentarily include a prompt,
response, transcript path, notification title/message, tool input, permission
suggestions, assistant output, error message/stack, or future fields; Dev
Island retains only the normalized task fields it needs and does not log or
persist the raw body. Copilot Preview additionally discards vendor-authored
notification text and stores only a fixed approval/input category message.
Kimi Preview likewise discards prompt, tool input, permission display/result
text, and error messages; only an allowlisted error category and fixed approval
copy can enter normalized state. Kimi's native UI remains the only approval
surface.
Hermes turn IDs guard in-memory event ordering and bounded activity checks: delayed callbacks from an
observed superseded turn cannot replace the newer turn. They are not written to
task history; session finalization and existing stale cleanup discard the cache.
Missing turn IDs retain legacy ordering and do not prove a terminal outcome.
Hermes Preview's bundled native plugin runs inside Hermes and copies only
allowlisted metadata before loopback transit: fixed event, bounded session ID, optional official turn ID (at most 256 UTF-8 bytes),
optional absolute cwd, strict completion/failure/interruption Booleans and the
fixed `smart` approval-surface marker. It does not serialize prompts, history,
tool input, approval commands or raw errors. Each payload is at most 16 KiB;
a daemon queue holds at most 64 payloads, with a one-second total HTTP deadline
and at most 8 KiB of response headers before the next request. No response body
is retained, no proxies or redirects are followed, and there is no raw-payload fallback.
Missing or unsafe credentials, malformed metadata and a revoked runtime marker
send nothing; saturation can lose observation without blocking Hermes. Approval
stays in Hermes unless the separate native approval option below is enabled.
Automatic smart decisions do not create human attention.
The app keeps only source and receipt time in memory for connection activity.
An exact, enabled native plugin and a real authenticated event are required to
show Connected; configuration disabled by the user overrides earlier receipts.
Desktop recovery and history do not count. Configuration operations and listener
restarts clear prior evidence; freshly arriving activation events remain valid.
For an exactly installed and enabled default-profile Hermes plugin, Dev Island
can recover missing running cards at startup, wake, or an explicit connection
retry. It reads bounded default-profile process and Desktop-session registries,
checks process identity, and asks the running local Hermes backend for
`session.active_list`. The short-lived loopback HTTP/WebSocket exchange uses
Hermes' native session token only in memory. Its response may include titles
and short message previews; these are discarded. Only matching Desktop
session IDs and categorical activity are used. Idle sessions, historical
records, and pending approvals are never restored as running tasks. While recovered
cards remain, the same bounded probe runs serially every 15 seconds to check only
those recovered identities for display. Confirmed idle or missing sessions are
removed without a success or failure claim. Unavailable reads hide recovered cards
and allow at most three retries due after 5, 15 and 30 seconds, subject to the
shared probe's 15-second minimum start interval; repeated conflicting
Hook updates also end a stale recovery cycle. Hook ownership, sleep, disconnect
or shutdown cancels the affected recovery. With no recovery candidates, no refresh
timer remains. The probe does not send prompts, resume conversations or grant
permissions; raw responses and native credentials are not persisted or logged.

For a newly loaded compatible Hermes observer, Desktop events may also include
the sender's process ID and process start time. These fields are generated inside
the plugin, kept only in memory and matched against the already-validated local
Desktop backend and session lease. They are not added to task history, diagnostics
or logs. Older observers and events without a valid turn or Desktop origin keep
their existing behavior and do not start this additional check.

For at most 16 matching Hook-owned running tasks, Dev Island can reuse the same
read-only runtime probe to check whether a previously witnessed active runtime
has become idle. It requires two separate idle observations and unchanged task,
turn and runtime identities before silently removing the old running card from
the activity view. This does not create a success, failure, notification or new
history entry. Absence, an initial idle observation or an unavailable read is not
an outcome. New accepted activity restores the card; approvals, new turns, sleep,
identity changes and disconnect invalidate earlier observations.

Recovery and these checks share one serial probe, with read starts at least 15
seconds apart. Hook checks normally run every 30 seconds while eligible; initial
witness and unavailable retries are limited, and each task/turn has at most 244
attempts over two continuous hours. At most 4,096 task/turn budget identities are
retained in memory for the App run; repeated events, sleep and reconnect do not
reset them. No eligible candidate means no refresh timer. The native status API
has no turn identity or queued-work field, so this check cannot recover exact
results or guarantee visibility of new work whose Hook never arrives.

Hermes Settings also offers an explicit **Move plugin files…** operation. It
moves only the reviewed Dev Island payload to an existing private folder chosen
on an external disk and leaves a narrowly validated managed-leaf symbolic link in
the Hermes profile. File ownership must be enforced by that disk. No volume
ownership setting is changed automatically; unavailable or replaced storage does
not create an internal fallback. Normal update, disconnect and bulk removal use
the same bound location. Relocation and relocation recovery never enable, load, launch or
restart Hermes and never rewrite its configuration or approval policy. Recovery
of a removal you already requested may finish that removal’s narrow configuration
edit, only when the file still matches the recorded original fingerprint or the
exact planned result. Other changes stop recovery; no enabled configuration is
restored from an archive.

The chosen external folder holds private payload files, a location binding and a
bounded migration journal/rollback archive. A single external cleanup receipt
binds any final directory removal to the same identities after an interruption.
The records contain the profile path,
volume and directory/link identity, file metadata and digests; the archive holds
only reviewed plugin bytes and narrowly recognized Python cache files. Cache
bytes are never loaded or copied into the active payload. The journal stores only
a configuration fingerprint, not a configuration-body backup, credentials or
conversation content. The records stay local and are not included in diagnostics,
logs, task history or notifications. A recovery action requires selecting the
original destination; another disk or mismatched record fails closed.

Before commit, the App retires old Hermes activity projections and revokes native
approval work without changing the feature preference. Requests bind to their
original full configuration, payload and storage fingerprint, so a later valid
replacement does not authorize an old click. The observer also checks its original
source/marker and external location; replacement or loss of the original mount,
ownership enforcement or binding stops subsequent sends. Already sent activity or
decisions cannot be recalled. Storage guidance does not treat generic activity or
Desktop recovery as proof that Hermes has freshly loaded the external plugin.

The optional **Handle Hermes approvals on the island** control is off by default
and asks for separate confirmation before enabling. The app verifies the
reviewed Desktop/backend installation and live default-profile process and
session lease, then reads native `approval.pending` only for already-running
sessions whose native status is Waiting. Pending request IDs, full commands,
descriptions, offered choices and policy fields are bounded and kept in memory
for local display and change detection; they never enter logs, SQLite,
diagnostics or notifications. Compatibility checks read bounded installation
metadata and reviewed source hashes, process identity, command-line identity
and selected runtime environment fields, without retaining unrelated values.
Only an explicit **Allow once** or **Deny** click sends `approval.respond` with
the exact native request ID, after rechecking its payload and live identity.
The request never selects `all`, session-wide or permanent permission. Only an
exact one-request native acknowledgment produces a confirmation receipt;
lost responses are not retried. This does not start/resume a conversation or
modify Hermes trust or approval policy. Native tokens and approval content are
memory-only. Disable, disconnect and sleep cancel reads/writes and clear the
display; an already delivered decision cannot be undone. Only the enabled
preference is saved in application settings. Checks are event-driven, with no
periodic approval polling or separate launcher.
Before accepting any state-changing local Hook request, Dev Island requires a
fixed browser-preflight marker and a separate 256-bit random authorization
value that rotates whenever the listener starts or retries. The value is kept
only in memory and in the current user's private
`~/Library/Application Support/island-app/local-hook-authorization.header`
file (maximum 128 bytes, mode `0600`). The managed Hook launcher reads that file
directly, and the OpenCode plugin stores only its path and reads a bounded
slice. The value is never written into Agent configuration, plugin source,
process arguments, SQLite, logs, copied/saved diagnostics, or a remote service.
This prevents another macOS user from forging local Hook writes; processes
running as the current login user remain inside the local-user trust boundary.
The preview OpenCode integration filters data inside its dependency-free plugin
before loopback transit. It sends only schema version, one of seven event
categories, session ID, cwd, an allowlisted `busy` / `idle` / `retry` status,
and bounded terminal/tmux headers. It does not send titles, prompts, messages,
tool arguments, permission metadata, or raw errors. Its one-second request is
not awaited and failure is ignored. Dev Island does not modify OpenCode's
`permission.ask` output; OpenCode remains the only approval surface.
The preview OpenClaw native observer requires an explicit conversation-access
grant. OpenClaw can then supply its hooks with prompts and conversation history.
Dev Island ignores that payload and reads only run ID, session/transcript identity,
workspace path and trigger metadata. Only a native user-triggered run creates a
task; heartbeat, cron and other non-user or unknown triggers do not, even when
sharing an ordinary conversation key. The observer watches native lifecycle
categories to complete a known run or report explicit cancellation. An ambiguous
error/end removes that run without claiming success or failure. Message delivery
and elapsed time are never used to guess execution state. Old schema-1 packets
provide receipt evidence only and cannot create or change task state.
Before loopback transit, the observer copies only schema version, event category,
session key, observer ID, sequence number and optional run ID, transcript session
ID, cwd and an optional fixed-format managed-plugin build identifier. Session keys may contain provider/conversation identifiers and may
enter local normalized task history. Prompt/history bodies, messages, sender or
recipient fields, configuration, bootstrap files, tool input and raw errors are
not inspected or sent. The observer never modifies OpenClaw events, prompts,
tools, replies or approvals. Delivery goes only to authenticated numeric loopback, is unawaited
and ordered per session, with at most 64 pending events and a one-second HTTP
abort. Every accepted start reserves a terminal queue slot. The run registry is
capped at 512 records and pending reset-only events coalesce per session up to
256 records. A capacity/deferred-reset gap withdraws known active runs in that
session without a completion claim and suppresses new starts until a native reset.
At most 1,024 gap-session keys are held; exceeding this limit withdraws all known
active runs and stops new observations until a fresh observer is loaded by a
Gateway restart. Active/reset protection is not evicted to make room. No background
polling or completion timeout is introduced. The observer reads the same bounded
private authorization Header file; no credential is embedded in its source or OpenClaw configuration.

A separate memory-only receipt distinguishes activity from the current managed
plugin from generic authenticated activity. The plugin's build identifier is
compiled from the seven managed artifacts and carried by coherent native callback
paths; it is not read from newly updated files during activity. Dev Island retains
only a bounded category and revocable listener/configuration receipt, not peer
build strings in tasks, history, logs or preferences. Configuration changes,
listener replacement and shutdown invalidate the receipt. This historical fact
proves neither ongoing Gateway availability nor that all old handlers unloaded,
and is not code attestation against another process running as the same user.
No new network heartbeat or network destination is added. Storage validation
below adds bounded local file checks before activity admission and during idle
monitoring.

OpenClaw Settings offers explicit external plugin migration and recovery. The
move archives the exact reviewed old plugin and installs the current seven-file
plugin in a private external directory, atomically edits only its two discovery
paths, and preserves enabled flags, allow/deny and conversation permissions.
The internal profile retains only the existing short-path runtime/socket shell;
no plugin leaf symlink or internal source backup is created. Recovery finishes
an already requested move, update or removal; it does not restore authorization
from archived configuration. No configuration body, credential or conversation
content is archived. External records contain bounded profile/location identity,
file/configuration fingerprints, discovery-path ownership and transaction state.

The App independently validates live volume ownership, source/location identity
and the claimed module generation before accepting activity and before sending
approvals, including inside the socket write queue. After a valid observation,
one shared local check runs at one-second intervals, stops on sleep/reset/exit,
and withdraws invalid observations without inventing completion. UI getters do
no filesystem I/O. The generated plugin captures its loaded identity at module
evaluation and permanently retires on observed source/binding drift. Standard
Node APIs do not independently verify Darwin ownership enforcement: a transient
volume change while the App is offline or between checks is not detectable.
A later valid event may be admitted after full verification; sent decisions
cannot be recalled. These checks do not prove Gateway liveness or attest code
against another process running as the same user.

The separate **Handle OpenClaw approvals on the island** option is off by default
and requires explicit confirmation. The existing managed Gateway plugin provides
an owner-only local Unix socket; connecting with this option enabled starts the
official approvals client inside that Gateway. No new launcher or authentication
token is passed to the app. This is a same-user boundary, not isolation from other
programs already running as that user. The app verifies the socket and Gateway
process and accepts bounded command/plugin details, execution location, request
identity, choices and expiry. Source payloads and revisions remain in memory;
only display fields enter the app, not the complete raw source object.
An explicit once/deny click is bound to the displayed revision. A registered
official Gateway extension uses exact native records and resolves that record
without prefix matching; online native clients receive the resolution event.
Unknown results are not retried. Remote-node and enabled approval-forwarding
configurations remain in the native application. Commands, descriptions, native
tokens, decisions and protocol frames are not logged or persisted; only the
enabled preference is saved. Disable, sleep, shutdown and socket loss stop the
approval client and clear pending display. Already-delivered decisions cannot
be undone. Reconnection reads a fresh queue; periodic connection heartbeats do
not make a decision or start a conversation.
When an exact Codex configuration is present, Dev Island may start a
short-lived OpenAI-signed Codex App Server process solely to call `hooks/list`.
The bounded response can momentarily include metadata for unrelated Hooks, but
only the aggregate activation result for Dev Island's exact definitions leaves
the probe. The response is not networked, persisted, logged, or copied to
diagnostics and is best-effort erased from memory after the check. The probe
cannot modify configuration or trust, and it does not start a Codex thread.
Separately, **Review and Authorize** shows only Dev Island's exact Hook commands
and events for explicit user confirmation. On a supported signed Codex version,
that action reads the user configuration revision, rechecks the reviewed
definitions, and asks the official local `config/batchWrite` API to save only
their vendor-provided trust keys and hashes. Revision checks reject concurrent
configuration changes, and a fresh `hooks/list` verifies the result. Other
Hook trust records remain intact. Opening Settings or monitoring tasks never
authorizes Hooks. Review contents and configuration responses stay in memory;
only the consent records are saved in Codex's own configuration.

**Codex task monitoring is independent of Hooks and enabled by default.** It
reads bounded local session JSONL records under `~/.codex/sessions`, including
older conversations that were recently resumed (or under `$CODEX_HOME/sessions`
when that variable names an absolute path). Files are read
only when macOS reports a change under that directory (one filesystem-event
subscription plus event-only watches on at most 64 already-discovered files,
coalesced within one second), a shown row is due to expire,
or a pending bounded read or monitoring recovery needs to finish. There is no
periodic polling timer. Each pass reads at most 2 MiB from at most 64
files, and directory discovery examines at most 8,192 entries and skips
symbolic links. File watches retain only candidate paths and event-only
descriptors in memory while monitoring is enabled; they do not read contents.
Change callbacks never record event paths. Between passes the monitor keeps at
most one unterminated record (up to 256 KiB) and a 128-byte identity prefix per
tracked file in memory, nothing on disk. Raw records may transiently contain conversation content;
only session ID, project directory, source timestamps, response status, and a
title of at most 120 characters / 512 UTF-8 bytes are retained. For the row's
"You: …" line the monitor also keeps in memory the first line of the latest
message you wrote (at most 80 characters / 320 UTF-8 bytes; pasted blocks,
messages the Agent wrote itself and a bare "continue" are skipped); unlike the
title it is never written to task history, notifications, logs or diagnostics,
and it goes when the session leaves the island. Claude Code's prompt Hook supplies
the same one line for Claude Code sessions, kept the same way. To show it on the
session row, the monitor also keeps in memory the model name and reasoning effort
Codex records for the latest turn, when each is a short plain identifier, and,
for the optional output speed, the output-token count Codex records for each
reply and the times of the reply's records (not their content); they are never
written to task history, notifications, logs or diagnostics. The title may
come from the first user message and can enter the existing local task history
and user-enabled notifications. This excerpt can contain whatever the user
wrote, including sensitive text. Apart from the bounded checklist and tool activity below, monitoring does not separately extract or
store complete prompts, assistant responses, reasoning, tool arguments, or
credential fields, and does not transmit session content. The separately optional
completed reply recap below is the only final-response extraction path.
Settings can disable monitoring and clear its live observations; existing task
history follows its existing retention controls. Logs never create approval
requests, and pending real Hook decisions always take precedence. Historical
discovery is silent; archived session files are not restored.

**Codex task checklists.** Enabled with task activity by default and independently
switchable in Codex settings. The existing reader retains step text and reported
progress only after matching a current turn's `update_plan` call with its exact
successful tool result. A complete observed start is required; skipped records or
an incomplete tail suppress the checklist. Each checklist has at most 32 steps
and 8 KiB of text; at most 64 checklists remain in memory. Text can contain private
project information. No new directories are read, and steps never enter SQLite,
notifications, logs, diagnostics or support exports. New turns, failures, removal,
disabling checklists/monitoring and quitting clear the text. Turning checklists
off also discards pending step text and stops extracting it. Re-enabling accepts
subsequent confirmed plan updates; it does not refill the disclosure with old
steps or restart an eligible final reply preview. The preference wakes the
existing bounded reader pass without adding a reader, read root or polling timer.
After a response ends,
the reported steps remain for at most five minutes and are never automatically
marked complete. Current, fully bound plans may be restored from the existing
bounded read on launch; this does not create a notification or approval.

**Codex tool activity.** Enabled with task activity by default and independently
switchable in Codex settings ("Tool activity"). While a turn runs, the existing
reader keeps in memory one short label for the step it is on, so the island and
the session row can say what Codex is doing, as they do for Claude Code: the kind
of step Codex itself recorded (a read, a search, a listing, a command, an edit, an
MCP tool), and one of: a file's or folder's last path component, a search query,
the first line of a command as written, or an MCP server and tool name, plus a
line or file count or whether the command failed or was interrupted. A command's
first line can contain paths and arguments; obvious secrets in it and in a search
query (credential-named assignments in a command, a form body or a URL query,
credential-named flags and quoted keys, authorization headers, URL passwords,
`curl -u`, `mysql -p` and `sshpass -p` passwords, well-known token shapes and long
mixed letter-and-digit runs) are masked before it is kept, which is best effort,
not a guarantee; it can also hide an ordinary word that follows a credential-named
flag. Of a call's result only Codex's short header is
read, to tell whether it was interrupted or refused; a refused call stops being
shown. Command output, file contents, diffs, MCP arguments and results, reasoning,
the session's working directory and the folders of files read or edited are not
kept. Each label is at most 64 characters for the step and 96 for its subject. It
never enters SQLite, task history, notifications, logs, diagnostics or support
exports, is dropped when its turn ends, fails or is interrupted, and is cleared at
once when the switch, monitoring or the App is turned off. When you allow the
request a call waits on in the island, that call stays shown while it runs. No
new directory is read and nothing is transmitted.

**Claude Code child activity.** Explicit `SubagentStart` and `SubagentStop` Hooks
link a bounded agent ID and role to their owner session ID. Child records require
an observed owner and start, are held only in memory, and are excluded from task
history, notifications and root session counts. Stop means the child finished
responding, not that its work succeeded. Transcript paths and response bodies are
not retained or opened. Parent removal and bounded expiry clear the child records.

**OpenClaw child activity.** The managed observer can additionally join explicit
native spawn and successful tool-result metadata to an already observed user
run. It reads parent/child session and run IDs, tool name and categorical outcome,
without retaining tool parameters, messages, labels or error text. Complete host
tool events can transiently reach the observer before those fields are discarded.
Separate bounded staging and child caches stay in memory, with at most 128 entries
each. Child activity uses the existing authenticated loopback route and never
enters task history, root counts or lifecycle notifications. Heartbeat/background
activity cannot establish a parent. Missing events withdraw or omit activity;
they never imply success. This needs the updated managed plugin and does not
enable native approval decisions.

**Optional Codex completed reply recap.** Off by default. When enabled in the
Codex connection settings, the existing bounded local session reader may extract
only the final `last_agent_message` of a successful root turn whose `task_started`
was observed after enabling. It does not backfill past replies, import child
replies or read reasoning/tool results. The displayed excerpt is capped at 8 KiB
(on complete character boundaries), bound to the exact session and turn, and
retained only in memory for at most five minutes (at most 64 excerpts). It may
contain sensitive conversation content. A new turn, failure, disabling recap or
monitoring, and shutdown clear the corresponding content. The same directories,
file limits and scan budget apply; expiry does not start a new scan. No reply
content enters SQLite history, notifications, logs, diagnostics or support export.
Only the opt-in preference persists. The read-only island view expands only on
request; Markdown links are rendered as text and no remote image is fetched.
The explicit Codex navigation action uses the existing verified task identity,
not URLs supplied in reply content.

**Codex subagent grouping (October 3 engineering increment; integrated tests
and runtime verification pending).** The same bounded reader can retain a
validated child-session ID and its explicit direct-parent ID, categorical
lifecycle status, and a fixed Explorer, Worker, or generic subagent label.
The shared session-tree ID, fork ancestry, working directory and task names do
not establish parentage. Raw records can still transiently contain delegation
or conversation content, but the passive child parser does not extract user
messages or delegation text into titles, activity text, history, notifications
or diagnostics. Arbitrary role names, nicknames and agent paths are not used
as child labels. The first-user-message title behavior above continues to
apply to ordinary root sessions.

Validated child-to-parent identities are memory-only, omitted from task
serialization and held in a cache of at most 4,096 entries for the current App
run. The cache may outlive a visible observation or a monitoring toggle so a
late Hook cannot turn a known child into an independent session; older entries
without a live task/request may be evicted when the cache is full. Once
identified, children are excluded from independent task history, derived
progress rows, history-based activity totals and lifecycle notifications. If a Hook created a local
history row before its child identity was known, the next successful source
snapshot transaction removes only that exact source/session identity and its
derived progress rows. Original Codex session files are not changed. Real
pending Hook decisions retain their existing request identity and controls.
Grouping adds no directory access, network destination, native child-question
subscription or permission; Desktop question monitoring retains its existing
limit of 16 root conversations.
An explicit child-request recovery action follows the existing host-application
activation/folder fallback; it does not construct a Codex child-thread deep
link or assert that an exact child conversation was opened.

The explicit `local-live-readiness` engineering command checks only known
local executables, caps version stdout at 4 KiB, discards stderr, and erases
the captured bytes after comparing a semantic-version token with the reviewed
baseline. It also sends a random one-time challenge to the local Hook listener;
the endpoint rejects browser-originated requests and returns no task or config
data. The command does not install or update Hooks, change trust, open a
session, or contact a Dev Island remote service.
The separate `local-hermetic-listener-check` engineering command starts only a
temporary listener on a random loopback port with an in-memory random
authorization value and no Agent routes. It proves the challenge route, stops
the listener, and then proves that the route is gone. It does not read or write
the production authorization file, Agent configuration, Keychain, SQLite, or
tasks; framework logs are suppressed and only five fixed low-cardinality lines
are printed. This transport fixture does not mean that the production app or a
real Agent session is ready.

Enabling, updating, or removing a local Agent integration is always an
explicit action. Dev Island reads at most 4 MiB from a structured Agent
configuration file (and at most 256 KiB per owned plugin or Hook-pack file), edits
only its managed Hook entries, and does not upload the file. Mutating paths
reject target symbolic links, hard links, non-regular files, wrong ownership,
unsafe writable or dangling parent directories, and content drift detected
before commit. A safely symlinked configuration directory is resolved
once and anchored to support dotfiles layouts without allowing later
redirection. New configuration files use mode `0600`; updates preserve the
existing file permissions. A bounded read-only marker check may recognize an
unsafe legacy linked file so Settings can request review, but Dev Island does
not trust or modify that file.
Settings and Welcome perform the bounded configuration scans and explicit
enable/update/disable writes in an on-device background worker so JSON/TOML/YAML
parsing and file/directory synchronization do not block the interface. Only a
low-cardinality installed/configured/update-required/absent result, target
success/failure classification, or fixed error message returns to the main
actor; configuration bytes, paths, parser errors, and unrelated Hook content do
not. Operation IDs and progress state remain in memory only, and no new network
or persistence destination is created.
Settings keeps one in-memory mutation owner above its page switch, so a single
Agent change and **Disconnect All…** cannot run concurrently even if you leave
and reopen Agent Connections. The bulk worker returns only whether nothing
changed, an aggregate disconnected count, or a fixed failure; it does not send
configuration paths, raw errors, file contents, or unrelated Hooks to the
interface. Closing Settings releases this presentation state after any already
started atomic file transaction reaches its existing completion boundary.
Permission details, question forms, and plan-review content are held in memory
only while the request is pending. The exact injected plan input is echoed back
to Claude Code only after the user approves; it is not logged or persisted by
Dev Island. Plan Markdown is limited by both characters and 262,144 UTF-8
bytes. Its block and inline formatting are parsed once in an on-device
background worker; only an immutable document of at most 512 complete blocks
returns to the interface. Rendered blocks and operation IDs remain memory-only,
create no network or persistence destination, and late work is discarded.
Approve/Reject stays unavailable until the complete document is ready; an
empty or over-complex document must be continued in Claude Code instead of
being approved from a partial island view. Normalized terminal/tmux jump hints
are held only with the active
in-memory session and are excluded from SQLite, logs, history, and copied
diagnostics. When you press Always allow on a Claude Code approval, Dev
Island returns the allow rule Claude Code itself suggested, unchanged, and
Claude Code saves it to the place the card names (this session, the project's
local or shared settings, or all your projects). Dev Island does not write the
rule itself. When you deny a request or reject a plan with a reason, the
reason goes to that Agent once, with that decision, and is not stored, logged
or shown in notifications. While a Claude Code session is live, the island may
title it with the name you gave the session or the first line of the first
prompt it saw (at most 80 characters); that title stays in memory with the
live session and never enters SQLite, history, exports, logs or
notifications. For a hook-only terminal session that has gone quiet, Dev
Island asks macOS for the short names of the processes that still use the
session's terminal, so a session whose Agent was killed or whose tab was closed
does not stay on the island as running. Only those names are read, in memory;
arguments, environment, and terminal contents are never read, and nothing is
stored or logged. The managed hook also reports the id of the process it ran
under; Dev Island reads the short name, parent and start time of that process
and at most three of its ancestors, in memory only, so that a session whose
Agent is still running is not ended just because its terminal is gone, and so
that a session whose Agent has exited is ended even though its terminal is
still in use or cannot be read. When you click a tmux-backed task, Dev Island passes only the
validated socket and pane to a local trusted tmux executable without a shell,
HOME, or unrelated inherited environment; stdout is memory-only, capped at
4 KiB, and the command is forcibly bounded. In iTerm2, Warp, WezTerm and kitty
the managed hook also reports the identifier that terminal gave the session's
tab or pane (and, for WezTerm and kitty, the path of that terminal's own local
control socket), the value of `TERM`, and a fixed word when the shell runs
inside GNU screen or Zellij. They are kept in memory with the live session
only. On a click Dev Island hands the identifier to the running terminal: as
the terminal's own session link addressed to that app, or, for WezTerm and
kitty, through the command-line tool inside the terminal's bundle to the
reported control socket, which must be a socket of the current user and is
matched against the running terminal's process id. That selects the session's
tab. No Automation or Accessibility permission is used, nothing leaves this
Mac, and terminal contents are never read. Terminal and Ghostty are
different: they can select a tab only through Apple events, which macOS
guards with its Automation consent. This is off unless you turn on Jump to
the Exact Terminal Tab in Settings. While it is off, Dev Island neither asks
macOS about that consent nor sends those terminals anything. When it is on,
macOS asks you once for each terminal; its consent covers everything that
terminal's scripting interface offers, not only tab selection, and you can
withdraw it in System Settings › Privacy & Security › Automation. Dev Island
sends two fixed scripts and nothing else. They read each tab's terminal
device and, in Ghostty, each terminal's id and working folder; Dev Island
compares those in memory with the session's own device and folder and selects
the matching tab. The scripts do not read what a tab shows, its history or
its title, do not type, and do not run, close or create anything. What they
read is used for that one comparison and is not stored, logged or sent
anywhere. Editors built on VS Code keep their terminals to themselves, so
showing a session's terminal there needs an extension inside the editor.
Dev Island installs one only when you press Install for that editor in
Settings, by running the editor's own command-line tool with a package it
writes to its own folder; it copies nothing into the editor's folders and
changes none of its settings, and Remove undoes it the same way. Each window
of an editor with the extension opens a socket in a folder only your user can
enter. Over it Dev Island receives the process ids of the shells that
window's terminals run, whether the window is a remote one, and the path of
the folder or workspace file the window has open, and it sends the process id
of the one terminal to show. Dev Island asks macOS, not the editor, which of
those shells sits on the session's terminal, and answers only to a process
that belongs to the editor being activated. The extension reads nothing a
terminal shows, types nothing, opens no files and makes no network request,
and nothing received this way is stored or logged. While Settings is open it
asks each window the same question to show whether the extension is running.
Other processes running as you could connect to the same socket, learn the
same three things, and make one of the editor's terminals come to the front.
Deleting Dev Island does not remove the extension from an editor: remove it
first in Settings, or from the editor's Extensions view.
Navigation cancellation is kept
only in memory and stops further commands or fallback actions; it cannot undo
actions already submitted to tmux or macOS. Clicking a task notification can
leave the current question editor while keeping its existing in-memory draft;
it does not send an answer or mark the native conversation as read.
Normalized task records and Manus
progress events can be stored locally in:

`~/Library/Application Support/island-app/tasks.sqlite`

**Hook heartbeat reads dates, never sessions.** To notice when a connected
agent is working but its hooks have silently stopped reporting (for example a
Codex hook that is no longer trusted), Dev Island compares the newest
modification date of that agent's own session files (`~/.codex/sessions`,
`~/.codex/archived_sessions`, `~/.claude/projects`) with the last hook event it
received. It enumerates at most 8,192 directory entries, reads only file type
and modification date, never opens a session file, and keeps only a
reporting/not-reporting/idle/unknown state in memory.

**Project branch labels stay on your Mac.** To show which git branch a local
agent session is working on, Dev Island reads at most 4 KiB from the `.git`
entry and `HEAD` file of that session's project directory (walking up at most
eight parent directories) through a no-follow descriptor that must belong to
the current user. Only the bounded branch name or a seven-character commit
prefix reaches the interface. No other project file is opened, and the branch
is never logged, stored in the database, copied into diagnostics, or sent
anywhere.

**Smart suppression looks only at which app is in front.** So that the island
does not pop open for a session you are already looking at, Dev Island compares
the bundle identifier of the frontmost app (as macOS reports it, with no
permission) with the app a session lives in: the terminal or editor its Hook
reported, else the Agent's own desktop app. Nothing of that app's windows, tabs
or contents is read, and the comparison is not stored, logged or sent anywhere.
Turn it off under Notifications to have every request open the island. In the
same way, when an app quits Dev Island notes only its bundle identifier, to end
the sessions that lived in that app (a session whose Hook named that app as its
host and has no terminal, or a Codex session its own log says the desktop app
started) once the app has stayed closed for about twenty seconds.

**Local Usage Insights is off by default.** When enabled, one shared local
snapshot supplies the island and Settings with Codex-authored `token_count`
rate-limit events. Refreshes can follow existing Codex log-change activity,
at most once per 60 seconds, or an explicit manual refresh. There is no permanent
idle polling loop for quota files. A display clock only updates freshness and
expiry presentation; it does not read files or create quota/reset evidence.

Each refresh examines at most 8,192 directory entries, retains only the newest
24 candidates, and reads the exact initial at-most-512-KiB suffix through a
validated no-follow descriptor; concurrent growth cannot expand that read.
Only a real provider event timestamp, never file modification time, establishes
when the data was observed. Missing, future or more-than-15-minute-old event
times cannot trigger alerts. File modification times may order candidates but
cannot make an old quota event fresh. Expired or unknown windows remain explicitly
unavailable or stale; the app never resets a percentage to zero on a timer.

The decoding model has no fields for prompts, responses, paths, account/session
IDs or credentials. The interface receives only percentages, window durations,
reset timestamps and event time. No network request or Keychain access is made;
no snapshot or quota deduplication record enters a database, log or diagnostic.
Turning the feature off cancels its work and clears the in-memory snapshot.
Because these local records have no account identity, the app cannot establish
multi-account separation or prove that a particular account has recovered.

**Claude Code Usage is off by default** and separate from Local Usage
Insights. Claude Code reports its 5-hour and weekly limits only in the JSON it
gives its status line command after each response. When you turn the switch
on, Dev Island becomes that command in your own `~/.claude/settings.json`.
With no status line configured, it prints one line of the limits; Claude Code
then hides some of its own footer hints, as it does for any status line, and
the line is empty in a session that reports no limits. A status line you
already have is wrapped: your command is run unchanged by the same shell on
the same JSON (trailing line breaks become exactly one), while a copy of the
input goes to Dev Island in the background, and it keeps running if Dev Island
or its launcher is missing.

Dev Island changes this file only when you use the switch or the Reconnect and
Remove buttons. The one value it changes is `statusLine.command`, or the whole
`statusLine` entry when you had none. As when hooks are connected, the file is
written out again as a whole: key order and number formatting are normalised,
and the file is created if it does not exist. Turning the switch off restores
your command, not the earlier layout. Dev Island never puts itself back if you
or another tool change that setting, and it leaves alone a line edited by
hand, a setting of a shape it does not recognise, and a status line set by a
project or by managed settings. The setting changes only with the switch:
quitting or deleting Dev Island, or Disconnect All, does not remove it, so
turn the switch off before removing Dev Island.

That JSON also names the working folder, the model, the session's name and
its cost. Claude Code's status line command sends it only to the loopback
address `127.0.0.1` on this Mac, where Dev Island listens, under the same
private authorization as hooks. Dev Island decodes the two limit windows, plus
the session identifier and the session's total API time, which it uses only to
tell a new response from a repeat. It keeps the resulting percentages and
reset times, and those two values for at most 64 sessions, in memory only, and
discards the rest without logging or storing it. While the switch is off the
listener keeps and answers nothing. Dev Island does not read Claude Code's
credentials or Keychain items and makes no network request for this feature.
Claude Code provides these limits only for Pro, Max and Ultra subscriptions,
only in terminal sessions, and only after a session's first response. They are
as recent as that session's last response, carry no account identity, and are
never estimated when absent.

**Antigravity Usage is off by default** and separate from Claude Code Usage
and Local Usage Insights. The Antigravity CLI (`agy`) hands over its quota
only in the JSON it gives its status line command. When you turn the switch
on, Dev Island becomes that command in your own
`~/.gemini/antigravity-cli/settings.json`. With no status line configured, it
adds one that prints a line of the limits below the CLI's own status line. A
status line you already have is wrapped exactly as described for Claude Code
above: your command runs unchanged on the same JSON, and a copy goes to Dev
Island in the background. Dev Island changes this file only when you use the
switch or the Reconnect and Remove buttons, never puts itself back, and
changes nothing where the CLI's settings folder does not exist: the switch
then stays off and Settings says the CLI is not set up. Only sessions in a
terminal report; Dev Island does not ask the Antigravity desktop app.

That JSON also names the working folder, the conversation's title, the path
of its transcript, the model, your plan, the email address of the signed-in
account and the cost. The status line command sends it only to the loopback
address `127.0.0.1` on this Mac, under the same private authorization as
hooks. Dev Island decodes each quota bucket's remaining share and reset time,
plus the session identifier and the session's token totals, which it uses
only to tell a new response from a repeat. It keeps the resulting percentages
and reset times, and those two values for at most 64 sessions, in memory
only, and discards the rest, the email address included, without decoding,
logging or storing it. Dev Island does not read Antigravity's credentials,
tokens or Keychain items and makes no network request for this feature.
Google publishes the field names but only one bucket's name, so which bucket
is the five-hour window and which the weekly one is worked out from the
bucket's name and reset time; a bucket Dev Island cannot place is left out,
and when several groups of models report, the one closest to its limit is
shown. This was built from the published description and has not been checked
against a live session.

**Usage alerts are independently off by default.** If enabled with Local Usage
Insights, Claude Code Usage or Antigravity Usage, a threshold of 50%, 80% or 90% can notify when a fresh observed window
crosses that level, reaches 100%, or provides evidence of a new lower-used cycle.
The default threshold is 80%. Deduplication is memory-only and scoped to the
window kind, duration and provider reset time. A threshold alert can escalate to
an exhausted alert once; a decrease within the same cycle does not reset that
history. Enabling, re-enabling, waking, restarting the app or changing the
threshold silently establishes a fresh baseline without catch-up notifications.
A new-cycle message requires a previously threshold-reached window of the same
kind and duration, then a new provider snapshot after the previous reset with a
later reset time and lower usage below 100%; clock time alone is insufficient.

Quota notifications use only fixed provider/window labels, numeric usage and
threshold information, and a Settings routing marker. They contain no task,
conversation title, path, prompt, answer or credential. They go through macOS
Notification Center and its permission/Focus controls; clicking one opens Usage
settings rather than an agent task. macOS stores delivered notifications; the
app requests removal of its quota notices when disabled, reconfigured, suspended
or stopped, and removes previous-run quota notices at startup. Only the user's
display/alert preferences and chosen threshold persist in Dev Island; current
observations and deduplication state stay in memory.

**Usage alerts wait while you are away.** Before showing one, Dev Island checks,
on this Mac only, whether the display is asleep, the screen is locked, another
user is switched in, or there has been no keyboard, mouse or trackpad input for
two minutes. It reads only those flags and the number of seconds since the last
input; it never sees, records or monitors the input itself, and needs no extra
permission. An alert that comes while you are away waits in memory and is shown
when you are back, with the newest reading of the same window, which must still
be at most 15 minutes old. Waiting alerts are cleared with the shown ones when
alerts are turned off, the threshold changes, the Mac sleeps or the app stops.

**A test notification is sent only after an explicit user action in Usage
settings.** It is clearly labelled as a test, contains no real provider data,
quota percentage, task/session details, prompt, answer, path, account or
credential, and does not simulate a quota event or change the Local Usage
Insights or Usage Alerts preferences. It never runs automatically. If system
permission is undetermined or denied, the app first shows a permission-required
or open-settings state; only a separate explicit permission action can request
authorization. The test uses the existing sound preference and sound gate.

A successful submission means only **handed to macOS**, not delivered or seen;
only an actual notification click marks it opened and opens Usage settings.
The app keeps at most one current test UUID in memory, uses a separate
`usage-test-` notification identifier and Boolean test marker, and clears the
test notification and state on sleep, stop or once none of Local Usage Insights,
Claude Code Usage and Antigravity Usage is on.
A late completion may remove only its own notification, never a newer test;
foreground presentation rechecks the current identity and lifecycle. macOS
controls notification presentation and retention. These are implementation
boundaries, not evidence of live notification delivery or user acceptance.

Dev Island does not upload local hook payloads to the Dev Island maintainers.
You can remove one integration or use **Settings → Agents → Connection help →
Disconnect All…**. Both paths remove only Dev Island-managed Hook entries and owned plugin/pack files, together with
the bytecode cache or empty runtime directory the Agent itself created for that plugin. User
settings and unrelated Hooks remain in their original configuration files;
the all-Agent action prepares every edit before writing and rolls back an
incomplete operation without overwriting a concurrent external edit.
For Kimi Code's shared TOML file, Dev Island validates the complete syntax but
never reserializes user settings; install/update/uninstall edits only explicit
managed blocks and otherwise preserves bytes exactly.
For OpenCode Preview, Dev Island owns only the complete marked
`~/.config/opencode/plugins/dev-island.js` file. Unowned collisions, symbolic
links, directories/devices and files over 256 KiB are not overwritten or
removed. A managed file uses mode `0600` and participates in the same rollback
boundary without replacing an externally recreated path.
For Hermes Preview, Connect prepares three marked files (`plugin.yaml`,
`__init__.py`, `.dev-island-active`) under `~/.hermes/plugins/dev-island/`, using
`0600` files and `0700` new directories. Exact Yams 6.2.2 validation and source-range
edits preserve unrelated configuration bytes. Migration removes only exact old
managed shell-Hook blocks; the shared legacy launcher stops Hermes forwarding.
The App does not edit shell consent allowlists or `hooks_auto_accept`.
The explicit **Activate Hermes plugin** action calls the installed Hermes CLI
with fixed arguments. This may load code immediately into Desktop or Gateway;
Hermes owns the activation/environment transaction and may download dependencies.
The observer itself needs no extra dependencies and sends events only to this Mac.
Unsupported or ambiguous layouts, unsafe files and foreign ownership fail closed.
Disconnect removes owned files and the exact plugin ID in enabled/disabled lists,
revoking the runtime marker first. Old callbacks stop sending; already-sent
requests may still arrive. Rollback can restore bytes without reviving an old
worker, and Settings then asks for a Hermes restart. Restarting fully unloads
in-memory callbacks. Other plugins and settings remain intact.
For OpenClaw Preview, Dev Island owns marked `HOOK.md`, `handler.js`,
`openclaw.plugin.json`, `index.js`, `observer.mjs`, `approvals.mjs` and
`approvals-protocol.mjs` in
`~/.openclaw/hooks/dev-island/`. In `~/.openclaw/openclaw.json`, it manages only the
named internal Hook enabled key, the exact pack path in `plugins.load.paths`,
`plugins.entries.dev-island.enabled` and the separately approved
`plugins.entries.dev-island.hooks.allowConversationAccess` grant. A legacy Hook
marker does not establish ownership over existing native plugin configuration.
Connect/Update explains the host's prompt/history access before adding the grant;
only explicit confirmation can add it. Cancel or dismissal leaves connector
configuration unchanged. Refresh, update and reconnect do not silently broaden
access. Strict JSON editing preserves unrelated settings and added entry options,
refuses JSON5/duplicate keys and does not bypass globally disabled hooks/plugins,
plugin deny rules or restrictive allowlists. Pack files use `0600`; new directories
use `0700`. All pack/config changes share preflight, snapshot comparison and
rollback; removal preserves unrelated files/options and removes only owned grants
and exact paths. Dev Island does not automatically restart the Gateway. The user
may explicitly request a safe restart in Settings to apply prepared changes.
For the reviewed default local, non-TLS profile, this runs OpenClaw's fixed
`gateway call gateway.restart.request` command with a fixed safe-restart reason
and pinned numeric-loopback destination. This invokes the same native safe
coordinator as `gateway restart --safe`, using the RPC CLI's JSON output channel.
The matching inline token or password from the same verified configuration is
used only in that isolated child's environment, because the native CLI requires
explicit credentials for a pinned destination. It is never placed in command
arguments, logged, added to diagnostics or persisted by Dev Island. Secret
references and unsupported authentication remain native-managed. The command
has bounded output and a deadline; raw results are discarded, and only a
categorical request outcome is retained. One small local preferences receipt
stores a random request ID, time, accepted/unknown category and SHA-256 digests
of the profile identity, full configuration and seven managed files. No raw
configuration, path, credential or task content is saved in that receipt. The
app validates the same installation before restoring accepted as Waiting for
activity or unknown as Result not yet confirmed. Changed configuration,
managed files, profile identity or disconnect clears it. Fresh scoped activity from the current plugin
clears the current wait but retains this installation-bound request
receipt; the receipt never substitutes for current activity after an App restart.
A request outcome does not prove that the Gateway restarted or loaded the
observer. No force or automatic
retry is used. Removal of already loaded code still requires native reload.

The OpenClaw **Check connection** action performs one bounded read-only
`gateway call gateway.restart.preflight` through the same verified local CLI
and isolated credential boundary. It does not request a restart. Native output
can contain task titles; only a categorical reachability result is retained in
memory, with raw output discarded. Configuration is rechecked on completion.
Gateway availability does not prove observer activity or resolve a pending
restart result. There is no background polling from this action.

## 2. Manus connector

The optional Manus connector communicates directly with
`https://api.manus.im` at your request. It sends your Manus API key in an
authenticated request and may send task or webhook identifiers and a stop-task
command. It receives task identifiers, titles, states, timestamps, and task
URLs. Manus' own terms and privacy policy govern its processing.

The API key is stored as a macOS Keychain item with service
`app.devisland.Island`, account `manus_api_key`, and
`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. Disconnecting Manus removes
that item. Polling results are accepted only for the currently active Manus
service generation; results that arrive after disconnect, reconnect, or key
replacement are discarded. If Manus returns an unauthorized response, the app
marks the stored key invalid, stops that polling lifecycle, disconnects the
realtime lifecycle if present, and asks you to reconnect. Concurrent Connect
attempts use the most recent request only; an older validation result cannot
replace the newer key. Disconnect stops Manus network activity and removes
live Manus tasks even if Keychain deletion fails. In that failure case the app
does not claim the credential was removed: it shows a fixed retry message and
keeps Disconnect available until device-local deletion succeeds.

Dev Island's ordinary unit and pull-request tests do not read, add, update, or
delete items in the signed-in user's Keychain. They inject process-memory
storage and inspect only the shipping adapter's fixed device-only,
non-synchronizing query policy. A random Keychain service name is not treated
as isolation. Any future live Keychain acceptance must be run explicitly in a
disposable macOS test account or virtual machine, not in a maintainer's normal
login session.

Public Manus Webhook creation/delivery and the Cloudflare quick tunnel are
disabled in the current Release configuration. Credential-backed cleanup and
reconciliation remain available so an earlier callback is not abandoned. Dev
Island implements Manus' documented v2 flow at `https://api.manus.ai`: an
authenticated request retrieves the RSA verification key, registration sends
the public callback URL, and `GET /v2/webhook.list` can return up to 1,024
account-owned Webhook IDs, exact callback URLs, active/inactive states, and
creation timestamps. A full listed URL is held only in memory while recovery
matches it. Before registration crosses the network, one versioned local
recovery envelope stores the callback URL's SHA-256 digest, a random attempt
token and start time together with the cleanup-ID ledger; Webhook payloads and
task content are not stored there. Any IDs discovered during recovery are
bound into that same envelope and read back before deletion is attempted.

Recovery considers only active entries whose exact URL digest and creation
time match one uniquely attributable attempt within 300 seconds before or
after its recorded start. Unrelated entries are never deleted. Multiple local
attempts with the same digest, malformed or oversized provider inventory, a
failed/empty list, inactive entries, timestamps outside the window, or corrupt
or legacy token-only local state remain unresolved and retain the credential.
Once exact IDs have been durably bound, later retries use those IDs without
listing the account again. Local state clears only after a 2xx JSON response
with `ok: true`, or Manus' exact authenticated 404 `not_found` response, confirms
the desired delete postcondition. A credential-releasing stop succeeds only
when the ID ledger, attempt/token records, and all registration, listing, and
deletion ownership are empty and uncorrupted.

The RSA key is cached in memory for at most one hour. This flow must not be
enabled until a real account proves create, signed delivery, lifecycle events,
list/delete recovery, and read-after-create/read-after-delete behavior and the
result is reviewed. If a future reviewed build enables
that path, Dev Island treats a tunnel as active only after Manus also confirms
the Webhook registration and a private, bounded loopback challenge proves that
this Dev Island process owns the local listener. The challenge response is
limited to 256 bytes and cannot follow redirects, use a proxy, or leave the
Mac. Startup, wake, registration, or heartbeat recovery failure closes the
unregistered tunnel and falls back to periodic API polling; a successful poll
alone is not reported as a healthy realtime connection.
Quick-tunnel startup output is read only in memory, capped at 1 MiB, never
logged or persisted, and continuously discarded after the validated callback
origin is found. Silent, excessive-output, cancelled, or unresponsive tunnel
processes are terminated within a bounded local cleanup path.
Signed delivery uses an in-memory replay window containing at most 1,024
bounded event identifiers. Each identifier remains only until its authenticated
signature timestamp expires; a newer authenticated retry extends that expiry.
If all entries are still live, a new identifier receives a temporary 503
response instead of causing a live entry to be evicted. Duplicate identifiers
return success without changing task state. Completed or failed Manus tasks
also cannot be moved back into the waiting queue by a later stopped event. The
window is not written to preferences, SQLite, logs, or diagnostics.

The source repository includes an explicit maintainer-only live-acceptance
wrapper. It never reads a Manus key from arguments or environment: the key
still enters only through the CLI's hidden interactive terminal prompt. When
the maintainer runs it, the wrapper keeps a private local evidence package on
T7 Shield containing a copied CLI binary, source/binary hashes, commit and
dirty/clean state, UTC timing, exit/validation states, and only fixed
low-cardinality checkpoints. It excludes provider identifiers, callback URLs,
payloads, task content, raw errors, and the key. No accepted marker is created
unless the CLI exits successfully and the exact transcript contract passes.
The source evidence automatically covers every local IslandCore/CLI compiler
input and exact clean dependency checkout revision, plus Swift/Xcode/SDK
fingerprints before and after the build; it records hashes and revisions, not
dependency source content or user data.

## 3. Updates

When authenticated automatic updates are enabled, Sparkle requests an XML
appcast and update archive from GitHub Releases. System profiling is disabled,
so Dev Island does not ask Sparkle to send a hardware or software profile.
GitHub may still receive ordinary network metadata such as IP address,
timestamp, and user agent under GitHub's privacy policy. Automatic checks can
be disabled in Dev Island Settings.

The update feed and archive are verified before installation. Local and CI
builds without the complete HTTPS and Ed25519 trust configuration do not start
the updater.

The source repository also includes a maintainer-only disposable old-to-new
update gate. It uses synthetic Apps, public fixture keys and a loopback-only
server inside one random current-user `0700` macOS temporary directory. The
pinned Sparkle source build and updater run receive separate private HOME
directories, and the runtime receives `__CFPREFERENCES_AVOID_DAEMON=1`; a
hash-bound source overlay routes helper cache and launch-job state there. The
gate never reads or writes the maintainer's real preferences/cache, invokes
`defaults write/delete`, touches an installed Dev Island App, or receives a
production update key. Its temporary root is removed on exit; failure cleanup
may signal only helper processes whose complete executable paths remain inside
that exact random root.

## 4. Notifications, logs, and diagnostics

If you grant notification permission, macOS Notification Center receives the
agent name and a task title, phase, or waiting message needed to show the
notification. Reminder and usage notifications also carry the filename of a
bundled short signal sound when sounds are enabled; those sounds follow macOS
Focus and notification-sound policy. This is local operating-system processing;
notification content may appear on the lock screen according to your macOS
settings.

**Dev Island plays the cues of live task events itself.** When a session needs
input, fails or finishes, the cue comes from a sound bundled with the App and is
played on this Mac by Dev Island, not handed to Notification Center, so it is
heard whether or not a notification is shown. These cues do not follow macOS
Focus. Each can be switched off on its own, all of them with one switch (in
Settings or in the island's panel), and their volume is set in Settings. With
**When the Screen Is Locked or Asleep** on (off by default), Dev Island checks, at the moment of
such an event and on this Mac only, whether the screen is locked or the display
is asleep; if so it plays no cue and does not open the island by itself. It
reads only those two flags, stores nothing, and needs no extra permission.
This switch is **Settings → Notifications → Quiet Scenes → When the Screen Is
Locked or Asleep**. Its other switch, **When Recording or Sharing the Screen**
(off by default), marks the island's window as not to be captured, so macOS
leaves it out of screen recordings, screen sharing and screenshots. Dev Island
does not detect or read any recording or sharing session to do this; it sets
one property of its own window.

The optional **Remind once if still waiting** preference is off by default.
When enabled, it waits 1, 2, 3, or 5 minutes (initially 1 minute) and checks that
an existing request is still pending before issuing one generic local reminder.
The reminder contains no agent command, question, answer, task title or session
identifier; clicking it opens the island without answering or approving anything.
Request identities, deadlines and once-only bookkeeping remain in memory, bounded
to 4,096 identities per App run. Answered, withdrawn, expired or unavailable
requests cancel their clocks; disabling reminders, sleep and App termination
cancel scheduling and remove this feature's obsolete notifications. Wake starts
a fresh wait rather than replaying missed reminders. On App launch, old
notifications marked as this feature's reminders are cleared before new waits
start; other task notifications are preserved. macOS owns notification
display and retention. Only the preference and chosen interval are saved by
Dev Island; reminders add no conversation-content persistence or new network flow.

The separate **Unread Codex replies** preference is also off by default, with its
own 1, 2, 3, or 5-minute interval. It uses only the existing local root-session
subscription, retaining turn identity, explicit running/completed state and an
optional conversation-unread flag from the already-received owner snapshot.
It does not read additional conversations or retain reply text. A reminder requires
an observed running-to-completed turn and another qualifying owner observation
before emission. Uncertain state cancels the candidate. Native read-state events
only request a bounded refresh; their account context and raw unread flag are
discarded. The app never writes native read state or treats opening an app as
proof that a reply was read.

Current evidence is bounded to 16 roots, with at most 4,096 terminal identities
kept in memory to prevent repeats across sleep, reconnect and preference changes.
Historical completions are not replayed, and no refresh polling remains without
candidates. The notification contains only generic text, the existing optional
sound and a routing marker; no reply, title, path, account or session identifier
is sent to Notification Center. Only the preference and selected interval persist
in Dev Island. Disabling, sleep or lost eligibility cancels pending work and
removes obsolete reminders by their exact notification IDs. macOS controls
delivery and retention; a read action concurrent with notification delivery may
still race the last observed snapshot.

Dev Island writes low-cardinality operational events to Apple's unified
logging system. These logs do not include API keys, task/session/webhook
identifiers, request or tunnel URLs, filesystem paths, external-process
output, raw response bodies, or raw error descriptions. They may include
allowlisted provider/Agent names, event categories, HTTP status codes,
aggregate counts, and bounded retry timing. Log retention and access are
controlled by macOS.

**Copy / Save Diagnostics** is user initiated. It places the same summary on
the clipboard or writes a private local text file to the folder you choose.
The summary contains app and OS versions, architecture, Manus connection
state, local Agent listener health, configured-key state, whether the previous
launch reached the app's brief ready milestone, a bounded consecutive startup-
interruption count, and aggregate counts. It excludes API keys,
prompts, task titles, task IDs, session IDs, URLs, and file-system paths. The
file is created with owner-only permissions and remains until you delete or
replace it. Nothing is uploaded or sent automatically; you decide whether and
where to paste or share it. Diagnostic preparation and the confirmed local-file
transaction run in an on-device background worker so file synchronization does
not block the interface. Leaving the Support pane discards late interface
updates; a file transaction already started at the destination you confirmed
may finish atomically. This adds no data or destination.

The signed App also includes exact, read-only copies of this notice and the
current Terms in `Contents/Resources/Legal`. Opening **Privacy Notice** or
**Terms of Use** in Settings reads only the selected bilingual App resource;
it creates no preference, cache, history, analytics event, or acceptance
record and makes no network request. Each copy is capped at 512 KiB and checked
for its expected titles, matching English/Chinese review date, UTF-8 structure,
and exact equality with the repository source before signing. Links remain
plain readable text unless they are one of the two reviewed support email
addresses or the exact `https://devisland.app` origin. These bundled copies are
still drafts for owner/legal review and are not proof of consent or publication.

The repository's maintainer-only pull-request CI also creates a separate
sanitized engineering diagnostic. It contains repository/run identifiers,
fixed build-gate outcomes, aggregate test counts, sanitized failed-test names,
completed security-gate names, and a low-cardinality status describing whether
its temporary input logs were safely readable. It does not collect data from a
user's installed App. Raw logs, arbitrary assertion/error text, environment
variables, credentials, and Dev Island user data are excluded. The summary is
shown in the GitHub job; on a failed run only, its two-file artifact is retained
by GitHub for 14 days. Unsafe, linked, oversized, or concurrently changed input
is omitted rather than copied.

The repository also contains a separate maintainer-only Codex live-approval
evidence wrapper. It runs only when a maintainer explicitly selects one local
Codex session, the Dev Island history database, a proof file, the tested App
and CLI, and three manually reviewed screenshots. The wrapper reads the raw
session and database through bounded no-follow descriptors but never copies
either source. It retains only a fixed low-cardinality state transcript, one
sanitized completed-task record, artifact and executable hashes, exact proof,
the three screenshots, and an explicit human confirmation of the visual
`waiting,allow_once,running,completed` sequence in a private `0700` T7 Shield
package. Symlinks, multiple hard links, unsafe permissions, changed inputs,
unexpected session events, version drift, invalid App signing, altered hashes,
or a missing Codex exit-zero/final marker cannot create `ACCEPTED`. A redacted
receipt is checked into the repository so CI and tagged Release gates can
require the recorded round trip without receiving raw Codex messages,
reasoning, unrelated database rows, local paths, or credentials. This is a
maintainer QA flow and does not inspect a user's installed App.

The repository also has a separate maintainer-only Codex live-decision
classifier and evidence wrapper for denial and timeout QA. It locally reads one
explicitly selected Codex session, the expected-absent proof path, one matching
Dev Island history row, the tested App/CLI, and two manually reviewed images;
there is no network destination. Raw JSONL, SQLite rows, prompts, reasoning,
commands, and local paths are never copied. A private T7 Shield package retains
only fixed checkpoints, a sanitized task row, hashes, two JPEGs, and a
proof-absence attestation. `explicit_island_deny`,
`neutral_timeout_fallback`, `sandbox_rejection`, and `interrupted_attempt` are
separate outcomes; only the first, completed before the 90-second fallback and
with the proof still absent, may create `ACCEPTED`. The parser never evaluates
recorded JavaScript. A real unlocked island denial has now passed the complete
package gate, so the repository contains only its redacted receipt; the raw
session, database, command, proof path, and local paths remain outside the
repository. This maintainer QA flow does not inspect a user's installed App or
change macOS accessibility or appearance settings, and the receipt does not
turn one dirty-worktree QA session into a clean commercial Release claim.

The Security gate additionally scans bounded UTF-8 App, QA, CI, Release, and
workflow source locally for commands or APIs that could mutate the
maintainer's macOS login-session preferences, terminate unrelated processes,
change launch-service state, or run the `osascript` command. The App's own
opt-in tab selection in Terminal and Ghostty, described above, runs its two
fixed scripts in-process and is not what this scan looks for. The scan does
not execute source, access the network, or inspect installed-App or user
content. It is a
repository safeguard, not a runtime sandbox for external automation or manual
actions; system-toggle QA therefore remains restricted to an isolated macOS
test account or VM.

Maintainer CI and tagged Release gates also statically parse the checked-in
workflow YAML and Bash `run` steps. A bounded structural pass rejects
ambiguous duplicate or multi-document YAML before safe loading. Complete GitHub expressions
are replaced by one inert placeholder before `/bin/bash -n`; the effective workflow/job/step shell
is also checked against the exact reviewed Bash set. The
scripts are not executed and no Secret, installed-App data, or user content is
read or retained. Temporary attack fixtures are removed when the local gate exits.

Before repository release gates execute other project tooling, they also parse
all repository Bash, Ruby, and Swift scripts from bounded, validated descriptors using
`bash -n`, `ruby -c`, or `swiftc -parse` over stdin. The scripts are not executed, no network or
installed-App data is accessed, and parser output/source content is not retained.

Maintainer App builds also inspect the newly built executable locally for six
fixed build-flavor markers: three Performance QA literals and three DEBUG-only
literals. The check streams `/usr/bin/strings` only into exact fixed-string
comparisons; raw strings and match context are not logged or retained. It does
not inspect a user's installed App or read tasks, sessions, file paths,
Keychain values, Agent configuration, credentials, or other user data, and it
does not use the network.

PR CI also launches only the newly built, compile-time-hermetic Performance QA
App with a private temporary `CFFIXED_USER_HOME`. That fixture disables SQLite,
Keychain, local Hooks, Manus, notifications, onboarding, and update networking.
The maintainer harness retains only Bundle/version/hash and machine metadata,
display classification, readiness, eight bounded CPU/RSS samples, the exact
fixture PID, and normal exit status in runner-temporary files; it does not read
an installed App, Agent configuration, credentials, or crash reports. Locked or
unknown display state may be accepted only for this startup-survival smoke and
cannot support a product or Release performance claim.

The separate maintainer-only `production-launch-smoke` freezes and launches the
real `app.devisland.Island` Bundle through an exact argument-and-environment
opt-in that ordinary Finder or LaunchServices starts do not receive. It renders
the shipping island and status item with an inert TaskStore while launch-health
tracking, notifications, onboarding, Sparkle, SQLite, Keychain, local Hooks and
Manus remain unstarted. Readiness and each of the eight one-second survival
samples check only whether the exact PID has any network socket and whether the
private home created SQLite or the Hook-authorization file; no destination or
payload is collected. PR CI runs this after Production build, and tag Release
repeats it after App notarization and before DMG packaging. These samples are an
artifact-survival/isolation gate, never product performance evidence.

Those three temporary evidence files are claimed together before launch using
current-user `0600` single-link descriptors. Existing files, symbolic links,
concurrent claimants, unsafe parents, or later device/inode replacement fail
closed. Readiness is parsed only from a bounded `NOFOLLOW`/`NONBLOCK` descriptor
snapshot rebound to the App-log writer identity; malformed or duplicate
markers, FIFO replacement, and reverse/out-of-window uptime fail closed.
Statistics use the equivalent CSV-writer-bound snapshot. Neither consumer
repeatedly reopens its public evidence path.

The selected Performance QA or Production App is likewise treated only as
bounded maintainer input. Its
main executable and `Info.plist` are descriptor-hashed and strict-signature
checked before a complete copy is made into the sampler's random private
`0700` directory. Only that private App is inspected and launched. Both source
and copy identities are rechecked before launch and after normal termination;
source replacement fails without publishing a summary. A successful summary
retains matching selected/private executable hashes and the fixed
`isolated_app_snapshot=true` state. The temporary copy is deleted when the
sampler exits and never reads an installed App or user content.

In pull-request CI, the verified summary used for acceptance is captured once
from the sampler's bounded stdout into a shell variable. All survival and hash
checks read only that in-process value; CI does not reopen the runner-temporary
summary path after the producer exits. This prevents a leftover QA descendant
from changing acceptance by replacing that public file. The variable is not
written to GitHub outputs, environment, caches, diagnostics, or artifacts and
is discarded when the step ends. It contains only the same fixture, machine,
display, and aggregate sample fields already described above.

## 5. Preferences and local retention

Dev Island uses local preferences for onboarding completion, notification
choices, updater settings, and bounded launch-health state: two Booleans, a
schema version, and a consecutive startup-interruption count capped at three.
If you choose a display for the island in Settings, its name and the identifier
macOS gives it are kept in the same preferences, so the island finds it again;
they go nowhere else.
The explicit OpenClaw safe-restart action also keeps the single request receipt
described above until its installation changes or the connection is disconnected.
The "Today" summary shown in the status menu and the idle island adds one
local-day timestamp and one capped count of how many requests you allowed
that day; session and agent-time totals are derived on demand from the local
history database above. None of these numbers name a session, project, or
tool, and **Clear History** resets them.
The ready marker is written after the island and menu-bar surfaces stay alive
through a two-second startup window. A missing marker can follow a quick Force
Quit, power loss, an OS restart, or a crash; those events remain
indistinguishable. Dev Island does not inspect a crash report or infer which
event occurred. An older ambiguous clean-shutdown marker
is migrated silently and is not treated as evidence of a startup interruption.
Only if verified realtime is enabled in a future build, preferences may also
hold a temporary Manus webhook identifier. Launch at Login is managed by macOS
Service Management.

Task and progress history uses automatic finite retention in the local SQLite
database: Dev Island keeps at most the newest 5,000 task rows and 20,000
progress rows. It applies deterministic pruning whenever the database opens
and after every write, and removes progress that belongs to an evicted task.
New rows are rejected atomically if their identity or text fields exceed the
documented byte limits. When the database opens, wrong-type or oversized old
rows are removed once; history queries repeat the type and byte checks before
text is materialized in the app, including if another process modifies a row
after opening. Normal event writes use per-record validation rather than a
repeated full-table content scan.
The App-owned final database folder is restricted to the current user (`0700`),
and the database plus existing SQLite WAL/SHM/journal files are restricted to
the current user (`0600`). Dev Island rejects links, non-regular files,
wrong-owner entries, and multiply linked database files before SQLite access;
it also keeps no-follow anchors for both the final folder and main file, uses
directory-relative no-follow operations for existing sidecars, and retains
both descriptors for the full SQLite Connection lifetime. It rechecks the
anchored directory, main file, and sidecars before and after every history
read, write, retention pass, and Clear History transaction. A replacement
detected before commit rolls back the write; one detected after a read prevents
the materialized page from being returned. The first runtime boundary failure
terminally disables the active history-store instance, so later calls stay
unavailable instead of appearing as an empty history or successful clear.
Local Agent listening and current in-memory sessions continue.
You can delete the history sooner with **Settings → Privacy & Support → Clear
History**
or by removing the database manually. The private **View History** sheet reads
up to the 200 most recent task snapshots and lets you search locally by task
title or Agent name. Those rows are not restored into the live island and do
not cause notifications. The clear control removes both stored tables in one
transaction without hiding currently active sessions from the island.
Deleting the app bundle alone may not delete Application Support, preferences,
or Keychain items. Disconnect Manus before uninstalling if you want the app to
remove its stored API key.

Hermes exact-session navigation uses one small official Desktop frontend plugin.
An explicit click reads only the bounded session lineage endpoint on the verified
local default backend, then opens that exact session with an explicit local/default
route. It sends no prompt or approval. The official loader requires a real plugin
file under its Desktop plugin directory; this runtime copy is about 4 KiB. Source
and project artifacts remain on the configured project disk. Accepted handoff is
not proof of arrival; the plugin exposes native navigation failures.

### Native Codex request visibility

The existing local Codex Desktop connection shows pending command, file-change,
permissions and connector requests in the root conversations it already follows
(at most 16). On the reviewed Desktop version, ordinary command and file-change
requests can be reviewed and answered with **Allow once** or **Deny**. The island
holds the complete command, working directory, reason, requested directory and
file changes/diffs in memory only, together with the typed request identity and
connection binding. Unsupported permissions, network policy and connector forms
remain in Codex. No credentials or authorization links are retained.

At most 128 requests are retained; none enter SQLite, history, logs, notifications
or support exports. A user click refreshes the native request, checks its full
identity and details, then sends one exact-request decision. Blocking question
answers use the same explicit single-attempt boundary. Desktop acknowledgements
are optimistic, so the island shows an unconfirmed result rather than claiming
success; a disappearing request is withdrawn. It never retries automatically or
grants session-wide permission. Disconnect or disabling monitoring clears request
notices. Existing reminders use only content-free identities and generic copy.
The owning conversation remains available for reviewing the native result.

OpenClaw ordinary questions use the reviewed local Gateway's public question RPCs
through its official SDK with operator.questions scope. Questions, choices and
drafts stay in memory. Only explicit submission sends answers, after re-reading
the exact full request. Answers pass through a bounded child process environment,
never command arguments or files. A matching native resolution ID and complete
answer receipt are required for confirmation. Secret-store and external-page
questions stay in OpenClaw. Reads are bounded and serialized while the managed
connector is available; unsupported runtimes stop background discovery. No new
Gateway identity, daemon, credential or answer history is created.

The same existing subscriptions can keep a previously observed Codex task visible
after 30 minutes without a new log event when the current Desktop owner still
explicitly identifies that exact turn as running. This uses only in-memory task,
turn, binding and source-time metadata, with bounded retirement and withdrawal
records. It adds no conversation-body retention, history fields, periodic polling
or native write. File/watch loss, incomplete reads or lost native qualification
withdraw this extension without claiming completion. This is continuity of the
last explicit running state, not a new process-liveness check; it does not restore
previously unseen stale tasks after launch. Disabling monitoring clears qualification.

## 6. Website and support

The product website is hosted by third-party infrastructure. Dev Island does
not intentionally install advertising or product-analytics trackers there,
but the hosting provider may process normal web-server metadata. Following a
GitHub download link is governed by GitHub's privacy policy.

If you email the maintainers, your mail provider and the maintainers' email
provider process the address, headers, and content you choose to send. Do not
send API keys, private prompts, or other secrets in support email.

## 7. No sale of personal information

The Dev Island maintainers do not sell personal information or use app data
for cross-context behavioral advertising. The app currently has no developer-
controlled telemetry or remote crash-reporting service.

## 8. Security and your choices

You can choose which connectors to enable, disable notifications or automatic
update checks, disconnect Manus, remove Dev Island's hook entries, and decide
whether to copy, save, or share diagnostics. No system can be guaranteed completely
secure; report a suspected vulnerability without including secrets.

## 9. Changes and contact

Material changes will update the date above and must describe any newly added
data flow before the corresponding feature ships. Questions can be sent to
[alsoaxu@gmail.com](mailto:alsoaxu@gmail.com) or
[puzhen913@gmail.com](mailto:puzhen913@gmail.com).

---

# Dev Island 隐私说明

> 这是经过工程实现核对的草案，仍需产品负责人及法律专业人士审阅；目前尚未作为
> 新版线上政策发布，也不构成法律意见。

最后更新：2026 年 12 月 17 日

Dev Island 是一款本地优先的 macOS 应用。维护者没有为 App 运行账号系统、广告
网络、产品分析服务或由开发者控制的崩溃上报服务。但当用户主动启用某些功能时，
App 会与用户选择的第三方服务通信。本说明会明确区分本机处理与第三方连接。

## 1. Mac 本机处理的数据

Dev Island 可能处理 Agent/会话标识、任务标题、状态、阶段、时间、来源 URL、等待
或进度消息，审批详情、Claude Code 问题、选项、回答与 `ExitPlanMode` 计划正文，以及
只用于返回活跃本地 CLI 会话、以及判断该终端是否仍在运行它的有限终端宿主、TTY 与 tmux pane 提示。App 还会在本机
偏好中保存两个布尔型启动健康标记，只记录上个进程是否启动并到达 AppKit 的正常退出
回调；它不读取或上传 macOS 崩溃报告。状态菜单与空闲岛显示的“今天”汇总另外保存一个
本地日期戳和一个有上限的当日允许次数；当日会话数与 Agent 运行时长按需从上述本地历史
数据库汇总得出。这些数字都不包含会话、项目或工具名称，**清除历史记录**会一并重置。

Claude Code、Codex、Cursor、预览版 Gemini CLI、预览版 Qwen Code、预览版 GitHub
Copilot CLI、预览版 Kimi Code CLI 与预览版 Hermes Agent 的本地 Hook 只访问
`127.0.0.1`。这些 CLI 可能把完整且可扩展的事件载荷
交给 Hook 命令，其中可能短暂包含 Prompt、回复、transcript 路径、通知标题/正文、
工具输入、权限建议、错误 message/stack 或未来字段；Dev Island 只提取所需的标准化
任务字段，不记录或持久化原始正文。Copilot Preview 还会丢弃厂商生成的通知正文，
只保留固定的“需要审批/输入”类别文案；Kimi Preview 同样丢弃 Prompt、工具输入、
权限展示/结果正文与错误消息，只允许固定审批文案和白名单错误类别进入标准化状态，
并始终由 Kimi 原生界面完成审批。审批、问答与计划审阅内容只在请求等待期间
保存在内存中；用户批准
计划后，Dev Island 才把 Claude Code 注入的原始计划输入原样返回，且不会记录或
持久化这些内容。标准化终端/tmux 跳回提示只随活跃会话保存在内存中，不会进入
SQLite、日志、历史页面或复制的诊断。在 Claude Code 审批上选择"始终允许"时，Dev Island 把 Claude Code 自己建议的允许规则原样交回，由 Claude Code 保存到卡片写明的位置（本次会话、本项目的本地或共享设置、或你的所有项目）；Dev Island 不自行写入规则。拒绝请求或驳回计划时附上的理由只随这一次决定发送给对应 Agent 一次，不保存、不写日志、不出现在通知中。Claude Code 会话进行期间，岛上可能以你给会话起的名称或它看到的第一条提示词的第一行（最多 80 个字符）作为标题；该标题只随活跃会话保存在内存中，不进入 SQLite、历史、导出、日志或通知。对已经静默的终端 Hook 会话，Dev Island 会向 macOS 查询仍在使用该终端的进程短名，使 Agent 被杀或标签页被关闭的会话不会一直以运行中留在岛上；只在内存中读取这些短名，不读参数、环境或终端内容，不保存也不写日志。托管 Hook 还会上报它所在的进程号；Dev Island 只在内存中读取该进程及至多三级祖先的短名、父进程号与启动时间，用于在终端已消失但 Agent 仍在运行时不误结束会话，以及在终端仍被占用或无法读取、但 Agent 已退出时结束会话。点击 tmux 会话时只把已验证的 socket/pane 交给
本机可信 tmux executable，不经过 shell，不继承 HOME 或无关环境；stdout 仅在内存中
处理、上限 4 KiB，命令超时或异常时会被强制结束。在 iTerm2、Warp、WezTerm 与 kitty 中，托管 Hook 还会上报
该终端交给会话所在标签页或分屏的标识（WezTerm 与 kitty 另含该终端自身本地控制 socket 的路径）、`TERM` 的值，
以及当 shell 运行在 GNU screen 或 Zellij 内时的一个固定词，只随活跃会话保存在内存中。点击时 Dev Island
把标识交给正在运行的终端：以终端自己的会话链接投递给该应用；对 WezTerm 与 kitty，则通过终端应用包内自带的
命令行工具发往所上报的控制 socket，该 socket 必须属于当前用户，并与正在运行的终端的进程号核对。由此选中
会话所在的标签页。不使用"自动化"或辅助功能权限，数据不离开本机，也不读取终端内容。Terminal 与 Ghostty 不同：
它们只能通过 Apple 事件选中标签页，而这受 macOS 的"自动化"授权保护。除非你在设置中打开"跳转到确切的终端
标签页"，否则该功能处于关闭状态；关闭时 Dev Island 既不向 macOS 查询该授权，也不向这两家终端发送任何内容。
打开后，macOS 会就每个终端询问你一次；该同意覆盖该终端脚本接口提供的一切，而不只是选标签页，你可以在
系统设置 › 隐私与安全性 › 自动化 中撤回。Dev Island 只发送两段固定脚本：读取各标签页的终端设备，在 Ghostty 中
另读取各终端的 id 与工作文件夹；Dev Island 在内存中把它们与会话自己的设备和文件夹比较，并选中相符的标签页。
脚本不读取标签页显示的内容、历史或标题，不输入，也不执行、关闭或新建任何东西。读到的信息只用于这一次比较，
不保存、不记录，也不发送到任何地方。基于 VS Code 的编辑器不向外部开放它的终端，要显示会话所在的终端，
必须有一个在编辑器内部的扩展。只有当你在设置里为某个编辑器点“安装”时，Dev Island 才会安装它：把安装包写到自己的
文件夹，再运行该编辑器自带的命令行工具；它不向编辑器的文件夹复制任何东西，也不改编辑器的设置，“移除”以同样的方式撤销。
装了扩展的编辑器，每个窗口会在一个只有当前用户能进入的文件夹里开一个套接字。Dev Island 经它收到该窗口各终端的 shell
进程号、该窗口是否为远程窗口、以及窗口打开的文件夹或工作区文件的路径，并发出要显示的那个终端的进程号。哪个 shell 位于
会话的终端上，Dev Island 问的是 macOS 而不是编辑器；它也只理会属于即将被激活的那个编辑器的进程。扩展不读取终端显示的
任何内容，不输入，不打开文件，不发起网络请求；经此收到的信息不保存、不记录。设置页打开时，会向各窗口问同样的问题，
用来显示扩展是否在运行。以你的身份运行的其他进程同样可以连接这个套接字，得知这三样信息，并让编辑器的某个终端显示到前面。
删除 Dev Island 不会把扩展从编辑器里移除：请先在设置里移除，或在编辑器的扩展视图里卸载。导航取消状态只保存在内存中，
阻止后续命令和备用跳转；不能撤销已提交给 tmux 或 macOS 的动作。点击任务通知
可以离开当前问题编辑器，原有草稿仍留在内存中；不会发送答案或标记原生会话已读。

所有会改变本地会话状态的 Hook 请求还必须同时携带固定的浏览器预检标记，以及每次
监听启动或重试都会轮换的 256-bit 随机授权值。该值只短暂存在于内存和当前用户私有的
`~/Library/Application Support/island-app/local-hook-authorization.header` 文件中；文件
最多 128 bytes、权限为 `0600`。托管 Hook 启动器直接通过 Header 文件读取，OpenCode 插件
只保存路径并有界读取。授权值不会写入 Agent 配置、插件源码、进程参数、SQLite、日志、
复制/保存的诊断或任何远程服务。这会阻止同一台 Mac 上的其他用户伪造 Hook；当前登录
用户下能够读取该文件的进程仍属于本地用户信任边界。

预览版 OpenCode 集成会在无依赖插件内先过滤数据，再发送到本机回环地址。它只发送
schema 版本、七类事件之一、会话 ID、cwd、`busy` / `idle` / `retry` 白名单状态以及
有限的终端/tmux Header；标题、Prompt、消息、工具参数、权限 metadata 与原始错误不会
进入传输。请求不会被 await，并在一秒后 abort，失败会被忽略。Dev Island 不修改
OpenCode 的 `permission.ask` output，审批始终回 OpenCode 完成。

Hermes Preview 的内置原生插件在 Hermes 进程内运行，仅拷贝白名单元数据后发送本机
回环请求：固定事件、有限会话 ID、可选官方轮次 ID（至多 256 UTF-8 字节）、可选绝对工作目录、严格的完成/失败/中断布尔值及
固定 smart 标记。不序列化提示词、历史、工具输入、审批命令或原始错误。单个载荷至多
16 KiB，后台队列至多 64 项；HTTP 总时限一秒，读取至多 8 KiB 响应头后处理下一项，
不保留响应正文、不走代理或重定向、不回退发送原始正文。凭据不可用、元数据无效或
运行标记撤销时不发送；队列满时可能丢失观察，不阻塞 Hermes。除非另行启用下述原生
审批功能，审批仍在 Hermes 完成。
轮次 ID 用于内存中的事件排序和有界活动核对，防止已被取代的旧轮次回调覆盖新状态；不写入任务
历史，会话 finalize 或既有过期清理会移除缓存。没有轮次 ID 时保留旧行为，不猜测完成。
App 仅在内存中保留来源与事件到达时间。插件完整、启用且 App 收到真实认证事件才为
已连接；配置禁用优先于旧收据，桌面恢复与历史不算证据。配置操作与监听器重启清理
旧证据，激活期间新到达的事件保留。对完整且已启用的默认 profile，Dev Island 可在
启动、唤醒或手动重试连接时恢复缺失的运行卡片。它有界读取默认 profile 的进程与桌面会话登记，校验进程
身份后，通过短暂的本机 HTTP/WebSocket 请求查询 Hermes 的 `session.active_list`。
Hermes 原生会话令牌仅在内存中使用；响应中可能含标题与短消息预览，这些内容会被
丢弃，只使用匹配桌面会话的 ID 和活动类别。空闲会话、历史记录与待审批状态不会
被恢复为运行任务。仅在仍有恢复卡片时，每 15 秒串行重复同一有界探测，显示范围
限于该轮原先恢复的会话。确认空闲或消失后移除卡片，不推断成功或失败。读取不可用
时隐藏恢复卡片，并最多按 5、15、30 秒安排重试三次，受共享探测至少 15 秒的启动间隔
约束；持续冲突的 Hook 更新也会终止
陈旧恢复周期。Hook 接管、睡眠、断开或关闭会取消对应恢复；没有候选会话时不保留
刷新定时器。探测不发送消息、不恢复对话、不授予权限，原始响应与原生凭据不持久化
或记录日志。

新加载的兼容 Hermes observer 可在桌面事件中附带发送进程 ID 与进程启动时间。
这些字段在插件进程内生成，只在内存中与已校验的本机 Desktop 后端及会话租约匹配，
不进入任务历史、诊断或日志。旧 observer、缺少有效轮次或 Desktop 来源的事件
保留既有行为，不启动此项额外检查。

对于最多 16 个匹配的 Hook 运行任务，Dev Island 可复用同一个只读运行状态探针，
检查曾经正向观察到的活动是否已空闲。只有两次独立的空闲观察，且任务、轮次、运行
身份保持一致，才从活动视图中静默撤下旧运行卡片；不生成成功、失败、通知或新历史。
会话缺失、首次观察即空闲或读取不可用都不构成结果。新接受的活动恢复卡片；审批、
新轮次、睡眠、身份变化和断开会使旧观察失效。

恢复与这些检查共用一个串行探针，读取启动至少间隔 15 秒。Hook 候选有效时通常每
30 秒检查一次；首次活动见证和不可用重试都有次数限制，每个任务／轮次在连续两小时
内最多 244 次尝试。每次 App 运行在内存中最多保留 4,096 个轮次预算身份，重复事件、
睡眠和重连不重置预算；没有有效候选时不保留刷新定时器。原生状态接口不提供轮次
身份或待启动工作字段，因此本检查不能恢复准确结果，也不能保证发现 Hook 从未
到达的新工作。

Hermes 设置还提供明确的“移动插件文件…”操作：仅将已核对的 Dev Island 插件文件
移至用户选择的外置磁盘专用目录，在 Hermes 配置目录保留受严格验证的插件叶级符号链接。
磁盘必须执行文件所有权检查。App 不自动改变宗卷所有权设置，磁盘不可用或被替换时也
不创建内置磁盘备用位置。正常更新、断开及批量移除使用同一绑定位置。迁移与迁移恢复不会
启用、加载、启动或重启 Hermes，也不改写其配置或审批策略。对于用户已经明确发起的
移除，恢复可完成当次预定的局部配置移除，但仅当文件仍匹配记录的原始指纹或准确的
预期结果时执行。其他变化会停止恢复，不会从归档恢复已启用的配置。

所选外置目录保存私有插件文件、位置绑定及有上限的迁移日志与回滚归档。外置目录中的单份清理回执将中断后的最终目录移除绑定到同一身份。
记录含配置目录
路径、宗卷和目录/链接身份、文件元数据与摘要；归档仅含已核对的插件字节和严格限定的
Python 缓存文件。缓存不会被加载或复制到活动插件目录。日志仅保存配置指纹，不备份
配置正文、凭据或对话内容。这些记录仅留本地，不进入诊断、日志、任务历史或通知。
恢复必须明确选择原来的目标目录；其他磁盘或不匹配记录会被拒绝。

提交前，App 撤回旧 Hermes 活动投影并撤销原生审批操作，保持用户功能开关不变。
审批请求绑定最初的完整配置、插件文件与位置指纹，之后出现的有效替换也不能授权旧点击。
观察器还检查原始源文件/运行标记和外置位置；源替换、原磁盘断开、所有权检查失效或
绑定变化会停止后续发送。已发送的活动与决定不能撤回。界面的存储说明不会把普通活动
或桌面会话恢复当作 Hermes 已重新加载外置插件的证明。

“在岛上处理 Hermes 审批”默认关闭，启用前单独明确确认。App 校验已核对的桌面端与
后端安装、本机默认 profile 的进程和活跃会话租约，只对原生状态为等待且已在运行的
会话读取 `approval.pending`。请求 ID、完整命令、说明、原生选项及策略字段有大小
上限，仅在内存用于显示和变更比对，不进入日志、SQLite、诊断或通知。兼容性检查有界
读取安装信息、核对过的源码哈希、进程身份、启动参数身份和必要环境字段，不保留无关值。
只有用户明确点击“仅允许本次”或“拒绝”后，重新核验请求和会话身份，才针对精确 ID
发送 `approval.respond`；不使用全部、会话级或永久允许。仅原生确认恰好处理一项后显示
回执，丢失回执不自动重试。不启动或恢复对话、不修改 Hermes 信任或审批策略。原生令牌
与审批内容只存内存；关闭、断开和睡眠会取消操作并清空显示，已送达的决定不能撤回。
仅启用偏好保存在应用设置中，检查由事件触发，无定时轮询或额外启动器。

OpenClaw 预览原生观察器需要单独明确授予对话访问权限。该权限让 OpenClaw 能向其
Hook 传递提示词和对话历史；Dev Island 忽略这些正文，仅读取运行 ID、会话/transcript
身份、工作目录与触发来源。只有原生 user 触发创建任务；heartbeat、cron、其他非用户
或未知来源均不创建，即使共用普通对话 key。观察器用原生生命周期类别完成已知 run 或
报告明确取消；模糊 error/end 只移除该 run，不宣称成功或失败。消息投递与经过时间均
不能用于猜执行状态。旧 schema-1 包只证明传输到达，不创建或修改任务。
发送前仅复制 schema 版本、事件类别、session key、observer ID、序号及可选 run ID、
transcript session ID、cwd 及可选的固定格式受管插件构建标识。session key 可能含提供方/对话标识，可进入本机标准化
任务历史。提示词/历史正文、消息、收发方字段、配置、bootstrap 文件、工具输入与原始
错误均不检查或发送；观察器不修改 OpenClaw 的事件、提示词、工具、回复或审批。唯一目的地
是认证数字 loopback，发送不被等待，按会话排序，队列最多 64 个事件，HTTP 一秒中止。
每个已接受 start 预留终态队列位；运行表最多 512 条，待发送 reset 按会话合并，最多
256 条。容量或待发送 reset 导致观察缺口时，撤回同会话的已活动 run，不宣称完成；
原生 reset 前暂停接受此会话新 start。缺口集合最多保留 1,024 个会话 key，再增将超限
时撤回全部已活动 run，暂停新观察，直至 Gateway 重启加载新 observer。不会淘汰活动/
reset 保护来腾空间，没有后台轮询或完成超时。观察器读取同一个有界私有授权 Header
文件，凭据不写进源码或 OpenClaw 配置。

另有仅存于内存的回执，区分当前受管插件的活动与普通认证活动。构建标识由七个受管
文件生成，在原生回调路径加载时固定；活动发送时不读取新更新的文件来改写标识。
App 仅保留有界类别及可撤销的监听／配置回执，不把对端构建字符串写入任务、历史、
日志或偏好。配置变化、监听替换及退出使回执失效。它只证明曾收到对应活动，不证明
Gateway 持续在线或旧处理器全部卸载，也不构成针对同一用户其他进程的代码认证。
不增加网络心跳或新网络目的地。下述存储校验会在活动接纳前及空闲监测中执行有上限的本地文件检查。

OpenClaw 设置提供显式的外置插件迁移与恢复。迁移归档经过核对的旧插件，并在外置磁盘
专用目录安装当前版本的七个插件文件，一次原子修改两处发现路径，保留启用状态、允许/
拒绝设置及对话访问权限。内置配置目录只保留现有短路径运行时与 socket，不创建插件叶级
符号链接或内置源文件备份。恢复只完成已请求的移动、更新或移除，不从归档恢复授权。
不归档配置正文、凭据或对话内容；外置记录只含有上限的位置身份、文件/配置指纹、路径
归属和事务进度。

App 在接纳活动及发送审批前独立验证当前磁盘所有权、源文件/位置身份和模块加载代次，
实际 socket 写入队列也再次检查。收到有效观察后，同一共享本地检查每秒运行一次，休眠、
重置或退出时停止；失效后静默撤回观察，不生成完成结果。UI 属性读取不执行文件 I/O。
插件在模块加载时捕获身份，观察到源文件/绑定变化后永久停止该实例。Node 标准 API 不独立
校验 Darwin 磁盘所有权，因此 App 离线或检查间隔内的短暂变化无法追溯。后续活动可在完整
重新验证后接纳；已发送的决定无法撤回。这不证明 Gateway 持续在线，也不对同一用户下的
其他进程提供代码证明。

单独的“在岛上处理 OpenClaw 审批”默认关闭，启用前明确确认。现有受管 Gateway
插件提供仅本用户可访问的 Unix socket；App 启用后连接，才在同一 Gateway 内启动
官方审批客户端，无额外启动器，也不把认证令牌传给 App。这是同一用户边界，不隔离
本就以同一用户身份运行的其他程序。App 核验 socket 与 Gateway 进程，只接收有界的
命令或插件说明、执行位置、请求身份、选项与到期时间。完整原生载荷仅在插件内存做
摘要比对，App 仅接收展示字段。用户明确点击一次允许或拒绝后，官方 Gateway 扩展
接口按精确记录校验所见版本并解决该请求，不使用前缀匹配；在线原生客户端会收到
已解决事件。结果未知不重试，远程节点或启用了审批转发的配置仍由原生界面处理。
命令、说明、原生令牌、决定和协议帧不记录日志或落盘，仅保存启用偏好。关闭、睡眠、
退出和 socket 断开会停止审批客户端并清空待办显示，已送达的决定不能撤回。重新连接
会读取新的待审批列表；连接心跳不会作出决定，也不会启动对话。

当 Codex 的精确配置存在时，Dev Island 可能短暂启动由 OpenAI 签名的 Codex App
Server，仅调用 `hooks/list` 检查自身 Hook 是否已启用并受信任。有界响应可能瞬时包含
其他 Hook 的元数据，但只有 Dev Island 精确定义的汇总激活结果会离开探针；原始响应
不会联网、持久化、记录日志或进入诊断，并会在检查后尽力从内存清除。该探针不能修改
配置或信任，也不会创建 Codex 线程。
另一个由用户主动触发的“查看并授权”流程会显示 Dev Island 自己的精确 Hook 命令与
事件。用户确认后，受支持的 OpenAI 签名 Codex 版本会通过本机 `config/batchWrite`
保存这些条目的官方信任键与哈希；写入前重新核对定义并校验配置版本，写入后重新读取
`hooks/list` 验证结果，保留其他 Hook 的信任记录。打开设置或监测任务不会自动授权。
审阅内容和配置响应仅暂存在内存，只有用户确认的信任记录写入 Codex 自己的配置。

**Codex 任务监测默认开启，独立于 Hook。** 它有界读取 `~/.codex/sessions` 下的本地
JSONL（当 `CODEX_HOME` 指向绝对路径时读取 `$CODEX_HOME/sessions`），包括近期继续对话的
旧任务。仅在 macOS 报告该目录发生变化（单条文件系统事件
订阅及最多 64 个已发现文件的事件专用监听，在一秒内合并）、某条已显示的记录到期，
或需要完成有界补读、监控恢复时才读取；
不设周期性轮询定时器。每轮最多
读取 64 个文件、2 MiB 内容；目录发现最多检查 8,192 项并跳过符号链接。文件监听仅在监测
开启时于内存保留候选路径与事件专用描述符，不读取内容；变化回调不记录事件路径。两轮之间
每个被追踪文件最多在内存中保留一条未换行的记录（不超过 256 KiB）和 128 字节的身份前缀，
不落盘。
原始记录可能瞬时包含对话内容，但仅保留会话 ID、项目
目录、来源时间、回复状态和最多 120 字符 / 512 UTF-8 字节的标题。为了会话行上的“你：…”一行，监测还在
内存中保留你最近一条消息的第一行（最多 80 字符 / 320 UTF-8 字节；粘贴的内容块、Agent 自己写的消息和
单独一句“继续”会跳过）；它与标题不同，不写入任务历史、通知、日志或诊断，会话离开岛时一并消失。
Claude Code 的会话由它的提示 Hook 提供同样的一行，保存方式相同。为在会话行上显示，监测还会在内存中
保留 Codex 为最新一轮记录的模型名与推理强度（仅当二者都是简短的普通标识符时），以及为可选的输出速度读取的每次回复的输出 token 数与其记录时间（不读内容），不写入任务历史、通知、日志或诊断。标题可能取自首条
用户消息，并进入现有本地历史与用户开启的通知；该摘录可能包含用户写入的敏感内容。
除下述有界任务清单与工具活动外，默认监测不会另外提取或保存完整提示词、回复、推理、工具参数或凭据字段，也不传输会话
内容；唯一额外提取回复的路径是下述独立可选的完成结果回顾。设置中关闭监测会清除其实时观察；已有历史沿用原有保留
与删除控制。日志不产生审批请求，真实待处理的 Hook 审批始终优先。历史发现保持静默，
不从归档目录恢复会话。

**Codex 工具活动**随任务活动默认开启，也可在 Codex 设置中独立关闭（“工具活动”）。一轮运行期间，
现有读取器在内存中为当前步骤保留一条简短标签，让岛和会话行像对 Claude Code 一样显示 Codex
正在做什么：Codex 自己记录的步骤类别（读取、搜索、列目录、命令、编辑、MCP 工具），以及以下之一：
文件或文件夹路径的最后一段、搜索词、按原样的命令第一行、MCP 服务器与工具名，外加行数或文件数，或命令
是否失败、被中断。命令的第一行可能含有路径与参数；其中以及搜索词里明显的密钥（名称表明是凭据的赋值、
参数与带引号的键（命令、表单内容或 URL 查询串里的赋值都算）、授权头、URL 中的密码、`curl -u`、
`mysql -p` 与 `sshpass -p` 的密码、常见令牌格式以及较长的字母数字混合串）会在保留前遮盖，这只是尽力
而为，不是保证；也可能多遮住凭据参数名后面的一个普通词。调用结果只读 Codex 写在前面的简短
抬头，用来判断是否被中断或被拒绝；被拒绝的调用不再显示。命令输出、文件内容、diff、MCP 参数与结果、
推理、会话的工作目录以及读取或编辑的文件所在的文件夹都不保留。步骤名最多 64 字符，对象最多 96 字符。
不进入 SQLite、任务历史、通知、日志、诊断或支持导出；所属轮次结束、失败或被中断时丢弃；关闭此开关、
关闭监测或退出 App 时立即清除。在岛上允许某个调用所等的请求后，这个调用在运行期间继续显示。不扩大
读取目录，不传输任何内容。

**Codex 任务清单**随任务活动默认开启，也可在 Codex 设置中独立关闭。现有读取器只在
完整观察到当前轮次开始、`update_plan` 调用及其精确匹配的成功结果后保留步骤文字与
原生进度。跳读、未读完或不完整记录会隐藏清单。每项最多 32 步、8 KiB，内存最多
保留 64 项；文字可能包含私人项目信息。不会扩大读取目录，也不进入 SQLite、通知、
日志、诊断或支持导出。换轮、失败、会话移除、关闭清单或监测、退出 App 时清除。
关闭清单也会清空尚未确认的步骤文字并停止提取；重新开启只接纳后续已确认的清单更新，
不重新填入旧步骤，也不重启已经符合条件的最终回复预览。设置变化只唤醒现有的有界
读取流程，不增加读取器、读取目录或轮询定时器。
回复结束后最多保留五分钟，不会自动把未完成步骤标成完成。启动时可以从现有有界读取
恢复仍有效、完整绑定的当前清单，不触发通知或审批。

**Claude Code 子任务活动**通过明确的 `SubagentStart` / `SubagentStop` Hook 将有界
agent ID 与角色归到所属 session ID。只有已经观察到主会话与子任务开始才接纳记录；
它们仅在内存保留，不进入任务历史、通知或主会话计数。Stop 仅表示子代理结束回复，
不表示工作成功。不会保留或打开 transcript 路径与回复正文。主会话移除与有界过期会清理子记录。

**OpenClaw 子任务活动**由受管观察器把明确的原生创建事件、成功工具结果和已观察到的
用户运行关联起来。仅读取父子会话与运行 ID、工具名及分类结果，不保留参数、消息、
标签或错误正文；完整工具事件在丢弃这些字段前可能瞬时进入观察器。待关联缓存和
子记录缓存分开限额，各最多 128 项，仅保留在内存中。沿用已认证的本机回环通道，
不进入任务历史、主会话计数或生命周期通知。心跳与后台活动不能建立父身份；缺少事件
只会移除或省略活动，不代表成功。此功能需更新受管插件，不会开启原生审批决定能力。

**可选 Codex 完成结果回顾**默认关闭。在 Codex 连接设置中开启后，现有有界日志读取器
仅提取开启之后观察到 `task_started` 的根会话成功轮次中的最终 `last_agent_message`。
不补读历史回复、不读取子任务回复、推理或工具结果。摘录按完整字符限制为 8 KiB，绑定
精确会话与轮次，最多保留 64 项，且仅在内存保留至多五分钟；可能包含敏感对话内容。
新轮次、失败、关闭回顾或任务监测、退出 App 会清除对应内容。沿用现有目录、文件与
扫描预算，到期清理不触发额外扫描。回复不进入 SQLite、通知、日志、诊断或支持导出，
仅开启偏好会保存。岛上只读结果需要主动展开，Markdown 链接只显示文字，不加载远程
图片；打开 Codex 使用现有已验证任务身份，不采用回复中的 URL。

只有在用户显式运行工程诊断命令 `local-live-readiness` 时，Dev Island 才会对已知
本地 Claude Code/Codex 可执行文件执行有界的版本检查，并向本机 Hook 监听器发送
一次性随机 challenge。版本输出最多 4 KiB，只在内存中比较版本 token，之后清除，
不会打印、记录或持久化；监听器拒绝来自浏览器 Origin 的请求，也不会返回任务或
配置内容。该命令不会安装/更新 Hook、修改 Codex 信任、创建会话或访问 Dev Island
远程服务。

独立的工程诊断命令 `local-hermetic-listener-check` 只会在随机本机回环端口短暂启动
一个使用内存随机授权且不含任何 Agent route 的监听器。它先验证 challenge route，随后
停止监听器并再次确认 route 已消失；不会读取或写入生产授权文件、Agent 配置、Keychain、
SQLite 或任务。底层 framework 日志被关闭，终端只输出五行固定低基数状态。该 transport
夹具通过不代表生产 App 已监听，也不代表真实 Agent 会话已经可用。

Settings 与 Welcome 会在本机后台 worker 中执行这些有界配置扫描，以及用户明确触发的启用、更新和停用，
因此 JSON/TOML/YAML 解析与文件/目录同步不会阻塞界面。主线程只接收低基数的已安装/需更新/未安装
状态、等待厂商同意或重载激活的已配置状态、目标成功/失败分类或固定错误文案；配置字节、路径、parser
错误和无关 Hook 内容都不会返回。
操作 ID 与进度状态只存在于内存中，不会新增网络或持久化目的地。
Settings 会在页面切换层之上保留一个仅内存的 mutation owner，因此即使离开并重新打开
Agent Connections，单 Agent 更改也不能与 **Disconnect All…** 并发。批量 worker 只返回
无变化、断开总数或固定失败，不会把配置路径、原始错误、文件内容或无关 Hook 带回界面。
关闭 Settings 后，该呈现状态会在任何已经开始的原子文件事务到达既有完成边界后释放。

Claude `ExitPlanMode` 计划正文同时受字符数与 262,144 UTF-8 bytes 上限约束。块级和 inline
Markdown 只会在本机后台 worker 中为每个请求解析一次，界面只接收最多 512 个完整块的不可变
document；渲染块、request/operation ID 与进度状态只存在于内存，不会新增网络或持久化目的地，
晚到结果会被丢弃。完整非空 document 准备好之前 Approve/Reject 不可用；空白或过度复杂的计划
不能在截断岛内视图中批准，只能选择回到 Claude Code 查看完整内容。

**本地用量洞察默认关闭。** 用户开启后，岛和设置页共享同一份本地 Codex
`token_count` 限额快照。已有 Codex 日志变更事件最多每 60 秒触发一次刷新，用户也可
手动刷新；没有永久的闲置用量文件轮询。显示时钟只更新新鲜度与过期提示，不读取文件，
也不产生额度或周期重置证据。

每次刷新最多检查 8,192 个目录项，仅保留最新 24 个候选，并通过 no-follow descriptor
校验文件类型、owner 与权限，再精确读取首次测量的最多 512 KiB 尾部；文件并发增长
不能扩大读取。快照必须使用真实供应商事件时间，不使用文件修改时间代替。文件修改时间
只可用于候选排序，不能让旧事件变新。缺失、未来或超过 15 分钟的事件不能触发提醒；
过期或未知窗口明确保持不可用/过期，不能靠定时器把百分比归零。

解码模型不包含 Prompt、回复、路径、账号/会话 ID 或凭据，只把百分比、窗口时长、
重置时间与事件时间交给界面。不会联网、访问钥匙串，快照与去重记录不会进入数据库、
日志或诊断。关闭功能会取消相关工作并清除内存摘要。由于本地记录不含账号身份，当前
功能不能保证多账号隔离，也不能证明某个具体账号的额度已完全恢复。

**Claude Code 用量默认关闭**，与本地用量洞察相互独立。Claude Code 只在一处报告 5 小时
与每周限额：每次响应后交给状态栏命令的那份 JSON。打开开关后，Dev Island 会成为你自己的
`~/.claude/settings.json` 里的状态栏命令。原先没有状态栏时，它打印一行限额；这时
Claude Code 会隐藏一部分自带的页脚提示（它对任何状态栏都这样），没有限额可报的会话里
这一行是空的。你已有的状态栏会被包装起来：你的命令原样由同一个 shell 运行，拿到同一份
JSON（末尾换行被规范为恰好一个），输入的一份副本在后台交给 Dev Island；即使 Dev Island
或其启动器不存在，它也照常运行。

Dev Island 只在你使用开关或“重新连接”“移除”按钮时改动这个文件。改动的值只有
`statusLine.command`，原先没有状态栏时则是整个 `statusLine` 条目。与连接 Hook 时一样，
文件是整体重新写出的：键的顺序与数字写法会被规范化，文件不存在时会被创建。关闭开关会
恢复你的命令，但不恢复原来的排版。你或其他工具改动该设置后，Dev Island 不会自行把自己
加回去；被手动修改过的行、无法识别的设置形状，以及由项目或受管设置指定的状态栏，
Dev Island 一律不动。这项设置只随开关变化：退出或删除 Dev Island、“全部断开”都不会
移除它，所以删除 Dev Island 之前请先关闭开关。

这份 JSON 还包含工作目录、模型、会话名称与费用。Claude Code 的状态栏命令只把它发到
本机的回环地址 `127.0.0.1`，即 Dev Island 监听的地方，使用与 Hook 相同的私有授权。
Dev Island 只解码两个限额窗口，以及会话标识与会话的 API 累计用时（仅用于区分新响应与
重复上报）；只在内存中保留得到的百分比与重置时间，以及至多 64 个会话的上述两个值，
其余内容不记录、不保存。开关关闭时，监听端不保留也不应答任何内容。本功能
不读取 Claude Code 的登录凭据或钥匙串条目，也不发起任何网络请求。Claude Code 只为
Pro、Max 和 Ultra 订阅提供这些限额，只在终端会话中、且在会话第一次响应之后提供；
数字以该会话最近一次响应为准，不含账号身份，缺失时绝不估算。

**Antigravity 用量默认关闭**，与 Claude Code 用量、本地用量洞察相互独立。Antigravity CLI
（`agy`）只在一处交出额度：交给状态栏命令的那份 JSON。打开开关后，Dev Island 会成为你自己的
`~/.gemini/antigravity-cli/settings.json` 里的状态栏命令。原先没有状态栏时，它加上一条，
在 CLI 自带状态栏的下面打印一行限额。你已有的状态栏会像上面 Claude Code 那样被包装起来：
你的命令原样运行，拿到同一份 JSON，输入的一份副本在后台交给 Dev Island。Dev Island 只在你使用
开关或“重新连接”“移除”按钮时改动这个文件，不会自行把自己加回去；CLI 的设置文件夹不存在时
什么都不改动：开关保持关闭，设置里会说明没有装好 CLI。只有终端里的会话会报告；Dev Island
不向 Antigravity 桌面应用查询。

这份 JSON 还包含工作目录、会话标题、记录文件路径、模型、套餐、登录账号的邮箱地址与费用。
状态栏命令只把它发到本机的回环地址 `127.0.0.1`，使用与 Hook 相同的私有授权。Dev Island 只解码
每个额度桶的剩余比例与重置时间，以及会话标识与会话的 token 总数（仅用于区分新响应与重复上报）；
只在内存中保留得到的百分比与重置时间，以及至多 64 个会话的上述两个值，其余内容（包括邮箱地址）
不解码、不记录、不保存。本功能不读取 Antigravity 的登录凭据、令牌或钥匙串条目，也不发起任何
网络请求。Google 公布了字段名，但只公布了一个额度桶的名字，所以哪个桶是 5 小时窗口、哪个是
每周窗口，是按桶的名字和重置时间判断的；判断不了的桶不显示，多组模型同时报告时显示离上限最近的
那一个。这是照公开说明做的，没有用真实会话核对过。

**用量提醒是独立且默认关闭的选项。** 本地用量洞察、Claude Code 用量或 Antigravity 用量开启后，可另行启用提醒并选择
50%、80% 或 90% 阈值，默认 80%。只有新鲜观测跨过阈值、达到 100%，或新供应商
快照证明进入用量更低的新周期时才会提醒。按窗口种类、时长和供应商重置时间在内存
去重；同周期接近上限后可再升级一次耗尽提醒，百分比下降不清除去重历史。首次开启、
重新开启、唤醒、重启或修改阈值都静默建立基线，不补发旧通知。新周期提醒要求同类、
同时长窗口的旧周期已达到阈值，并由旧重置时间之后的新事件、更晚的重置时间与更低且
未达 100% 的用量共同证明，单纯时间到点不代表恢复。

额度通知只含固定供应商/窗口标签、数字用量/阈值与设置路由标记，不含任务、会话标题、
路径、Prompt、回答或凭据。通知遵循 macOS Notification Center 的授权与专注模式，
点击只打开用量设置；已投递通知由 macOS 存储。关闭、重新配置、休眠或停止时，App
会请求移除自身的额度通知，并在启动时清理上次运行遗留的额度通知。Dev Island 只持久
保存显示/提醒偏好和选定阈值，当前观测与去重状态仅留在内存。

**你离开时，用量提醒会等你回来。** 显示提醒前，Dev Island 只在本机检查显示器是否睡眠、
屏幕是否锁定、是否切换到了其他用户，以及是否已两分钟没有键盘、鼠标或触控板输入。
它只读这几个标志和距上次输入的秒数，从不查看、记录或监听输入本身，也不需要额外权限。
离开期间出现的提醒在内存里等待，你回来后用同一窗口的最新读数显示，读数仍须在 15 分钟
以内。关闭提醒、修改阈值、Mac 睡眠或 App 停止时，等待中的提醒随已投递的一起清除。

**测试通知只在用户于用量设置中主动点击后发送。** 通知明确标为测试，不含真实供应商
数据、额度百分比、任务/会话详情、Prompt、回答、路径、账号或凭据，不伪造额度事件，
也不修改本地用量洞察或用量提醒偏好，绝不自动发送。系统授权尚未决定或已拒绝时，先
显示需要权限或打开系统设置的状态；只有单独、明确的授权操作才可请求权限。测试沿用
现有声音偏好与声音门控。

提交成功只表示**已交给 macOS**，不代表已送达或已看到；只有实际点击通知才标记为
已打开，并打开用量设置。App 内存中最多保留一个当前测试 UUID，使用独立的
`usage-test-` 通知标识前缀与布尔测试标记；休眠、停止，或本地用量洞察、Claude Code 用量与 Antigravity 用量都已关闭时清除测试
通知与状态。迟到的提交回调只能移除自己的通知，不能移除新测试；前台展示会再次检查
当前身份与生命周期。通知展示和保留由 macOS 控制。以上是实现边界，不代表真实系统
送达或用户验收已经通过。

**Hook 心跳只读日期，不读会话。** 为了发现已连接的 Agent 正在工作但 Hook 已悄悄停止汇报
（例如 Codex 中不再受信任的 Hook），Dev Island 会把该 Agent 自己会话文件的最新修改时间
（`~/.codex/sessions`、`~/.codex/archived_sessions`、`~/.claude/projects`）与最后一次收到的
Hook 事件做比较。它最多枚举 8,192 个目录项，只读取文件类型与修改时间，从不打开会话文件，
内存中只保留正常/未汇报/空闲/未知四种状态。

**项目分支标签只留在你的 Mac 上。** 为了显示本地 Agent 会话正在哪个 git 分支上工作，
Dev Island 只会通过属于当前用户的 no-follow descriptor，从该会话项目目录（最多向上查找
八层父目录）的 `.git` 条目与 `HEAD` 文件读取至多 4 KiB。界面只会收到有界的分支名或
七位提交前缀；不会打开项目中的其他文件，分支也不会被记录到日志、数据库、诊断或发送到
任何地方。

**智能抑制只看哪个 App 在最前面。** 为了不在你正看着的会话上弹开岛，Dev Island 把最前面 App 的
bundle id（由 macOS 提供，不需要授权）与会话所在的 App 比较：会话的 Hook 报告的终端或编辑器，
否则是 Agent 自己的桌面 App。不读取该 App 的窗口、标签页或内容，比较结果不保存、不记录、不发送。
在“通知”设置里关闭它，每个请求都会照常展开岛。同样，某个 App 退出时，Dev Island 只记下它的
bundle id，在它保持关闭约二十秒后，结束住在这个 App 里的会话（Hook 报告以它为宿主且没有终端的会话，
或 Codex 自己的记录写明由桌面版发起的会话）。

标准化任务记录及 Manus 进度事件可能保存在：

`~/Library/Application Support/island-app/tasks.sqlite`

本地 Hook 原始载荷不会上传给 Dev Island 维护者。
用户可以逐个移除连接器，也可以使用 **设置 → Agent → 连接帮助 →
全部断开…**。两种方式都只删除 Dev Island 受管 Hook 条目及归属明确的插件/包文件
（连同 Agent 自己为该插件生成的字节码缓存和空的运行目录），用户设置和其他 Hook
继续保留；全局操作会在写入前准备全部编辑，中途失败时回滚，且不会覆盖同时发生的
外部配置修改。对于 Kimi Code 共用的 TOML 文件，Dev Island 会校验完整语法但不会
重新序列化用户设置，只编辑显式受管区块，其余字节保持不变。
对于 OpenCode Preview，Dev Island 只拥有带精确 marker 的完整
`~/.config/opencode/plugins/dev-island.js` 文件；不会覆盖或删除未归属冲突、符号链接、
目录/device 或超过 256 KiB 的文件。受管文件权限为 `0600`，并参与同一回滚边界，
但不会覆盖操作期间由外部重建的路径。
Hermes Preview 连接会准备默认 `~/.hermes/plugins/dev-island/` 下的三个受管文件：
`plugin.yaml`、`__init__.py`、`.dev-island-active`。文件 `0600`、新目录 `0700`；
Yams 6.2.2 完整校验和源区间编辑保留无关配置。迁移只移除精确旧受管 shell Hook，
旧启动器停止 Hermes 转发，不修改 shell allowlist 或 `hooks_auto_accept`。
用户明确点击“启用 Hermes 插件”才调用已安装的官方 CLI；可能即时加载到桌面端或
Gateway。Hermes 自行管理启用与环境事务，可能下载依赖；观察插件本身无额外依赖，
事件只发往本机。不支持结构、不安全文件和外来同名文件失败关闭。断开首先撤销运行
标记，然后事务清理受管文件及 enabled/disabled 中精确插件 ID，保留其他插件与配置。
旧 callback 停止发送，已发出的请求无法撤回；回滚恢复文件不保证旧运行对象复活，
设置会提示重开 Hermes。重启 Hermes 才完全卸载内存代码。
OpenClaw Preview 拥有 `~/.openclaw/hooks/dev-island/` 下带 marker 的 `HOOK.md`、
`handler.js`、`openclaw.plugin.json`、`index.js`、`observer.mjs`、`approvals.mjs` 与
`approvals-protocol.mjs`。在
`~/.openclaw/openclaw.json` 中仅管理 named internal Hook enabled、
`plugins.load.paths` 的精确包路径、`plugins.entries.dev-island.enabled` 及单独批准的
`plugins.entries.dev-island.hooks.allowConversationAccess`。旧 Hook marker 不足以
证明已有同名 native plugin 配置的所有权。连接/更新会先解释主机提供的提示词/历史
访问能力，明确同意后才增加 grant；取消或关闭不改连接配置。刷新、更新与重连均不静默
扩权。严格 JSON 编辑保留无关设置及条目其他选项，拒绝 JSON5/重复键，不绕过全局
Hook/plugin 禁用、deny 或限制性 allowlist。受管文件 `0600`，新建目录 `0700`，配置与
包文件共同预检、比较和回滚；移除保留无关文件/选项，只移除受管 grant 与精确路径。
Dev Island 不自动重启 Gateway；用户可在设置中明确请求安全重启，使已准备的变更生效。
仅针对已核对的默认本地、非 TLS 配置，通过固定的 `gateway call gateway.restart.request`
及安全重启 reason，调用与 `gateway restart --safe` 相同的原生协调器，读取 RPC CLI 的 JSON 回执；
目标固定为数字回环地址。原生 CLI 对固定目标要求显式凭据，因此从同一份已验证配置
取得相应的内联 token 或密码，仅用于该隔离子进程的环境变量；不写入命令参数、日志、
诊断或任何新的持久文件。Secret 引用及暂不支持的认证方式仍由 OpenClaw 自行管理。
命令有输出大小和运行时间限制，原始结果丢弃。本地偏好只保存一条小型恢复收据：随机请求
ID、时间、已受理/未知类别，以及 profile 身份、完整配置和七个受管文件的 SHA-256；不保存
配置正文、路径、凭据或任务内容。重开后重新核对同一安装，已受理仅恢复“等待活动”，
未知仅恢复“结果尚未确认”；配置、受管文件、profile 身份变化或断开会清除收据。当前插件在新作用域内的活动
只清除当前等待，保留与安装绑定的请求收据；重开 App 后，收据不能代替当前活动证据。
请求结果不证明 Gateway 已重启或已加载观察器。不强制重启、不自动重试；移除已加载的代码
仍须原生重载。

OpenClaw 的“检查连接”通过相同的已验证本地 CLI 和隔离凭据边界，执行一次有时限的
只读 `gateway call gateway.restart.preflight`，不会请求重启。原生输出可能包含任务标题，
但仅在内存保留可访问性结果类别，原始输出丢弃，完成时重新检查配置。Gateway 可访问
不证明观察器已收到活动，也不消除待确认的重启结果。此操作不启动后台轮询。

## 2. Manus 连接器

可选的 Manus 连接器会按用户操作直接访问 `https://api.manus.im`，发送 Manus API
Key、任务或 Webhook 标识以及停止任务指令，并接收任务标识、标题、状态、时间和
任务 URL。相关处理受 Manus 自身条款与隐私政策约束。

API Key 作为 macOS 钥匙串项目保存，service 为 `app.devisland.Island`，account 为
`manus_api_key`，且仅在本机解锁后可访问。断开 Manus 会删除该项目。

Dev Island 的普通单元测试与 PR 测试不会读取、新增、更新或删除当前登录用户的钥匙串项目；
它们注入进程内存存储，只检查 shipping adapter 固定的 device-only、非同步 query 策略。随机
Keychain service 名称不视为隔离。未来任何真实 Keychain 验收都必须在显式、可处置的 macOS
测试账户或虚拟机中运行，不得使用维护者的日常登录会话。

当前 Release 配置没有启用公网 Manus Webhook 创建/投递与 Cloudflare Quick Tunnel；但会保留
credential-backed 清理与 reconciliation，避免遗弃旧回调。Dev Island 已按 Manus 当前 v2 文档
实现 `https://api.manus.ai` 的鉴权公钥获取、回调注册与签名事件处理，并可通过
`GET /v2/webhook.list` 接收账号下最多 1,024 项 Webhook ID、精确回调 URL、active/inactive 状态与
创建时间。完整 list URL 只在恢复匹配时存在于内存。每次注册跨越网络前，单一 versioned 本机
recovery envelope 会把回调 URL 的 SHA-256 digest、随机 attempt token、开始时间与 cleanup-ID
ledger 一起保存；不保存 Webhook payload 或任务内容。恢复发现的 ID 也必须先原子绑定到同一
envelope 并完成 readback，之后才能删除。

恢复只考虑 active、精确 URL digest 相同、且创建时间位于 attempt 开始时间前后各 300 秒内的
条目，并且该 digest 必须只属于一个本机 attempt；无关条目永不删除。同 digest 对应多个本机
attempt、provider list 非法/超限、list 失败或为空、inactive、超出时间窗、损坏 envelope 或只有旧版
token 的状态都会失败关闭并保留凭据。精确 ID 一旦持久绑定，后续重试不再重新 list 账号。只有
2xx 且 JSON `ok: true`，或来自同一官方 origin 的精确 404 `not_found`，才能确认删除后置条件并
清除本机状态。credential-releasing stop 只有在 ID ledger、attempt/token 记录以及全部 registration、
listing、deletion ownership 均为空且未损坏时才能成功。

公钥最多只在内存缓存一小时。但真实账号仍未完成 create、签名投递、生命周期、list/delete 与
read-after-create/read-after-delete 一致性的端到端验收，因此正式版本继续失败关闭，未完成复核前
不得启用。Quick
Tunnel 启动输出仅在内存中有界读取（最多 1 MiB），不记录、不持久化；验证回调 Origin
后继续只排空并丢弃。远端注册前还必须用随机私有 challenge 证明本进程拥有本机监听器；
响应最多 256 字节，禁止重定向、代理与离开本机。静默、超量输出、取消、端口冲突或拒绝
退出的子进程都会进入有界终止清理。
签名事件使用最多 1,024 个有限 event ID 的纯内存重放窗口。每个 ID 只保留到对应已认证签名
时间戳到期；同 ID 的较新有效 retry 会延长到期点。若全部条目仍有效，新 ID 会临时返回 503，
而不是驱逐一个仍可被重放的旧条目；重复 ID 返回成功但不再次改变任务状态。已经 Completed
或 Failed 的 Manus 任务也不能被后来的 stopped 事件拉回 Waiting。该窗口不会写入偏好、
SQLite、日志或诊断。

源码仓库另含维护者主动运行的真实验收包装器。它不从参数或环境读取 Manus Key，Key
仍只进入 CLI 的交互式隐藏终端输入。运行时只在 T7 Shield 保存私有本机证据包，包括本轮
CLI 副本、源码/二进制哈希、commit 与 dirty/clean、UTC 时间及退出/验证状态，并只允许固定
低基数 checkpoint；Key、provider 标识、回调 URL、payload、任务内容和原始错误都不进入
证据。只有 CLI 成功退出且精确 transcript 契约通过时才会生成 accepted marker。
源码证据会自动覆盖全部 IslandCore/CLI 本地编译输入、精确且 clean 的 dependency checkout
revision，以及构建前后的 Swift/Xcode/SDK 指纹；只记录哈希与 revision，不复制依赖源码或
用户数据。

## 3. 自动更新

启用经过认证的自动更新后，Sparkle 会从 GitHub Releases 请求 XML Appcast 与更新
压缩包。Dev Island 关闭了 Sparkle 系统画像；GitHub 仍可能依据其隐私政策接收 IP、
时间与 User-Agent 等普通网络元数据。用户可在设置中关闭自动检查。

源码仓库还包含一条仅供维护者运行的一次性旧版→新版更新门禁。合成 App、公开 fixture key
和仅回环 server 全部位于 macOS 当前用户的随机 `0700` 临时目录；pinned Sparkle 源码构建与
更新运行分别收到两个私有 HOME，运行时设置 `__CFPREFERENCES_AVOID_DAEMON=1`，固定哈希
源码覆盖层把 helper cache 与 launch-job 状态路由到该临时根。门禁不会读取或写入维护者真实
偏好/cache，不调用 `defaults write/delete`，不触碰已安装 Dev Island，也不接收生产更新私钥。
退出时删除完整临时根；失败清理只允许向可执行文件完整路径仍位于本次随机根下的 helper 进程
发送信号。

## 4. 通知、日志与诊断

获得通知权限后，macOS 通知中心会接收显示通知所需的 Agent 名称、任务标题、阶段或
等待消息。开启状态音时，跟进提醒和用量提醒的通知还会带上一段 App 内置短音效的文件名，
这些声音遵循 macOS 的专注模式与通知声音策略。是否在锁屏显示由系统设置决定。

**实时任务事件的提示音由 Dev Island 自己播放。** 会话需要你处理、失败或完成时，提示音来自
App 内置的音效，由 Dev Island 在本机播放，不交给通知中心，所以不论是否显示通知都会响。这些
提示音不遵循 macOS 的专注模式。每一种都可以单独关闭，也可以用一个开关全部关闭（在设置里，
或在岛的面板上），音量在设置里调。打开“锁屏或显示器睡眠时”（默认关闭）后，Dev Island 只在这类
事件发生的那一刻、只在本机检查屏幕是否锁定、显示器是否睡眠；是的话不出声，岛也不自动展开。
它只读这两个标志，不保存任何内容，也不需要额外权限。这个开关现在位于“设置 › 通知 › 安静场景 ›
锁屏或显示器睡眠时”。同一组的另一个开关“录屏或共享屏幕时”（默认关闭）把岛的窗口标为不可捕获，
macOS 就不会把它录进屏幕录制、屏幕共享和截图。Dev Island 为此不检测、不读取任何录屏或共享，
只设置自己窗口的一个属性。

可选的「仍待处理时提醒一次」默认关闭。开启后，可选择等待 1、2、3 或 5 分钟（初始为
1 分钟），到点重新确认现有请求仍待处理，才发送一条通用本地提醒。提醒不包含 Agent
命令、问题、答案、任务标题或会话 ID；点击只打开岛，不会回答问题或批准请求。请求身份、
期限与单次提醒记录只存在内存，每次 App 运行最多记住 4,096 个身份。已答、撤回、过期
或不可用请求取消计时；关闭提醒、睡眠及 App 退出取消调度，并清理本功能已失效的通知。
唤醒后重新等待完整间隔，不补发错过的提醒。通知的显示及保留由 macOS 管理。Dev Island
重开时先清理带本功能标记的旧提醒，再开始新计时，保留其他任务通知。Dev Island 只保存
此偏好和所选间隔，不新增对话内容持久化或网络流量。

独立的「Codex 未读回复」同样默认关闭，可单独选择 1、2、3 或 5 分钟间隔。它只复用
现有本机根会话订阅，从已接收的 owner 快照保留轮次身份、明确的运行／完成状态及
可选的会话级未读标记，不读取额外会话，也不保留回复正文。必须观察到同一轮次从
运行到完成，并在通知前再次收到合格的 owner 观察，才可提醒；状态不明则取消。
原生已读事件只用于请求有界刷新，账户 context 与事件中的原始未读值立即丢弃。
App 不写入原生已读状态，也不把打开应用当成已阅读的证明。

当前证据最多覆盖 16 个根会话；每次 App 运行在内存中最多保留 4,096 个终态身份，
避免睡眠、重连和偏好切换导致重复提醒。不会补发历史完成；没有候选时不轮询刷新。
通知只包含通用文字、已有的可选声音及路由标记，不向通知中心发送回复、标题、路径、
账户或会话 ID。Dev Island 只持久保存开关与所选间隔。关闭、睡眠或资格失效时取消
待处理工作，按准确通知 ID 清理旧提醒。通知投递与保留由 macOS 控制，恰好在通知
投递时发生的阅读行为仍可能晚于最后一次已观察的快照。

Dev Island 使用 Apple 统一日志记录运行事件，并设计为不写入 API Key 或原始响应
正文。**Copy / Save Diagnostics** 只在用户主动点击时，把同一份版本、系统、架构、
Manus 连接状态、本地 Agent 监听器健康状态和聚合数量放到剪贴板，或保存到用户选择的
本机文本文件；不包含 Key、Prompt、标题、任务/会话 ID、URL 或路径。文件以仅当前
用户可读写的权限创建，并由用户决定保留或删除。诊断会说明上个进程是否记录了正常
退出，但不会把强制退出、断电、系统重启或真实崩溃中的任何一种擅自判断为具体原因，
也不会上传或自动发送。诊断准备与用户确认后的本机文件事务会进入本机后台 worker，文件
同步不会阻塞界面；离开 Support 页面后，晚到结果不会再更新旧界面，但已在用户确认位置
开始的原子写入可以安全完成。该调度边界不会新增任何数据或目的地。

仓库维护者使用的 Pull Request CI 另有一份独立的脱敏工程诊断。它只包含仓库/运行标识、
固定构建门禁结果、测试聚合数量、已清理的失败测试名、已完成的安全子门禁，以及临时日志
是否可安全读取的低基数状态；不会从用户安装的 App 收集数据。原始日志、任意断言/错误
正文、环境变量、凭据和 Dev Island 用户数据均不进入诊断。摘要会显示在 GitHub Job 中；
只有运行失败时，两个脱敏文件组成的 artifact 才由 GitHub 保留 14 天。链接、不安全、
超限或读取中变化的输入会被省略，而不会被复制。

仓库还包含一套独立的、仅由维护者主动运行的 Codex 真实审批证据包装器。维护者必须显式
选择一个本机 Codex session、Dev Island 历史数据库、proof 文件、被测 App 与 CLI，以及三张
已经人工复核的状态截图。包装器通过有界 no-follow descriptor 读取原始 session 与数据库，
但绝不复制两者；私有 T7 Shield `0700` 证据包只保留固定低基数状态 transcript、一条脱敏的
Completed 任务记录、产物与可执行文件哈希、精确 proof、三张截图，以及对
`waiting,allow_once,running,completed` 视觉顺序的显式人工确认。符号链接、多硬链接、不安全权限、
读取中变化、意外 session 事件、版本漂移、无效 App 签名、哈希变化，或缺少 Codex exit-zero / 最终
marker 时都不能生成 `ACCEPTED`。仓库只签入脱敏 receipt，供 CI 与 tag Release 强制验证已记录的
闭环；原始 Codex 消息、reasoning、无关数据库行、本机路径或凭据不会进入仓库。该流程仅用于
维护者 QA，不检查用户已经安装的 App。

仓库另有一套仅供维护者使用的 Codex 拒绝/超时真实决策分类与证据包装器。它只在本机读取维护者
明确选择的一条 Codex session、预期始终不存在的 proof 路径、一条匹配的 Dev Island 历史记录、
被测 App/CLI 与两张人工复核图片，不访问网络。原始 JSONL、SQLite 行、prompt、reasoning、命令
和本机路径均不复制；私有 T7 Shield 包只保留固定 checkpoint、脱敏任务行、哈希、两张 JPEG 与
proof 不存在证明。`explicit_island_deny`、`neutral_timeout_fallback`、`sandbox_rejection` 与
`interrupted_attempt` 四类结果彼此独立；只有在 90 秒原生回退前完成、proof 仍不存在的第一类
可以生成 `ACCEPTED`。解析器绝不执行 session 中记录的 JavaScript。现已有一条解锁状态真实岛内
拒绝通过完整 package gate，仓库仅签入其脱敏 receipt；原始 session、数据库、命令、proof 路径和
本机路径仍不进入仓库。该维护者 QA 流程不检查用户安装的 App，也不改变 macOS 辅助功能或外观设置；
receipt 也不会把单次 dirty-worktree QA 会话变成 clean 商业 Release 声明。

Security gate 还会在本机对有界 UTF-8 的 App、QA、CI、Release 与 workflow 源码进行静态扫描，
拒绝可能修改维护者 macOS 登录会话偏好、终止无关进程、改变 launch-service 状态或运行
`osascript` 命令的命令/API。App 自身在 Terminal 与 Ghostty 中由用户开启的标签页选择（见上文）在进程内运行
两段固定脚本，不属于这项扫描的对象。扫描不执行源码、不访问网络，也不检查已安装 App 或用户内容。它是仓库
防护而不是外部自动化或人工操作的运行时沙箱，因此系统开关 QA 仍只允许在隔离 macOS 测试账户
或 VM 中进行。

已签名 App 还会在 `Contents/Resources/Legal` 中带上本说明与当前使用条款的精确只读副本。
在设置中打开 **隐私说明** 或 **使用条款** 时，只会读取用户选择的双语 App 资源；不会创建
偏好、缓存、历史、分析事件或同意记录，也不会发起网络请求。每份副本上限为 512 KiB，签名前
会校验预期标题、中英文审阅日期一致、UTF-8 结构以及与仓库原文逐字节相同。除两个已审阅支持
邮箱与精确 `https://devisland.app` origin 外，其他链接只保留可读文字。这些随 App 交付的副本
仍是待 owner/legal 审阅的草案，不构成用户同意或已经发布的证明。

维护者 CI 与 tag Release 门禁还会静态解析仓库内的 workflow YAML 和 Bash `run` 步骤。
有界结构预检会在 safe-load 前拒绝歧义重复键或多文档 YAML。完整 GitHub expression 会先
替换为固定的惰性占位符，再交给 `/bin/bash -n`；workflow/job/step 的有效 shell 也会按精确
审核过的 Bash 集合检查。步骤不会被执行，也不会读取或保留 Secret、已安装 App 数据或用户
内容。攻击夹具仅存在于本地私有临时目录，并在门禁退出时删除。

在发布门禁执行其他项目工具前，还会从有界、校验过的 descriptor 读取并静态解析全部仓库 Bash、Ruby 与 Swift 脚本，
通过 stdin 交给 `bash -n`、`ruby -c` 或 `swiftc -parse`。脚本不会执行，不访问网络或
已安装 App 数据，也不保留 parser 输出或源码内容。

维护者构建 App 时还会在本机检查刚生成的可执行文件中六个固定构建风味标记：三个
Performance QA 字面量与三个 DEBUG-only 字面量。检查只把 `/usr/bin/strings` 的输出流入
精确固定字符串比较；原始 strings 与匹配上下文不会被记录或保留。它不检查用户安装的 App，
也不读取任务、会话、文件路径、Keychain、Agent 配置、凭据或其他用户数据，并且不访问网络。

PR CI 还会仅启动刚构建的、编译期 hermetic Performance QA App，并使用私有临时
`CFFIXED_USER_HOME`。该夹具关闭 SQLite、Keychain、本地 Hook、Manus、通知、Welcome 与更新
网络。维护者工具只在 runner 临时文件中保留 Bundle/版本/哈希和机器信息、显示会话分类、
readiness、八个有界 CPU/RSS 样本、精确夹具 PID 与正常退出状态；不读取已安装 App、Agent
配置、凭据或崩溃报告。锁屏或 unknown 显示状态只允许用于本次启动存活 smoke，不能支持产品
或 Release 性能结论。

另一条仅供维护者运行的 `production-launch-smoke` 会冻结并启动真正的
`app.devisland.Island` Bundle；它必须同时收到精确参数和环境值，普通 Finder 或
LaunchServices 启动不会进入该模式。真实 shipping 岛与状态栏会完成渲染，但 TaskStore 保持惰性，
LaunchHealth、通知、Welcome、Sparkle、SQLite、Keychain、本地 Hook 与 Manus 均不启动。
readiness 及八个有界 CPU/RSS 样本中的每一秒只检查精确 PID 是否出现网络 socket，以及私有 HOME
是否创建 SQLite 或 Hook 授权文件；不收集 socket 目的地或 payload。PR CI 在 Production 构建后
运行它，tag Release 则在 App 公证后、DMG 打包前重复运行。这些样本只构成产物存活/隔离门禁，
不能作为产品性能、丝滑度、首帧、能耗或 Release 宣传证据。

这三份临时证据会在启动前一次性声明为当前用户 `0600` 单硬链接 descriptor。预存在文件、
符号链接、并发抢占、不安全父目录或后续 device/inode 替换均失败关闭。统计只读取与 CSV writer
身份重新绑定的单次有界 `NOFOLLOW`/`NONBLOCK` descriptor 快照；readiness 也只解析与 App-log
writer 身份绑定的同类私有快照。FIFO 替换、malformed/重复 marker、反向或超窗 uptime 均失败
关闭；两者都不会反复重开公共证据路径。

被选择的 Performance QA 或 Production App 同样只作为维护者的有界输入。工具会通过 descriptor 对主 executable 与
`Info.plist` 做稳定哈希并校验 strict deep 签名，再把完整 Bundle 复制到 sampler 随机私有的
`0700` 目录；只有该私有 App 会继续接受依赖/标记检查并被启动。来源与副本会在启动前及正常
退出后重新绑定身份，来源被替换时不发布 summary。成功 summary 只保留相等的来源/私有
executable 哈希与固定 `isolated_app_snapshot=true` 状态；sampler 退出时删除临时副本，且整个
过程不读取用户已安装 App 或用户内容。

在 Pull Request CI 中，真正用于验收的已验证 summary 会从 sampler 的有界 stdout 一次性捕获
到 shell 变量；存活状态和哈希断言只读取该进程内值，producer 退出后不再重开 runner 临时
summary 路径。因此残留 QA descendant 即使替换公开文件也不能改变验收。该变量不会写入
GitHub output、环境、cache、诊断或 artifact，并随 step 结束销毁；内容仍只有前述夹具、机器、
显示会话与聚合样本字段。

## 5. 本地保留与删除

用户明确请求 OpenClaw 安全重启后，本地偏好保留上文说明的单条请求收据，直到其对应的
安装发生变化或用户断开连接；收据不保存配置正文、凭据或任务内容。

如果你在设置里为岛选了某台显示器，它的名称和 macOS 给它的标识会保存在本机偏好里，
用来下次找到它，不会发往别处。

任务与进度历史在本机 SQLite 数据库中采用自动有限保留：Dev Island 最多保留最新
5,000 个任务与 20,000 条进度。数据库每次打开及每次写入后都会进行确定性修剪，
任务被淘汰时也会删除对应的孤立进度。用户仍可通过 **设置 → 隐私与支持 →
清除历史** 或手动删除数据库来提前清除。新记录的身份或文本字段超过文档字节上限时，
整项或整批事务会被拒绝；数据库打开时会一次性清理类型错误或超大的旧行，历史查询在
文字进入 App 内存前再次校验类型与字节，即使运行期间有其他进程修改数据库也不会把超大
内容带入界面。正常事件写入只做逐项验证，不重复全表内容扫描。App 自有的最终数据库
目录仅允许当前用户访问（`0700`），主数据库和已有的 SQLite
WAL/SHM/journal 文件同样仅允许当前用户访问（`0600`）。在 SQLite 访问前，Dev Island
会拒绝链接、非普通文件、错误 owner 和多硬链接数据库，以 no-follow descriptor 同时锚定
最终目录与主库，并通过相对目录且不跟随链接的操作处理已有 sidecar；两个 descriptor 会与
SQLite Connection 保持同寿命，并在每次历史读取、写入、保留期修剪和 Clear History 事务
前后复验目录、主库与 sidecar。提交前发现漂移会回滚写入，读取后发现漂移则不会返回已经
物化的历史页。首次运行期边界失败会持续关闭当前历史存储实例，让后续调用继续显示不可用，
而不是误报为空历史或清除成功；本地 Agent 监听和当前内存会话仍会继续。私有的
**查看历史** 页面只读取最近 200
条任务快照，并支持按任务标题或 Agent 名称在本机搜索；这些记录不会被恢复进实时
灵动岛，也不会触发通知。清除入口会在同一个事务中清空两张历史表，且不会让当前
仍在运行或等待的会话从灵动岛消失。只删除 App 本体不一定会删除 Application
Support、偏好或钥匙串项目。卸载前可先断开 Manus，让 App 删除其保存的 API Key。

Hermes 精准会话跳转使用一个约 4 KiB 的官方 Desktop 前端插件。用户点击时，只向已核验
的本地 default backend 读取有界会话 ID 关系，并显式指定 local/default 路由打开会话，
不发送消息或审批。官方加载器要求在其 Desktop 插件目录保留一个真实运行时文件；源码
及项目交付仍保留在指定项目盘。链接受理不等于已到达；插件会显示原生跳转失败。

### Codex 原生请求提示

已有的本地 Codex Desktop 连接显示命令、文件修改、权限和连接器请求，范围仍限于已跟踪的
最多 16 个主对话。经过核验的版本支持在岛内审阅普通命令和完整文件差异，并明确选择
“允许一次”或“拒绝”。命令、工作目录、原因、请求目录、文件差异、精确请求身份和连接
绑定仅保留在内存。复杂权限、网络策略和连接器表单仍在 Codex 处理，不保留凭据或授权链接。
最多保留 128 条请求，不写入 SQLite、历史、日志、通知或诊断导出。

用户点击后重新读取请求，核对完整身份和内容，再发送一次决定。阻塞问题也遵循同样的
主动单次提交规则。Desktop 回执会提前乐观更新，因此岛内显示“结果未确认”，不会把请求
消失当作成功，也不会自动重发或授予整个会话的权限。断线、关闭监测会清除审批卡片；
原会话入口保留，方便核对原生结果。可选提醒仅使用不含正文的身份和通用文案。

OpenClaw 普通问题通过经过核验的本地 Gateway 官方 SDK 与 question RPC 处理，使用
operator.questions 范围。问题、选项和草稿仅在内存保留；用户主动提交前重新核对完整
请求。答案通过有时限子进程的环境传递，不进入命令参数或文件。只有原生回执的本次
resolution ID 和完整答案一致才显示已确认。秘密存储及外部页面问题仍在 OpenClaw
处理。读取有界且串行，仅在受管连接可用时进行；不支持的运行时停止后台发现。不新增
Gateway 身份、常驻服务、凭据或答案历史。

同一组已有订阅还可让先前已观察到的 Codex 任务在日志静默超过 30 分钟后继续显示，
前提是当前 Desktop owner 明确指出同一 turn 仍为运行状态。这里只在内存保留任务、
turn、连接绑定、原事件时间及有界退休/撤回记录；不增加对话正文保留、历史字段、定时
轮询或原生写入。文件或监听失效、读取不完整、原生资格丢失会撤回延长展示，不解释为
完成。这是最近一次明确运行状态的延续，不是新的进程存活检查，也不会在启动后恢复
此前未观察到的过龄任务。关闭监测会清除资格。

## 6. 官网、支持与用户选择

官网由第三方基础设施托管。Dev Island 不主动安装广告或产品分析追踪器，但托管商
可能处理普通服务器日志。用户发送支持邮件时，邮件服务商会处理用户主动提供的地址、
邮件头和正文；请勿发送 API Key、私密 Prompt 或其他秘密。

维护者不出售个人信息，也不将 App 数据用于跨场景行为广告。用户可以选择启用哪些
连接器、关闭通知或自动更新、断开 Manus、移除 Hook，并自行决定是否分享诊断。

## 7. 变更与联系

新增数据流必须先更新本说明再随功能发布。问题可联系
[alsoaxu@gmail.com](mailto:alsoaxu@gmail.com) 或
[puzhen913@gmail.com](mailto:puzhen913@gmail.com)。
