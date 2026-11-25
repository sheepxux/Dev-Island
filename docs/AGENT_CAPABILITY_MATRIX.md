# Agent capability matrix / Agent 能力矩阵

> Four-tool implementation updated through 2026-10-25 (Codex 21828 compatibility). Historical runtime evidence retains its recorded transport, build and scenario; new implementation does not extend that evidence. Current installation and remaining acceptance are recorded in [vibe-core-experience.md](vibe-core-experience.md).
> “Observe” means Dev Island can surface a state; “Act” means it can return a
> documented decision to the agent from inside the island.

| Agent | Lifecycle | Permission / input | Act inside island | Usage / limits | Current transport |
| --- | --- | --- | --- | --- | --- |
| **Manus** | Task status and progress | Not exposed by the verified API integration | No | No verified source | HTTPS API, secure 60-second polling |
| **Claude Code** | Start, prompt, permission, question, plan review, notification, stop, failure, end | Full `PermissionRequest`, `AskUserQuestion` choices or free text, and injected `ExitPlanMode` Markdown | **Yes — Allow/Deny, Deny with a reason, Always allow (Claude-suggested rule) + answers + Approve/Reject plan, Reject with feedback** | No verified content-free source | Matcher-scoped synchronous local hook → `127.0.0.1` |
| **Codex** | Start, prompt, permission, stop, end; native turn continuity and child/checklist projection | Hook `PermissionRequest`; version-bound Desktop questions and ordinary command/file decisions | **Hook Allow once / Deny (with an optional reason); Desktop answers and decisions implemented, downstream acceptance unconfirmed** | **Opt-in local provider windows + reset times** | Synchronous local hook → `127.0.0.1`; reviewed Desktop IPC follower; bounded official App Server Hook check |
| **Gemini CLI — Preview** | Start, before-agent, notification, after-agent, end | Observe `Notification(ToolPermission)` | **No — return to Gemini CLI** | No verified source | Bounded passive local hook → `127.0.0.1`; real CLI acceptance pending |
| **Qwen Code — Preview** | Start, prompt, permission, attention notification, stop, failure, end | Full documented `PermissionRequest` payload | **Preview — Allow/Deny (with an optional reason) implemented** | No verified source | Synchronous local command hook → `127.0.0.1`; real CLI acceptance pending |
| **GitHub Copilot CLI — Preview** | Start, prompt, attention notification, stop, non-recoverable error, end | Observe permission prompts and elicitation dialogs with fixed private copy | **No — return to Copilot CLI** | No verified source | Dedicated personal Hook file → `127.0.0.1`; real CLI acceptance pending |
| **Kimi Code CLI — Preview** | Start, turn start, permission request/result, stop, failure, interrupt, end | Observe the real approval boundary with fixed private copy | **No — return to Kimi Code** | No verified source | Passive command Hooks in losslessly maintained TOML → `127.0.0.1`; real CLI acceptance pending |
| **OpenCode — Preview** | Created, busy/retry/idle, failure, delete | Observe permission requested/replied with fixed private copy | **No — return to OpenCode** | No verified source | Dependency-free global plugin → `127.0.0.1`; isolated fixture verified, real CLI acceptance pending |
| **Hermes Agent — Preview** | Session start, turn start/outcome, finalize; vendor failure gaps remain | Observer attention by default; separate opt-in displays native pending commands | **Optional Desktop once/deny implemented; live acceptance pending; default-local owner-bound navigation verified** | No verified source | Bundled observer plus bounded native default-profile RPC; official frontend navigation plugin; reviewed installation/lease/request identity; no additional launcher |
| **OpenClaw — Preview** | Native user-run start/end/cancel, new/reset and explicit children; ambiguous outcomes withdraw observation | Official ordinary-question RPC; independent opt-in for native execution/plugin approvals | **Ordinary answers and optional once/deny implemented; real answer/decision acceptance pending** | No verified source | Pack 3.3.0 on 2026.9.8; official question SDK plus private approval socket; separate conversation-access and approval grants; no additional launcher |
| **Cursor** | Start, prompt, completed, aborted, failed, end | Not subscribed | No | No verified source | Local hook → `127.0.0.1` |

## Evidence and implementation depth

### Shared managed-configuration safety

- Every JSON, TOML, YAML, and complete-file plugin/Hook-pack update uses the same
  descriptor-backed transaction boundary. Structured files are capped at
  4 MiB and each managed plugin/Hook-pack file at 256 KiB. A safe symlinked config directory
  is resolved once and anchored for dotfiles compatibility; target symlinks,
  hard links, non-regular files, wrong ownership, dangling/unsafe parents,
  oversized input, and content drift detected before commit all fail closed.
