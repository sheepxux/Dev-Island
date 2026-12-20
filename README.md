<div align="center">

<img src="docs/media/logo-256.png" width="116" alt="Dev Island app icon">

# Dev Island

**Your agents. One quiet island.**

A calm, native macOS surface for every AI agent working in the background.<br>
把所有后台运行的 AI Agent，收进 MacBook 顶部的一座安静小岛。

<p><a href="#english">English</a> · <a href="#简体中文">简体中文</a></p>

<p>
  <a href="https://devisland.app"><img alt="Official website" src="https://img.shields.io/badge/Official_Website-devisland.app-111111?style=flat-square"></a>
  <a href="https://github.com/sheepxux/Dev-Island/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/sheepxux/Dev-Island?style=flat-square&label=Release&color=111111"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-111111?style=flat-square"></a>
</p>

<a href="https://devisland.app">
  <img src="docs/media/dev-island-hero.png" width="960" alt="The Dev Island panel with a Codex approval request above Cursor and Claude Code sessions">
</a>

<p>
  <strong><a href="https://devisland.app">Download from devisland.app →</a></strong>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://github.com/sheepxux/Dev-Island/releases/latest">GitHub Releases</a>
</p>

</div>

---

<a id="english"></a>

## English

AI agents keep working after you leave their window. That is useful—until one
needs approval, finishes quietly, or disappears inside a pile of terminals.

Dev Island keeps those sessions visible in one small surface around the
MacBook notch. It stays compact while work is moving, asks for attention only
when necessary, and lets you jump back to the exact app or project with one
click.

### The whole experience in six seconds

<div align="center">
  <img src="docs/media/status-priority-demo.gif" width="800" alt="Dev Island moving from a running task to an attention request and an expanded multi-session panel">
</div>

### Made to stay out of the way

| | Experience |
| --- | --- |
| **Glance** | See running, waiting, failed and completed work without opening another dashboard. |
| **Notice** | Receive a native notification when a session needs input or fails, and hear a short cue for input, failure and completion. Completion banners and every cue are optional. |
| **Return** | Open the island on the exact task, then jump back to its source app, captured terminal, tmux pane or browser. |
| **Understand** | Optionally view provider-authored rate-limit windows and reset times: Codex's from local activity, Claude Code's and Antigravity's from their status lines—never an estimated quota. |
| **Focus** | Collapse to a quiet status surface. Reduced Motion is respected throughout the interface. |

The panel adapts to the number of sessions instead of reserving a large fixed
window. On Macs without a notch—or while using an external display—the
island sits at the top of the screen and works the same way.

### Supported agents

| Agent | Interaction depth | Where data flows |
| --- | --- | --- |
| **Manus** | Remote status, progress and stop | Manus API; secure 60-second polling, key in Keychain |
| **Claude Code** | Lifecycle + **Allow/Deny, question answers, and Markdown plan review inside the island** | Matcher-scoped synchronous loopback hook (`127.0.0.1`) |
| **Codex** | Lifecycle + **Allow/Deny inside the island** | Synchronous loopback hook (`127.0.0.1`); a bounded, read-only official App Server check distinguishes configured Hooks from Hooks Codex has enabled and trusted |
| **Gemini CLI — Preview** | Lifecycle + permission attention; approval stays in Gemini CLI | Passive loopback hook (`127.0.0.1`); implementation and simulation verified, real CLI acceptance pending |
| **Qwen Code — Preview** | Lifecycle + documented **Allow/Deny inside the island** | Synchronous loopback hook (`127.0.0.1`); fixture and loopback verification complete, real CLI acceptance pending |
| **GitHub Copilot CLI — Preview** | Lifecycle + permission/input attention; actions stay in Copilot CLI | Privacy-minimal personal Hook (`127.0.0.1`); implementation and loopback verified, real CLI acceptance pending |
| **Kimi Code CLI — Preview** | Lifecycle + approval attention; approval stays in Kimi Code | Privacy-minimal passive loopback Hook with lossless TOML maintenance; pinned `0.38.0` default engine, real CLI acceptance pending |
| **OpenCode — Preview** | Lifecycle + permission attention; approval stays in OpenCode | Dependency-free global plugin posts a privacy-minimal allowlist to `127.0.0.1`; pinned `1.18.23`, real CLI acceptance pending |
| **Hermes Agent — Preview** | Lifecycle + approval attention; optional **Allow once/Deny inside the island** for Hermes Desktop, off until you turn it on | One explicit Connect action prepares and enables the bundled native plugin; full native Desktop acceptance and vendor failure compatibility remain open |
| **OpenClaw — Preview** | Native user-run start, completion and cancellation, and question answers; optional **Allow once/Deny inside the island**, off until you turn it on | Metadata observer sends allowlisted fields to `127.0.0.1`; needs OpenClaw `2026.9.8`, explicit conversation-access consent and a Gateway restart; real answer and approval acceptance pending |
| **Cursor** | Lifecycle observation | Loopback only (`127.0.0.1`) |

