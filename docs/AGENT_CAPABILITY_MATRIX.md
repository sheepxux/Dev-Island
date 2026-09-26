# Agent capability matrix / Agent 能力矩阵

> Hermes/OpenClaw evidence updated on 2026-09-26; earlier connector evidence retains its recorded baseline.
> “Observe” means Dev Island can surface a state; “Act” means it can return a
> documented decision to the agent from inside the island.

| Agent | Lifecycle | Permission / input | Act inside island | Usage / limits | Current transport |
| --- | --- | --- | --- | --- | --- |
| **Manus** | Task status and progress | Not exposed by the verified API integration | No | No verified source | HTTPS API, secure 60-second polling |
| **Claude Code** | Start, prompt, permission, question, plan review, notification, stop, failure, end | Full `PermissionRequest`, `AskUserQuestion` choices, and injected `ExitPlanMode` Markdown | **Yes — Allow/Deny + answers + Approve/Reject plan** | No verified content-free source | Matcher-scoped synchronous local hook → `127.0.0.1` |
| **Codex** | Start, prompt, permission, stop, end | Observe the complete `PermissionRequest` payload | **Yes — Allow once / Deny** | **Opt-in local provider windows + reset times** | Synchronous local hook → `127.0.0.1`; bounded official App Server check verifies exact Hook activation |
| **Gemini CLI — Preview** | Start, before-agent, notification, after-agent, end | Observe `Notification(ToolPermission)` | **No — return to Gemini CLI** | No verified source | Bounded passive local hook → `127.0.0.1`; real CLI acceptance pending |
| **Qwen Code — Preview** | Start, prompt, permission, attention notification, stop, failure, end | Full documented `PermissionRequest` payload | **Preview — Allow/Deny implemented** | No verified source | Synchronous local command hook → `127.0.0.1`; real CLI acceptance pending |
| **GitHub Copilot CLI — Preview** | Start, prompt, attention notification, stop, non-recoverable error, end | Observe permission prompts and elicitation dialogs with fixed private copy | **No — return to Copilot CLI** | No verified source | Dedicated personal Hook file → `127.0.0.1`; real CLI acceptance pending |
| **Kimi Code CLI — Preview** | Start, turn start, permission request/result, stop, failure, interrupt, end | Observe the real approval boundary with fixed private copy | **No — return to Kimi Code** | No verified source | Passive command Hooks in losslessly maintained TOML → `127.0.0.1`; real CLI acceptance pending |
| **OpenCode — Preview** | Created, busy/retry/idle, failure, delete | Observe permission requested/replied with fixed private copy | **No — return to OpenCode** | No verified source | Dependency-free global plugin → `127.0.0.1`; isolated fixture verified, real CLI acceptance pending |
| **Hermes Agent — Preview** | Session start, turn start/outcome, finalize; vendor failure gaps remain | Observe human approval request/result with fixed private copy | **No — return to Hermes** | No verified source | Bundled helper filters passive Hooks → `127.0.0.1`; bounded Desktop acceptance, CLI acceptance pending |
| **OpenClaw — Preview** | Native user-run start/end/cancel, new/reset; ambiguous outcomes withdraw observation | No verified permission event | **No** | No verified source | Native metadata observer → `127.0.0.1`; explicit conversation-access grant; bounded Gateway acceptance |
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