- A write stages private bytes in the anchored directory, preserves an
  existing file's permissions (or creates a new file as `0600`), synchronizes
  the file, atomically renames it, and synchronizes the directory. Individual
  updates and Disconnect All use the same exact snapshot comparison and do
  not overwrite an external edit during rollback.

### Manus

- Evidence: [`manus-api-field-notes.md`](manus-api-field-notes.md), based on
  real API responses recorded by the project.
- Implementation: API key in Keychain, task list/progress reconciliation, and
  remote stop. Public webhook/tunnel startup is fail-closed until Manus'
  signing protocol and public-key trust anchor are verified end to end.
- Limit: no verified interactive approval response contract is implemented.

### Claude Code

- Child activity: explicit SubagentStart/Stop ownership groups observed children
  under their parent; no cwd/title inference or separate history/notification.
  An orphan Stop is ignored. This requires the updated managed Hook definition
  and does not establish real vendor acceptance by itself.
- Vendor evidence: [Claude Code hooks](https://code.claude.com/docs/en/hooks).
- Implementation: the documented synchronous `PermissionRequest` is decoded
  into the same stable island queue as Codex and returns Claude Code's
  documented `decision.behavior` object. A matcher-scoped
  `PreToolUse(AskUserQuestion)` hook presents one to four documented questions,
  each answered with offered choices or the user's own multiline text, and
  returns `permissionDecision: allow` with
  the original questions plus `updatedInput.answers`. The same scoped hook
  handles `ExitPlanMode`: it renders the injected Markdown, preserves the
  complete original `tool_input`, and returns that exact input with the
  documented allow decision only after **Approve plan**.
- Safety and fallback: duplicate question keys/options, unknown selections,
  over-limit forms, oversized/malformed plans, and mismatched responses fail
  neutral. “Continue in Claude” and timeout return `{}` immediately so Claude Code's
  native prompt remains the fallback. Plan contents remain in memory while
  pending and are not persisted. Other notification/elicitation forms remain
  observe-only.

### Codex

- Current-turn checklists: source-confirmed `update_plan` steps, bound to the
  observed turn and exact successful tool result. Independently switchable,
  bounded to 32 steps / 8 KiB per checklist, memory only; no status inference
  from response completion. Automated and live acceptance are recorded separately.
- Question cards (development preview): the independent Desktop IPC follower
  now observes native questions and answered state, with a SwiftUI form and
  memory-only drafts. The [exact reviewed Desktop version/build pairs](codex-desktop-ipc-notes.md)
  enable explicit, single-attempt async replies. The reviewed 26.930.61225 / 13232
  and 26.1002.52244 / 13536 builds, plus 26.1021.31345 / 21828 and 26.1111.71704 / 29030 (state stream v13),
  enable exact-request blocking replies and
  ordinary command/file approvals.
  Desktop 26.1120.50957 / 30866 (installed here since 2026-11-24) removed this IPC transport
  altogether, so none of this is available with it: Codex Desktop is then followed through its
  session log and its Hooks only, and its questions are not shown.
  Their optimistic Desktop response stays unconfirmed; removal is never reported as success.
  The current composer reply projection accepts bounded plain-text multipart inputs
  and its exact request/context separator while retaining original-turn/question binding.
  Attachments, unknown input kinds and later-turn answers remain conservative fallbacks.
  Complex permission/network/connector forms remain native.
  The production Swift reader has passed a real read-only connection check;
  the running App has displayed the real question, choices and custom-text editor.
  A real user reply is confirmed in native answered state; the originating UI is
  awaiting user confirmation. This is not a completed release qualification.
  No new launcher, model turn, trust change, or replacement
  question tool is required. See [protocol evidence](codex-desktop-ipc-notes.md)
  for the native turn-race limitation and [design](design/codex-native-questions.md).
- Optional completion recap: default-off local reading of a successful current
  root turn's final reply; at most 8 KiB and five minutes in memory, with no history
  backfill or persistence. The user can expand read-only Markdown on the island.
  This is a Codex capability only, not four-Agent completion-content parity.
- Vendor evidence: [Codex hooks — PermissionRequest](https://learn.chatgpt.com/docs/hooks#permissionrequest),
  [Hook review and trust](https://learn.chatgpt.com/docs/hooks#review-and-trust-hooks),
  and [official Hook locations](https://learn.chatgpt.com/docs/config-file/config-advanced#hooks).
- Activation boundary: Dev Island first proves that its exact managed
  definition exists in `~/.codex/hooks.json`. It then starts only the
  OpenAI-signed Codex App Server executable for a bounded, read-only
  `hooks/list` check. **Connected** requires every exact Dev Island path,
  event, and command to be enabled and `trusted` or `managed`; every failure
  remains **Configured — review or confirm in Codex `/hooks`**. The probe does
  not inspect undocumented trust storage, change trust, start a thread, use a
  PATH shim, retain output, or take over an existing Codex runtime.
- Implementation: the hook remains synchronous for up to 95 seconds while
  Dev Island queues the request. The island shows the tool, reason, and
  command/input, then returns the documented `allow` or `deny` JSON. Timeout,
  cancellation, sleep, shutdown, and session end return `{}` so Codex keeps
  its native approval path.
- Verification: exact response-shape tests plus a real loopback HTTP round
  trip cover Allow, neutral fallback, required `X-Dev-Island-Hook: v1`,
  browser-Origin rejection, missing/wrong protocol or authorization Header
  rejection, listener-epoch credential rotation, and an OPTIONS preflight that
  receives no CORS authorization. Managed commands read the private credential
  through the managed launcher's curl `-H @file`; the value is absent from config and argv.
- Usage insight: Settings can opt in to an on-demand, bounded read of recent
  local Codex rollout suffixes. Only provider-authored percentages, window
  lengths, reset timestamps, and event time cross into the UI. Missing or
  invalid data remains unavailable instead of being estimated. This path was
  verified against a real local Codex `token_count/rate_limits` event and has
  no network, Keychain, SQLite, logging, or background-polling dependency.

### Cursor

- Vendor evidence: [Cursor hooks](https://cursor.com/docs/hooks).
- Implementation: lifecycle-only observation with generation guards for
  asynchronously delivered events. `error` maps to failed and `aborted` maps
  to a quiet completed state.
- Limit: Dev Island does not subscribe to or answer gating hooks.

### Gemini CLI — Preview

- Vendor evidence: Gemini CLI v0.57.0
  [Hooks reference](https://github.com/google-gemini/gemini-cli/blob/6b0ae9a6c37aa117cc8b070d8b41c5bb4fa6d253/docs/hooks/reference.md),
  whose SHA-256 is unchanged from the prior v0.53.1 integration baseline.
- Implementation: five low-frequency lifecycle hooks map to Running, Waiting,
  Completed, and removal. Other notification types are ignored. The command
  uses explicit loopback/no-proxy routing, a two-second timeout, discarded
  output, and fail-open termination.
- Safety: the capability is code-gated as `observeOnly`; no synchronous action
  event or response codec exists, so the island cannot present a false
  Allow/Deny control. Install is merge-based and refuses malformed or
  incompatible existing settings without changing their bytes.
- Verification limit: implementation and simulated receiver/installer tests
  pass, but this Mac has no installed, signed-in Gemini CLI. A real v0.57.0
  lifecycle and `/hooks panel` acceptance remains required before promotion
  from Preview. See [`gemini-cli-hooks-notes.md`](gemini-cli-hooks-notes.md).

### Qwen Code — Preview

- Vendor evidence: `@qwen-code/qwen-code@0.22.0` at pinned commit
  [`e38665674e2978f98cd35e7c6f6eac057741647f`](https://github.com/QwenLM/qwen-code/tree/e38665674e2978f98cd35e7c6f6eac057741647f),
  including its Hook reference and TypeScript `PermissionRequest` types.
- Implementation: seven low-frequency lifecycle/attention events plus the
  documented synchronous structured Allow/Deny response. Qwen's millisecond
  command timeout is rendered independently from the second-based connectors.
- Safety: raw forward-extensible bodies are not retained or logged. Unknown
  fields are ignored; high-frequency assistant/tool-result events are not
  subscribed. Timeout, malformed content and app unavailability return `{}`.
  JSON installation is merge-based and surgical.
- Verification limit: fixture, installer and real loopback simulation tests
  pass, but no installed/signed-in Qwen CLI was available. It remains Preview
  until the recorded real acceptance checklist passes. See
  [`qwen-code-hooks-notes.md`](qwen-code-hooks-notes.md).

### GitHub Copilot CLI — Preview

- Vendor evidence: `@github/copilot@1.0.80` / `v1.0.80` at commit
  `ef627e1baad937d3c8da45f8a5541c6fc3c97b6a`, plus the official GitHub Docs
  Hook reference pinned at commit
  `be8d08aa6e3a95d7f531c6a00cbeff883e4e9814`.
- Implementation: six low-frequency PascalCase events map to Running,
  attention, Completed, categorical Failed, and removal. PascalCase selects
  the documented compatible payload carrying `hook_event_name`. Permission
  and elicitation notification text is replaced with fixed private copy;
  informational notifications and recoverable errors remain quiet.
- Config safety: Dev Island owns
  `~/.copilot/hooks/dev-island.json`, a version-1 personal Hook file. Install,
  update and uninstall preserve unrelated fields/commands; malformed,
  incompatible or wrong-version files remain byte-for-byte unchanged.
- Interaction limit: the official reference documents the
  `permissionRequest` response but not a complete input schema. Capability is
  therefore code-gated observe-only; the island cannot show a false
  Allow/Deny control. `preToolUse` is not used as a substitute because it
  would intercept ordinary tool execution.
- Verification limit: decoding, lifecycle, installer and real managed-command
  loopback tests pass, but no installed or signed-in Copilot CLI was available.
  See [`copilot-cli-hooks-notes.md`](copilot-cli-hooks-notes.md).

### Kimi Code CLI — Preview

- Vendor evidence: npm `@moonshot-ai/kimi-code@0.38.0`, Node `>=22.19.0`, at
  pinned release commit
  [`0999454bdcb5ddd98f39bffee434dcf0a810f394`](https://github.com/MoonshotAI/kimi-code/tree/0999454bdcb5ddd98f39bffee434dcf0a810f394).
  The default agent-core-v2 engine and its 20-event source contract are
  distinguished from the opt-in legacy engine.
- Implementation: Dev Island subscribes only to eight low-frequency events:
  `SessionStart`, observation-only `TurnStarted`, `PermissionRequest`,
  `PermissionResult`, `Stop`, `StopFailure`, `Interrupt`, and `SessionEnd`.
  Permission requests enter Waiting immediately and results restore Running;
  Kimi remains the only approval surface.
- Privacy: payloads may carry titles, prompts, tool input, permission display,
  error messages and future fields. The decoder retains only event, session ID,
  cwd and an allowlisted error category; all user/vendor text is replaced by
  fixed product copy before normalized task persistence.
- Config safety: `~/.kimi-code/config.toml` is syntax-validated with exactly
  pinned `swift-toml` 2.0.0. Dev Island never reserializes the document; it
  edits only explicit managed blocks. Comments, ordering, whitespace, unknown
  non-Hook fields and user Hooks survive byte-for-byte. Malformed TOML,
  incomplete markers, unwrapped legacy entries and unknown managed fields fail
  closed. JSON and TOML participate in the same prepare-first Disconnect All
  rollback transaction.
- Verification limit: decoding, lifecycle, privacy, lossless config fixtures,
  multi-source identity, terminal/tmux headers and a real managed-command
  loopback test pass. Kimi Code was not installed or authenticated on this Mac,
  so native UI timing, default-engine configuration reload and fallback still
  require a real `0.38.0` session. The opt-in `KIMI_CODE_LEGACY_FLAG` engine is
  outside this Preview contract. See
  [`kimi-code-hooks-notes.md`](kimi-code-hooks-notes.md).

### OpenCode — Preview

- Vendor evidence: OpenCode / `@opencode-ai/plugin` `1.18.23` at commit
  [`13c27598d35f6f91fa4763a0b61a220ab7fcb263`](https://github.com/anomalyco/opencode/tree/13c27598d35f6f91fa4763a0b61a220ab7fcb263),
  including the plugin interface and generated SDK Event union.
- Implementation: a dependency-free global plugin allowlists only
  `session.created/status/idle/deleted/error` and
  `permission.updated/replied`. It posts schema version, session ID, cwd and
  an allowlisted `busy/idle/retry` status to loopback. Retry remains Running;
  it never creates false human attention.
- Privacy and fallback: prompt/title/message/tool/permission metadata and raw
  errors never enter the envelope. Delivery is unawaited, aborts after one
  second and ignores failure, so an unavailable island cannot delay a turn.
  The upstream mutable `permission.ask` output is deliberately untouched.
- Config safety: Dev Island owns only the complete marked
  `~/.config/opencode/plugins/dev-island.js`. Unowned collisions, symlinks,
  directories, devices and files over 256 KiB fail closed; managed files use
  mode `0600`. Disconnect All can delete and rollback this file without
  overwriting an external recreation or dangling symlink.
- Brand and route evidence: the official square mark is pinned to the same
  upstream commit and SHA-256, then adapted only into an alpha template for
  Dev Island's theme; the MIT notice ships in the App. An ephemeral real
  Hummingbird listener verifies the registry-derived `/hooks/opencode` HTTP
  path, neutral `{}` response and privacy-minimal Waiting delivery.
- Verification limit: lifecycle/privacy/installer/rollback fixtures pass, but
  OpenCode was not installed or authenticated and the real global plugin
  directory was not changed. Discovery, reload, timing and native fallback
  remain unverified, so approval stays in OpenCode. See
  [`opencode-plugin-notes.md`](opencode-plugin-notes.md).

---

## Hermes Agent — Preview

- Vendor evidence: Hermes Agent `0.21.5` at commit
  [`749220ef0007f8d87bd1531f1c24b0fe93816385`](https://github.com/NousResearch/hermes-agent/tree/749220ef0007f8d87bd1531f1c24b0fe93816385).
- Implementation: six events observe session start, `pre_llm_call`, human
  approval request/result, `on_session_end` turn outcome and
  `on_session_finalize` removal. Smart automatic approvals and legacy approval
  payloads without a lifecycle session ID cannot create human attention.
- Distribution: **Dev Island.app** contains the native plugin; connection prepares
  `~/.hermes/plugins/dev-island/{plugin.yaml,__init__.py,.dev-island-active}`.
  There is no separate user-facing launcher or Python dependency download.
- Current storage/navigation acceptance (October 6): the managed observer payload
  was moved through the ordinary App to a private T7 directory under
  `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-PluginStorage/`, retaining exact
  configuration through its verified managed link. The official frontend plugin
  was shown loaded and enabled after rescan. An existing completed session opened
  from Dev Island history and hydrated in the expected native conversation tab
  through the bounded owner-bound default-local route. This is scoped navigation
  acceptance, not a general destination-arrival receipt or an approval decision.
- Native API review: installed Hermes source
  `8fe53200c7fcb65ef0650d6ede59b28d5cd761e9` confirms lifecycle registration,
  default-profile discovery and the official plugin activation command.
- Privacy: observer callbacks copy only bounded event/session/cwd and categorical outcome
  fields before enqueueing. Prompt, history, tool input, commands and raw errors
  are never serialized. A bounded daemon queue sends only authenticated numeric
  loopback requests; no approval decision is returned.
- Optional Desktop approvals (2026-09-29): separately confirmed Settings opt-in,
  disabled by default. The reviewed default-profile backend and live lease gate
  bounded pending-command reads. The island displays the complete command and
  permits only once/deny; a fresh payload/identity check precedes an exact-ID
  native write. Native `resolved == 1` alone confirms the response, not command
  execution. Lost receipts do not retry, and external handling is neutral.
  Commands/tokens are memory-only; no native policy, profile or trust edits.
  Unknown builds use the Hermes fallback. This implementation is separate from
  observer transport and has not yet established real user-made decision acceptance.
- Current acceptance state: the user has explicitly opted into the optional
  native approval path. The latest compatibility fix recognizes the exact
  official installed Python bootstrap as well as the reviewed venv launcher,
  checking pinned bootstrap/source hashes and the installed Python identity.
  It does not accept arbitrary `python -c` commands or modify Hermes. The fix
  passed the affected isolated regression and is included in the ordinary
  universal 0.4.0 package recorded on 2026-09-29. A read-only probe linked to
  that Release production service returned `idle` with zero entries against
  the real existing backend. This establishes bootstrap compatibility only;
  live pending discovery, user-made once/deny and receipt acceptance remain
  outstanding. Historical shell-Hook checks do not validate those native paths.
- Configuration and activation: Connect/Update prepares owned files and removes
  exact legacy managed shell-Hook blocks with a rollback transaction. It does not
  grant plugin enablement or alter the shell consent allowlist. Settings offers
  **Activate Hermes plugin**, invoking the official CLI with fixed arguments and
  a bounded child process. That explicit action can hot-load a running Desktop
  or Gateway. Only the default profile and reviewed standard Hermes installation
  layout are supported. Other profiles and custom executable layouts remain open.
- State: ready, enabled/waiting, and received activity are distinguished. Config
  enablement alone does not prove a callback arrived; a past receipt cannot
  override a disabled plugin. Disconnect removes only owned files and the exact
  plugin ID references. Removing the runtime marker stops subsequent queued
  sends by loaded callbacks; a request already sent may still arrive. The shared
  legacy shell launcher stops Hermes forwarding, avoiding duplicate observation.
- Verification limit: historical shell-Hook Desktop checks cover repeated turns, native Stop
  and approval decisions, concurrent recovery, session close and stopped-listener
  fail-open. Some vendor API failure paths omit terminal Hooks and can leave
  Running cards. A candidate fix passed bounded failure/recovery checks only in
  isolated runtime and Desktop QA. Dev Island does not distribute the patch or
  apply it to users' Hermes installations. Those QA launchers are not user setup
  requirements. Desktop long history, blackhole timeout, disconnect/restart and CLI/TUI/gateway acceptance
  and fresh observer activity/repeated native-plugin reload acceptance remain pending. The optional
  native decision path has its own acceptance; Preview gates are unchanged. See
  [`hermes-hooks-notes.md`](hermes-hooks-notes.md).

## OpenClaw — Preview

- Direct child activity (current managed plugin 3.3.0): exact native spawn, accepted
  tool result and admitted parent user-run identities establish first-level
  grouping. Native child session keys keep independent approvals reachable.
  Heartbeat-only work is excluded; lost observations never imply success.
  Updated plugin activation and real child-run acceptance remain separate
  from the synthetic join, concurrency and recovery regressions.
- Current vendor evidence: OpenClaw **2026.9.8 / fc23bc8**, running on Node
  **24.21.0** with six official npm plugins pinned to 2026.9.8. Earlier observer
  acceptance used 2026.6.6 / `8c802aa683510c7f7503597b54c3021733245e59`;
  that historical proof does not establish new approval or question acceptance.
- Implementation: the schema-2 native observer accepts `before_agent_run` only
  for `trigger === "user"`, then tracks native lifecycle events by run ID.
  Accepted ends complete a run without requiring message delivery; explicit
  cancellation stops it. Errors and ambiguous outcomes withdraw observation
  without claiming success or failure. Native new/reset removes conversation
  state. Heartbeat, cron, hook, subagent and unknown triggers create no root task;
  explicit child joins use the separate contract above.
  Legacy schema-1 packets are receipt-only. The observer does not claim tool
  progress. Separate native approval and default-local session handoff paths
  are described below; an observer receipt does not establish those paths.
- Privacy and access: setup requires a separate explicit conversation-access
  grant because OpenClaw can provide prompts/history to the plugin. The observer
  does not inspect that payload; it sends only schema, event, session key,
  observer ID, sequence and optional run ID, parent session/run ID, session ID and cwd. Session keys
  can include provider/conversation identifiers. Vendor callbacks never await
  HTTP; the per-session queue is bounded and each request has a one-second
  deadline. Overflow withdraws observation rather than guessing completion.
- Optional native approvals (2026-09-29 implementation): a separate Settings
  opt-in is disabled by default and has not yet been granted by this user.
  The existing managed Gateway plugin exposes a bounded private local socket;
  the App adds no Launcher or download. Reviewed execution and plugin requests
  show complete local Gateway command/host/working-directory details or plugin title/description/severity; remote-node execution requests are unsupported.
  Missing required execution context or unsupported choices retain native
  fallback; the island offers only native once/deny choices, with no default
  keyboard decision. Source revisions cover the full native request while
  display fields exclude raw environment and routing metadata.
- Decision binding: the public typed Gateway handler context supplies the
  execution/plugin approval manager. Exact native ID, revision, expiry,
  visibility and choice are checked against `getLocalSnapshot`. The 9.8 adapter
  awaits asynchronous `resolve`, with a public native-compatibility guard that
  rechecks the exact record, revision, expiry and connection/App authority at
  persistence. A Promise is not acceptance; there is no prefix lookup. Current
  readiness and an authoritative snapshot are both required before decisions become available.
  A confirmed response means the native decision was recorded, not that
  execution completed. Unknown results are not replayed and retain the native
  fallback; neutral/confirmed/expired receipts last 1.2 seconds while their list
  is visible and share the cross-source collapse gate.
  The reviewed scope is the default-local installation: unknown builds,
  non-default profiles, remote/URL overrides, TLS and enabled native approval forwarding are
  unsupported. Same-user socket identity is not a defense against malicious
  code running as that user. The earlier implementation passed 160 Core and 65
  AppLib checks; the 9.8 adapter is installed, but real user-made decision acceptance
  remains pending and this user's approval opt-in remains OFF.
- Ordinary native questions: the official SDK's `question.list/get/resolve/waitAnswer`
  methods use the existing default-local connection and `operator.questions`
  scope, independently of approval opt-in. Supported text/single/multiple-choice
  forms retain memory-only drafts. A fresh full-record fingerprint precedes one
  exact-ID send; only the App's own resolution ID and complete answer receipt
  confirm it. Secret/external/unknown forms retain native fallback. No `chat.send`
  substitute, credential, service or persistent answer store is added.
- Configuration and activation: the connector is included in Dev Island.app and
  automatically managed under `~/.openclaw/hooks/dev-island/`; there is no extra
  app to download. Its seven managed source files, including
  `approvals-protocol.mjs` and `approvals.mjs`, owned internal Hook/plugin entries,
  exact load path and approved access grant share the configuration transaction.
  JSON5, duplicate keys, unsafe/unowned collisions and blocking native policy
  fail closed. Existing explicit access may be retained on update; new access
  requires **Allow and connect**. Cancellation writes no connector configuration.
  The current physical profile is `/Volumes/T7 Shield/MacMini/CodexFiles/OpenClaw`,
  with `~/.openclaw` as a parent symlink and real npm directories. Its reviewed
  two-line `.env` preserves logical STATE and canonical CONFIG selectors. The
  managed payload still has seven files; parent aliases do not relax ownership,
  exact binding, drift or socket checks. The prior external binding was removed
  normally before the normal App reconnect installed pack 3.3.0 in this profile.
  Settings offers an explicit safe restart action for the reviewed default-local
  installation using `gateway call gateway.restart.request --params
  '{"reason":"gateway.restart.safe"}' --json --timeout 8000`; custom/unsupported setups
  retain the manual command. It never runs automatically or forces a stop.
  Accepted/deferred/unknown request results are not restart completion.
  Exact configuration stays **Configured** until a separate scoped current-plugin
  activity receipt arrives. Ordinary authenticated activity remains compatible
  but cannot confirm the updated implementation. The 2026-10-05 increment uses
  a canonical seven-artifact build label and coherent native callback path;
  connection changes and each serve replacement revoke the in-memory receipt.
  It proves an observed path, not ongoing liveness, restart completion or all
  handlers replaced. Old schema-1 handlers may report but cannot change tasks
  or create current-build evidence. The CLI remains Configured without it.
  Implementation/package acceptance is recorded in `openclaw-hooks-notes.md`;
  a reachable Gateway does not manufacture fresh current-plugin activity.
- Recovery and navigation: a separate bounded read-only connection check uses
  `gateway.restart.preflight`; reachability does not prove activity or that a
  restart completed. Native session keys can be handed to the reviewed
  default-local Control UI `/chat?session=` route with strict encoding and the
  configured port/base path. Unsupported setups retain App fallback. URL-policy
  tests establish handoff construction. A real App history click opened the exact
  route and the Control UI authentication page; authenticated conversation landing
  remains unverified. The 9.8 preflight adapter and the ordinary App's read-only
  check passed, correctly keeping Gateway reachability separate from plugin activity.
- Current runtime/storage acceptance: native configuration validation, HTTP
  health/readiness, authenticated health, paired Node connectivity and the exact
  production `question.list` helper passed (zero pending questions). All 11
  databases passed the final migration audit; 360 unchanged original history rows
  plus three native tasks remain, with all 2,055 deletions explained by retention.
  The full 90,062-entry backup was reverified and retained. Two old cron jobs
  repeated their prior errors and were disabled by native failure protection;
  no job was manually run or re-enabled. Dreaming is off with no declarations;
  ten Workshop declarations are disabled with no executions. Native heartbeat
  `target="none"` restores scheduled no-delivery but also suppresses old contextual
  `turnSource` delivery, so complete semantic equivalence is not claimed.
  Reviewed direct LaunchAgents avoid the external shell wrapper without macOS
  privacy grants; `gateway/node install --force` would recreate that wrapper.
  Only standard Node logs use the internal system log directory. See
  `build/openclaw-live-migration-20261007/verification.md`.
- Verification limit: bounded native Gateway checks passed loading,
  no-delivery completion, exact-run cancellation and QA reset after explicit
  access approval. Heartbeat exclusion remains synthetic-test coverage only.
  These historical observer checks do not validate the new native approval
  path or establish full release readiness. Separate approval opt-in and real user-made decision acceptance remain
  outstanding; Preview gates remain unchanged. See
  [`openclaw-hooks-notes.md`](openclaw-hooks-notes.md).

## 中文说明

- **观察（Observe）**：Dev Island 能知道 Agent 进入了什么状态，并在灵动岛里呈现。
- **操作（Act）**：用户可以直接在 Dev Island 里处理请求，而且程序会按照厂商公开的
  协议把结果返回给 Agent。
- 当前 **Codex 与 Claude Code PermissionRequest** 已达到双向操作深度；Claude Code
  的 `AskUserQuestion` 单选/多选可以直接回答，`ExitPlanMode` Markdown 计划也能在岛内
  审阅并批准或拒绝。其他 Elicitation 表单仍只观察，
  Gemini CLI 预览版只观察生命周期与权限等待、审批仍回原生 CLI 完成；Qwen Code
  预览版已按固定官方协议实现岛内审批，但尚未经过真实登录 CLI 验收；GitHub Copilot
  CLI 预览版只显示权限/输入注意力，所有操作仍回 Copilot 完成；Kimi Code CLI
  预览版观察真实权限请求/结果，但审批仍回 Kimi 完成；OpenCode 预览版通过隔离插件
  观察生命周期和权限注意力，但审批仍回 OpenCode 完成；Cursor 只观察生命周期，
  Manus 使用安全轮询同步远程任务。
- Codex Desktop 在已核对的版本上支持普通问题、阻塞回答及命令/文件变更决定；
  这与同步 Hook 审批分开。Desktop 尚无权威下游接收回执，发送保持未确认，
  请求消失不能当成成功；复杂权限、网络和连接器请求仍回原生处理。
- 连接 Mac 上已有的 Hermes 与 OpenClaw，只需再安装一个 **Dev Island.app**，连接组件
  已内置，由 App 自动安装和管理；辅助应用或 QA 启动器不是分发依赖。
- Hermes Agent 预览版改为内置原生插件，连接只准备组件，设置中的“启用 Hermes 插件”
  明确调用官方 CLI；可能即时加载桌面端或 Gateway，无需单独启动器与六次 shell 同意。
  只支持默认 profile；元数据先过滤再发送。默认审批回 Hermes，另行明确启用后，可在
  已核对桌面版本上显示原生命令并选择仅允许本次或拒绝。用户已明确启用此选项；
  最新官方 Python 启动方式兼容修复已通过相关隔离回归并打入 2026-09-29 普通 universal
  包；同一 Release 服务对真实已有 backend 的只读检查返回 idle、零待办。此证据只确认
  启动方式兼容，真实待办发现、用户 once/deny 与实时回执验收仍待完成。
  已准备、已启用与收到活动
  分开显示，禁用后旧收据不能维持已连接。迁移清理精确旧 Hook，断开撤销受管运行标记。
  历史桌面验收基于旧 shell 传输，不代替原生插件验收。厂商遗漏终态的问题仍保留，
  不给用户安装候选厂商补丁。受管插件已通过普通 App 迁到 T7；官方前端插件已显示
  加载启用，从历史记录进入一个已有会话并完成目标页面加载的默认本地精确导航已实测。
  一般目的地到达回执、精确早失败终态及真实审批验收仍待完成；详见
  [Hermes 预览契约](hermes-hooks-notes.md)。
- OpenClaw 预览版通过原生观察器跟踪用户任务的开始、完成与取消，不依赖消息投递判断
  完成；错误或不明确的结果会撤下观察，不猜测成功或失败。首次接入需明确授予对话访问
  权限：厂商可向插件提供提示词和历史，观察器只读取并发送元数据。用户可在设置中明确
  请求安全重启，或自行运行 `openclaw gateway restart --safe` 加载。App 的请求通过官方
  `gateway.restart.request` RPC 发出；只读连接检查不会重启或证明活动。默认本地配置可把
  原生 session key 交给 Control UI 会话地址，但实际落到目标会话仍需验收。
  当前真实运行时为 **2026.9.8 / fc23bc8**、Node **24.21.0**，Dev Island 受管包为
  **3.3.0**，仍包含七个文件；六个官方 npm 插件均固定到 9.8。完整 profile 已在 T7，
  原 `~/.openclaw` 为父目录链接，npm 目录保持真实目录，STATE/CONFIG 使用已核对选择器。
  普通 App 只读连接检查及生产 `question.list` 已通过，零待办不代表回答已被接收。
  普通文字/选择题走官方 `question.*`，不依赖审批开关；仅匹配自己的 resolution ID
  和完整答案回执才确认，秘密/外部/未知表单仍交回 OpenClaw。
  执行审批与插件审批的岛内展示和仅允许本次/拒绝已实现，独立选项默认关闭，
  仍需用户另行明确启用；Hermes 的同意不覆盖 OpenClaw。此路径复用内置受管插件和
  本地 socket，不新增 Launcher；相关 160 Core + 65 AppLib 回归已通过并完成普通 App
  打包；9.8 适配等待异步 manager.resolve，并在持久化边界通过公开 commit guard
  重查精确记录、版本、有效期和连接权限，Promise 本身不算成功。真实用户决定验收尚待完成。记录原生决定
  不代表命令执行完成；结果未知不自动重试。收到观察事件只证明通道有活动，不能证明模块版本；
  旧版投递事件不能改变任务状态。有限真实 Gateway 加载、无投递完成、取消和重置已验证，
  心跳排除仍只有合成测试证据。两者均保留预览与现有发布门槛，详见
  [OpenClaw 预览契约](openclaw-hooks-notes.md)。
- 最新迁移数据审计通过 11 个数据库：2,415 条基线保留 360 条原记录，加 3 条自然任务
  共 363 条；2,055 条删除均符合原生保留期限，完整 T7 备份已复核保留。两个旧 cron
  重复原有错误后被原生失败保护停用，未手动执行或重新启用。新 dreaming 关闭，10 个
  Workshop 声明均禁用且无执行。心跳 `target=none` 恢复定时不投递，但也抑制旧
  `turnSource` 上下文投递，不声称完全等价。直启 LaunchAgent 未增加 macOS 隐私权限；
  原生 `install --force` 会重建被系统拒绝的外置 shell wrapper，维护须保留现有布局。
  四工具真实用户决定、上游协议缺口和历史 Codex 0.3.0 回执对当前 0.4.0 的发布门槛仍未关闭。
- 能力矩阵只描述已经有官方或实测证据、并有测试覆盖的功能；不会因为某个 Agent
  “看起来可能支持”就提前标记为可用。