Local integrations need no Dev Island account and no API key. Connect one from
Quick setup or **Settings → Agents**. To connect agents already
installed on your Mac, you only need to add **Dev Island.app**: connection
components are bundled and automatically installed and managed by the app.
No separate helper app or QA launcher is required. Dev Island adds only its
own hook entries and preserves the rest of each tool's configuration. Each
command Hook entry points at an automatically managed background script in
`~/Library/Application Support/island-app/bin`, so a Hook you have reviewed never
changes when Dev Island updates.
Codex separately trusts each non-managed Hook definition by its current hash.
Connect or Repair continues directly to the in-app review when the exact Dev
Island hooks still need authorization. You review the commands and explicitly
authorize them; an already-authorized repair skips that step. Dev Island uses
the OpenAI-signed Codex App Server on-device and reports **Connected** only when
every exact definition is enabled and `trusted` or `managed`. Unsupported or
unavailable verification stays **Configured**, with manual Codex `/hooks`
review in the CLI as a fallback. Read-only checks never grant trust, start a
thread, use a PATH shim, send data over the network, or retain the App Server response.
Official standalone and ChatGPT-embedded Codex installations are detected
automatically. In-app authorization supports the reviewed CLI versions 0.153.4
and 0.158.0-alpha.2; both the application and its CLI must pass OpenAI signature
checks. This protocol compatibility does not replace real approval acceptance.
The loopback listener verifies that it owns the local port, retries bind
failures, and surfaces an explicit recovery control instead of failing
silently.
Managed terminal Hooks retain a bounded host/tmux hint only while a session is
live. Task clicks prefer the terminal that emitted the event and can select the
original tmux window and pane without shell interpolation or Accessibility
permission. The local tmux command has a strict output/deadline/process-group
boundary and does not inherit HOME. In iTerm2, Warp, WezTerm and kitty a click
also selects the exact tab or pane, for Agents connected through the managed
hook command, using the identifier the terminal itself gave the session and
the terminal's own session link or bundled command-line tool; this needs no
Automation or Accessibility permission. Two limits: kitty needs a unix listen
socket with remote control allowed (`listen_on` in kitty.conf, not password
mode), and WezTerm selects the tab inside its window but cannot raise that
window, so with several WezTerm windows another one may come forward. Sessions
inside tmux, GNU screen or Zellij, and OpenCode and Hermes sessions, keep the
earlier behaviour.

In editors built on VS Code (VS Code, Cursor, Windsurf and others), a click can
show the very terminal a session runs in once you install a small extension
from Settings › General › Editor Terminals. Dev Island installs it with the
editor's own command-line tool, only when you press Install. The extension
tells Dev Island which shell process each terminal runs and shows one when
asked, over a socket only your user can reach; it reads nothing a terminal
shows and makes no network request. The window is brought forward by having
the editor open the folder that window already has open, so a window with no
folder, or one opened through a symbolic link, may not be the one that comes
to the front. Remote windows and sessions inside tmux are not supported. The
extension is installed into the editor's default profile. Remove it in
Settings before deleting Dev Island, since deleting the app leaves it in the
editor. It has not been exercised in a real editor window yet.

Terminal and Ghostty can select a tab only through Apple events, so exact tab
selection there is off by default. Turn on Settings › General › Clicking a
Session › Jump to the Exact Terminal Tab and macOS asks, once for each terminal, whether Dev
Island may control it. That consent is macOS's own and covers everything the
terminal's scripting interface offers; Dev Island sends only two fixed scripts
that read each tab's terminal device (in Ghostty also its id and folder) and
select the session's tab. They never read what a tab shows, type into one or
run anything. Terminal tabs are matched by device. A Ghostty that reports
each tab's device is matched by device as well; the released 1.3.1 does not
yet, and is matched by folder, which is a guess: only when every tab reports its folder and exactly one is in the
session's folder, so a session started in another folder than its tab's shell
is not found. The scripts run on the app's main thread and give the terminal
one second for each answer. Sessions inside tmux, GNU screen or Zellij are not
looked for this way. While the switch is off Dev
Island neither checks for that consent nor sends those terminals anything.
The evidence-backed implementation depth for every connector is documented in
the [Agent capability matrix](docs/AGENT_CAPABILITY_MATRIX.md).
Gemini CLI, Qwen Code, GitHub Copilot CLI, Kimi Code CLI, OpenCode, Hermes Agent
and OpenClaw remain explicitly labeled Preview until real signed-in sessions pass their pinned
acceptance checklists. Added Preview agents appear alongside other agents with
a badge. Setup counts describe configuration state, not stable support or
successful live acceptance. OpenCode's mutable permission decision hook is
deliberately unused; Preview approval remains in OpenCode.
For Hermes, choose **Connect and enable** once in Settings. Dev Island prepares
the bundled native plugin for the default `~/.hermes` profile, then runs the
official `hermes --profile default plugins enable dev-island` command. **Repair
connection** follows the same sequence; an already-prepared plugin offers the
same direct enable action. No separate app, terminal command or six shell-Hook
prompts are required. Hermes may load the plugin into its running Desktop or
Gateway, and Dev Island automatically watches for real activity. Preparation,
enablement and received activity remain distinct: only the owned, enabled
plugin plus an authenticated event received by this app proves **Connected**.
The app does not submit a test prompt or invent a receipt. If an already-enabled
plugin's runtime files changed, finish your current work before reopening Hermes
if activity does not return; Dev Island does not restart it for you.
Some vendor failure paths omit the end event and can leave a card Running.
The native-plugin migration does not fix that upstream issue. A candidate vendor
patch was tested separately and is not distributed with Dev Island. Earlier
Desktop lifecycle checks used shell Hooks; the bounded native enablement and
first-activity check has its own record. Full native lifecycle and update/reload
acceptance remain Preview gates. This setup change adds no vendor live-test
coverage. See the [Hermes Preview contract](docs/hermes-hooks-notes.md).