- Vendor evidence: [Claude Code hooks](https://code.claude.com/docs/en/hooks).
- Implementation: the documented synchronous `PermissionRequest` is decoded
  into the same stable island queue as Codex and returns Claude Code's
  documented `decision.behavior` object. A matcher-scoped
  `PreToolUse(AskUserQuestion)` hook presents one to four documented choice
  questions inside the island and returns `permissionDecision: allow` with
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
- Distribution: connecting agents already installed on the Mac only requires
  adding **Dev Island.app**. Its native payload helper and managed background
  script are included and installed automatically on connection;
  separate helper apps and QA launchers are not distribution dependencies.
- Privacy: the bundled helper reads raw stdin only in memory and filters before
  authenticated loopback transmission. Only event, session ID, cwd and
  categorical `extra.completed/failed/interrupted/surface` fields are sent.
  Prompts, history, tool inputs, approval commands and raw errors are excluded.
  Missing/failed helpers, invalid input, overflow and timeout produce no request;
  there is no raw-payload fallback.
- Configuration and activation: only the default `~/.hermes/config.yaml`
  profile is edited, using exactly pinned Yams `6.2.2` for complete validation
  around byte-preserving managed-block edits. Unsupported structures,
  duplicate keys, modified blocks and unsafe files fail closed. A configured
  connection requires Hermes' own six interactive first-use Hook consents via
  `hermes --profile default --cli` in a terminal; `hermes hooks list`
  only inspects it. Desktop cannot show the first-use terminal prompt;
  after consent, create a new Desktop session or restart Desktop.
  Dev Island never grants consent or changes the allowlist, `hooks_auto_accept`
  or `HERMES_ACCEPT_HOOKS`. Exact current configuration plus an authenticated,
  decoded Hook received by this app process promotes **Configured** to
  **Connected**. Receipt proves activity, not all six approvals or full lifecycle
  coverage; installation changes and listener renewal clear earlier receipts.
  The CLI remains Configured without in-process receipts. Restart Hermes after
  disconnecting to unload callbacks.
- Verification limit: bounded Desktop checks cover repeated turns, native Stop
  and approval decisions, concurrent recovery, session close and stopped-listener
  fail-open. Some vendor API failure paths omit terminal Hooks and can leave
  Running cards. A candidate fix passed bounded failure/recovery checks only in
  isolated runtime and Desktop QA. Dev Island does not distribute the patch or
  apply it to users' Hermes installations. Those QA launchers are not user setup
  requirements. Desktop long history, blackhole timeout, disconnect/restart and CLI/TUI/gateway acceptance
  remain pending. Approval stays in Hermes and Preview gates are unchanged. See
  [`hermes-hooks-notes.md`](hermes-hooks-notes.md).

## OpenClaw — Preview

- Vendor evidence: OpenClaw `2026.6.6` at commit
  [`8c802aa683510c7f7503597b54c3021733245e59`](https://github.com/openclaw/openclaw/tree/8c802aa683510c7f7503597b54c3021733245e59).
- Implementation: the schema-2 native observer accepts `before_agent_run` only
  for `trigger === "user"`, then tracks native lifecycle events by run ID.
  Accepted ends complete a run without requiring message delivery; explicit
  cancellation stops it. Errors and ambiguous outcomes withdraw observation
  without claiming success or failure. Native new/reset removes conversation
  state. Heartbeat, cron, hook, subagent and unknown triggers create no task.
  Legacy schema-1 packets are receipt-only. There are no island approvals,
  tool-progress claims or exact-session jumps.
- Privacy and access: setup requires a separate explicit conversation-access
  grant because OpenClaw can provide prompts/history to the plugin. The observer
  does not inspect that payload; it sends only schema, event, session key,
  observer ID, sequence and optional run ID, session ID and cwd. Session keys
  can include provider/conversation identifiers. Vendor callbacks never await
  HTTP; the per-session queue is bounded and each request has a one-second
  deadline. Overflow withdraws observation rather than guessing completion.
- Configuration and activation: the observer is included in Dev Island.app and
  automatically managed under `~/.openclaw/hooks/dev-island/`; there is no extra
  app to download. Its five marked files, owned internal Hook/plugin entries,
  exact load path and approved access grant share the configuration transaction.
  JSON5, duplicate keys, unsafe/unowned collisions and blocking native policy
  fail closed. Existing explicit access may be retained on update; new access
  requires **Allow and connect**. Cancellation writes no connector configuration.
  Users run `openclaw gateway restart --safe` to load changes; Dev Island does
  not restart the Gateway. Exact configuration stays **Configured** until an
  authenticated decoded receipt arrives; connection changes and listener
  renewal clear earlier receipts. Receipt proves activity, not the loaded
  module version. Old schema-1 handlers may still report before restart but
  cannot change tasks. The CLI remains Configured without process observation.
- Verification limit: bounded native Gateway checks passed loading,
  no-delivery completion, exact-run cancellation and QA reset after explicit
  access approval. Heartbeat exclusion remains synthetic-test coverage only.
  These checks do not establish full release readiness; Preview gates remain
  unchanged. See [`openclaw-hooks-notes.md`](openclaw-hooks-notes.md).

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
- 连接 Mac 上已有的 Hermes 与 OpenClaw，只需再安装一个 **Dev Island.app**，连接组件
  已内置，由 App 自动安装和管理；辅助应用或 QA 启动器不是分发依赖。
- Hermes Agent 预览版观察生命周期与人工审批等待。默认 profile 的六项 Hook 首次需在终端
  运行 `hermes --profile default --cli` 逐项审阅，之后在桌面版新建会话或重启；Dev Island
  不会代为同意，也不返回审批决定。内置组件在发送前移除提示词、历史、命令与原始错误。
  配置精确匹配且当前 App 收到经过认证、成功解码的 Hook 才显示**已连接**；收到活动不代表
  六项批准齐全或完整验收。有限桌面生命周期验收已通过；部分厂商失败路径仍可能缺少结束
  事件。候选厂商补丁只在独立测试环境中验证，未随 Dev Island 分发，也不会修改用户的
  Hermes 安装，用户无需下载 QA 启动器。
  长历史等剩余桌面检查及 CLI/TUI/gateway 验收待完成，详见
  [Hermes 预览契约](hermes-hooks-notes.md)。
- OpenClaw 预览版通过原生观察器跟踪用户任务的开始、完成与取消，不依赖消息投递判断
  完成；错误或不明确的结果会撤下观察，不猜测成功或失败。首次接入需明确授予对话访问
  权限：厂商可向插件提供提示词和历史，观察器只读取并发送元数据。用户自行运行
  `openclaw gateway restart --safe` 加载。收到事件只证明通道有活动，不能证明模块版本；
  旧版投递事件不能改变任务状态。有限真实 Gateway 加载、无投递完成、取消和重置已验证，
  心跳排除仍只有合成测试证据。两者均保留预览与现有发布门槛，详见
  [OpenClaw 预览契约](openclaw-hooks-notes.md)。
- 能力矩阵只描述已经有官方或实测证据、并有测试覆盖的功能；不会因为某个 Agent
  “看起来可能支持”就提前标记为可用。