OpenClaw uses a native observer for user-run lifecycle events, including
completion without message delivery. Setup requires explicit conversation-access
consent: OpenClaw can provide prompts and history to the plugin, although the
observer reads only metadata. The Gateway must restart to load it: press
**Safely restart and connect**, or run `openclaw gateway restart --safe`
yourself. Dev Island never restarts the Gateway on its own. Exact configuration
remains
**Configured** until an authenticated, decoded receipt reaches the app. A receipt
proves activity, not the loaded module version; restart after updates or removal
to unload old code. Legacy message-delivery packets cannot change task state.
Approvals on the island are a separate switch, off by default; it sends only
your explicit Allow once or Deny. No terminal jump-back or exact-session deep
link is provided.
See the [OpenClaw Preview contract](docs/openclaw-hooks-notes.md).

**Local Usage Insights** in Settings is opt-in and currently supports Codex.
It scans a bounded number of entries, retains only the newest candidates, and
reads each exact initial suffix through a validated no-follow descriptor.
Concurrent growth cannot expand the read. It exposes numeric provider limits
and timestamps, and never uploads or persists the snapshot. Missing data stays
missing—Dev Island does not infer quota from token or task counts.

**Claude Code Usage** is a separate opt-in. Claude Code reports its 5-hour and
weekly limits in one place only: the JSON it hands its status line command
after each response. Turning the switch on makes Dev Island that command in
`~/.claude/settings.json`. A status line you already have is wrapped: your
command runs unchanged on the same JSON, never waits for Dev Island, and keeps
running if Dev Island is gone. With no status line of your own, Dev Island
prints one line of the limits, and Claude Code hides some of its footer hints
as it does for any status line. Turning the switch off puts your command back,
and Dev Island never re-adds itself; turn it off before removing Dev Island,
because nothing else removes the setting. As with hooks, the settings file is
written out again as a whole, so its layout is normalised. Dev Island keeps the
two percentages and their reset times, plus a session identifier and API time
used to tell new responses from repeats, in memory only, and never reads
Claude Code's credentials or contacts Anthropic. Limits exist only for Pro,
Max and Ultra subscriptions, come only from terminal sessions, and are as
recent as Claude Code's last response.

**Antigravity Usage** is its own opt-in and works the same way for the
Antigravity CLI (`agy`): while the switch is on, Dev Island is the status line
command in `~/.gemini/antigravity-cli/settings.json`, a status line you already
have is wrapped and keeps running, and turning the switch off puts it back. Turn
it off before removing Dev Island. It was built from Google's published
description and has not been checked against a live session.

### Install

#### Official website — recommended

Visit **[devisland.app](https://devisland.app)**, download the latest DMG, open
it, and drag **Dev Island.app** onto **Applications**.

The public build is a Universal Binary for Apple Silicon and Intel. The app
and DMG are Developer ID signed, notarized by Apple, and stapled for offline
verification.

#### Direct download

- [Download the latest DMG](https://github.com/sheepxux/Dev-Island/releases/latest/download/Dev-Island.dmg)
- [Browse every release](https://github.com/sheepxux/Dev-Island/releases)

The Homebrew Cask is prepared in `dist/homebrew-island/`, but the public tap is
not live yet.

#### Build from source

Requires Xcode 27, the toolchain CI and release builds use. Xcode 16 can no longer build it: the glass looks need the macOS 26 SDK. The built app runs on macOS 14 or later.

```sh
git clone https://github.com/sheepxux/Dev-Island.git
cd Dev-Island
swift test
./scripts/build-app.sh
open "build/Dev Island.app"
```

Local builds are ad-hoc signed for development. Public releases are signed and
notarized in GitHub Actions.

### First run

First launch opens a single **Quick setup** page. Connect the tools you use or
start immediately and add them later in Settings. Activity is checked
automatically; notification and launch-at-login choices are optional. **Explore
the island** opens the optional interaction demo, which does not count as a live
agent connection. Waiting, failure and
completion have distinct, restrained cues that Dev Island plays itself, with or
without a notification banner, so they are also heard while a Focus is on. Each
cue can be previewed and switched off in Settings, all of them muted with one
click in the island's panel. Under **Quiet Scenes**, one switch keeps them silent
while the screen is locked, and another keeps the island out of recordings,
screen sharing and screenshots.

The interface follows the Mac language by default. Choose **Settings → General
→ Language** to switch Dev Island itself between English and Simplified Chinese
without changing the system language or restarting the app.

Dev Island normally stays out of the Dock. Its Dock icon
appears only while a conventional window such as Welcome or Settings is open.

### Privacy by design

- Manus API keys are stored in macOS Keychain, not plain-text preferences.
- Local hooks send session and approval events only to a server bound to
  `127.0.0.1`; commands shown for approval never leave the Mac.
- The OpenCode Preview plugin forwards only schema version, event category,
  session ID, cwd and an allowlisted status. It excludes prompts, titles,
  messages, tool arguments, permission metadata and raw errors.
- Hermes' bundled plugin copies only allowlisted identity and lifecycle fields
  before loopback transmission; it never serializes prompts, history, commands
  or raw errors. Its queue and network deadline are bounded.
  OpenClaw reads and sends only lifecycle metadata after explicit host
  conversation-access consent; its session key can contain a provider or
  conversation identifier. Handling their approvals on the island is a separate
  switch for each, off by default: it shows the pending command on this Mac and
  returns only the Allow once or Deny you choose.
- Claude Code plans are rendered and decided locally. Plan Markdown and its
  injected tool input stay in memory only while the review is pending.
- Dev Island does not include an advertising or product-analytics SDK.
- Signed release builds use an authenticated Sparkle feed. Update checks send no
  system profile, can be disabled in Settings, and every feed and archive is
  verified with Ed25519 before installation.
- **Settings → Privacy & Support → Privacy Notice / Terms of Use** opens the
  exact bilingual review copies bundled with this app version, entirely
  offline. Only reviewed support-email and `devisland.app` links can leave the
  sheet.
- **Settings → Privacy & Support → Diagnostic Summary → Copy** exports aggregate status only;
  task content, paths, URLs, session IDs and API keys are excluded.
- **Settings → Privacy & Support → View History** opens a private, searchable list of
  recent Agent snapshots. Historical rows are read-only and never enter the
  live island's attention queue.
- **Settings → Privacy & Support → Clear History** removes persisted task and progress
  records after confirmation without interrupting active sessions.
- Manus currently uses periodic API polling. Public webhook delivery and the
  Cloudflare quick tunnel remain disabled until Manus' signing protocol and
  public-key trust anchor have been verified end to end. The implemented path
  cannot open a tunnel or register a callback until a private, bounded
  loopback challenge proves that this Dev Island process owns the listener.
- A local Agent can be disconnected individually, or all at once through
  **Settings → Agents → Connection help → Disconnect All…**. Only Dev Island-managed Hook entries and owned
  plugin/pack files are removed; user-owned settings and Hooks are preserved, and a
  cross-file failure rolls back without overwriting concurrent edits.

Read the canonical [Privacy Notice](PRIVACY.md), [Terms of Use](TERMS.md), and
[source-backed data-flow inventory](docs/DATA_FLOW_INVENTORY.md). These local
documents are engineering-reviewed drafts; the live website copy must be
updated separately before the next commercial release.

### Architecture

Dev Island is a Swift Package Manager project with a small AppKit shell around
native SwiftUI surfaces.

| Target | Responsibility |
| --- | --- |
| `IslandApp` | App lifecycle, menu-bar presence and window coordination |
| `IslandAppLib` | Island, panel, Welcome Tour, Settings, motion and notifications |
| `IslandCore` | Connectors, local hooks, persistence, Keychain and Manus sync |
| `IslandCoreCLI` | Headless integration and connector diagnostics |

Before a real Claude Code or Codex acceptance session, run
`swift run IslandCoreCLI local-live-readiness`. The read-only preflight checks
the reviewed CLI version, managed Hook state, Codex trust, and the running
App's loopback listener; it never repairs config or starts a session.

The shared UI/core contract lives in
[`docs/INTERFACE_CONTRACT.md`](docs/INTERFACE_CONTRACT.md). Connector work is
organized under `IslandCore/Sources/IslandCore/Connectors/`.
Performance claims follow the reproducible fixture and evidence rules in
[`docs/PERFORMANCE_QA.md`](docs/PERFORMANCE_QA.md).
The future commercial license boundary is documented in
[`docs/COMMERCIAL_LICENSE_SECURITY.md`](docs/COMMERCIAL_LICENSE_SECURITY.md);
it remains disabled and contains no production trust key.

### Contributing

Bug reports, focused improvements and new connector proposals are welcome.
Please open an issue before a large architectural change. Changes to
`TaskStore`'s public surface should update the interface contract in the same
pull request. Please report vulnerabilities through the private process in the
[Security Policy](SECURITY.md), not a public issue.

<p align="right"><a href="#dev-island">Back to top ↑</a></p>

---

<a id="简体中文"></a>

## 简体中文

AI Agent 的价值，在于你切走窗口后它仍然可以继续工作。但也正因如此，审批请求、
失败状态和已经完成的结果，很容易被埋在一堆终端与应用窗口里。

Dev Island 把这些会话集中到 MacBook 顶部的一块小界面中。任务正常运行时，它
保持安静；需要输入或操作时，它才提醒你；点击任务即可回到对应的应用、终端、
项目或浏览器页面。

### 六秒看懂 Dev Island

<div align="center">
  <img src="docs/media/status-priority-demo.gif" width="800" alt="Dev Island 从任务运行、需要输入到展开多会话面板的完整过程">
</div>

### 用完就安静地让开

| | 使用体验 |
| --- | --- |
| **一眼查看** | 不打开额外仪表盘，也能看到运行中、等待、失败和已完成的任务。 |
| **必要时提醒** | 会话需要输入或执行失败时发送系统通知与简短状态音；完成通知和全部状态音都可以单独关闭。 |
| **一键返回** | 通知会定位到准确任务，点击后可返回来源应用、实际终端、原 tmux pane 或浏览器。 |
| **了解额度** | 可选查看厂商自己给出的额度窗口与重置时间：Codex 的来自本机记录，Claude Code 的来自它的状态栏；不用任务数伪造“剩余额度”。 |
| **保持专注** | 平时收起为安静的状态条，并完整支持 macOS「减弱动态效果」。 |

展开面板会根据任务数量自动调整高度，不会长期占据一大块屏幕。在没有刘海的 Mac
或外接显示器上，岛同样停在屏幕顶部，用法相同。

### 已支持的 Agent

| Agent | 交互深度 | 数据流向 |
| --- | --- | --- |
| **Manus** | 远程状态、进度与停止 | Manus API；安全的 60 秒轮询，密钥存入钥匙串 |
| **Claude Code** | 生命周期 + **岛内审批、单选/多选问答与 Markdown 计划审阅** | 精确匹配的同步本机 Hook（`127.0.0.1`） |
| **Codex** | 生命周期 + **直接在岛内 Allow/Deny** | 同步本机 Hook（`127.0.0.1`）；通过有界、只读的官方 App Server 检查区分“已配置”与“Codex 已启用并信任” |
| **Gemini CLI — 预览** | 生命周期 + 权限等待提醒；审批仍回 Gemini CLI 完成 | 被动本机 Hook（`127.0.0.1`）；实现与模拟验证已完成，真实 CLI 验收待完成 |
| **Qwen Code — 预览** | 生命周期 + 按官方协议**直接在岛内 Allow/Deny** | 同步本机 Hook（`127.0.0.1`）；fixture 与回环链路验证完成，真实 CLI 验收待完成 |
| **GitHub Copilot CLI — 预览** | 生命周期 + 权限/输入提醒；操作仍回 Copilot CLI 完成 | 隐私最小化的个人 Hook（`127.0.0.1`）；实现与回环链路已验证，真实 CLI 验收待完成 |
| **Kimi Code CLI — 预览** | 生命周期 + 权限等待提醒；审批仍回 Kimi Code 完成 | 隐私最小化的被动本机 Hook + 无损 TOML 维护；固定 `0.38.0` 默认引擎，真实 CLI 验收待完成 |
| **OpenCode — 预览** | 生命周期 + 权限注意力；审批仍回 OpenCode 完成 | 无依赖全局插件只向 `127.0.0.1` 发送隐私最小化白名单；固定 `1.18.23`，真实 CLI 验收待完成 |
| **Hermes Agent — 预览** | 生命周期 + 审批提醒；可选**岛内允许一次/拒绝**（Hermes 桌面端），默认关闭 | 一次明确连接操作即可准备并启用内置原生插件；完整桌面验收与厂商失败路径兼容性仍待完成 |
| **OpenClaw — 预览** | 原生用户任务开始、完成与取消，以及回答提问；可选**岛内允许一次/拒绝**，默认关闭 | 元数据观察器仅向 `127.0.0.1` 发送白名单字段；需要 OpenClaw `2026.9.8`、明确授予对话访问权限并重启 Gateway，真实的回答与审批验收待完成 |
| **Cursor** | 生命周期观察 | 仅本机回环地址（`127.0.0.1`） |

本地连接器不需要注册 Dev Island 账号，也不需要 API Key。可以在首次快速设置，
或 **设置 → Agent** 中连接。连接 Mac 上已有的 Agent，只需再安装一个
**Dev Island.app**；
连接组件已内置，由 App 自动安装和管理，无需另行下载辅助应用或 QA 启动器。
Dev Island 只写入自己的 Hook 条目，
不会覆盖工具原有的其他配置。命令式 Hook 使用固定不变的命令，指向 Dev Island 自动维护在
`~/Library/Application Support/island-app/bin` 里的后台脚本，因此你审阅过的 Hook 不会因为
Dev Island 升级而改变。本机监听器会验证端口确由当前进程持有；发生端口冲突
时自动重试，并在设置中明确提示和提供恢复按钮，不会静默失效。
Codex 会按当前 Hook 定义的哈希单独记录非托管 Hook 的信任状态。连接或修复后，
尚需授权时直接进入 App 内的命令审阅，由你明确确认；已有授权的修复不再重复弹窗。
Dev Island 在本机调用 OpenAI 签名的 Codex App Server，只有每个精确定义都已启用且
状态为 `trusted` 或 `managed`，才显示**已连接**。版本不支持或无法验证时仍显示
**已配置**，可回退到 Codex CLI 的 `/hooks` 手动审阅。只读检查不会授予信任、创建线程、
执行 PATH 中的同名程序、联网，也不会保留 App Server 原始响应。
官方独立版与 ChatGPT 内置的 Codex 会自动识别。App 内授权支持已审阅的 CLI
0.153.4 和 0.158.0-alpha.2；应用与内置 CLI 都必须通过 OpenAI 签名验证。
协议兼容验证不替代真实审批验收。
受管终端 Hook 只在活跃会话期间保留有限的宿主与 tmux 跳回提示；点击任务会优先激活
真正发出事件的终端，并可在不调用 shell、不申请辅助功能权限的前提下选择原 tmux
window 与 pane。本机 tmux 命令具有严格的输出、截止时间和进程组边界，也不会继承 HOME。
在 iTerm2、Warp、WezTerm 与 kitty 中，对通过托管 Hook 命令连接的 Agent，点击还会选中会话所在的那个
标签页或分屏：使用终端自己交给会话的标识，以及终端自带的会话链接或随附命令行工具，不需要"自动化"或
辅助功能权限。两点限制：kitty 需要配置 unix 监听 socket 并允许远程控制（kitty.conf 的 `listen_on`，
不支持密码模式）；WezTerm 只能在所属窗口内选中标签页、无法把该窗口提到最前，因此开着多个 WezTerm
窗口时来到前台的可能是另一个窗口。tmux、GNU screen、Zellij 内的会话，以及 OpenCode 与 Hermes 的会话
保持原有行为。

在基于 VS Code 的编辑器（VS Code、Cursor、Windsurf 等）里，只要在 设置 › 通用 › 编辑器终端 安装一个小扩展，
点击会话就能显示它所在的那个终端。Dev Island 只在你点“安装”时、用编辑器自带的命令行工具安装它。扩展经一个只有
当前用户能访问的本地套接字，告诉 Dev Island 每个终端运行的是哪个 shell 进程，并在被要求时显示其中一个；它不读取终端
显示的任何内容，也不发起网络请求。把窗口带到前台靠的是让编辑器打开该窗口已经打开着的文件夹，所以没有打开文件夹、
或经符号链接打开的窗口，未必是被带到前台的那个。远程窗口和 tmux 内的会话不支持。扩展装入的是编辑器的默认配置文件。
删除 Dev Island 之前请先在设置里移除扩展，否则它会留在编辑器里。目前还没有在真实的编辑器窗口里验证过。

Terminal 与 Ghostty 只能通过 Apple 事件选中标签页，因此这两家的精确跳转默认关闭。打开
设置 › 通用 › 点击会话 › 跳转到确切的终端标签页 后，macOS 会就每个终端询问一次是否允许 Dev Island 控制它。
该同意由 macOS 给出，覆盖该终端脚本接口提供的一切；Dev Island 只发送两段固定脚本：读取各标签页的终端设备
（Ghostty 另含 id 与所在文件夹），然后选中会话所在的标签页，不读取标签页显示的内容，不输入，也不执行任何东西。
Terminal 按设备匹配；会报告各标签页设备的 Ghostty 同样按设备匹配，已发布的 1.3.1 尚不报告，改按文件夹匹配，这只是推断：仅当每个标签页
都报告了文件夹、且恰有一个位于会话文件夹时才选中，因此在标签页 shell 所在目录之外启动的会话找不到。脚本在
App 主线程运行，每次询问给终端 1 秒。tmux、GNU screen、Zellij 内的会话不走这条路径。开关关闭时，Dev Island 既不查询该授权，
也不向这两家终端发送任何内容。
每个连接器已经验证到什么深度、依据是什么，详见
[Agent 能力矩阵](docs/AGENT_CAPABILITY_MATRIX.md)。
Gemini CLI、Qwen Code、GitHub Copilot CLI、Kimi Code CLI、OpenCode、Hermes Agent 与 OpenClaw 会一直
保留“预览”标记，直到真实登录会话通过各自固定版本的完整验收清单。已添加的预览 Agent
在同一页展示并保留标记；设置数量表示配置状态，不代表稳定支持或真实验收通过。
OpenCode 的可变权限决策 Hook 在预览阶段明确不使用，审批仍
回 OpenCode 完成。
Hermes 在设置中点击一次**连接并启用**，App 会为默认 `~/.hermes` 配置准备内置原生插件，
随后调用官方 `hermes --profile default plugins enable dev-island`。**修复连接**沿用同一
流程；已准备但未启用的插件也提供直接启用按钮。无需另装应用、输入终端命令或逐项批准
六条 shell Hook。Hermes 可能立即加载到桌面端或 Gateway，App 自动等待真实活动；
准备完成、插件启用与活动到达仍是不同状态，只有完整且启用的插件与经过认证的事件才能
证明**已连接**。App 不发送测试提示词或制造回执。已启用插件的运行文件更新后，如果活动
没有恢复，请在当前工作结束后重开 Hermes；App 不替你重启。部分厂商失败路径缺少结束事件，
原生插件迁移不会修复这一问题。
候选厂商补丁未随 Dev Island 分发。较早的桌面生命周期验收使用 shell Hook，有限的原生启用
与首次活动检查另有记录；完整原生生命周期与更新重载仍是预览发布门槛，本轮流程简化不增加
厂商真机验收覆盖。详见 [Hermes 预览契约](docs/hermes-hooks-notes.md)。

OpenClaw 使用原生观察器跟踪用户任务生命周期，包括不投递消息的任务完成。
接入需要明确授予对话访问权限：OpenClaw 可向插件提供提示词和历史，观察器只读取元数据。
Gateway 重启后才会加载：可以点**安全重启并连接**，也可以自行运行
`openclaw gateway restart --safe`。Dev Island 不会自行重启 Gateway。
配置精确匹配后，在 App 收到经过认证、成功解码的事件前仍保持**已配置**；事件只证明通道
有活动，不能证明加载的模块版本，更新或移除后仍需重启以卸载旧代码。旧版消息投递事件
不能改变任务状态。岛内审批是单独的开关，默认关闭，只发送你明确选择的允许一次或拒绝。不提供终端跳回或精确会话深链接。详见
[OpenClaw 预览契约](docs/openclaw-hooks-notes.md)。

设置中的 **Local Usage Insights** 默认关闭，当前仅支持 Codex。开启后只会按需读取
有限数量的最近本地 rollout 候选，并通过 no-follow descriptor 精确读取首次测量的有限
尾部；文件并发增长不会扩大读取。界面只显示厂商写入的数字额度与时间，不会上传、写入
Dev Island 数据库，也不会在数据缺失时根据 token 或任务数量猜测额度。

**Claude Code 用量**是另一个独立开关，默认关闭。Claude Code 只在一处报告 5 小时与每周
限额：每次响应后交给状态栏命令的那份 JSON。打开开关后，Dev Island 会成为
`~/.claude/settings.json` 里的状态栏命令。你已有的状态栏会被包装起来：你的命令原样
运行，拿到同一份 JSON，不等待 Dev Island，Dev Island 不在时也照常运行。你原先没有
状态栏时，Dev Island 打印一行限额，Claude Code 会像对任何状态栏那样隐藏一部分自带的
页脚提示。关闭开关即恢复你的命令，Dev Island 不会自行把自己加回去；删除 Dev Island
之前请先关闭开关，因为别的操作都不会移除这项设置。与连接 Hook 时一样，设置文件是整体
重新写出的，排版会被规范化。Dev Island 只在内存中保留两个百分比与各自的重置时间，
以及用来区分新响应与重复上报的会话标识和 API 用时，不读取 Claude Code 的登录凭据，
也不联系 Anthropic。只有 Pro、Max 和 Ultra 订阅才有限额数据，只有终端会话会上报，
数字以 Claude Code 最近一次响应为准。

**Antigravity 用量**是又一个独立开关，对 Antigravity CLI（`agy`）的做法相同：打开期间，
Dev Island 是 `~/.gemini/antigravity-cli/settings.json` 里的状态栏命令；你已有的状态栏会被
包装并照常运行，关闭开关即恢复。删除 Dev Island 之前请先关闭。这项功能依据 Google 公开的
说明实现，还没有用真实会话核对过。

### 安装

#### 官网下载——推荐

访问 **[devisland.app](https://devisland.app)**，下载最新版 DMG，打开后将
**Dev Island.app** 拖入 **Applications（应用程序）** 文件夹。

正式版本同时支持 Apple Silicon 与 Intel。App 和 DMG 均使用 Developer ID
签名，已经通过 Apple 公证并附加离线验证票据。

#### 直接下载

- [下载最新版 DMG](https://github.com/sheepxux/Dev-Island/releases/latest/download/Dev-Island.dmg)
- [查看所有历史版本](https://github.com/sheepxux/Dev-Island/releases)

Homebrew Cask 已在 `dist/homebrew-island/` 中准备完成，但公开 Tap 尚未上线。

#### 从源码构建

需要 Xcode 27，也就是 CI 和发布构建所用的工具链。Xcode 16 已经构建不了：玻璃外观要用 macOS 26 SDK。构建出的应用可在 macOS 14 或更高版本上运行。

```sh
git clone https://github.com/sheepxux/Dev-Island.git
cd Dev-Island
swift test
./scripts/build-app.sh
open "build/Dev Island.app"
```

本地构建使用 ad-hoc 签名，仅供开发调试。GitHub 发布的正式版本会完成
Developer ID 签名和 Apple 公证。

### 首次使用

首次启动进入一页**快速设置**：连接常用工具，也可以直接开始、稍后在设置添加。活动自动
检查，通知和登录启动均为可选设置。**了解灵动岛**演示也是可选项，不计作真实 Agent
连接验证。等待、失败和完成分别使用克制且可区分的状态音，由 Dev Island 自己播放，不依赖
通知横幅，因此开着专注模式时也听得到。每种声音都可以在设置中试听和关闭，在灵动岛面板里
点一下即可全部静音。**安静场景**里有两个开关：一个在锁屏时不出声，另一个让灵动岛不出现在
录屏、屏幕共享和截图里。

界面默认跟随 Mac 的语言。可以在 **设置 → 通用 → 语言** 中单独切换 English / 简体中文，
无需修改系统语言，也无需重启应用。

Dev Island 平时不占用 Dock。只有打开欢迎引导或设置等常规窗口时，
Dock 中才会显示应用图标。

### 隐私设计

- Manus API Key 保存在 macOS 钥匙串中，不会写入明文偏好设置。
- 本地 Agent Hook 只向绑定在 `127.0.0.1` 的本机服务发送会话与审批事件；
  审批界面展示的命令不会离开这台 Mac。
- OpenCode 预览插件只转发 schema 版本、事件类别、会话 ID、cwd 与白名单状态；
  prompt、标题、消息、工具参数、权限 metadata 和原始错误都不会进入该数据包。
- Hermes 内置组件在本机回环发送前去除提示词、历史、命令与原始错误，只发送白名单内的
  身份与生命周期字段；输入无效、超限或处理超时则不发送请求。OpenClaw 在用户明确授予
  厂商对话访问权限后只读取并发送生命周期元数据，但 session key 本身可能含提供方或对话
  标识。在岛内处理它们的审批各有单独的开关，默认关闭：待审批的命令只在这台 Mac 上显示，
  只返回你选择的允许一次或拒绝。
- Dev Island 不包含广告或产品分析 SDK。
- 正式签名版本的自动更新使用经过认证的 Sparkle Feed，不发送系统画像，可在设置中关闭；Feed
  与安装包都必须通过 Ed25519 验签后才会安装。
- **设置 → 隐私与支持 → 诊断摘要 → 复制** 只会复制聚合状态，不包含任务内容、
  路径、URL、会话 ID 或 API Key。
- **设置 → 隐私与支持 → 查看历史** 会打开只保存在本机、可搜索的最近 Agent
  会话快照；历史记录只读，不会进入灵动岛的实时注意力排序。
- **设置 → 隐私与支持 → 清除历史** 会在再次确认后删除持久化任务与进度记录，
  但不会打断或隐藏当前活跃会话。
- Manus 当前使用定时 API 轮询。只有完成签名协议与公钥信任锚的端到端验证后，
  才会启用公网 Webhook 与 Cloudflare Quick Tunnel。现有实现只有在随机、有界的
  loopback challenge 证明本 Dev Island 进程确实拥有监听器后，才允许启动 tunnel
  或注册回调。
- 本地 Agent 可以逐个断开，也可以通过 **设置 → Agent → 连接帮助 → 全部断开…** 一次清理。操作只移除 Dev Island 受管 Hook 条目与归属明确的插件/包文件，保留用户自己的设置
  与 Hook；跨文件失败会安全回滚，也不会覆盖操作期间出现的外部修改。

完整内容见 [隐私说明](PRIVACY.md)、[使用条款](TERMS.md) 与
[数据流清单](docs/DATA_FLOW_INVENTORY.md)。这些本地文件已完成工程事实核对；官网
页面仍需在下一次商业发布前单独同步。

### 项目架构

Dev Island 使用 Swift Package Manager 管理，由轻量 AppKit 外壳协调原生 SwiftUI
界面。

| Target | 职责 |
| --- | --- |
| `IslandApp` | App 生命周期、菜单栏与窗口协调 |
| `IslandAppLib` | 灵动岛、任务面板、欢迎引导、设置、动画与通知 |
| `IslandCore` | 连接器、本地 Hook、持久化、钥匙串和 Manus 同步 |
| `IslandCoreCLI` | 无界面集成测试与连接器诊断 |

开始真实 Claude Code 或 Codex 验收会话前，可运行
`swift run IslandCoreCLI local-live-readiness`。该只读预检会核对已审阅的 CLI 版本、
受管 Hook、Codex 信任和运行中 App 的本机监听器；它不会修复配置或创建会话。

UI 与核心层的公共约定记录在
[`docs/INTERFACE_CONTRACT.md`](docs/INTERFACE_CONTRACT.md)，连接器代码位于
`IslandCore/Sources/IslandCore/Connectors/`。
性能宣传必须遵循 [`docs/PERFORMANCE_QA.md`](docs/PERFORMANCE_QA.md)中的隔离环境与
原始证据要求。
未来商业授权的安全边界记录在
[`docs/COMMERCIAL_LICENSE_SECURITY.md`](docs/COMMERCIAL_LICENSE_SECURITY.md)；
当前仍为默认禁用状态，仓库中没有生产信任公钥。

### 参与贡献

欢迎提交 Bug、聚焦的小型改进，以及新连接器提案。大规模架构调整前请先创建
Issue。任何修改 `TaskStore` 公共接口的 PR，都应同步更新接口约定文档。
安全漏洞请按[安全政策](SECURITY.md)私下报告，不要先创建公开 Issue。

<p align="right"><a href="#dev-island">返回顶部 ↑</a></p>

---

## License / 许可证

Dev Island is released under the [MIT License](LICENSE).<br>
Dev Island 使用 [MIT 许可证](LICENSE)发布。

<div align="center">
  <sub>
    Native SwiftUI · Local-first connectors · Signed and notarized for macOS<br>
    <a href="https://devisland.app">devisland.app</a> ·
    <a href="https://github.com/sheepxux/Dev-Island/issues">Issues</a> ·
    <a href="https://github.com/sheepxux/Dev-Island/releases">Releases</a>
  </sub>
</div>
