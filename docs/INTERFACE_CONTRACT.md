# IslandCore Interface Contract

> 最后更新: 2026-11-21 | 版本: v7.2.52（会话切换器改为 ⌃G；审批快捷键改为 ⌃Y / ⌃N 见 v7.2.51）
> 变更流程: 改 TaskStore 公开 API 前更新此文档,commit 用 `[S][contract]` tag。

---

## 会话切换器改为 ⌃G（v7.2.52）

**对照**

- Vibe Island 1.0.56 的设置 › 快捷键：修饰键默认 ⌃，切换器 ⌃G，反向 ⌃⇧G。Dev Island 此前是 ⌥G / ⌥⇧G / ⌥Esc（v7.2.29）。你在 2026-11-21 说继续，把切换器也改成 Vibe 的。

**规则**

- 按键改为 **⌃G** 前进、**⌃⇧G** 后退、**⌃Esc** 取消；松开 **⌃** 跳到高亮的会话（`SessionSwitcherKey.carbonModifier` / `modifierFlag`）。其余都不变：只有 ⌃G 常驻注册，另两个只在切换器打开时注册；快速按一下（0.15 秒内松开）直接跳到最需要你的会话；只读修饰键状态，不安装按键监听；偏好键 `island.shortcuts.sessionSwitcher` 与默认值不变。
- 和决定快捷键共用 ⌃，但不共用任何键：⌃Y / ⌃N 仍归审批。
- **代价**：开着“随时随地切换会话”时，⌃G 不再传给前台应用。终端、Emacs、Claude Code 和 Codex 命令行里用 ⌃G 的功能会失效；换来的是 ⌥G 重新能输入 ©。设置里的说明写明了这一点（中英文）。
- **和 Vibe 仍不同的**：Vibe 轻按 ⌃G 是打开面板、用 ↑↓ 选、回车跳转；Dev Island 轻按是直接跳到最需要你的会话，按住才打开面板循环。这一点这次没有改。
- 没有改动数据、读取或网络。

**测试**

- `SessionSwitcherTests.testTheKeysAreVibeIslandsControlGAndOnlyThoseTwoMore`：三个组合键与修饰键；松开后跳转所看的修饰键就是按键用的那个；没有一个键和决定快捷键重合。状态机的其余测试不变。

**未做的验证**

- 没有在运行中的 App 里按过 ⌃G（我不向你的应用发按键）。本机同时开着 Vibe Island 时，两个应用都注册 ⌃G，谁收到没有测。v7.2.29 里“后台时能否读到修饰键松开”的未验证项照旧，只是修饰键换成了 ⌃。

---

## 审批快捷键改为 ⌃Y / ⌃N，按钮在屏幕上时才生效（v7.2.51）

**对照**

- Vibe Island 1.0.56 的设置 › 快捷键：修饰键默认 ⌃；批准 ⌃Y、拒绝 ⌃N、始终允许 ⌃A、跳到终端 ⌃T、提交多选 ⌃↵。实测审批卡的两个按钮在悬停时浮出 ⌃N / ⌃Y。你的口径（2026-11-21）：这类地方直接照 Vibe 做。
- Dev Island 此前有两套：面板内 ⌘↩ / ⌘D / ⇧⌘↩ / ⌘R / ⌘O（要先点一下岛，让面板拿到键盘），以及任何 App 里都能按的 ⌃⌥⌘Y / ⌃⌥⌘N（岛收起时也能决定）。

**规则**

- **一套按键**：允许一次、批准计划 ⌃Y；拒绝、驳回计划 ⌃N；始终允许 ⌃A；说明拒绝理由 ⌃R（Vibe 没有这一项，沿用同一个修饰键）；在 Claude 中继续、在 Codex 中查看 ⌃T；问题的下一步、提交 ⌃↩。按钮上印的就是这些键。旧的 ⌘↩、⌘D、⇧⌘↩、⌘R、⌘O 和 ⌃⌥⌘Y / ⌃⌥⌘N 都不再绑定。
- **⌃Y / ⌃N 在任何 App 里都能按，但只在按钮在屏幕上的时候**（`GlobalDecisionShortcut`、`DecisionKeyClaims`、`DecisionKeyClaim`）：
  - ⌃Y 和 ⌃N 在别处是编辑键（终端、Emacs 和每个 macOS 文本框里的粘贴回、下一行），所以平时 Dev Island 根本不注册它们，照常落到前台 App。
  - 拥有面板快捷键的那张卡（队列里最早的一个）在它的“拒绝 / 允许一次”两个按钮显示出来时认领这两个键，按钮不在时交还：面板收起、卡片离开、正在写拒绝理由、卡片刚到还在 0.75 秒的暂扣里、另一张卡上有人在写字、欢迎引导在演示。`GlobalDecisionShortcutService` 只在有卡认领、且“随时随地做决定”开着时，才用 Carbon `RegisterEventHotKey` 注册这两个键（不需要辅助功能授权）。
  - 按下时再核一次（`GlobalDecisionShortcutPolicy.target`）：岛是展开的、没有在演示、认领的请求还在等。不符说明认领已过时，交还按键、什么都不决定；认领的卡还在但不是队首时，这次按键作废、认领保留。符合时，Hook 请求走原来的规则（`GlobalDecisionShortcutPolicy.action`：只决定 `.permission`；请求刚到 0.75 秒内、队首请求自行离开后 2 秒内都不决定），答案回执照旧。
  - **Codex 桌面版的原生审批**现在也有这两个键（此前没有快捷键）：卡片可以作答时（是当前请求、内容已读到、可以提交、拥有面板快捷键）认领，按键交给这张卡自己的按钮去答（`DecisionKeyClaims.presses`），按钮上印出 ⌃N / ⌃Y。
  - 只有真正的岛面板会认领（环境值 `islandDecisionKeysLive`）：预览、快照、沙盒窗口和欢迎引导不会从别的 App 拿走这两个键。
- **其余按键只在面板拿到键盘后生效**（先点一下岛），和以前一样：计划的批准与驳回（⌃Y / ⌃N）、始终允许（⌃A）、说明理由（⌃R）、在 Claude 中继续（⌃T）、问题的下一步与提交（⌃↩）。计划和问题从不在别的 App 里被决定。“随时随地做决定”关掉后，⌃Y / ⌃N 也只在面板拿到键盘后生效。
- **文字编辑框里的键不变**：拒绝理由、自由回答的编辑框里 ⌘↩ 发送或继续，Return 换行。编辑框聚焦时不绑定任何面板快捷键：决定行在写理由时不在屏幕上；自由回答时不绑定 ⌃T（在编辑框里它是交换两个字符，交回 Claude 会丢掉草稿）和 ⌃↩，此时“下一步 / 提交”按钮上印的是 ⌘↩。Codex 原生提问卡仍用 ⌘↩。
- **设置**：“随时随地做决定”的说明改为：岛上显示某个请求的“允许”和“拒绝”按钮时，在任何应用中按 ⌃Y 允许、按 ⌃N 拒绝；其余时间这两个键仍归你正在用的应用；计划审阅和提问在岛上回答。偏好键不变（`island.shortcuts.globalDecisions`，默认开）。
- **比以前少的**：岛收起时不能再用快捷键盲答（此前 ⌃⌥⌘Y/N 可以）。智能抑制没让面板弹开时，请求在它自己的终端里回答，或先打开面板。
- **要知道的风险**：面板自己弹开后，⌃Y / ⌃N 归 Dev Island。此时在别的 App 里把 ⌃Y 当粘贴回、⌃N 当下一行来按，会允许或拒绝这个请求。请求刚到的 0.75 秒内按下的键不算数（来不及看到），之后算数。这和 Vibe Island 的做法一致；不想要可以关掉“随时随地做决定”。
- 没有改动数据、读取或网络。

**测试**

- `GlobalDecisionShortcutPolicyTests`：按键是 ⌃Y / ⌃N；只在有卡认领且开关开着时注册；一次按键只决定队首且按钮在屏幕上的那个请求（认领已交还、请求已走、岛已收起、正在演示时交还按键；认领的不是队首时这次按键作废）；Codex 审批交给它自己的卡（审批已不在等时交还），原生提问、Hermes、OpenClaw 不接；只有认领者能交还（按键从一张卡传给下一张时，旧卡迟到的交还不生效）；原有的到达保护、离开保护、计划与问题不盲答照旧。
- `ActionRequestKeyboardContractTests`（真实窗口里注入按键）：⌃Y 允许、⌃N 拒绝、⌃A 接受建议的规则（没有建议时不绑定）、⌃R 打开理由编辑框、⌃T 交回 Claude、⌃↩ 提交已选的答案；旧的 ⌘↩、⇧⌘↩、⌘D、⌘R、⌥⌘D 都不再决定任何事；写理由时 ⌃Y / ⌃N / ⌃A / ⌃R 都不绑定；自由回答时 ⌃T 和 ⌃↩ 不绑定；拥有快捷键的卡只在两个按钮显示时认领、打开理由编辑框即交还；不拥有快捷键的卡、预览里的卡、计划和问题从不认领；Codex 审批卡认领后，发给它的按键走它自己的按钮，发给别的卡的不算，不能作答的卡不认领也不绑定。

**未做的验证**

- 没有在真机上用真实的审批按过 ⌃Y / ⌃N：这台 Mac 上的 Codex 命令行今天不发起工具调用，拿不到真实请求；我也不向你的终端发按键。注册、认领和交还只在测试里验证过。
- Vibe Island 自己的 ⌃Y / ⌃N 是否也只在面板打开时生效，没有实测（没有反编译）；“按钮在屏幕上才注册”是 Dev Island 自己的做法。本机同时开着 Vibe Island 时，两个应用可能都注册这两个键，谁收到没有测。

---

## 桌面 App 退出后结束它的会话（v7.2.50）

**来由**

- 本机 Vibe Island 1.0.56 实测：会话一结束（进程退出），它立刻从会话数里去掉。Dev Island 里，住在终端里的会话由终端存活检查在一两分钟内结束；住在桌面 App 里的会话没有终端可查，没有结束事件时卡片最长留 24 小时（Codex 记录来的会话运行中 30 分钟、结束后 2 小时）。

**规则**

- `TaskStore` 监听 `NSWorkspace.didTerminateApplicationNotification` 与 `didLaunchApplicationNotification`，只读退出或启动的 App 的 bundle id。某个 App 退出后等 20 秒（`HostAppExitPolicy.gracePeriod`，给自己更新重启的 App 留时间）；期间它重新启动，或到时它已在运行，就什么都不做。只有确实住着会话的 App 才会开始等。
- 到时仍未运行，住在它里面的会话按缺失的结束事件那样结束（`TaskStore.endSessions(hostedBy:)`）：
  - Hook 会话（`HostAppExitPolicy.hookSessions`）：Hook 报告的宿主正是这个 App，并且没有终端设备、不在 tmux 等复用器里。运行中、等待中、已完成的都算。由 `LocalAgentConnector.endSessionWhoseHostQuit` 结束；这期间被任何事件碰过的会话视为还活着，不结束。Claude 桌面版里的 Claude Code 会话属于这一类。
  - Codex 桌面版的会话（`HostAppExitPolicy.codexDesktopSessions`）：会话记录第一条的 `originator` 是 “Codex Desktop”（`CodexSessionObservation.isDesktopApp`），且退出的是 `com.openai.codex`。和 Codex 的结束 Hook 一样记下结束时刻：此前记录里的内容不再显示；App 重新打开、会话继续写出新记录时重新出现。
- 永不结束的：还有请求在等用户的会话（Hook 请求或 Codex 桌面版的原生审批）；有终端设备或在复用器里的会话（仍由终端存活检查负责）；宿主不是退出的那个 App 的会话。
- 历史记录不受影响；没有新增读取或网络。`PRIVACY.md` 写明只记下退出 App 的 bundle id（中英文）。

**测试**

- `HostAppExitPolicyTests`：只有住在退出的 App 里、没有终端设备的会话才算（运行中与已完成都算）；终端里、带终端设备、在 tmux 里、宿主未知或有请求在等的都不算；Codex 桌面版的会话只随 `com.openai.codex` 结束；只有 originator 为 “Codex Desktop” 的会话标为桌面版会话。
- `HostAppExitStoreTests`：App 退出并保持关闭后会话结束；到时已重新运行则保留；重新启动会取消等待；别的 App 和终端会话不受影响，也不会为它们开始等待；有请求在等的会话不结束；Codex 桌面版的会话随 App 退出离开，之前的记录不会把它带回来，App 重开后写出新记录时重新出现。

**未做的验证**

- 没有在真机上退出 Codex 或 Claude 桌面版来验证（不操作你正在用的 App）。Claude 桌面版里的会话是否总是把自己报告为宿主、且没有终端设备，取决于它启动 Hook 时的环境，未在真机上确认。

---

## 有请求在等时面板不收起、智能抑制（v7.2.49）

**对照**

- 本机 Vibe Island 1.0.56 实测：有审批在等时，鼠标离开面板也不收起。设置 › 通用 › 展开里有“智能抑制”（默认开）：Agent 所在的终端标签页在前台时不自动展开。

**规则**

- **有请求在等时面板不收起**（`AttentionFocusPolicy.holdsPanelOpen`，由 `NotchPanelView.onPendingRequestHoldChanged` 单独上报，不与答案回执的保持混在一起）：只要还有待处理的请求，面板不因指针离开而自动收起，不论它是自己弹开的还是用户悬停、点击打开的（此前只有专注模式这样）。Esc 和点面板外照旧收起。最后一个请求处理完时，如果指针已经不在岛上，面板随即按平常的延迟收起；岛自己弹开的面板照旧不自动收起，直到指针进出一次。
- **智能抑制**（`SmartSuppression`，设置 › 通知 › “智能抑制”，偏好 `island.notifications.smartSuppression`，默认开，只在“需要输入时展开”开着时显示）：新请求或失败到达时，如果这个会话所在的 App 正在最前面，岛不自动展开。
  - 会话所在的 App：命令行会话取它经 Hook 报告的终端或编辑器；没有报告终端的会话取 Agent 自己的桌面 App（Codex 为 `com.openai.codex`，Claude Code 为 Claude 桌面版）。没有报告终端的会话不会被猜成某个终端。
  - 前台 App 只读 `NSWorkspace.frontmostApplication` 的 bundle id：不需要授权，不读窗口、标签页或内容。因此只精确到 App：最前面的终端里别的标签页发来的请求同样不弹开。
  - 只跳过“自动展开”这一步。请求照常进入列表；收起的岛照常变橙、显示铃铛和待批准的命令；通知、声音和跟进提醒都不变。v7.2.51 起决定快捷键只在按钮在屏幕上时生效，所以面板没弹开时 ⌃Y / ⌃N 不决定这个请求。
- 没有改动数据、读取或网络。

**测试**

- `NativeQuestionRetentionHostTests`：真实面板里，有问题在等时发出“保持打开”的信号（与答案回执的信号分开），面板不再可见或问题已答时撤回。
- `SmartSuppressionTests`：命令行会话住在它报告的终端里；没有终端的会话住在 Agent 的桌面 App 里；只有会话自己的 App 在最前面才抑制（别的 App 在前、桌面 App 在前而会话在终端、未知前台、开关关闭都不抑制）；没有会话的请求从不被抑制，开关默认开；有请求在等时面板保持打开，没有时照旧。

**未做的验证**

- 真实屏幕上没有验证：需要一次真实的审批请求和指针操作（Codex 命令行当天没有发出工具调用，也没有 Dev Island 的控制权限）。
- 桌面 App 退出后结束它的会话（对照表同一组的第三项）没有包含在这一步里。

---

## 会话卡按 Vibe Island 的三行布局（v7.2.48）

**对照**

- 本机 Vibe Island 1.0.56 实测：会话卡固定三行，第一行粗体“工作区 ⎇ 分支 · 会话标题”，第二行“你：最后一句提示”，第三行实时活动；卡片右侧是 Agent 标签和时间胶囊（“<1m”），有未读完成时换成绿点；悬停时卡片套圆角描边。所有者 2026-11-21：这类地方直接照 Vibe 做。

**规则**

- `TaskCard` 的三行：
  - 第一行（粗体，单行）：“项目 ⎇ 分支 · 标题”。上方已有项目标题时不重复项目名（`TaskCardPresentation.titleParts`）；没有自己标题的会话只显示项目名或短编号。行太窄时分支先让位，它仍在提示和 VoiceOver 里。
  - 第二行：“你：…”，即用户最近一条提示的第一行（`AgentTask.latestPrompt`）。Agent 不报告提示时没有这一行；它与标题相同时不重复显示（`TaskCardPresentation.promptLine`）。
  - 第三行：运行中显示正在进行的步骤（v7.2.42、v7.2.45）；否则显示本轮的阶段文字（“本轮回复已结束”“已中断”等），后面安静地跟着模型与输出速度。
- 右侧，与第一行同高：Agent 名字的标签，加时间胶囊（`PanelClockPresentation.compactElapsed`：“<1m”“5m”“2h”“3d”，量的仍是长标签那段时间）。未读的完成在胶囊的位置显示绿点；指针移上去时换成箭头。Agent 标签是中性的灰色，不用 Vibe 的品牌色（橙色只表示需要你）。
- 悬停：卡片底色提亮并加一圈细描边；因请求而被岛点名的那一行用更明显的描边，两者仍分得开。
- 新数据 `AgentTask.latestPrompt`（只在内存，不参与编码，不进历史、通知、日志、诊断）：
  - Claude Code：`UserPromptSubmit` Hook 的提示第一行，规则与提示标题相同（跳过粘贴块、Agent 自己写的提示、单独的斜杠命令和“继续”）；每条新提示替换上一条，工具事件不改动它；子 Agent 的提示不算。
  - Codex：会话记录里用户消息的第一行，子会话不带；Hook 行领头时由记录补上（`CodexSessionReconciler`）。
  - 最多 80 字符 / 320 UTF-8 字节。`PRIVACY.md` 与数据流清单随之更新。
- 面板仍按项目分组，这一点与 Vibe 的平铺列表不同，留到后续。

**测试**

- `LatestPromptTests`（核心）：每条提示替换上一条、工具事件与结束都保留它、空洞的“继续”不替换；只取用户自己的第一行（子 Agent、非提示事件、Agent 自己写的提示都不算）；不进入编码后的任务数据；Codex 记录提供最新提示且对账后保留。
- `TaskCardPresentationTests`：第一行何时带项目名；第二行的有无与中英文；与标题相同时不重复。
- `PanelClockPresentationTests.testTheTimeCapsuleUsesTheFewestCharacters`：胶囊的四档与时钟回拨；已结束的 Claude Code 回合保持长度，Codex 会话继续计龄。
- `VisualSnapshotTests.testCaptureTaskCardVibeLayout`（仅设置快照目录时运行）：四张卡的中英文快照。

**未做的验证**

- 真实屏幕上没有看到新卡片（没有打开 Dev Island 面板的控制权限）；悬停描边只能在真机上看。

---

## 无刘海屏等待时岛中间显示待批准的命令（v7.2.47）

**对照**

- 本机 Vibe Island 1.0.56 实测（无刘海外接屏）：等待审批时，收起的岛左侧仍是灯光，变橙并带会动的问号，中间是待批准的命令（“Bash: echo h…”），右侧是铃铛和会话数。所有者 2026-11-21：这类还没定的地方直接照 Vibe 做。
- 所有者此前发的照片（有刘海的 Mac）上，等待时左侧是 Agent 的图标与名字；那是刘海屏的样子，保持不变。

**规则**

- `NotchBarView.showsAgentIdentity(state:attentionCount:source:hasNotch:)`：只有在刘海旁，等待时左侧才换成 Agent 图标与名字（取代 v7.2.37 中不分屏幕的写法）。无刘海屏等待时左侧保持橙色灯光与问号。
- 无刘海屏等待时，岛中间显示第一个待处理项的一行（`IslandAttentionItem.compactLine`）：
  - Hook 的权限请求：工具名加命令的第一行（“Bash: npm run build”）；是文件编辑时为工具名加文件名（“Edit: TaskCard.swift”，只有文件名）；Agent 没给出细节时只有工具名。
  - Codex 桌面版的原生审批：命令为 “Bash: 命令”，文件改动为 “Edit: 文件名”。
  - 提问、计划审阅、Hermes 与 OpenClaw 的审批没有这样一行，仍显示“需要你处理”。
  - 岛始终在屏幕上，命令里明显的密钥在这一行里先遮盖（`CommandTextRedaction`）；审批卡本身照旧显示完整命令，供你决定。
- 这一行和运行时的工具调用一样占满中间的固定宽度（最宽 168pt），过长截断。右侧的铃铛与会话数、常亮的橙色边缘光都不变。
- 没有改动数据、读取或网络。

**测试**

- `IslandLiveActivityGeometryTests.testTheAgentStandsInForTheLightOnlyWhileItWaitsBesideANotch`：只有刘海旁才显示 Agent 名字。
- `IslandAttentionCompactLineTests`：命令读作“工具: 第一行”；没有细节时只有工具名；密钥被遮盖；文件编辑只给文件名；Codex 桌面版的审批同样；提问没有这一行。
- `VisualSnapshotTests.testCaptureCompactIslandVibeLayout`（仅设置快照目录时运行）：无刘海屏的等待行是橙色灯光、问号、命令、铃铛；刘海屏仍是 Agent 图标与名字。

**未做的验证**

- 真实屏幕上没有看到：需要一次真实的审批请求，而 2026-11-21 这台 Mac 上的 Codex 命令行没有发出任何工具调用。

---

## 失败只领头一分钟，之后留一个圆点（v7.2.46）

**来由**

- 2026-11-21 真机上看到的问题：一个失败的会话行最长保留 2 小时，这期间它一直排在运行中的会话前面，收起的岛一直是红色的“本轮回复失败”，正在工作的会话完全看不到。完成的结果只领头 15 秒，失败却没有期限。
- 逐项对照表里的两项：完成后岛中间应回到其他运行中的会话；结果要留一个不会自己消失的标记。

**规则**

- `TaskPresentationPolicy`：失败和完成一样只在“新鲜”时领头，失败 60 秒（`recentFailureDuration`），完成仍是 15 秒（`recentResultDuration`）。之后与更早的结果一起排在运行中的会话之下，结果之间按时间新的在前。优先级为：等待 > 新的失败 > 新的完成 > 运行 > 更早的结果（取代 v3.9.0 中 “Failed” 无期限领头的写法）。用户自己的中断照旧立即排到运行之下。
- 没有运行或等待中的会话时，最新的结果仍然停在岛上（失败仍是红色与感叹号），和以前一样。
- 岛、面板标题、会话列表、会话切换器（v7.2.52 起为 ⌃G）和菜单栏标题都用同一个顺序。结果不再领头的那一刻由 `TaskPresentationPolicy.nextLeadExpiry` 给出，岛和菜单栏在那一刻各刷新一次，不轮询。
- 结果让位后不丢：收起的岛在会话数前留一个 7pt 圆点（`BarResultDot`），失败是红色，否则未读的完成是绿色（红色优先）。岛本身正处在这个结果的状态时不显示（灯光已经在说），有请求在等时让给铃铛。VoiceOver 读出“有会话失败”或“未读”。圆点计入右侧宽度（`IslandBarMetrics.trailingWidth(total:showsBell:showsResultDot:)`）。
- 圆点什么时候在（`CompletionReadMarks`，只在内存）：会话实时转为失败（不是用户中断）或完成时记下；从 Dev Island 打开这个会话（点卡片、⌥G 切换器、历史记录），或它开始下一轮时清除。Dev Island 启动时或第一次看到时已经失败、完成的会话不算。会话卡上的绿色未读点规则不变。
- 没有改动数据、读取或网络。

**测试**

- `TaskRestPresentationTests.testAFailureLeadsForAMinuteThenMakesWayForLiveWork`：新的失败领头；过了一分钟运行中的会话领头，直到失败行被清理；没有运行中的会话时失败仍停在岛上；`BarState` 随之为运行。
- `testAFailureStillOutranksAFinishWhileBothAreFresh`：都新鲜时失败在完成之前，等待仍在最前；都过期后按时间新的在前。
- `testViewsRefreshWhenAResultStopsLeading`：刷新时刻取最近的那一个（完成 15 秒、失败 60 秒），用户中断不算，菜单栏标题用同一个时刻。
- `testALiveFailureIsUnseenUntilItsSessionIsOpenedOrMovesOn`、`testARedDotOutranksAGreenOneAndAFinishReplacesAFailure`：圆点的记下与清除，红色优先，失败后重新完成只留绿色。
- `testTheDotShowsOnlyForAResultThatNoLongerLeads`：岛处在同一状态或有请求在等时不显示；圆点的宽度；圆点与铃铛不同时出现。
- `VisualSnapshotTests.testCaptureCompactIslandVibeLayout`（仅设置快照目录时运行）新增两行：失败让位后的运行中加红点，未读完成的绿点。

**未做的验证**

- 真实屏幕（截屏，一次真实的 Codex 会话，同一批会话此前一直显示红色的“本轮回复失败”）：重启后岛停在最新的结果上（绿色）；Codex 会话工作期间岛一直显示蓝色灯光与“工作中”，结束后回到绿色的“完成”。
- 红色与绿色圆点只在截图测试里看过：这次真机运行里没有发生实时的失败，结束时岛本身就在完成状态，按规则不显示圆点。

---

## Codex 的实时工具行（v7.2.45）

**来由**

- 逐项对照表（`docs/vibe-island-parity-20261121.md`）里每天价值最高的缺口：实时工具行（v7.2.42）只有 Claude Code 有，所有者主要用的 Codex 只显示“工作中”。Codex 不经 Hook 报告工具调用，而 Dev Island 已经在有界地读取 Codex 自己写的会话记录。
- 本机 Vibe Island 1.0.56 对 Codex 也在岛中间和卡片第三行显示正在调用的命令。

**规则**

- `CodexSessionLogParser` 在一轮运行期间保留这一轮当前的步骤（`AgentTask.currentActivity`，由 `CodexToolActivity` 从记录得出）：
  - 命令行版发出 shell 调用时（`response_item` 的 `function_call`，名为 `exec_command`，无命名空间或为 `functions`）：`Bash` 加命令的第一行，进行中；同一 `call_id` 的结果到达后变为已完成。结果只读 Codex 写在 “Output:” 之前的简短抬头（`CodexToolActivity.outcome`，最多 16 行），命令自己打印的内容一概不读：抬头为 “aborted by user” 时显示“已中断”；抬头里出现拒绝时这个调用从未运行，步骤丢弃。拒绝的写法按 Codex 实际的记录识别：旧客户端的 “Permission request denied by user”；当前客户端把岛上的拒绝写成它自己启动调用失败的那一行（`exec_command failed for …: CreateProcess { message: "Rejected(\"Denied in Dev Island.\")" }`），单独出现，或作为失败脚本的错误（“Script failed … Output: Script error: …”，只有抬头是 “Script failed” 时才看 “Output:” 之后的前三行）；以及 “rejected by user”“declined by user”。结果可以是字符串，也可以是一组文本片段，最多看 4 KiB。`apply_patch`：`Edit` 加补丁里第一个文件名，多个文件时为“N 个文件”，单个文件时为“+增 −删”行数。
  - 桌面版在每一步完成后记录（`event_msg` 的 `item_completed`）：`CommandExecution` 按 Codex 自己的分类（`parsed_cmd`）显示 `Read` 文件名、`Search` 搜索词、`List` 文件夹名，其余或混合类型显示 `Bash` 加命令（登录 shell 的 `-lc` 脚本即命令），失败时结果为“失败”，状态为 declined、rejected 或 denied 时步骤丢弃；`McpToolCall` 显示“服务器: 工具”，不读参数和结果；`FileChange` 显示 `Edit` 加文件名与行数；`WebSearch` 显示搜索词。搜索词与命令一样先遮盖密钥。代码模式的 `exec` 单元不读取。
  - 只认当前运行中的这一轮（带 `turn_id` 的记录必须与当前轮次一致）；一轮结束、失败、被中断、换轮或跳读记录时丢弃；没有运行中的轮次时不产生步骤，单独一条调用也不会让会话变成运行中。步骤本身算作一次活动，刷新会话的更新时间。
  - 命令的第一行在保留前由 `CommandTextRedaction` 遮盖明显的密钥，最多处理 2 KiB：
    - 环境变量式赋值，名称里有一整段是凭据词（`GITHUB_TOKEN=•••`、`PGPASSWORD=•••`；`GIT_AUTHOR_NAME=`、`MAX_TOKENS=` 不算），以及表单或查询串里的赋值（`password=•••`、`?access_token=•••`）；
    - 名称是凭据的参数的值（`--token •••`、`--password=•••`、`--admin-password •••`、`--passphrase •••`）；`--no-password`、`--with-token` 这类开关不算，后面跟的是另一个参数或重定向时也不算；
    - 带引号的同类键的值，引号可以是普通的或带反斜杠转义的（`{"password":"•••"}`、`{'Authorization': '•••'}`）；
    - `Authorization` 与 API key 请求头；URL 中的密码（含没有用户名的 `redis://:•••@host`）；
    - `curl -u 用户:•••`、`mysql -p•••`、`sshpass -p •••`，只在各自那一条命令内，不跨 `|`、`&&`、`;`；
    - 常见令牌格式（`sk-`、`ghp_`、`github_pat_`、`xoxb-`、`AKIA`、`glpat-`、`AIza`）以及 40 个字符以上的字母数字混合串。
    - 替换保留原来的引号，遮盖后的一行仍然读得出是命令。写在说明文字里的参数名（`-m "Add --token flag"`）后面的词也会被遮盖，宁可多遮一个词。
    - Claude Code 的 `Bash` 在没有说明文字、退回显示命令时同样遮盖。
  - 文件与文件夹只保留路径的最后一段；命令按原样保留第一行（可能含有路径）；不保留命令输出、文件内容、diff、MCP 参数与结果、推理、会话的工作目录或读取、编辑的文件所在的文件夹。长度沿用 `AgentToolActivity` 的上限（工具 64、对象 96、结果 48 字符）。
  - 在岛上回答 Codex 的审批：允许时，这个调用（会话记录里进行中的那一步）在运行期间继续显示在决定后的会话行上（`restoreSessionAfterDecision`），否则这个比记录更新的决定会让岛在命令运行期间只显示“工作中”；拒绝时不显示。这只是记录里那一步的副本：记录不再显示这同一个进行中的调用时（它结束了、被别的步骤取代、观察被丢弃，或关闭了任务活动监测），副本随即去掉（`dropUnbackedCodexSteps`），不会比它来自的读取活得更久。
- 显示与 Claude Code 相同：岛中间（无刘海屏，最宽 168pt）和运行中卡片的第三行。结果片段 “failed” 按界面语言显示（“失败”）。`IslandLiveTint` 把 `Search`、`List` 归为读取类波形。
- 新开关 设置 › Codex › “工具活动”（`TaskStore.codexToolActivityEnabled`，偏好 `island.codex.toolActivity`，默认开）：关闭时立即从岛和卡片上去掉步骤（`clearCodexToolActivity`，包括审批决定后保留的那一步），读取器在下一轮读取起不再保留步骤；关闭前已读出、尚未发布的一轮结果在发布时去掉步骤；重新开启只显示之后的新步骤。开关只唤醒现有的读取流程，不增加读取目录或定时器。
- 步骤只在内存中：`currentActivity` 不参与编码，历史行（`CodexPersistedRow`）不含它，不进入通知、日志、诊断或支持导出。`PRIVACY.md` 的 Codex 监测段落随之更新（中英文）。安全门禁对被动监测“不授权、不联网、不记日志”的检查扩展到 `CodexToolActivity.swift` 与 `CommandTextRedaction.swift`。
- 已知限制：桌面版只在一步完成后才记录，所以长命令运行期间岛上显示的是上一步，直到它完成；代码模式单元本身不读。

**测试**

- `CodexToolActivityTests`：shell 调用的第一行；其他命名空间不能冒充；超长调用跳过；补丁只取文件名并计行；结果只读抬头，命令打印的内容不能让它显得被中断或被拒绝；被拒绝的调用不再是步骤（用 Codex 实际写出的拒绝文字：单独一行、带用户理由、失败脚本的错误、文本片段列表四种形式）；`parsed_cmd` 的读取、搜索、列目录、混合与失败；这些标签里不出现工作目录；MCP 不带参数；文件改动；其他类型不是步骤；搜索词与命令里的密钥被遮盖。
- `CommandTextRedactionTests`：各种凭据形态被遮盖（含带前缀的参数、带引号与转义引号的键、字典形式的请求头、表单与查询串赋值、无用户名的 URL 密码、`curl -u`、`mysql -p`、`sshpass -p`），替换后引号完好；普通命令原样保留（含 `--passWithNoTests`、`--max-tokens` 的两种写法、`--no-password`、`--ask-become-pass`、`--with-token <`、`--author=`、`GIT_AUTHOR_NAME=`、`MAX_TOKENS=`、`git push -u`、`ssh -p 22`、`mkdir -p`、不带密码的 `mysql -p`，以及 `curl … | sh && docker run -u 1000:1000`、`mysqldump … && ssh -p2222` 这类跨命令的情况）；只扫描有界前缀；Claude 的命令退回同样遮盖且说明文字优先。
- `CodexSessionToolActivityParserTests`：从调用到下一步；随轮次结束、中断、失败而丢弃；没有结束记录就换轮时丢弃，旧调用的迟到结果也不算；被拒绝的调用与桌面版 declined 的步骤丢弃；其他轮次的调用不算；运行前不产生步骤；关闭时不保留、关闭立即清除、重开只显示新步骤；遮盖后的命令进入观察；步骤不会被编码进历史。
- `CodexToolActivityStoreTests`：经真实监控与 store，步骤到达会话行；关闭立即去掉，之后的读取不再保留，重开显示新步骤；关闭前读出的一轮不能把步骤带回来；在岛上允许时调用继续显示、拒绝时不显示（先送入 Hook 自己的等待事件，使决定恢复的那一行开始时没有步骤，和实际一样；去掉这段复制逻辑测试会失败），关闭开关也去掉决定后保留的那一步；调用结束或关闭任务活动监测后，决定后保留的副本不再显示。
- `ToolActivityPresentationTests`（“failed” 的中英文）、`IslandLiveActivityPresentationTests`（`Search`、`List` 的波形）；`VisualSnapshotTests.testCaptureCodexLiveSteps`（仅设置快照目录时运行）：Codex 各类步骤在卡片上的样子，中英文各一张。

**未做的验证**

- 真实屏幕上没有看到 Codex 的步骤：2026-11-21 三次用 Codex 命令行（0.153.4）跑测试，模型都没有发出任何工具调用；同时一个更早失败的测试会话一直占着收起的岛（失败排在运行之前，最长保留 2 小时）。
- 代替的验证：用最终代码把这台 Mac 上最近 40 个真实会话记录过了一遍，只统计总数、不输出任何命令或文件名：32 个会话产生 2,779 个步骤（Bash 1,729、MCP 520、Read 219、Search 144、List 112、Edit 55），其中 126 个标为失败、3 个已中断、3 个因被拒绝而丢弃、8 个被遮盖；没有超过 96 字符的对象，文件、文件夹、编辑标签里没有路径。
- Codex 实际写出的拒绝文字取自仓库里已审阅的岛内拒绝证据（`scripts/qa/package-codex-live-decision-evidence.rb`），没有在这次改动后再做一次真实的岛内拒绝。

---

## 运行是蓝色，橙色只留给需要你（v7.2.44）

**来由**

- 所有者 2026-11-21 的要求：运行中最好是蓝色，等待或需要用户答复才是橙色。此前运行没有色相（白色灯光、灰色徽标），但灯光按工具类别换色，思考是暖棕、改文件是琥珀，看上去和等待的橙色很近。
- 本机 Vibe Island 1.0.56 的运行灯光也是冷色（Agent 的蓝紫）。

**规则**

- 岛上的运行色 `IslandTone.running` = `SystemHue.blueDarkAccessible`（`#409CFF`，黑底约 7.4:1，卡片底约 6:1），`Palette.stateRunning`、`TaskStatus.running.color`、`BarState.running.color` 都是它。随之变蓝的地方：
  - 收起的岛的灯光（`BarState.running.spriteRamp`：深蓝阴影 `#0A1A33`、中间 `#409CFF`、高光 `#9ACBFF`，高光的饱和度与等待的橙色高光相当，最亮时仍看得出是蓝色）；
  - 会话开始时的边缘闪光（`IslandEdgeGlow`）；
  - 会话卡角上的状态徽标（`AgentStatusTile`，蓝底黑字形，约 7.4:1），嵌套行的状态符号（`TaskStatusGlyph`）；
  - 面板标题的状态符号和计数；
  - Codex 清单里正在做的一步；
  - 历史窗口里正在运行的会话：此前不论运行还是等待都是品牌的荧光绿圆点，现在圆点用状态的窗口色，运行蓝、等待橙（`HistoryStatusLabel`）。
- 蓝色只表示会话在工作。面板标题里传输重连中的连接标记不是会话在工作，保持原来的白色（`Palette.textPrimary`，样子不变）。
- 运行的灯光不再按工具换色：读、改、跑命令、思考都是同一种蓝。`IslandLiveTint` 只决定波形（思考与工具调用走法不同），不决定颜色；同一波形的两个工具之间切换不再重建灯光。
- 橙色只表示“需要你”：等待、审批、提问，以及等待的铃铛和常亮橙光，都不变。用户自己按 Esc 中断的回合不需要用户做什么，会话卡上的“已中断”改为 `textSecondary` 灰色，不再是橙色（替代 v7.2.40 中“阶段文字为橙色”一条）；中性的停止徽标不变。
- 窗口（History）里运行中的状态符号与圆点同样是蓝色：`Palette.Window.Tones.running`，浅色 `#0066CC`、浅色加强对比 `#0040DD`、深色 `#409CFF`、深色加强对比 `#70B8FF`，四种外观下在窗口底和分组底上都至少 4.5:1。
- 设置里不是会话在工作的检查与服务（检查中、重试、正在监听）不用运行蓝，改用新的 `Palette.Window.stateNeutral`（数值仍是 `textSecondary`，样子不变）。安全门禁对“重试”色的钉改为 `Palette.Window.stateNeutral`。
- 没有改动数据、读取或网络。

**测试**

- `IslandPaletteTests.testRunningIsBlueAndOnlyWaitingIsOrange`：运行是蓝色（色相 200–230°），等待是橙色（25–45°），其他状态的色相离等待的橙色至少 25°；`Palette`、`TaskStatus`、`BarState` 的运行色一致。
- `IslandPaletteTests.testTheLiveLightTakesTheStateHue`：运行的灯光不论思考还是哪类工具都是同一条蓝色色阶，等待的灯光同样不随工具变；运行、等待、完成、失败的中间色就是各自的状态色（空闲是灰色色阶）；五个状态的色阶各不相同。
- `IslandPaletteTests.testTheLightIsRebuiltOnlyWhenItsStateOrWaveChanges`：只有状态或波形（思考与工具调用）变化时才重建并交叉淡入，两个工具之间切换不重建。
- `IslandPaletteTests.testStateMarksReadOnThePanelAndOnCards`：运行蓝在黑底至少 7:1、卡片底至少 4.5:1。
- `WindowPaletteTests`：窗口运行蓝在四种外观下可读，加强对比下更强。
- `PixelSpriteWaveTests`：各类工具走同一种波形（只检查波形）。

**未做的验证**

- 真实屏幕（截屏，一次真实的 Codex 会话）：会话开始时岛边闪一次蓝光，工作期间（“工作中”）灯光一直是蓝色，完成仍是绿色。
- 会话卡的蓝色徽标、面板标题和历史窗口的蓝色圆点只在截图测试里看过，真实屏幕上未看到（没有打开面板和历史窗口的控制权限）。

---

## 审批按钮的快捷键提示（v7.2.43）

**对照**

- 本机 Vibe Island 1.0.56 实测：审批卡两个等宽按钮“拒绝 / 允许一次”，悬停时按钮右端淡入快捷键。

**规则**

- 拥有快捷键的请求卡（最早的一个）上，横跨整行的“拒绝 / 允许一次”按钮把标题保持居中，快捷键（v7.2.51 起为 `⌃N` / `⌃Y`）放在按钮右端；平时以 45% 的透明度显示，仍能被发现，指针移上去时淡入到完整（`ActionDecisionLabel`，跟随按钮自己的悬停状态，Reduce Motion 下不做过渡）。不横跨整行的按钮保持快捷键紧跟标题，同样平时淡、悬停时完整。
- 快捷键本身、哪个请求拥有快捷键都不变。

**测试**

- `AttentionFocusTests.testADecisionKeyRestsFaintAndComesUpUnderThePointer`：平时淡但可见，悬停时完整。
- `VisualSnapshotTests.testCaptureDecisionShortcutHints`（仅设置快照目录时运行）：平时与悬停两种样子。

**未做的验证**

- 真实屏幕上的悬停过渡未看到（还没有 Dev Island 的屏幕控制权限）。

---

## 会话卡与岛中间的实时工具行（v7.2.42）

**对照**

- 本机 Vibe Island 1.0.56 实测：会话卡第三行是实时工具活动，工具名蓝色等宽、参数灰色；无刘海屏上收起的岛中间显示正在调用的工具（“Bash: cd "/V…”、“mcp__compute…”），过长截断，岛的宽度不随文字变。

**规则**

- **会话卡第三行**：会话运行中且代理报告了正在调用的工具（`AgentTask.currentActivity`，来自本地钩子）时，标题与元信息下面多一行：工具名（`Palette.islandToolName`，系统蓝的无障碍深色变体 0x409CFF，在纯黑上约 7:1）、作用对象（灰色，过长时中间截断，路径两端都保留）都用等宽字体，结果（如“741 行”）更淡。会话不在运行时不显示。VoiceOver 的卡片摘要里加入这一行。
- **岛中间**（只在无刘海屏）：会话运行且有工具调用时显示调用本身（`IslandLiveActivityPresentation.centerLine`，工具加对象，不带结果），否则照旧显示阶段或状态词；有请求在等时不显示工具。
- **岛的宽度**：中间最宽 168pt（`IslandBarMetrics.maxCenterWidth`），更长的截断。显示工具调用时始终占满这 168pt，岛在会话工作期间保持一个宽度，不随每次调用变宽变窄。
- **结果用界面语言**：Claude Code 解析器写下的固定英文结果（“741 lines”“3 matches”“2 files”“interrupted”）在卡片、VoiceOver 与岛的无障碍标签里按界面语言显示（`ToolActivityPresentation`，中文为“741 行”“3 处匹配”“2 个文件”“已中断”），其他结果（如“+3 −1”）原样显示。
- **被拒绝的调用不再显示为进行中**（`TaskStore`，IslandCore）：用户拒绝权限请求（含附理由）或驳回计划后，会话恢复为运行时清除 `currentActivity`，因为代理不会为被拒绝的调用发事件，否则卡片和岛中间会一直显示刚被拒绝的命令；允许时保留，因为这个调用随后就会运行。
- 只用已有的工具活动数据，不新增读取；除上面这一条外只在 App 展示层。

**测试**

- `DenialReasonStoreTests`：拒绝、附理由拒绝后被拒绝的调用不再是进行中的调用，允许后保留；只有拒绝与驳回计划算“拒绝”。
- `ToolActivityPresentationTests`：固定结果按中英文显示（含单数），其他结果原样，摘要带翻译后的结果。
- `IslandLiveActivityPresentationTests`：运行中有工具调用时中间是调用本身；没有调用时是状态；有请求在等时不是工具；完成后不再是工具。
- `IslandLiveActivityGeometryTests`：长文字截断在最宽处；工具调用固定占满最宽处；短状态按自身宽度；岛仍小于面板。
- `VisualSnapshotTests.testCaptureTaskCardLiveLine` 与 `testCaptureCompactIslandVibeLayout`（仅设置快照目录时运行）：带实时工具行的会话卡（中英文），收起的岛中间的工具调用。

**未做的验证**

- 真实屏幕上的实时工具行与岛中间文字未看到（没有 Dev Island 的屏幕控制授权）。

---

## 审批专注模式（v7.2.41）

**对照**

- 本机 Vibe Island 1.0.56 实测：审批一到，面板自己弹开并进入专注模式，只显示正在等的那个请求，下面一行“显示全部 N 个会话”，悬停时提亮；答完一个，下一个排队的请求接着进入专注；有审批在等时，鼠标离开面板也不收起。

**规则**

- **何时专注**（`IslandCoordinator.focusesAttention`，由 `expandForAttention` 设置）：
  - 只在面板因为等待用户的请求而自己打开、且打开前岛是收起的时候：钩子审批与提问、Codex 原生提问与审批、OpenClaw 提问与审批、Hermes 审批、会话转为等待（`IslandAutomaticExpansionPolicy.focusesAttention`）。会话失败时自动打开的是完整列表并高亮该会话，不专注。
  - 专注时，这次专注为之打开的每个会话（`attentionFocusSessions`，包括打开前后陆续触发的）若没有请求卡（只是转为等待），它们的会话行都留在专注里，不随高亮移动而被收起。
  - 面板已经开着时来了新请求：若正显示专注（或正在等第一张请求卡），继续专注；若用户在看完整列表，保持原样。另一个会话的“转为等待”先于它的请求到达时，不会结束正在显示的专注。
  - 专注的结束（`noteAttentionFocus`）：显示过的专注不再显示时（请求都答完、点了“显示全部”）立即结束；打开后还没显示过的专注，等它的第一张请求卡最多 1 秒（钩子的“转为等待”先于请求入库到达），到时仍没有就结束。结束后之后的请求不会把用户正在看的列表收起。
  - 任何其他打开方式（悬停、点击、通知点击、快捷键、切换器、显式定位）与每次收起都结束专注。欢迎教程期间不专注。
- **一次形变到位**：从收起状态的专注打开，先让隐藏的面板按专注的样子排版并量出高度，约一帧（1/30 秒）后再展开，岛的轮廓一次弹到专注高度，不会先冲向完整列表的高度再缩回；钩子的请求卡若还没入库，隐藏的面板最多再等 0.25 秒（按单调时钟，从第一次触发算起，之后的触发不会顺延），卡到了就立刻展开，过时也照常展开（之后由 1 秒的宽限接住）。这段时间内收起或其他打开会取消它；每次排定的计时都有自己的代号，已触发但排在后面的旧工作不会生效。这两个计时器在菜单跟踪鼠标时也照常触发（common 模式），打开菜单栏菜单不会拖住它们。
- **专注时显示什么**（`AttentionFocusPolicy`）：队列里最早的一个请求卡（面板的快捷键作用于它）；若系统级决定快捷键（v7.2.51 起为 ⌃Y / ⌃N）会作用于另一个钩子请求，那张卡也显示，快捷键从不决定用户看不到的请求；正在写拒绝理由或自由回答的卡也一直显示，草稿不会被藏起来而让显示中的卡的快捷键莫名暂停。回执区照常显示。其他请求、等待中的会话、回退的问题与所有会话行收起，换成一行“显示全部 N 个会话”（N 为会话总数；只有一个会话时为“显示全部会话”），悬停提亮，点一下展开全部。没有被收起的内容时不显示这一行。
- **自动推进**：答完一个请求，队列里的下一个自动成为专注的请求；没有请求在等时专注结束，列表恢复全部。
- **不自动收起**：专注期间面板不因指针离开而收起（加入 `suppressesAutomaticCollapse`）；Esc、点击面板外与点岛照常收起。
- 只改 App 展示层与面板打开的方式；请求、回答、快捷键、超时与转发都不变。

**测试**

- `AttentionFocusTests`：从收起的岛自动打开时专注，不发布显式导航、不预置自动收起；隐藏的面板先按专注排版、一帧后才展开，这一帧内收起会取消；用户已打开的面板来新请求不专注；正显示专注的面板对下一个请求保持专注；显示过的专注不再显示就立即结束，之后的请求不再专注；还没显示过的专注等请求卡一会儿，卡在时限内到达就继续，过时就结束；另一个会话的“转为等待”不会结束正在显示的专注；专注为之打开的每个会话都记住，打开前的多次触发并入同一个专注；隐藏的面板为迟到的卡短暂等待，卡到即开，过时照开；有草稿的卡不被隐藏；收起状态下的报告只记录；其他每种打开方式与收起都结束专注；没有会话身份的打开也专注；只有转为等待会专注，失败不会；专注在有请求且未点“显示全部”时成立；专注同时显示快捷键会决定的请求；“显示全部”行的计数（打开所为的会话行不算在内）与中英文文字。
- `VisualSnapshotTests.testCaptureApprovalFocus`（仅设置快照目录时运行）：同一个两请求队列的专注与全部两种样子，中英文。
- 改动经过三个角度的独立审查（状态、视图、回归），8 条发现逐条复核后修正：失败与无请求的等待会专注、专注结束后标记残留、专注打开先冲向完整高度、系统快捷键可能决定被隐藏的请求。第二轮复核确认这 4 个问题已修，又找出 4 个由修正引入的问题（另一个会话的“转为等待”结束了正在显示的专注、请求晚于打开到达时丢失专注、答完高亮会话的卡后专注提前结束、计时器在菜单打开时不触发），也已修正。第三轮确认这 8 个问题中的 6 个已修，余下两点（专注所为的等待会话行随高亮移走；卡迟到时仍先展开到完整高度）连同新发现的两点（草稿所在的卡被隐藏而暂停快捷键；已触发的旧计时工作可能生效）已修正。第四轮确认这 4 点中的 3 点已修；卡迟到超过 0.25 秒的情况作为已知限制保留；新发现的“等卡时限用了墙上时钟、并随后续触发顺延”已改为单调时钟并保留第一次触发的时限。

**已知限制**

- 钩子请求卡入库晚于“转为等待”超过 0.25 秒时（例如磁盘写入慢），岛会先展开到完整列表，卡到后再收缩成专注的样子。再多等会让没有请求卡的等待会话也晚开，所以按此取舍。

**未做的验证**

- 真实屏幕上的弹开、专注、显示全部与自动推进未看到（没有 Dev Island 的屏幕控制授权）；Vibe 的“悬停按钮浮出快捷键”还没做。

---

## 完成的未读点与用户中断（v7.2.40）

**对照**

- 本机 Vibe Island 1.0.56 实测：会话完成后，会话卡右侧出现一个绿色未读点，下一轮开始时消失；完成和被打断的卡片挪到列表下面；按 Esc 打断时，精灵是绿色加闪烁竖条，卡片上是橙色的"已中断"，不当作失败。

**规则**

- **用户中断不是失败**（`AgentTask.isUserInterruption` / `presentedStatus`，只在 App 展示层）：Codex 记录为失败且阶段是中断（`turn_aborted`），Kimi Code 与 Hermes 记录为完成且阶段是 "Interrupted"。
  - 岛上按完成显示：计数归入完成，不计失败；岛的状态是完成（绿色灯光与光标），不出现红色感叹号或红色边缘闪光；真正的失败在旁边时仍由失败领头。
  - 排序：不当作新结果，立即排到运行中的会话下面（普通完成仍在 15 秒内领先）。
  - 会话卡：状态徽标是中性的停止符号（`stop.fill`），不是红叉；阶段文字（"已中断"）为 `textSecondary` 灰色（v7.2.44 起；最初为橙色）。
  - 菜单栏菜单的标题同样按完成计数（“1 个会话已完成”，不是“需要查看”）。
  - 通知与提示音已不把中断当失败，不变。
- **未读点**（`CompletionReadMarks`，只在内存）：
  - 会话由运行、等待或失败实时转为完成（不是用户中断）时记为未读；Dev Island 启动时或第一次看到时已经完成的会话不算。
  - 从 Dev Island 打开该会话（点卡片、⌃G 切换器跳转、历史记录）后清除；会话开始下一轮（状态离开完成）时清除；同一会话被重新第一次看到时清除旧标记。
  - 会话卡右侧画一个 7pt 绿色圆点，位置与悬停时出现的箭头相同，悬停时让给箭头；VoiceOver 读出"未读"。
  - 状态转换来自 `TaskStore.onTaskTransition`，由 `TaskNotifier` 转交，不增加新的读取或网络。

**测试**

- `TaskRestPresentationTests`：中断与真正失败的区分；中断在计数、岛状态、边缘闪光中按完成；真正失败仍领头；菜单栏标题按完成计数；中断立即排到运行之下；完成后未读、打开后已读；下一轮清除、再次完成重新未读；旧完成、中断、失败、等待都不是未读；重新第一次看到时清除旧标记。
- `VisualSnapshotTests.testCaptureTaskCardRestStates`（仅设置快照目录时运行）：未读、已读、用户中断、真正失败四张卡，中英文各一张。

**未做的验证**

- 真实屏幕上的未读点与中断卡片未看到（没有 Dev Island 的屏幕控制授权）。

---

## 紧凑岛的状态字形与铃铛（v7.2.39）

**对照**

- 在本机 Vibe Island 1.0.56 上用真实 Codex 会话触发：等待审批时精灵变橙，旁边多一个会动的像素问号，右侧数字前多一个橙色铃铛；会话结束等你输入时，绿色精灵旁有一个像终端光标一样闪的竖条。失败的样子没有触发出来。

**规则**

- **状态字形**（`IslandStateGlyph`，3 × 5 像素，与灯光同高、同为状态色，`IslandBarMetrics.glyphSpacing` 4pt 间距）：灯光旁只在三种状态下出现。
  - 等待：问号，每 1.2 秒上跳一个像素再落回；
  - 完成：光标竖条，每 1.06 秒亮半拍、灭半拍；
  - 失败：感叹号，每 1.6 秒暗一下再亮回。
  - 运行与空闲没有字形，运行只由灯光表达。Agent 名字代替灯光时（等待且知道是哪个 Agent），字形也一起不显示。
- **铃铛**（`BarAttentionBell`，16pt 深色圆底、橙色 `bell.fill`）：岛处于等待状态（有请求等待用户）时，放在右侧会话数前，间距 4pt；没有会话数时不显示。
- **动效**：都在合成器上跑（一个离散关键帧动画），岛本身不重绘；离散模式下关键时间比值多一个、从 0 到 1；跟墙上时钟对齐相位，中途出现或重建的字形与其他字形同拍；布局刷新不重启循环。完成与失败的循环只跑约 30 秒（整数个周期）后停在亮着的样子，和灯光一样静止，安静的岛不占合成器；等待一直循环。帧率提示 8–15 帧。Reduce Motion 下或岛在变形时字形静止并亮着。
- **宽度**：`IslandBarMetrics.leadingWidth` 计入字形宽，`trailingWidth(total:showsBell:)` 计入铃铛与间距，岛的轮廓与点击区先于 SwiftUI 布局就知道。
- VoiceOver 不读字形与铃铛，读出的内容不变。

**测试**

- `IslandStateGlyphMotionTests`：把字形放进离屏窗口，停住图层时钟逐相位读取呈现层：光标亮半拍灭半拍并循环；问号上跳一个像素再落回；感叹号变暗再亮回；布局刷新不重启循环；相位跟墙上时钟；静止时没有循环且亮着；完成与失败循环结束后亮着停住；关键时间比值多一个；像素数与网格一致。设置快照目录时输出每种字形一周期 8 帧的帧条（`65-state-glyph-frames.png`）。
- `IslandLiveActivityGeometryTests`：各状态对应的字形与宽度；铃铛只在等待时出现，并计入右侧宽度。
- `VisualSnapshotTests.testCaptureCompactIslandVibeLayout`：增加不知道 Agent 的等待（灯光 + 问号 + 铃铛）与完成后静止两种。

**未做的验证**

- 真实屏幕上的字形、铃铛与帧开销未验证（没有 Dev Island 的屏幕控制授权）；帧条是用呈现层逐相位画出的，不是屏幕录像。

---

## 紧凑岛改用 SF Mono 等宽粗体（v7.2.38）

- 在本机安装的 Vibe Island 1.0.56 上实测：它的紧凑岛中间文字与会话数用的是 SF Mono 粗体（数字 1 带 SF Mono 的横底座），不是圆体。
- `Typo.compactCount` 与 `compactLabel` 改为 SF Mono 13 bold，测量用的 AppKit 字体同步为 `NSFont.monospacedSystemFont`；中文回落到系统中文字体。布局、宽度规则与边缘光不变。

---

## 紧凑岛按 Vibe Island 的布局（v7.2.37）

**对照**

- 用户提供的 Vibe Island 照片：平时左侧只有灯光动画、右侧是会话总数；等待回复时左侧是 Agent 图标与名字，岛的边缘有一圈等待色的光。用户要求只照搬布局，不照搬样式。

**规则**

- **去掉 logo 与长文字**：紧凑岛不再显示 Agent logo、实时工具行或刘海屏下方的两行状态条；岛始终是一条，高度等于岛条。
- **左侧**：会话运行、完成或失败时是灯光动画（`IslandLiveMark`，按状态着色，运行不论工具都是蓝色；v7.2.44 起，最初按工作类型或状态着色）；只有在有请求等待用户（等待状态或有待处理项）且知道是哪个 Agent 时，换成 Agent 图标（白色 App 图标样式）与名字（`NotchBarView.showsAgentIdentity`）。
- **右侧**：会话总数（`TaskStatusSummary.total`），为 0 时不显示。
- **中间（仅无刘海屏）**：照 Vibe Island 在无刘海屏上的样子，岛中间居中一行短状态（会话阶段，如“压缩中”，否则“工作中”“完成”等状态词）；显示 Agent 名字时或空闲时不显示，刘海屏中间是摄像头，从不显示。
- **字体**：数字、名字与中间状态都用 SF Mono 13 bold（`Typo.compactCount` / `compactLabel`；v7.2.38 起，最初为 SF Pro Rounded）。
- **宽度**：`IslandBarMetrics` 先测量两侧再定宽：不小于原来的紧凑岛条，不大于面板；刘海屏两侧耳朵等宽，名字放不下时一起加宽；悬停加宽照旧。没有东西可显示时，刘海屏只剩刘海，无刘海屏是原宽岛条。
- **边缘光**（`IslandEdgeGlow`）：有请求等待用户时，岛边常亮一圈等待色的光；会话开始（运行蓝；v7.2.44 起，最初为运行白）、完成（绿）、失败（红）时闪一次，保持 1.2 秒后淡出，失败优先于完成，完成优先于开始。光晕只在岛外，岛内保持纯黑；面板展开时随之淡出。
- VoiceOver 仍读出当前会话在做什么与待处理数量。

**测试**

- `IslandLiveActivityGeometryTests`：只在等待时以 Agent 代替灯光；两侧按显示内容测量；岛宽在紧凑岛条与面板之间、名字一起撑宽两侧耳朵、悬停加宽；边缘闪光的颜色与优先级，等待与会话离开不闪。
- `VisualSnapshotTests.testCaptureCompactIslandVibeLayout`（仅设置快照目录时运行）：无刘海与刘海屏下运行、等待、完成闪光、失败闪光四种状态。

**未做的验证**

- 屏幕上真实的边缘光、闪光的节奏与帧开销未验证；离屏渲染只看了静态的四种状态。

---

## 放行 Codex 桌面版 26.1111.71704 / 29030（v7.2.36）

**背景**

- 这台 Mac 安装的 Codex 桌面版（ChatGPT.app）是 26.1111.71704 / 29030，不在审核表里，岛内的 Codex 桌面问答与审批一直不可用。

**复核**

- 厂商重排了打包，旧的模块哈希无法沿用；后端（4 个模块）与前端（9 个模块）按上次的区域清单逐项重读，共 62 个区域，
  记录在 `build/codex-29030-compatibility/`。ASAR 读取前后不变，模块哈希与其完整性条目一致；签名严格校验通过。

**规则**

- `CodexDesktopCompatibility` 放行这一精确版本/build，异步问答与精确请求动作（阻塞回答、命令/文件本次允许或拒绝）都开启；
  相邻版本号或 build 号仍拒绝。
- **状态版本按构建对应**：`thread-stream-state-changed` 在 29030 是 v13，此前各版是 v11。`CodexDesktopConnection.stateStreamVersion`
  由 `CodexDesktopCompatibility.stateStreamVersion(version:build:)` 给出，`CodexDesktopQuestionService` 只读这个版本的快照与补丁；
  未审核构建为 nil，什么都不读。Dev Island 读取的 conversationState 字段在 v13 中名称、位置、类型均未变。
- **durable / aeon 线程只在 Codex 回答**：会话状态 `mode == "durable"`、`threadStartKind == "aeon"` 或 `threadSource == "aeon"`
  任一成立时，异步问题照常显示（题目保留），但标为 `native-only-thread`，`CodexQuestionWireRequest` 不发送。原生 26.1111 在
  durable 模式的 aeon 线程里关闭了回答入口；Dev Island 只会比原生更保守。阻塞问题与审批不受影响。
- **已回答判定对齐原生**：引导消息 `status == "accepted"` 或 `steerAcknowledged == true`（布尔真）都算已回答。
- 命令/文件决定现在由 owner 等待写入，写入失败以错误返回；写入成功仍不是生效回执，结果继续显示为未确认。

**测试**

- `CodexDesktopConnectionTests`：新构建放行、相邻组合拒绝；各构建的状态版本（29030 为 13，旧构建 11，未审核为 nil）；预检改用虚构的未审核版本。
- `CodexOwnerRecoveryTests.testSnapshotsAreReadOnlyAtTheVersionTheReviewedBuildSends`：状态版本 13 的连接不读 v11 快照，读 v13 快照。
- `CodexNativeQuestionTests`：durable 或 aeon 线程的异步问题保留题目但不发送，普通线程照常可发送；`steerAcknowledged` 为真算已回答，假或非布尔不算。
- 生产 Swift 握手（connect → initialize → close）对真实签名对端通过：两道版本门为真，状态版本 13；未发现会话、未跟随、未读对话、未提交。

**未做的验证**

- 没有在真实问题或审批上经岛发送；真实问答、审批和完成已读的验收仍待自然场景。
- 原生回复里的 `[from: …]` / `<codex_multi_user_message>` 包装未适配（本构建本地不会产生，只会漏判、不会误判）；超长 socket 路径的厂商回退仍失败关闭。

---

## 未审核的 Codex 桌面版先按版本拒绝（v7.2.35）

**对照**

- Vibe Island README："Native Swift — under 50 MB RAM, near-zero idle CPU"。本机实测 Dev Island 内存约 51 MB，
  但空闲时每分钟有一次约 1–1.7 秒的 CPU 突发，平均约 3–6%。

**原因**

- Codex 桌面版（`/Applications/ChatGPT.app`）的问答通道每次连接，都会先连本地套接字、核对对端签名，再对整个
  App 做静态签名校验（`kSecCSStrictValidate | kSecCSCheckAllArchitectures`，逐个哈希约 4,000 个文件、约 1.9 GB），
  最后才比对版本。本机安装的是未审核的 26.1111.71704（29030），每次都在最后一步被拒绝；失败后的重试上限是
  60 秒，于是每分钟都把整个 App 读一遍、哈希一遍。

**规则**

- `CodexDesktopVersionPrecheck`：连接前先读已安装 App 自己的 `Contents/Info.plist`。其版本与构建号若不在审核表里，
  立即按 `unsupportedDesktopVersion` 处理（设置中的状态仍是"版本不受支持"），不打开套接字、不询问对端、不做静态校验。
- 预检只能拒绝，不能放行：读不到、缺字段或类型不对时不拒绝，交给完整检查（它会失败关闭）。审核过的版本照旧要经过
  对端签名、整个 App 的静态校验，以及校验之后再读一次的版本比对。
- 重试节奏不变（2 秒起，翻倍到 60 秒）；未审核版本的每次重试只剩一次读 plist。

**测试**

- `CodexDesktopConnectionTests.testAnUnreviewedInstalledVersionIsRefusedBeforeAnythingIsVerified`：审核过的版本不拒绝；
  其它版本或构建号立即拒绝；读不到或类型不对时交给完整检查。
- `verify-performance-analysis`：预检必须在 `openVerifiedEndpoint` 里、打开端点之前，且只能抛出
  `unsupportedDesktopVersion`；静态完整校验与校验后的版本比对必须保留。删掉预检时门禁会报错。

**未做的事**

- 不把 26.1111.71704 加入审核表：新版本的问答与审批协议需要另行核对。在那之前，这台 Mac 上 Codex 桌面版的岛内问答与审批
  仍不可用，会话监测不受影响。

---

## Codex 会话行的输出速度（v7.2.34）

**对照**

- Vibe Island 1.0.56：设置 › 显示 打开"Show Output Speed"后，会话卡片在模型名后显示本轮的输出速度（tok/s）。

**规则**

- **来源**：已有的 Codex 任务监测（`CodexSessionLogParser`，读取范围与预算不变）。Codex 每写完一次回复就记一条用量：
  新版本是紧随回复最后一项的 `token_usage_record`（`usage.output_tokens`，带 `turn_id`），旧版本只有 `token_count`
  事件（`info.last_token_usage.output_tokens`，有时在回复调用的工具结束后才写）。看到 `token_usage_record` 后，
  `token_count` 不再用于计速；`total_token_usage.output_tokens` 未变的重复 `token_count` 不算新回复。
- **计时**：每次回复从模型最后读到的输入（本轮开始、用户消息、工具结果，即 `*_output` 与非 assistant 的 `message`）
  算到该回复最后一项（`reasoning`、`agent_message`、assistant `message` 与各类 `*_call`）的记录时间；
  只看记录的类型与时间，不读内容。等待第一个 token 的时间包含在内。每条用量只配给它之前尚未配过的那次回复；
  读取中途开始、开头未读到的回复不计时。
- **本轮速度**：本轮所有已计时回复的输出 token 总和 ÷ 时间总和（`AgentOutputSpeed`）。不足 1 秒不显示；
  单次回复超过 15 分钟（睡眠或重放）或超过 100 万 token 不计入；token 数只接受非负整数（布尔值、小数、字符串都不算）。
  新一轮开始时清零，直到其第一次回复写完；其他轮次的 `token_usage_record` 不计入当前轮；读取跳过一段记录后清零。
- **显示**：设置 › 通用 › 岛 › "显示输出速度"，默认关闭。打开后，Codex 会话行的说明行在模型名后显示
  `24 tok/s`（10 以下保留一位小数，最大显示 9999），颜色与模型名相同。行窄时先让出模型名，再让出分支，速度保留最久；
  模型与分支仍在悬停提示里。也出现在悬停提示与 VoiceOver（"每秒 24 个 token"）中。Welcome 演示时不显示。
- **不保存**：速度只在内存里（`TaskStore.codexSessionOutputSpeeds` 由当前的观察即时得出），不写入 SQLite、通知、
  日志、诊断或支持导出；关闭 Codex 任务监测时随观察一起清空。
- **修复**：`TaskStore` 重建观察（套用子代理父会话）时只保留了任务与轮次，v7.2.31 的模型标签因此从未到达会话行；
  现在模型与速度都随观察保留。
- **范围**：仅 Codex。Claude Code 的 Hook 不带 token 用量，读取对话记录文件是新的数据流，本节不做。

**测试**

- `CodexSessionLogParserTests`（新增 5 项）：每次回复从输入到最后一项计时、迟到的旧事件被忽略、本轮完成后保留；
  旧版本 `token_count` 配给它之前的回复、重复的计数不算；新一轮单独计、旧轮记录不计入、跳过记录后清零；
  只接受整数 token 数与合理时长；数字显示。
- `CodexSessionRowDetailsStoreTests`（新增）：模型与速度经过 `TaskStore` 到达会话行，关闭监测后清空。
- `VisualSnapshotTests.testCaptureTaskCardModelAndOutputSpeed`（仅设置快照目录时运行）：宽行完整显示
  `Codex · gpt-6.2-astra ultra · 24 tok/s · …`；面板宽度下让出模型、保留速度；中英文各一张。

**未做的验证**

- 只用本机最近的 Codex 会话日志核对了字段与计算：新旧两种用量记录算出的每轮速度一致（约 15–27 tok/s）；
  没有在运行中的 App 里看到真实会话行上的速度或模型名。

---

## 可选的液态玻璃面板外观（v7.2.33）

**对照**

- Vibe Island 1.0.56：macOS 26 及以上，设置里的 Panel look 可把展开的面板从黑色换成 Liquid Glass，并可调玻璃程度与可读性；
  默认仍是黑色。

**规则**

- **只在 macOS 26 及以上提供**：设置 › 通用 › 岛 里的"面板外观"（黑色 / 液态玻璃），选液态玻璃后出现"玻璃程度"
  （淡 / 适中 / 通透）与"可读性"（标准 / 高）。偏好键 `island.appearance.panelLook`、`island.appearance.glassLevel`、
  `island.appearance.glassReadability`；默认黑色、适中、标准，未知值回到默认。更早的系统不显示这些选项，按黑色绘制。
- **收起的岛条始终是刘海的纯黑**；玻璃只在面板展开时随黑色变淡而透出：面板上保留的黑色从岛条的 100% 随展开过渡到
  所选程度（淡 65%、适中 50%、通透 35%，可读性"高"再加 20%，限制在 35%–85%，`IslandGlassStyle`）。玻璃本身是深色变体，
  带 20% 黑色色调，所以岛上原有的浅色文字不变。
- **"降低透明度"开启时整个岛保持黑色**，与系统设置一致。
- **黑色随展开动画变化，玻璃层的出现与消失不随动画**：玻璃层只在面板从开始展开到收起结束之间绘制（`drawsGlass`），
  此时两端都被岛条的黑色完全覆盖，所以它的加入与移除不可见；收起静止时不绘制玻璃，不占合成开销。
- **阴影**：玻璃模式下，投射阴影的那份轮廓副本被遮去内部，只留阴影，避免黑色从玻璃后面透出。
- 选黑色时，绘制与此前完全相同。不涉及任何数据流。

**测试**

- `IslandPanelLookTests`（4 项）：默认黑色、未知值回落；只有选了液态玻璃、系统支持且未开"降低透明度"才用玻璃；
  岛条 100% 黑、展开到所选程度且在范围内，越通透黑色越少、可读性高更暗；每个选项都有自己的中文。
- `IslandMorphFilmstripTests` 新增 1 项：不画玻璃层时，玻璃模式展开的面板黑色变淡、能透出背后的灰色（亮度约 0.38，黑色模式为 0），
  岛条仍是纯黑；阴影副本没有把黑色留在面板里。

**未做的验证**

- 屏幕外渲染没有窗口服务器在背后，玻璃层画成纯深色，看不到真正的玻璃效果；屏幕上的样子、在亮/暗桌面上的可读性，
  以及玻璃对展开动画每一帧开销的影响都没有验证，需要在本机打开后亲眼看。

---

## 离开时的用量提醒等你回来（v7.2.32）

**对照**

- Vibe Island 1.0.56："Alerts wait until you're back"：Mac 睡眠、锁定或闲置时，用量与重置卡提醒等你回来再出现。
  Dev Island 没有重置卡，本节只涉及用量提醒。

**规则**

- **离开**：以下任一即算离开，都在需要时即时读取（`UserPresence.current()`）：主显示器睡眠（`CGDisplayIsAsleep`）；
  屏幕已锁定（登录会话字典中的 `CGSSessionScreenIsLocked`）；会话不在前台（`kCGSessionOnConsoleKey` 为否，即已切换到
  其他用户）；两分钟没有键盘、鼠标或触控板输入（`CGEventSource.secondsSinceLastEventType`，只读一个秒数）。
  不看、不截获、不监听任何输入事件，不需要辅助功能或输入监控权限；会话字典里除这两个标志外不读、不存。
  读不到闲置时间（非有限值）时不算离开。
- **等待**：通过开关、阈值与 15 分钟新鲜度检查的提醒，若此时离开，不交给 macOS，而在内存里等待（`UsageAlertHold`）。
  每个供应方的每个窗口最多一条，较晚的事件取代较早的（例如离开期间先接近上限再耗尽，只留耗尽）。
- **回来**：有提醒等待时每秒检查一次，连续在场 1 秒后显示，避免落在解锁或唤醒显示器的过程中。没有提醒等待时不检查。
- **显示规则不放宽**：显示前用同一窗口的最新读数更新数字，读数仍须在 15 分钟以内、窗口仍未重置。读数已旧的提醒
  继续等待同一窗口的新读数（通常就是你回来后再次使用该 Agent 时）；窗口已重置或已进入新周期则丢弃；最新读数低于
  提醒所说（接近上限却已低于阈值、耗尽却低于 100%）也丢弃。显示时再查一次开关与阈值。为此两个用量 controller
  把每次读数（不论有无提醒）交给 `TaskNotifier.noteUsageReading`。
- **清除**：关闭提醒或用量、修改阈值、系统睡眠与 App 停止时，等待中的提醒随已投递的一起清除，沿用
  "睡眠后静默建立基线、不补发"的规则。因此只在系统保持唤醒（显示器睡眠、锁屏、闲置）期间等待；Mac 进入睡眠后，
  此前等待的提醒不再出现。这一点与 Vibe Island 的说明不同。
- **不变**：通知内容、声音规则、点击路由、去重与基线规则不变；不新增设置项，Settings 用量提醒的说明加一句
  "你离开时出现的提醒会等你回来再显示"。任务通知（等待你、已完成、待处理提醒）不在本节范围，照常立即发送。
- **数据**：只在内存；不新增 SQLite、日志、诊断或网络。

**测试**

- `UsageAlertHoldTests`（10 项）：15 分钟内回来原样显示；同窗口新读数更新数字；读数已旧时等待新读数；窗口结束或进入
  新周期丢弃；同窗口较晚事件取代较早的、乱序的较早事件不能取代；窗口与供应方分开等待且顺序稳定；读数回落丢弃；
  其他供应方的读数不影响；按供应方清除；来自未来的提醒不显示。
- `UserPresenceTests`（4 项）：每个信号单独即算离开，闲置未满两分钟或读不到不算；回来须持续 1 秒，期间再离开重新计时；
  时钟回拨重新计时。
- `AgentUsageControllerTests`、`ClaudeUsageControllerTests` 各补一处断言：没有提醒的读数也交给通知方。

**未做的验证**

- 没有在真实的锁屏、显示器睡眠或闲置期间触发过真实用量提醒，也没有看到回来后弹出的横幅。
- `CGSSessionScreenIsLocked` 是 macOS 未公开、但长期存在的键；本机只在解锁状态下核对过它不出现，锁屏时的取值
  没有实测（实测需要锁住你的屏幕）。

---

## Codex 会话行显示模型与推理强度（v7.2.31）

**对照**

- Vibe Island 1.0.43：会话卡片显示每个 Agent 实际使用的模型与推理强度，包括与父会话不同的子代理。

**规则**

- **来源**：Codex 每一轮在会话日志里写一条 `turn_context`，其中有 `model` 与 `effort`。已有的 Codex 任务监测
  （`CodexSessionLogParser`，读取范围与预算不变）从中读取这两个字段，作为该会话最新一轮的模型标签
  （`AgentModelLabel`）。下一轮换了模型，标签随之更新。只有 `turn_context` 不会让会话出现在岛上。
- **只接受简短的普通标识符**：模型名 1–48 个 ASCII 字母、数字或 `._-:/+`；推理强度 1–16 个 ASCII 字母、数字或
  `_-`，`none` 视为没有。其它任何值（含空格、换行、控制或方向字符、非 ASCII、过长、非字符串）都不显示；
  若之前有合格的标签则保留之前的。
- **显示**：会话行的说明行在 Agent 名之后显示 `模型 强度`（例如 `gpt-6.2-astra ultra`），颜色比其它说明更淡；
  行太窄时模型最先让位，其次是分支。也出现在悬停提示与 VoiceOver 的说明中。
- **不保存**：标签只在内存里（`TaskStore.codexSessionModels` 由当前的观察即时得出），不写入 SQLite、通知、日志、
  诊断或支持导出；关闭 Codex 任务监测时随观察一起清空。Welcome 演示时不显示。
- **范围**：仅 Codex。Claude Code 的 Hook 不带模型名，读取对话记录文件是新的数据流，本节不做。

**测试**

- `CodexSessionLogParserTests`（新增 3 项）：每轮的上下文给出模型与强度，下一轮换模型时跟随；只有上下文不算运行中的工作；
  不合格的值不显示并保留之前的标签；标签只接受简短的普通标识符。
- 渲染检查（未提交的临时测试）：三行会话，两行带 `gpt-6.2-astra ultra`，说明行完整显示。

**未做的验证**

- 只核对了本机最新一个 Codex 会话日志里 `turn_context` 的字段名与模型、强度两个值；没有在运行中的 App 里看到真实会话行。
- 子代理以单独的行出现时同样显示自己的模型；归在父会话下的子代理活动列表不显示模型。

---

## 悬停打开（v7.2.30）

**对照**

- Vibe Island 在指针停在岛上时打开，等待时间可调，最长 0.8 秒（1.0.43）；常见的开源刘海应用也都是悬停打开。
  本产品此前只在点击时打开，悬停只让 bar 变宽。2026-09-30 的对照审计曾决定不改这一交互；所有者此后要求对齐
  Vibe Island 的使用体验，本节取代那条决定。

**规则**（`IslandHoverOpen`，`IslandRootView.scheduleHoverOpen`）

- 指针进入收起的岛时，bar 立即变宽（不变）；指针在岛上停够所选时间，岛以与点击相同的方式打开
  （`expandFromPointer`：指针离开面板后照常收起）。
- 选项：仅点击、0.2 秒、0.4 秒（默认）、0.6 秒、0.8 秒（设置 › 通用 › 岛 › “悬停打开”，
  `island.interaction.hoverOpen`）。
- 只是经过（在所选时间内离开）不会打开。点击总能立即打开。
- 只有**新的一次进入**才会计时：面板在指针下面收起时，要等指针离开再回来，bar 才会再次因悬停打开。
- 岛已经打开、正在变形、或 Welcome 演示进行中时不计时。

**测试**

- `IslandHoverOpenTests`（3 项）：默认 0.4 秒、未知值回到默认、选项从“仅点击”到 0.8 秒、每个选项有标签。
- 计时与打开的接线没有界面级测试，由 `verify-performance-analysis.sh` 固定源码形状。

**未做的验证**

- 没有在运行中的 App 里悬停过。指针经过菜单栏中部时是否会误开，取决于实际使用习惯；可以在设置里调长或改回“仅点击”。

---

## 会话切换器（v7.2.29 新增）

**对照**

- Vibe Island 有会话切换器（1.0.29 起：⌥G 唤出；1.0.56：用自定义快捷键打开时，松开修饰键即跳到高亮的会话，
  不必再按回车）。本产品此前没有。

**规则**

- **按键**（`SessionSwitcherService`，Carbon `RegisterEventHotKey`，与“随时随地做决定”同样不需要辅助功能权限；
  v7.2.52 起修饰键为 ⌃，下文的 ⌥ 都读作 ⌃，开启时被占用的是 ⌃G 而不是 ©）：
  - ⌥G：打开切换器并高亮第一个会话；按住 ⌥ 再按 G，移到下一个，到末尾回到开头。
  - 松开 ⌥：跳到高亮的会话（与点击该会话行相同的路径），切换器关闭。
  - ⌥⇧G 向回移动，⌥Esc 取消。这两个组合只在切换器打开时注册，关闭后立即注销。
  - 设置 › 通用 › 岛 › “随时随地切换会话”，默认开启（`island.shortcuts.sessionSwitcher`）。开启时 ⌥G 不再输入 ©；
    设置里的说明写明了这一点。
- **会话**：岛自己的根会话，按岛自己的顺序（`TaskPresentationPolicy.ordered`，需要你处理的在前）；子代理不单独列出。
  所以快速按一下 ⌥G 就是“去需要我的那个会话”。高亮的会话在两次按键之间结束时，从第一个重新开始。
  没有会话时，岛打开显示空状态，松开后关闭。
- **快速按一下**：按下后 0.15 秒内松开（`revealDelay`），岛不打开，直接跳转；只有跳转无法完成时，
  岛才打开并高亮那个会话。按住超过 0.15 秒，岛打开（`revealExplicitly`，回到会话列表），高亮的行带底色与描边，
  并滚动到可见处。
- **何时松开**：切换器打开期间，每秒 60 次读取系统给每个应用的当前修饰键状态（`NSEvent.modifierFlags`），
  只读 ⌥ 是否按住；关闭后停止。不安装事件监听（event tap）、不安装全局按键监听，不读取任何按键内容。
  岛被别的方式关上、或 10 秒没有按键（`idleLimit`），切换器随之关闭。
- **不打扰**：Welcome 演示进行时按键不起作用。

**测试**

- `SessionSwitcherTests`（11 项）：快速按一下跳到第一个；连续按键前进并循环；⇧ 向回；取消不跳转且之后松开无效；
  没有会话时打开后关闭；高亮的会话结束后从头开始；会话是岛的根会话、按岛的顺序、需要处理的在前；按键与决定快捷键
  不重叠；时间常数的范围；默认开启并跟随用户设置。

**未做的验证**

- 没有在运行中的 App 里按过 ⌥G。`NSEvent.modifierFlags` 在 App 处于后台时能否反映 ⌥ 的松开，只依据系统文档，
  没有实测；若读不到，结果是每次都按“快速按一下”处理（直接跳到第一个），或在 10 秒后自行关闭。
- 状态机与候选会话有测试；按键注册、修饰键轮询与岛的跳转接线由 `verify-security-invariants.sh` 固定源码形状。

---

## 岛上每个按钮都对按下有反应（v7.2.28）

- **对照**：Vibe Island 1.0.56 的说明之一是岛上的按钮在按下时有可见的反应，并遵循“减弱动态效果”。
- **问题**：岛上还有 9 个按钮用的是 `.buttonStyle(.plain)`，按下时没有任何变化：原生问题的返回与翻页、
  原生问题行、“已暂停快捷键”提示行、Codex 完成摘要的两个按钮、清单与子代理行。
- **规则**：岛的视图（`Views/NotchPanel`、`NotchBar`、`Island`、`Components`）里不得使用 `.buttonStyle(.plain)`。
  行使用 `PressableButtonStyle()`（按住时缩到 99.7%、不透明度 0.9），小图标按钮使用
  `PressableButtonStyle(pressedScale: 0.92)`。“减弱动态效果”开启时不缩放，只改变不透明度。
  `verify-performance-analysis.sh` 固定这一点。
- **未做的验证**：没有在运行中的 App 里按过这些按钮。

---

## 重启或更新后，仍在等待的决定回到岛上（v7.2.27）

**对照**

- Vibe Island 1.0.56（2026-11-14）的发布说明：更新或重启之后，仍在等待的审批、问题和计划审阅会重新出现在岛上。
  这是对方的声明，未实测对方产品。
- 本产品此前：App 退出时把每个仍在等待的同步决定 Hook 回答为 `{}`，Agent 立刻改在自己的界面里问；
  重新打开 Dev Island 后，这些请求不会再出现。

**规则**

- **只在 App 退出时**（`TaskStore.shutdown`）准入进入“离开”状态（`LocalHookActionAdmission.depart()`）。
  此时仍在等待、或在退出过程中到达的**决定** Hook（请求头 `X-Dev-Island-Hook-Mode: action`）得到固定的应答
  `{"devIsland":"returning"}`（`LocalHooksInstaller.departureResponse`），而不是 `{}`。
  被动的生命周期 Hook、身份不符、请求体读取失败等其它情况仍是 `{}`。
  睡眠仍然撤回准入并回答 `{}`（`withdraw()`），不是“离开”。“离开”在本进程内是最终的：之后的唤醒不会重新打开准入。
- **启动器**（`dev-island-hook`，由 App 生成；Agent 配置里的那一行命令不变，已审核的 Hook 不需要重新信任）：
  - 决定请求的正文只从 stdin 读一次，保存在启动器自己的内存里（不写文件），以便再发一次。
  - 收到上面的固定应答时**不打印它**，而是等 Dev Island 重新监听：每 0.25 秒把同一个请求发给同一个回环端口，
    直到得到真正的回答为止，最长 12 秒（`launcherReturnWindowSeconds`）。12 秒内没有回来，或期间出现
    连接被拒绝以外的任何错误，就不输出任何内容并退出 0，Agent 照常在自己的界面里问。
  - **只等一个说过“会回来”的 Dev Island**。第一次就连接被拒绝（Dev Island 没在运行）时立即退出，与以前相同，
    不会因此多等。
  - 全部等待不超过原有的 95 秒预算（`launcherActionTimeoutSeconds`），也就不超过写进 Agent 配置的 100 秒。
  - 每次发送都带上剩余的秒数减 5（请求头 `X-Dev-Island-Decision-Seconds`）。监听器据此缩短请求的有效期
    （`AgentActionRequest.limited(toSeconds:)`，不会延长，最少 1 秒），所以重新问的请求总是在启动器放弃之前
    先在岛上过期，岛上不会留下一个已经没人等的请求。不足 1 秒时启动器直接退出。
- 重新到达的请求是一个新请求：新的 ID、新的到达时刻，因此也受 v7.2.25 的到达保护（0.75 秒内不接受输入），
  并按“需要你处理”的规则自动展开岛。
- **代价**：用户主动退出 Dev Island、且不再打开时，正在等待的 Agent 最多再等 12 秒才改在自己的界面里问（以前是立即）。

**不覆盖的情况**

- App 崩溃或被强制结束：没有机会发出“会回来”的应答，启动器看到的是连接中断，立即回到 Agent 自己的界面，与以前相同。
- Codex 桌面版的原生审批与原生问题、Hermes 与 OpenClaw 的审批不经过启动器，本节不改变它们。
- 用户已经在岛上回答、而回答恰好在退出的同一瞬间完成时，回答可能没有送达；启动器会在 Dev Island 回来后再问一次。

**测试**

- `LocalHookRestartTests`（8 项）用真实的启动器脚本和真实的监听器：第一个监听器收到请求后退出，端口空出 1 秒，
  第二个监听器在同一端口上回答“允许”，Agent 得到的是这个回答，第二个监听器只被问了一次，且有效期短于新请求；
  没有 Dev Island 时 2 秒内退出且无输出；说过会回来却没回来时约 12 秒后退出且无输出；退出中到达的决定
  得到固定应答、被动事件得到 `{}`；睡眠不是退出；“离开”不会被唤醒重新打开；`limited(toSeconds:)` 只缩短。
- 反向验证：监听器在退出时改回 `{}`，8 项断言失败；启动器在从未得到应答时也等待，“没有 Dev Island”一项超时失败。

**未做的验证**

- 没有用真实的 Claude Code 或 Codex 请求、也没有用真实的 Sparkle 更新验证；`TaskStore.shutdown` 调用 `depart()`
  这一步由 `verify-security-invariants.sh` 固定源码形状，测试直接调用 `depart()`。

---

## 岛的展开：阴影随表面长大，节奏对齐同类应用（v7.2.26）

**参照**

- 所有者要求持续对齐 Vibe Island 的流畅度与使用体验，并建议参考 GitHub 上高星的同类项目。读了三个项目里与展开有关的
  源码（2026-11-19）：[boring.notch](https://github.com/TheBoredTeam/boring.notch)（GPL-3.0，约 1.1 万星）、
  [NotchDrop](https://github.com/Lakr233/NotchDrop)（MIT，约 2100 星）、
  [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit)（MIT）。只取做法，没有复制任何代码。
- 三者的共同点：窗口 `hasShadow = false`，阴影画在内容里；展开用 0.4 到 0.5 秒、回弹 0.2 到 0.3 的弹簧
  （NotchDrop：0.5 秒、0.25；DynamicNotchKit：`.bouncy(duration: 0.4)`；boring.notch：响应 0.42、阻尼 0.8）；
  收起无回弹（0.4 到 0.45 秒）。

**阴影（`IslandMorphSurface`）**

- **问题**：此前在展开开始时把窗口的系统阴影打开并 `invalidateShadow()` 一次。窗口服务器只在被要求时按窗口当时的形状
  算一次阴影并保留，而那一刻的形状还是小条；面板长大以后阴影不会跟着变，等于面板没有阴影，
  收起结束时再整个关掉。
- **规则**：窗口永不启用系统阴影。面板的阴影由表面背后一份同轮廓的形状投出：每一帧都与表面同尺寸，
  不透明度随进度由 0 到 0.42（`shadowOpacity`），半径 12、下移 5 点。bar 不投阴影（它是菜单栏的一部分）。
  阴影的范围（半径加下移，再加越过终点的那几点）留在窗口为它预留的 28 点之内。
- `IslandRootView.onShouldShowShadowChanged`、`IslandWindow.setShadow` 已删除。

**节奏（`Motion`）**

- 展开的弹簧由响应 0.6 秒改为 **0.5 秒**，回弹仍为 0.25（`islandMorphSpring`）：约 117 毫秒到一半、223 毫秒到九成、
  291 毫秒到全尺寸，越过 2.8%，约 378 毫秒折返，0.6 秒内静止（`islandMorphDuration`）。
  0.6 秒比上面任何一个项目都慢。
- 面板控件接受点击的时刻随折返点改为 0.38 秒（`islandMorphInteractiveDelay`）。
- 展开与收起都带 0.125 秒的混合时间（`islandMorphBlend`）：展开到一半就收起时，两条弹簧之间是过渡而不是切换。
  收起仍是 0.4 秒、无回弹。
- 随之而来的时刻：bar 文字约 85 毫秒消失，面板内容约 205 毫秒完全出现、约 240 毫秒清晰。

**测试**

- `IslandMorphFilmstripTests.testThePanelCastsAShadowThatGrowsWithIt`：bar 之下没有阴影；面板之下有；
  展开到一半时阴影在表面当前的下缘之下，而不在面板最终的下缘之下。
- `IslandMorphMotionTests`：节奏落在 0.4 到 0.5 秒之间并给出各时刻；阴影在越过量最大时仍在窗口之内。

**未做的验证**

- 这次没有重新采样主线程。改动在每一帧上只多了一个带阴影的形状；合成器一侧的开销没有测量。
- 阴影在真实合成器里的观感没有看到。测试的截取里它比较淡（下缘外 2 点处比桌面暗约 9%）。
- 仍然没有在运行中的 App 里观察。

---

## 对照 Vibe Island 1.0.56：到达保护与压缩后的会话状态（v7.2.25）

**对照基线**

- 官方发布说明：[Vibe Island 1.0.56](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.56)（2026-11-14）。
  这些是对方的声明，没有安装、检查或实测对方产品。上一份对照（`vibe-gap-audit-20261025.md`）基于 1.0.55。
- 本节实现其中两条修复在本产品里确实存在的对应问题。同一份说明里另有两条已核对为本产品没有的问题：
  重复或排队的审批不会让 Agent 挂起（重复 ID、队列已满、超时都立即回落到 Agent 自己的界面）；
  App 未运行时 Hook 启动器静默退出 0，不会让 Codex 报告 Hook 失败。

**刚出现的决定卡片暂不接受输入（`RequestArrivalHold`）**

- **问题**：请求到达时，面板若已展开，它的卡片立即排进列表，“允许一次”可能正好停在一个本来要去别处的指针下面；
  已经在路上的那一下点击就批准了一条没人读过的命令。前一张卡片自己离开（过期，或在 Agent 里被回答）、
  后一张顶上来时也是一样。此前只有按键在“离开”这一种情况下有保护（`RequestShortcutHold`），指针没有，到达也没有。
- **规则**：
  - 一张卡片**到达**后的 0.75 秒内（`RequestArrivalHold.seconds`），它不接受点击，也不绑定任何快捷键。
    Hook 请求按它到达 App 的时刻（`AgentActionRequest.createdAt`）计；Codex、Hermes、OpenClaw 的原生审批和原生问题
    没有这个时刻，按面板第一次看到它的时刻计。时钟超前不会拉长这段时间。
  - 一张卡片**不是因为用户在这里回答**而离开时，列表里剩下的每张卡片从那一刻起同样保持 0.75 秒。
  - 用户自己在岛上回答掉前一张（包括系统级快捷键、交还 Agent、原生审批的回答）时，后一张**不**保持：
    连续回答多个请求仍然是即时的。回答被拒收（请求已经不在）时不算用户的回答。
  - 用户自己点开面板时，早已到达的请求不保持。新卡片排在后面，不影响已经在那里的卡片。
  - 系统级的允许/拒绝快捷键（`GlobalDecisionShortcutPolicy.arrivalGrace`，同为 0.75 秒）：最前面的请求到达后这段时间内，
    按键只显示岛，不作决定。
- **范围**：注意力列表里的全部五种卡片（Hook 请求、Codex 原生问题、Codex 原生审批、Hermes 审批、OpenClaw 审批）。
  会话行和其它控件不受影响。原生问题在它自己的编辑界面里被回答时，不计为“在这里回答”，剩下的卡片会保持 0.75 秒。
- **与展开动效的关系**：岛因请求自动展开时，面板控件本来就在 0.455 秒后才接受点击；到达保护把它延到到达后的 0.75 秒。

**压缩之后的 Claude Code 会话（`ClaudeCodeEvent.source`）**

- **问题**：Claude Code 在压缩对话之后会再触发一次 `SessionStart`，其 `source` 为 `compact`
  （手动 `/compact`、上下文满时的自动压缩、空闲时的压缩都是）。本产品把 `SessionStart` 一律当作“开始工作”，
  于是空闲的会话在压缩后一直显示为工作中，直到下一次提问；等待回答的会话则被改回工作中。
- **规则**：`SessionStart` 且 `source == "compact"` 时不改变任何状态（`.ignored`）：正在运行的继续运行，等待中的仍在等待，
  已完成的保持完成；岛上已经没有的会话也不会因此重新出现。其它 `source`（`startup`、`resume`、`clear`、`fork`）、
  缺少 `source` 的旧版本、以及 `source` 不是字符串的情况，行为不变。
- **依据**：`source` 的取值与 `PreCompact` / `PostCompact` 的 `manual` / `auto` 取自 Claude Code 官方 Hook 文档
  （2026-11-19 读取）。文档没有说明各个 Hook 在压缩前后的先后顺序，也没有说明空闲压缩后是否触发 `Stop`；
  本修复不依赖这两点。
- **没有改的**：刚启动、恢复或清空的会话在第一次提问之前仍显示为工作中。这是既有行为，是否改成不显示或另设一种
  “空闲”状态需要单独决定。

**测试**

- `RequestArrivalHoldTests`（11 项）：到达后保持并按时放开；等了很久的请求不保持；没有到达时刻的从首次看到起算；
  时钟超前不拉长；新卡片不影响已有的；自己离开时后面的保持、在这里回答时不保持、回答被拒收时仍保持；
  较晚的保持不会被较早的缩短。
- `GlobalDecisionShortcutPolicyTests`：请求刚到达时快捷键只显示岛，过后才作决定。
- `ClaudeCodeConnectorTests`（新增 4 项）：`source` 的解析与各取值；空闲会话压缩后仍为完成；回合中的压缩保持运行或等待；
  压缩不会让已不在岛上的会话重新出现。去掉修复后其中 5 处断言失败。

**未做的验证**

- 没有用真实的 Claude Code 压缩或真实到达的审批验证；两者都只有测试里的输入。
- 面板里的接线（卡片不接受点击、不绑定快捷键）由 `verify-security-invariants.sh` 固定源码形状，没有界面级的自动测试。

---

## 岛的展开：把每一帧的开销降下来（v7.2.24）

**背景**

- 所有者在 v7.2.23 之后反馈：“有点那味道了，但是还是差一点，感觉没那么丝滑”。他的显示器是 160 Hz，
  每一帧只有 6.25 毫秒；而这个 morph 是由主线程逐帧推进的。
- 这台机器的开发者模式是关闭的，Instruments 的 Animation Hitches 无法录制（开启它是系统安全设置，不由 Agent 改动）。
  改用 Performance QA 夹具 `transition-running-20`（20 个 Running 会话、每 0.8 秒开合一次）配合系统的 `sample`
  对主线程采样 10 秒。它量的是主线程，不是屏幕上实际呈现的帧。

**采样结果（主线程在全部采样中的占比）**

| 版本 | 在工作 | 在等渲染服务 | 空闲 |
|---|---|---|---|
| v7.2.23 | 46.7% | 1.9% | 51.3% |
| 去掉字符串表解析、合并图层之后（仍然缩放内容） | 50.2% | 2.6% | 47.2% |
| v7.2.24（内容不再缩放） | 25.6% | 7.7% | 其余 |

**三个原因与对应的规则**

1. **数字文本是本地化键**。面板标题里的两个计数写成 `Text("\(n)")`，带插值的字面量是 `LocalizedStringKey`。
   App 用 `.environment(\.locale, …)` 覆盖了语言，SwiftUI 在这种情况下每解析一次这样的文本，就把整份
   `Localizable.strings`（88 KB）重新解析一遍；标题又用 `ViewThatFits` 在每次布局时量几个变体。这部分占主线程采样的
   9.4%，连带的布局占 17%。它在展开的开头和中途每一次状态变化时都会卡住若干帧。
   - 规则：岛的视图（`Views/NotchPanel`、`NotchBar`、`Island`、`Components`）里的 `Text` 不得使用字面量键；
     数字与符号用 `Text(verbatim:)`，文案用 `L10n.string`。已修改 `NotchPanelView`（两处）、
     `CompactStatusSymbol`、`NativeQuestionSurface`。
2. **内容逐帧缩放**。v7.2.23 让面板内容按表面的比例缩放。静止的一帧看起来是对的，但每一帧都在变的缩放让 SwiftUI
   每一帧重建整个面板的显示列表，主线程的工作量翻倍（上表第二行对第三行）。
   - 规则：morph 不缩放岛上的实时内容。内容停在它静止时的位置和大小，上缘贴着表面的上缘，由表面打开来露出，
     同时由虚变实。`IslandBloom.panelScale` / `barScale`、`IslandMorphSurface.panelWidth` 已删除。
3. **淡入与模糊被下发到每个叶子图层**。三行的面板上是 8 个各自的模糊滤镜，叠放的行在淡入时会互相透出来。
   - 规则：`IslandPanelBloom` 与 `IslandBarBloom` 先 `compositingGroup()`，再对这一层做一次淡入、一次模糊。

**随之调整的时序（`IslandBloom`，都是同一个进度的函数）**

- bar 上的文字在进度 0 → 0.3 之间淡出并模糊（约前 100 毫秒，此时表面运动最快，表面上不画别的东西）。
- 面板内容从 0.3 开始出现、0.85 时完全不透明、0.92 时清晰。两者不再同时出现在表面上。
  内容完全出现时，表面两侧距终点已不到内容自身的边距，所以看得见的内容不会被侧边裁掉。
- 面板控件接受点击的时刻（`Motion.islandMorphInteractiveDelay`）由 0.35 秒改为 0.455 秒，即越过终点后折返的那一刻。
  这个状态变化会重新求值面板；0.35 秒时表面运动最快，晚到的一帧看得见，折返处表面是静止的。
  仍早于 v7.2.22 的 0.5 秒。
- 表面的弹簧（响应 0.6 秒、回弹 0.25、越过 2.8%）、收起（0.4 秒无回弹）、Reduce Motion 的行为都不变。

**测试与门禁**

- `IslandMorphFilmstripTests`：`testThePanelsContentStaysWhereItRestsWhileTheSurfaceGrows` 取代原先按比例缩放的断言
  （内容的上边距在各个时刻都等于静止时的上边距，侧边距等于静止值减去表面该侧尚未打开的部分）。
- `IslandMorphMotionTests`：可点击时刻等于越过量最远的时刻；bar 文字结束处即面板内容开始处；内容完全出现时表面两侧
  已在内容边距之内。
- `verify-performance-analysis.sh`：morph 相关文件里不得出现 `scaleEffect` / `GeometryEffect` / `ProjectionTransform`；
  两个 bloom 都必须 `compositingGroup()`；岛的视图里不得有字面量键的 `Text("…")`。三条都对上一版代码验证过会报错。

**未做的验证**

- 没有量到屏幕上实际呈现的帧（需要 Instruments）。采样只说明主线程的工作量降了多少。
- 渲染服务与 WindowServer 一侧没有测量。窗口的系统阴影是否随轮廓逐帧重算、代价多大，不清楚。
- 夹具是 20 个会话的压力情形；会话少时绝对开销更小，比例未必相同。
- 仍然没有在运行中的 App 里观察。手感由所有者判断。

---

## 岛的展开：点击时真的在长大，并且作为一个整体长大（v7.2.23）

**修复：点击展开时表面没有动画**

- **现象**：点击 bar 后，黑色表面从 bar 的尺寸直接变成 panel 的尺寸，中间没有任何一帧。只有内容在淡入。
- **原因**：2026-11-01（`6cccd5e`）起，root 上有一条
  `.animation(收起 ? compactResize : nil, value: compact)`，本意是让 compact 岛随文字伸缩。点击时指针必然悬停在
  bar 上；`handleTap` 在打开面板的同一次更新里清除悬停加宽，于是 `compact` 变了，而模式已经不是收起，
  那个 nil 把整棵子树的动画关掉了。不经过悬停的展开（请求到达时自动展开）不受影响。
- **后果**：v7.2.22 对弹簧所做的调整在点击时从未运行。那一版只核对了曲线的数字，没有核对它是否真的在跑。
- **规则**：`islandCompactResize(following:isCompact:moves:)`（基于 `transaction(value:)`）只在岛处于 compact 时
  **加上**动画，其余时候不碰事务。root 不得再对 compact 几何使用 `.animation(_, value:)`
  （`verify-performance-analysis.sh` 固定这一点）。
- **同时修正的布局**：面板内容比表面高时，外框把溢出的内容居中，展开途中内容最多停在表面上缘之上约 90 点，
  随表面打开滑下来。`IslandMorphSurface` 的外框改为顶部对齐，内容的上缘始终贴着表面的上缘。

**展开改为一个整体长大（`IslandMorphSurface`、`IslandBloom`）**（其中“面板内容按比例缩放”“bar 文字随表面放大”以及 0.35 秒的可点击时刻已被 v7.2.24 取代，原因见上一节）

- **一个数字**：表面的尺寸、面板内容、bar 上的文字都读取同一个进度（0 = bar，1 = panel），并由改变模式的
  那一个动画驱动，因此不可能有谁先到或后到。
- **表面**（`Motion.islandMorphSpring = Spring(duration: 0.6, bounce: 0.25)`）：约 140 毫秒到一半、270 毫秒到九成、
  350 毫秒到全尺寸；随后越过终点 2.8%（最高面板下缘约 10 点、两侧各约 3.5 点，均在窗口为阴影预留的 28 点之内），
  约 455 毫秒时最远，0.72 秒内回到静止（`Motion.islandMorphDuration`，误差不到三分之一个百分点）。
  这个可见的回落就是弹性；越过 1%（v7.2.22）看不出来。
- **面板内容**（`IslandPanelBloom`）：按“印在表面上”缩放，以上缘中点为锚。
  `panelScale = r + (1 − r) × 进度`，其中 `r` = bar 宽 / panel 宽。任何时刻内容相对自身的宽度都等于表面相对面板的
  宽度，两侧边距始终贴着表面；表面越过终点时内容一同越过。进度 0.12 之前完全透明（整份任务列表不会被看到
  挤在 bar 里），0.62 时完全不透明；模糊由 10 点降到 0.85 时为 0，文字在表面到达边缘之前已经清晰。
- **bar 上的文字**（`IslandBarBloom`，转场 `islandBarBloom(zoom:)`）：随表面放大（放大到 panel 宽 / bar 宽），
  同时在进度 0.3 之前淡出并模糊（6 点）。没有自己的曲线。收起时沿原路返回。
- **收起**（`Motion.islandCollapse`）：0.4 秒、无回弹，内容与表面一起缩回 bar。
- **可点击的时刻**：面板控件在 `Motion.islandMorphInteractiveDelay`（0.35 秒，首次到达全尺寸）之后接受点击，
  不再等弹簧停止（v7.2.22 为 0.5 秒）。此后控件离最终位置不超过越过的那几点。持续动效（点阵循环、行内时钟）
  仍在 `islandMorphDuration` + 0.04 秒之后才开始。
- **Reduce Motion**：不变。轮廓无动画切换，内容只淡入淡出（0.12 秒 / 0.07 秒），不缩放、不模糊。
- **删除的记号**：`IslandFocus`、`Motion.focusBlur`、`Motion.focusScale`、`panelReveal`、`panelDismiss`、
  `barContentExit`、`barContentReturn`、`IslandPanelActivityTiming.contentRevealDelay`。
- **取代**：v7.2.22 一节中“岛的展开与收起”的全部数值。
- **测试**：
  - `IslandMorphFilmstripTests`（5 项，另有 1 项按需写出逐帧 PNG）：用真实面板与真实 bar 把展开过程逐帧画出来并
    测量画面（表面逐帧变大并越过终点；内容贴着上缘与两侧随表面缩放；进度 0.12 之前没有面板内容；bar 文字在
    面板内容可读之前消失）；以及一次**实时**点击，要求表面确实经过 bar 与 panel 之间的尺寸。
  - `IslandMorphMotionTests`（9 项）：弹簧的节奏、越过量、静止时刻、可点击时刻、收起无回弹，以及
    `IslandBloom` 的各个映射。
  - 反向验证：恢复旧的 `.animation(_, value:)`，实时点击测试报告“bar 到 panel 之间没有任何一帧”；去掉顶部对齐或
    让内容不随表面缩放，逐帧测试失败。
- **未做的验证**：仍然没有在运行中的 App 里观察；逐帧图不含模糊（这种截取方式不画滤镜），其余如实；
  展开期间的帧率没有测量。手感需要人来判断。

---

## 体验修正：Hermes 标记的明暗与岛的展开动效（v7.2.22）

**Hermes 标记不再反色**

- **问题**：Agent 标记一律按单色模板着色（岛上是白色墨色）。Hermes Agent 的标记不是字形而是一幅人像，其所有者发布的
  样子是白色方块上的深色头发、浅色面孔。按白色着色后头发变白、面孔变黑，成了它自己的负片，而且在 62% 的字形比例下
  缩成一团。
- **规则**（`AgentBrand`）：
  - `isPortrait(_:)` 标出"是图画而不是字形"的标记，目前只有 `hermes`。
  - 墨色在绘制处解析（`Color.resolve(in:)`），按线性亮度判断（`portraitUsesPlate(inkLuminance:)`，阈值为中灰 0.18，
    不看不透明度）：
    - **浅色墨色**（表面是深色：岛、深色外观的窗口）：画一块同墨色的圆角底板，人像从底板中**挖空**
      （`portraitPlate(for:)`，模板图，只构建一次），于是表面透出来成为深色头发，底板成为浅色面孔。人像占底板边长的
      86%、立在底板下缘（`platePictureRect(side:)`），上方与两侧露出底板，与发布的标记一致；底板圆角比例 0.27，
      与其它标记身后的徽标相同。
    - **深色墨色**（表面是浅色：浅色外观的窗口、橙色提示底）：按原样用墨色画人像。
  - 人像的绘制比例为徽标边长的 70%（字形为 62%）。
- **不变的**：仍然只有一种墨色，不引入任何颜色；随包资源 `AgentLogo-hermes*.png` 与来源 SVG 的字节、哈希、
  来源记录与商标复核状态都没有变化，底板是在绘制时由同一份资源生成的。其它十个标记的画法不变。

**岛的展开与收起**（本小节的数值已被 v7.2.23 取代：其中的弹簧在点击时从未运行，原因见上一节）

- **问题**：bar → panel 用的是 0.32 秒、阻尼 0.9 的弹簧，175 毫秒走完九成、没有可见的落定；面板内容在 40 毫秒后
  用 0.18 秒淡入，等于直接出现在表面上。整体显得快而生硬。
- **表面**（`Motion.islandMorph`）：改为系统弹簧自身的节奏，时长 0.5 秒、阻尼 0.825
  （`islandMorphSpring = Spring(duration: 0.5, bounce: 0.175)`）。约 123 毫秒到一半、246 毫秒到九成，
  越过终点约 1%（最大面板下缘不到 4 点、两侧各不到 3 点，都在窗口为阴影预留的 28 点之内），随后回到终点不再摆动。
- **收起**（`Motion.islandCollapse`）：0.35 秒、无回弹（越过终点会让 bar 窄于它要回到的刘海）。仍然短于展开。
- **内容对焦**（`IslandFocus`，`Motion.focusBlur` = 8、`Motion.focusScale` = 0.96，以上缘为锚点）：
  - 展开：bar 上的文字在 0.14 秒内模糊、略缩并淡出（`barContentExit`）；面板内容在表面开始打开 0.06 秒后
    （`IslandPanelActivityTiming.contentRevealDelay`）由模糊、96% 大小、透明，沿 0.36 秒无回弹曲线
    （`panelReveal`）同时变清晰、到原大、不透明，在表面停稳之前到位。
  - 收起：面板内容在 0.12 秒内以同样方式离开（`panelDismiss`）；bar 上的文字等 0.14 秒后在 0.2 秒内回到焦点
    （`barContentReturn`），与 bar 同时落定。
  - 面板内容完全隐藏时不带模糊滤镜（它的布局仍留在视图树里用于测量高度）。
- **时序不变的部分**：持续动效（点阵循环、行内时钟）仍在表面停稳后才开始
  （`liveEffectsDelay` = `islandMorphDuration` + 0.04，现为 0.54 秒）；展开期间面板控件不接受点击，直到
  `islandMorphDuration` 过后，这段时间由 0.32 秒变为 0.5 秒；Welcome 底板随岛变形时沿同一条曲线。
- **Reduce Motion**：不变。轮廓无动画切换，内容只淡入淡出，不模糊、不缩放。
- **取代的旧条款**：本文中"普通模式继续使用统一的 300ms 无回弹轮廓 morph"与 Welcome 一节的
  "所有单次动效 ≤ 0.30s"不再适用于岛自身的 bar ⇄ panel 变形及随它变形的 Welcome 底板，两处已就地改写。
  其余单次动效仍不超过 0.30 秒，退场仍短于进场。
- **测试**：`AgentPortraitMarkTests`（4 项：只有人像按人像处理；浅色墨色取底板、深色墨色取原图，含岛的墨色、
  调暗的墨色、窗口两种外观与橙色提示底；底板与人像互补，上方与两侧露出底板、四角为圆角；在黑色表面上实际渲染出
  浅色底板与其中的深色人像）；`IslandMorphMotionTests`（5 项：从岛实际使用的弹簧采样，节奏、越过量与落定、
  收起无回弹且短于展开、内容与表面同时到位、bar 文字与面板内容不重叠出现）。
- **未做的验证**：动效没有在运行中的 App 里观察过，测试只约束曲线与时序，手感需要人来判断；模糊与缩放在
  面板内容较多时的帧率没有测量。

---

## 编辑器内置终端的精确跳转：由用户安装的编辑器扩展（v7.2.21 新增）

- **问题**：基于 VS Code 的编辑器（VS Code、Cursor、Windsurf 等）不向外部提供列出或聚焦内置终端的途径，点击在其中运行的会话
  此前只能把编辑器带到前台。只有编辑器内部的扩展能做到。
- **扩展**（`EditorTerminalExtension`）：标识 `devisland.terminal-jump`，版本 `1.0.0`，纯 JavaScript、无依赖、无构建步骤，
  源码就在 Swift 常量 `EditorTerminalExtension.source` 里，安装包、测试运行的文件与此处描述的是同一份字节。
  `extensionKind` 为 `ui`（在本机运行），`activationEvents` 为 `onStartupFinished`，不贡献任何命令、设置、视图或菜单，
  仅在 macOS 上工作。它只做两件事：
  - 每个编辑器窗口在 `~/Library/Application Support/island-app/editors/` 下开一个 Unix 套接字，文件名是 16 位十六进制加 `.sock`；
    文件夹必须属于当前用户且他人不可写（否则不启动），套接字权限 0600；窗口关闭时删除。崩溃窗口留下的套接字由之后启动的窗口清除，
    但只清除属于当前用户、已存在满 1 分钟且拒绝连接的那些（刚启动的窗口，其套接字也会短暂地拒绝连接）。
    每个窗口每 30 秒检查一次自己的套接字文件，不在了就另开一个。套接字路径超过 103 字节（个人文件夹路径超过 34 字节）时扩展不启动，
    设置页会说明。
  - 经该套接字应答两种请求，一行 JSON 请求、一行 JSON 应答、随即断开（请求上限 4 KiB，每个连接 2 秒）：
    `{"v":1,"op":"list"}` → `{"v":1,"remote":null|名称,"workspace":路径|null,"terminals":[{"pid":N},…]}`；
    `{"v":1,"op":"focus","pid":N}` → `{"v":1,"ok":true|false}`，为真时已对该终端调用 `show(false)`。其余一律 `{"v":1,"error":"unsupported"}`。
    `terminals` 是各内置终端的 shell 进程号（至多 256 个；300 毫秒内说不出进程号的终端被略过）；`workspace` 是该窗口的工作区文件，
    或唯一的那个文件夹，多个零散文件夹或没有文件夹时为 `null`；`remote` 非 `null` 表示远程窗口。
  - 它不读取终端显示的内容，不向终端输入，不读写任何文件（套接字除外），不读取设置或环境变量，不启动进程，不发起网络请求。
    源码只 `require` `vscode`、`net`、`fs`、`os`、`path`、`crypto`，测试逐项核对。
- **App 端**（`EditorTerminalNavigator.select(_:hostProcessIdentifier:environment:isCancelled:)`）：
  - 只在会话上报了 TTY、不在 tmux / screen / Zellij 内时进行；会话的终端设备号由 `lstat("/dev/ttysNNN")` 取得。
  - 列出套接字文件夹（必须是当前用户的真实目录且他人不可写；只看至多 256 个目录项，只认符合命名、属于当前用户的套接字，至多 32 个）。
  - 对每个套接字：非阻塞连接，用 `LOCAL_PEERPID` 向内核取对端进程号，**对端必须是即将被激活的那个编辑器进程或其后代**
    （沿父进程向上至多 8 步），**并且没有控制终端**（编辑器自己的辅助进程没有，而在它的内置终端里启动的任何东西都有），
    否则不发送任何内容；每次请求（含连接、收发）时限 0.8 秒，一次点击问遍所有窗口的总时限 2 秒（找到的那个窗口的 `focus` 另给足时限），
    计时用只进不退的时钟，应答上限 64 KiB。
  - 应答里的进程号只是候选。哪个 shell 是会话的，由内核决定：`sysctl KERN_PROC_PID` 取该进程的控制终端设备号，
    与会话的设备号相等才算；`remote` 不是显式 `null` 的窗口直接跳过（它的进程号不属于本机）。
  - 找到后向同一窗口发送 `focus`；`ok` 为真即成功。这时才去看该窗口报告的 `workspace`：只接受存在的目录或 `.code-workspace` 文件，
    并且**必须已经是真实路径**（`realpath` 的结果与它逐字节相同）；这一步在另一个线程上做，0.3 秒没有结果就放弃，
    所以失去响应的卷不会卡住跳转。
  - **把正确的窗口带到前台**：扩展无法前置自己的窗口。App 用 `NSWorkspace.open(_:withApplicationAt:configuration:)`
    让该编辑器打开这个窗口已经打开着的文件夹或工作区文件，编辑器会聚焦已有的那个窗口。之所以只用真实路径：macOS 交给应用的
    是解析掉所有符号链接之后的路径，而编辑器按窗口打开时的原始路径找窗口；经符号链接打开的窗口（`/tmp/x`、个人文件夹里的链接）
    对不上，编辑器会在同一个文件夹上再开一个窗口。没有可用路径时只激活编辑器，此时前置的是编辑器最近使用的窗口。
  - 全程在后台线程执行，不影响 App 是否被激活：`selectTab` 的结果从不决定宿主是否前置。
- **接入点**：`SourceAppResolver.mayBeEditor(_:)` 把"不是已知终端模拟器"的宿主视为可能的编辑器；`activateAppAwaitingHandoff`
  在会话有 TTY、不在复用器内、且宿主可能是编辑器时调用 `selectTab`。`selectTab` 的顺序：终端自报标签页 → Terminal / Ghostty 的自动化 → 编辑器。
  没有装扩展的应用只多看一次空文件夹。
- **安装与移除**（`EditorExtensionInstaller`）：**只在用户按下设置里的按钮时进行**，并且由编辑器自己完成。
  - 发现：从固定的 bundle id 列表（VS Code、VS Code Insiders、Cursor、Windsurf、VSCodium、Trae、TRAE SOLO、Kiro）中找出已安装的，
    读取其 `Contents/Resources/app/product.json` 的 `nameShort`、`applicationName`、`dataFolderName`；命令行工具必须是应用包内
    `bin/<applicationName>` 的真实普通文件（不接受指向包外的链接），属主是系统或当前用户，他人不可写且可执行；
    数据文件夹名只接受单个隐藏文件夹名。
  - 安装包：`EditorTerminalExtension.vsix` 是 Swift 生成的 zip（条目不压缩、固定日期，输出确定），写到
    `~/Library/Application Support/island-app/editor-extension/dev-island-terminal-jump-1.0.0.vsix`。
  - 安装：运行 `<工具> --install-extension <该文件> --force`；移除：`<工具> --uninstall-extension devisland.terminal-jump`。
    工具只拿到 `HOME`、`PATH`、`LANG`、`USER`、`LOGNAME`、`TMPDIR`，无标准输入，输出不读取。工具是一个脚本，会把编辑器自己的程序
    作为子进程启动；它被放在独立的进程组里运行，120 秒未结束时终止的是整个进程组。
    安装进的是编辑器的**默认配置文件**（未传 `--profile`）；使用其他配置文件的窗口不会加载它。
    已安装版本低于当前版本时，按钮变为"更新"，做的事与安装相同。
  - 是否已安装：读编辑器扩展文件夹里的 `extensions.json`（编辑器自己的已安装清单）；卸载后扩展的文件夹还会留一阵，
    但已不在清单里。没有这份清单的编辑器才按文件夹与 `.obsolete` 判断。
  - Dev Island 不向编辑器的文件夹复制任何东西，不改编辑器的设置。未列出的编辑器可由用户用"从 VSIX 安装"手动安装同一个文件。
- **设置**：设置 › 通用 新增"编辑器终端"一组。每个找到的编辑器一行：状态与一个按钮（安装 / 更新 / 移除）；另有"显示扩展文件"。
  状态有：未安装；已移除但已打开的窗口在重新加载前仍会应答；已安装；已安装，正在运行；已安装但还没有窗口应答
  （需重新加载窗口，使用其他配置文件的窗口需另行安装）；已安装，有可用更新。个人文件夹路径太长时另有一行说明。
  打开设置页只读取状态：读编辑器的清单，并向各窗口发一次 `list`；安装或移除完成后立即读一次，3 秒后再读一次。
- **公开 API**：

  ```swift
  public enum EditorTerminalExtension {
      public static let identifier: String        // "devisland.terminal-jump"
      public static let version: String
      public static let displayName: String
      public static var vsixFileName: String { get }
      public static var vsix: Data { get }
  }
  public enum EditorExtensionInstaller {
      public struct Editor: Equatable, Sendable, Identifiable { public let bundleIdentifier, name: String; public let applicationURL: URL }
      public enum State: Equatable, Sendable { case notInstalled, installed(version: String) }
      public enum InstallError: Error, Equatable { case editorRefused, packageUnavailable }
      @MainActor public static func installedEditors() -> [Editor]
      public static func state(of editor: Editor) -> State
      public static func isOutdated(_ version: String) -> Bool
      public static func socketPathFits(homeDirectory: URL = …) -> Bool
      public static func isListening(processIdentifier: pid_t) -> Bool   // 会阻塞，勿在主线程调用
      public static func writePackage(homeDirectory: URL? = nil) throws -> URL
      public static func install(in editor: Editor) async throws
      public static func uninstall(from editor: Editor) async throws
  }
  // IslandAppLib
  @MainActor public final class EditorTerminalJumpModel {
      public var rows: [Row] { get }; public var busy: Set<String> { get }
      public var failures: [String: Failure] { get }; public var packageFailed: Bool { get }
      public func refresh(); public func install(_ identifier: String); public func remove(_ identifier: String); public func revealPackage()
  }
  ```
- **已知限制**：
  - 远程窗口（SSH、容器、WSL）里的终端不在本机，不支持。
  - tmux、GNU screen、Zellij 内的会话不走这条路径（会话的设备是复用器的）。
  - 只有打开了单个文件夹或已保存工作区、并且是按真实路径打开的窗口能被准确前置；其余情况（没有文件夹、多个零散文件夹、
    经符号链接打开）终端已在它的窗口里显示，但前置的可能是另一个窗口。即使能准确前置，编辑器也可能先短暂显示最近使用的窗口。
  - 安装后已经打开的编辑器窗口可能要重新加载才开始应答；使用非默认配置文件的窗口需要在那个配置文件里另行安装。
  - 移除后，已经打开的窗口里的扩展在重新加载前继续应答。**删除 Dev Island 不会移除扩展**，它会留在编辑器里继续监听；
    应先在设置里移除，或在编辑器的扩展视图里卸载。
  - 同一个编辑器同时运行多个进程时，只询问被激活的那一个。
  - 同一用户的其他进程也能连接该套接字，得到 shell 进程号（`ps` 同样可见）、窗口打开的文件夹路径，并能让某个终端显示出来。
    反过来，App 只理会属于该编辑器且没有控制终端的进程；这样的进程若是恶意的，可以让 App 请编辑器打开任意一个已存在的文件夹或工作区文件。
  - 不是基于 VS Code 的编辑器（Zed、JetBrains 系列）不支持。Antigravity 的应用包布局不同，未列入一键安装。
  - **验证程度**：安装包已用本机 Cursor 与 Windsurf 自带的命令行工具在临时目录里安装并卸载成功；扩展源码在 Node 里配合仿制的编辑器接口、
    真实套接字、真实伪终端与真实的 App 端代码做了端到端测试。**没有在真实的编辑器窗口里运行过**，也没有验证"打开已打开的文件夹会聚焦原窗口"这一编辑器行为。

## 稳定性修复：被杀的 Agent 与输入法组字时的 Esc（v7.2.20）

**被杀的 Agent 不再因终端仍在使用而滞留**

- **问题**：终端判活（v7.2.12）只看会话所在终端是否还有 shell 以外的进程。标签页保持打开、提示符带常驻辅助进程，
  或用户在同一标签页里又启动了别的程序（包括新的 Agent 会话）时，终端一直是 `occupied`，被杀或崩溃的 Agent 的会话
  连同它仍在等待的请求会留到 `LocalSessionTable.staleTTL`（24 小时）。进程见证（v7.2.15）此前只能保留会话，不能结束会话。
- **规则**：`TaskStore.agentIsGone(terminal:agent:agentIsEstablished:)` 给出一次判定是否算"Agent 已不在"：
  - 终端为 `vacant`：没有见证，或见证进程确已退出，才算。见证仍然存活不算（与此前一致）；
    内核未能回答（`.unknown`）也不算（此前按"不在"处理，现在收紧）。
  - 终端为 `occupied` 或 `unknown`：只有**已确立**的见证进程**确已退出**才算。
  - 其余一律不算。连续两次判定都算、且两次针对的是同一个未被任何事件触碰的会话（计数绑定会话的 `updatedAt`，
    中间来过事件就从头计），才按 `.sessionEnd` 语义结束会话并撤回其请求。静默期 45 秒、周期 30 秒（容差 10 秒）不变，
    即 Agent 被杀后大约半分钟到两分钟。
- **已确立**（`AgentProcessWitness.isEstablished(_:reportedAt:)`）：该进程被看到时已经运行了至少
  `AgentProcessWitness.establishedAge`（120 秒）。"被看到"有两种：Hook 上报它的那一刻；或巡检发现它仍然存活的那一刻
  （`LocalAgentConnector.establishAgentProcess(id:_:)`）。后一种是必要的：Gemini、Copilot、Kimi、Qwen 在一轮任务中间不发 Hook，
  Claude Code 等待提示时也不发，它们的最后一次 Hook 往往落在进程刚启动的时候。120 秒长于任何一次 Hook 的最长等待（95 秒），
  为某一次 Hook 临时启动的辅助进程活不到这个岁数，它的退出不结束任何会话。连接器按会话记录见证是否已确立：
  同一进程（pid 与启动时间都相同）一旦确立即保持，换了进程重新计。
- **确已退出**（`AgentProcessWitness.state(of:)` → `.alive` / `.gone` / `.unknown`）：该 pid 已不存在、只剩待回收的僵尸、
  或 pid 相同但启动时间不同（pid 被复用）为 `.gone`；`sysctl` 调用本身失败为 `.unknown`，**永不**作为结束会话的依据。
  内核对不存在的 pid 返回成功且无条目，据此区分"不存在"与"查询失败"。
- **范围不变**：仍只检查上报过 TTY 的 running / waiting 会话，来源仍是 `terminalLivenessSources`（不含 Codex、Hermes、OpenClaw）。
  没有上报终端的会话（桌面端宿主）不参与：此处不了解这类宿主如何保留进程，不把它的进程结束读作会话结束。
- **API 变更**：
  ```swift
  public enum AgentProcessWitness {
      public enum State: Equatable, Sendable { case alive, gone, unknown }
      public static let establishedAge: TimeInterval            // 120
      public static func isEstablished(_ identity: AgentProcessIdentity, reportedAt: Date) -> Bool
      public static func state(of identity: AgentProcessIdentity) -> State
      public static func isAlive(_ identity: AgentProcessIdentity) -> Bool   // 保留
  }
  public struct LocalAgentConnector.TerminalLivenessCandidate {
      public let agentProcessIsEstablished: Bool                 // 新增
  }
  public actor LocalAgentConnector {
      public func establishAgentProcess(id: String, _ process: AgentProcessIdentity)   // 仅当会话仍上报这个进程
  }
  // TaskStore（内部）：sweepVacantTerminals(now:verdict:agentState:)，原 agentIsAlive 注入点改为三态的 agentState
  ```
- 仍然只读元数据（pid、短名、父进程号、启动时间），不读参数、环境或终端内容，不落盘。
- **已知限制**：
  - 进程从未在运行满 120 秒之后被看到（既没有那时的 Hook，也没有被巡检看到存活）就被杀、且终端仍在使用时，
    仍要等终端空出来或 24 小时 TTL。巡检只看静默超过 45 秒的会话，所以大致是启动后两到三分钟内被杀的 Agent。
  - 会话在同一终端被新进程接续时，新进程的第一个带见证的 Hook 会更新见证。在那之前，若旧进程已退出且会话静默超过 45 秒并经过两个周期，
    会话会先被结束，随后由新事件重新建立；新进程的事件若读不出见证（内核查询失败），旧见证会一直保留，同样可能如此。
  - 规则假定 Hook 由 Agent 进程自己（经 shell）启动，见证就是会话自己的进程。若某个 Agent 改由另一个常驻进程运行 Hook，
    该进程重启会让仍然存活的会话被结束。当前支持的各家终端 Agent 不是这样。
  - 进程年龄按墙上时钟算，包含睡眠时间和时钟向前的调整；跨越睡眠的进程可能提前被视为已确立。对真正的 Agent 进程这无害。
  - 未用真实被杀的 Agent 做真机验证。

**输入法组字时，Esc 归输入法**

- **问题**：岛展开且 Dev Island 为活动 App 时，本地按键监视器会吞掉所有 Esc 并收起岛。在理由编辑框或答案编辑框里用输入法
  组字时按 Esc 取消候选，岛却被收起，组字状态还留在编辑框里。
- **规则**（`IslandEscapeKeyPolicy.collapsesIsland(firstResponder:)`）：键盘焦点所在的响应者是 `NSTextInputClient`
  且 `hasMarkedText()` 为真时，这次 Esc **原样放行**，由输入法处理（拼音等输入法会丢弃候选，已写的文字不变），岛不收起；
  下一次 Esc（没有组字）照常收起。监视器的全部行为在 `IslandEscapeKeyPolicy.localMonitorResult(for:keyWindow:collapse:)`。
  其余情况不变：`Esc` 仍然只收起岛，绝不作出 Allow、Deny、Approve、Reject 或 Submit 决策。
- 适用于 Dev Island 自己窗口里的所有文本输入（岛内编辑框、设置窗口的文本框），因为判断看的是按键事件所在窗口的第一响应者。
- **已知限制**：
  - 别的 App 为活动 App 时，全局监视器看不到那个 App 是否在组字，Esc 仍会收起已展开的岛。
  - 只认 marked text。有候选窗但没有 marked text 的情形（联想候选、长按重音弹窗）Esc 仍会收起岛。
  - 会"先上屏再把 Esc 转交给 App"的输入法（如韩文两套式、死键）放行后，Esc 会走窗口自己的取消动作：岛的窗口没有取消动作，
    也没有不带 ⌘ 的决策快捷键，所以不会作出任何决定；历史窗口的"完成"按钮会被触发，与岛收起时按 Esc 的效果相同。
  - 测试用真实 `NSTextView` 的 marked text 驱动，不代替真实系统输入法的验收。

## Claude Code 用量：经状态栏命令接收限额（v7.2.19 新增）

- **数据来源**：Claude Code 公开文档的状态栏输入（<https://code.claude.com/docs/en/statusline>）。Claude Code 每次响应后
  把一份 JSON 经 stdin 交给 `statusLine.command`，其中 `rate_limits.five_hour` 与 `rate_limits.seven_day` 各含
  `used_percentage`（0–100）与 `resets_at`（Unix 秒）。该字段只对 claude.ai 的 Pro / Max / Ultra 订阅存在，且要等会话
  收到第一次 API 响应之后。这是唯一有文档的来源；Dev Island **不读取 Claude Code 的登录凭据、钥匙串或任何账号接口**，
  本功能不发起任何网络请求。没有这份数据时显示"正在等待 Claude Code"，绝不估算。
- **默认关闭**。设置 › 用量与限额 的开关"Claude Code 用量"对应 `UserDefaults` 键
  `devIsland.usage.claudeStatusLineEnabled`（缺省 `false`），与 Codex 的 Local Usage Insights 相互独立。关闭时监听端
  不保留、也不应答任何状态栏请求。
- **对 Claude Code 设置的改动**（`ClaudeStatusLineInstaller`）：只改用户自己的 `~/.claude/settings.json`，改动的值只有
  `statusLine.command`（原先没有状态栏时是整个 `statusLine` 条目），`padding`、`refreshInterval` 等其余键的值不变。
  与连接 Hook 时一样，文件是**整体重新写出**的：键按字母排序、缩进与数字写法被规范化（例如 `0.05` 可能写成更长的小数），
  关闭开关不会恢复原来的排版；文件不存在时会被创建。写入是读后比对的原子替换，文件在读写之间变了就失败而不覆盖。
  安装前先确保启动器文件存在且为当前版本。
  - 原先没有状态栏：写入
    `"${HOME}/Library/Application Support/island-app/bin/dev-island-hook" --route /usage/claude-code --event StatusLine --port 7824 2>/dev/null || true`。
    启动器把岛的应答（一行，如 `5h 24% | 7d 41%`）打印为状态栏；App 未运行时不打印任何内容。
  - 原先已有状态栏：命令被替换为包装行
    `dev_island_in=$(cat); { printf '%s\n' "$dev_island_in" | <启动器调用>; } >/dev/null 2>&1 & printf '%s\n' "$dev_island_in" | eval '<原命令>'`。
    原命令的文本不变，由同一个 shell 经 `eval` 运行，拿到同一份 JSON，输出与退出码不变；交给岛的那一份在后台运行、输出全部丢弃，
    Claude Code 不等待它；Dev Island 或其启动器不存在时原状态栏照常运行。与直接运行相比有三处差别：输入末尾的换行被规范为恰好一个；
    原命令运行在管道的子 shell 里而不是被 shell 直接替换执行；`$!` 指向后台那一份。
    原命令以单引号转义嵌入，转义按 Unicode 标量逐个进行、比较按字节进行（引号后跟组合字符时 Swift 视其为一个字符，
    按字符处理会漏掉这个引号），能从包装行精确还原，不需要另存任何状态。
  - 关闭开关即还原：包装行恢复为原命令；自有行则移除整个 `statusLine` 条目（连同用户之后加进去的其他键）。
  - 不处理的情形：不是 `{"type":"command","command":<字符串>}` 的形状、空命令、超过 8 KiB 或含 NUL 的命令（`unsupported`）；
    提到本功能路由但不是 Dev Island 写出的行（`modified`，安装与卸载都拒绝改动；它仍会调用 Dev Island，所以开关仍可打开或关闭
    对它的接收）；无法解析为 JSON 对象的设置文件（`unreadable`）。
  - 只在用户操作时改动设置：开关、"重新连接"、"移除"。状态栏被其他工具或用户改走后只报告"未连接"，**绝不自动加回**。
  - 项目级或受管设置里的 `statusLine` 在 Claude Code 中优先于用户设置，Dev Island 不触碰；使用它们的会话不上报限额。
- **启动器**新增 `/usage/claude-code` 路由（事件名必须是 `StatusLine`，端口必须是数字，否则直接退出）：用与 Hook 相同的协议头和
  私有授权头文件把 stdin POST 到回环监听端，1 秒超时。无论应答方是谁，应答只保留可打印 ASCII、至多 120 字节后输出。
  启动器的参数循环同时修正：选项缺少取值（如行尾只剩 `--port`）时不再空转，而是直接结束；此修正对所有 Hook 路由生效。
- **监听端**新增 `POST /usage/claude-code`：来源校验与 Hook 路由相同（拒绝带 `Origin` 的请求，要求 `X-Dev-Island-Hook: v1`
  与授权头）；请求体上限 256 KiB；不经主线程；应答是上述一行文本或空。应答里只有**该会话自己上报了的窗口**（数值取已知的最佳值），
  因此没有订阅限额的会话（例如使用 API key 的会话）不会被显示别的会话的限额。测试用监听端各有自己的存储，不影响 App 的显示。
- **解码与合并**（`ClaudeStatusLineReport`、`ClaudeUsageAccumulator`，纯内存、不写盘、不记日志）：
  - 只解码 `rate_limits.five_hour`、`rate_limits.seven_day`、`session_id` 与 `cost.total_api_duration_ms`。状态栏输入里的目录、
    模型、会话名称、费用等字段不建模；`spend_limit` 不解码。字段类型不符按缺失处理，不连累其余字段；超过 100 的百分比按 100（已达上限）处理。
  - 状态栏输入不带时间，而 Claude Code 会因用户设的计时器、提示缓存到期、模式切换等原因重跑状态栏，闲置会话会重复它上一次响应时
    的旧数字。因此：同一会话的 `total_api_duration_ms` 相对它上一份上报**变大**了，才算**新响应**，数值按原样采用（包括变低）；
    其余上报（首次见到的会话、重复上报、API 用时变小的乱序或重新开始的上报）只能抬高同一窗口的用量或带来更晚的窗口，不能降低已有数字；
    `observedAt` 只在新响应或数字变化时前进。
  - 没有被新响应证实的变化计入 `unconfirmedChanges`（只增不减）。这类变化可能是旧消息（例如开始接收时已经在运行的会话），
    **不得据此提醒**：控制器见到该计数变化就让提醒策略从当前快照重新建立基线。
  - 窗口以 `resets_at` 识别：相差 60 秒以内算同一窗口并沿用已持有的重置时间；已过期、或晚于"现在 + 窗口时长 + 15 分钟"的窗口不接受；
    在一次新响应或改变了数字的上报之后，已过期且未再出现的窗口被移除。至多记住 64 个会话的标识与 API 用时（仅内存）。
  - 结果是 `AgentUsageSnapshot(provider: .claudeCode)`：5 小时窗口为 `primary` / 300 分钟，每周窗口为 `secondary` / 10,080 分钟。
- **公开 API**：

  ```swift
  // IslandCore
  public struct AgentUsageSnapshot {
      public enum Provider: String, Codable, Hashable, Sendable { case codex; case claudeCode = "claude-code" }
  }
  public final class ClaudeStatusLineUsageStore: @unchecked Sendable {   // 内部以锁保护
      public static let shared: ClaudeStatusLineUsageStore
      public struct Reading: Equatable, Sendable {
          public let snapshot: AgentUsageSnapshot?
          public let unconfirmedChanges: Int
      }
      public var snapshot: AgentUsageSnapshot? { get }
      public var reading: Reading { get }                              // 快照与计数一次读出
      public var isEnabled: Bool { get }
      public func setEnabled(_ enabled: Bool)                          // 关闭即清空
      public func setChangeHandler(_ handler: (@Sendable () -> Void)?) // 任意线程回调
  }
  public enum ClaudeStatusLineInstaller {
      public enum State { case absent, foreign, installed(wrapsExisting: Bool), modified, unsupported, unreadable }
      public static func state(settingsURL: URL? = nil) -> State
      public static func install(settingsURL: URL? = nil) throws       // 幂等
      public static func uninstall(settingsURL: URL? = nil) throws     // 幂等，只动 Dev Island 自己写的行
  }
  // IslandAppLib
  @MainActor public final class ClaudeUsageController {
      public static let shared: ClaudeUsageController
      public var isEnabled: Bool { get }
      public var snapshot: AgentUsageSnapshot? { get }
      public var connection: ClaudeStatusLineInstaller.State { get }  // 开关开启时在启动与唤醒后读取，另在设置页询问时读取；不定时读取
      public var editFailed: Bool { get }
      public var referenceDate: Date { get }
      public func start()
      public func stop()
      public func setEnabled(_ enabled: Bool)   // 开：安装成功（或该行为 modified）后才开始接收；关：立即停止接收，再还原设置
      public func reconnect()
      public func removeLeftover()
      public func refreshConnection(forgettingFailure: Bool = false)   // 设置页重新打开时忘掉上一次失败
      public func refreshPresentationClock()
  }
  ```
- **提醒**：`UsageAlertPolicy.Alert` 新增 `provider`。每个供应方各有一份策略与一组通知槽位，互不替换、互不清除；Claude Code 的提醒
  要求 `devIsland.usage.claudeStatusLineEnabled` 与 Usage Alerts 同时开启。阈值、15 分钟新鲜度、静默基线
  （enable / wake / threshold-change）与"新周期"证据规则同 Codex；此外任何未被新响应证实的变化都重新建立基线，
  所以开启或重启时已经越过阈值的用量不会被补报。通知副标题是供应方名称，正文仍只有窗口与数字。
  测试通知在任一用量开关开启时可用；任一供应方的提醒开启时才会向 macOS 请求通知权限。
- **显示**：岛的用量摘要与设置页为每个已开启的供应方各显示一组窗口。快照超过 15 分钟显示为旧快照，重置时间已过的窗口显示为等待新数据；
  显示时钟只更新新鲜度，不读取任何东西、不产生提醒。
- **已知限制**：
  - 只有终端里的 Claude Code 上报；Claude Desktop、IDE 扩展面板与 `claude -p` 没有状态栏，不上报。
  - 数字来自 Claude Code 最近一次 API 响应。在 claude.ai 或别的设备上的用量，要等本机下一次响应才反映。
  - 快照只在内存里：App 重启后为空，直到下一次上报；重启后第一份来自闲置会话的上报会被当作当前数据一次（显示如此，但不会据此提醒）。
  - "新响应"的判断依赖该会话上一份上报已经送达。若那一份丢失（超时、App 正在重启），之后的重复上报会被当作新响应，
    它较旧的数字会一直显示到任一会话的下一次响应为止。
  - 新鲜度按整份快照计：一个窗口的数字变化会让另一个窗口也显示为刚更新。
  - 没有账号身份：切换账号后，数字属于最近上报的那个账号。
  - Dev Island 独占状态栏时，Claude Code 会隐藏一部分自带的页脚提示（它对任何自定义状态栏都这样），没有限额可报的会话里这一行是空的。
  - 状态栏设置只随开关变化：退出或删除 App、"全部断开"都不会移除它。删除 Dev Island 之前应先关闭开关；否则包装行里的原状态栏仍照常运行，
    Dev Island 独占的那一行则一直为空。
  - 被包装后，Claude Code 取消一次状态栏运行时发出的信号到达的是包装 shell，而不是用户的命令；用户的命令会自行跑完。
  - 用户若设置了很短的 `refreshInterval`，每次重跑都会多启动一次后台转发（sh、启动器、curl）。
  - `disableAllHooks`、`allowManagedHooksOnly` 或尚未信任的工作区会让 Claude Code 不运行状态栏，这时没有数据。
  - 包装行假定 Claude Code 用 POSIX 风格的 shell 运行状态栏命令（与既有 Hook 行的 `|| true` 假定相同）；已在 sh、bash、zsh、dash 下测试。
  - 启动器经真实监听端的往返有测试；真实 Claude Code 会话的上报未做真机验证。

## Terminal 与 Ghostty 的标签页精确跳转：用户开启的"自动化"（v7.2.18 新增）

- **默认关闭**。设置 › 通用 › 灵动岛 的开关"跳转到确切的终端标签页"写入 `UserDefaults` 键
  `island.terminalTabAutomation`（缺省 `false`，只有存入的布尔 `true` 才算开启）。关闭时既不向 macOS 查询授权，
  也不向任何终端发送 Apple 事件；设置页同样只在开关打开时读取授权状态。
- 开启后由 macOS 对每个终端各询问一次是否允许 Dev Island 控制它。**该同意由系统给出且粒度粗**：它覆盖该终端
  脚本字典提供的一切（Ghostty 的字典含 `input text`、`send key`、`perform action` 等），而不只是选标签页；用户可在
  系统设置 › 隐私与安全性 › 自动化 中撤回。Dev Island 实际发送的只有 `TerminalAutomationNavigator` 中的两段常量
  脚本，测试逐行固定了其中面向终端的语句。
- `TerminalAutomation`（public）：`preferenceKey`、`supportedBundleIdentifiers`（`com.apple.Terminal`、
  `com.mitchellh.ghostty`）、`Permission`（`granted` / `denied` / `undetermined` / `notRunning` / `unknown`）、
  `permission(forProcess:)` 与 `permission(forBundleIdentifier:)`（`AEDeterminePermissionToAutomateTarget`，
  `askUserIfNeeded = false`，**从不弹窗**；在独立线程执行，1 秒未返回记为 `unknown`，点击不再等它）、
  `requestPermissionForRunningTerminals()`（打开开关时对正在运行的受支持终端逐个请求；每个终端之前重新读取
  开关，用户在第一个提示期间又关掉开关时不再询问下一个；同一终端进程同一时间至多一个请求）、`systemSettingsURL`。
- Terminal：`focustab(设备)` 读取每个窗口的 `id` 与其各标签页的 `tty`，找到与会话设备相同的标签页后设
  `selected`，窗口已最小化则还原，再设 `frontmost`。**只按设备匹配**；会话没有上报 TTY 时不询问。
- Ghostty：`listterminals()` 读取每个 terminal 的 `id`、`working directory` 与 `tty`（`tty` 在已发布的 1.3.1 中
  不存在，上游主干已加入；读取失败时留空），至多 512 个；`focusterminal(id)` 执行 `focus`，该命令本身会把
  Ghostty 带到前台。匹配规则：只要有任一 terminal 报告了设备，就只按设备匹配且必须唯一，文件夹不得顶替；
  全部不报告设备时，仅当**每个 terminal 都报告了文件夹、且恰有一个**位于会话文件夹才选中。文件夹比较前统一为
  绝对路径并解析符号链接。**按文件夹只是推断**：会话在其标签页 shell 所在目录之外启动时（子目录、worktree）
  找不到；此时若恰有另一个标签页独处于会话文件夹，被选中的是那个标签页。
- 两段脚本不读取标签页显示的内容、历史或标题，不输入，不执行、关闭或新建任何东西。上报的值作为 Apple 事件的
  参数传入（`ascr` / `psbr` 子程序事件），绝不拼入脚本文本；设备限定为 `/dev/tty` 加字母数字，文件夹不发送。
  读到的设备、文件夹与 id 只用于这一次比较，不保存、不记录。
- **主线程与时限**：`NSAppleScript` 只能在主线程运行，脚本期间 App 界面停顿。对终端的每次询问至多等 1 秒，
  任何一次超时即终止脚本（`try` 不吞超时），所以终端停止应答时停顿约 1 秒后只激活 App。没有总时限：终端很慢
  但仍在应答时，耗时随窗口与标签页数增长（Terminal 每窗口 2 次询问，Ghostty 每个 terminal 3 次）。已编译脚本按
  终端进程缓存，终端重启后重新编译。
- 顺序（沿用 `selectTab` 注入点，其签名改为接收 `AgentTask`）：仅当解析出的宿主就是会话上报的终端、它是
  Terminal 或 Ghostty、且会话不在 tmux、GNU screen 或 Zellij 内（新增 `SessionJumpContext.isInsideMultiplexer`：
  复用器内的设备是复用器自己的，显示它的那个标签页的文件夹则是复用器启动处）。先查授权（不弹窗）：`granted`
  才运行脚本；`undetermined` 时让 macOS 在后台询问，**本次点击不等待**、只激活 App；`denied` / `notRunning` /
  `unknown` 只激活 App。每次发送前重新确认该进程仍在且仍是该终端——脚本按包标识寻址，终端若已退出会被重新
  启动。成败不影响随后的 App 激活；取消后不再发送。
- 设置中开关打开时显示"终端访问权限"一行：每个终端的当前状态（已允许 / 未允许 / 尚未询问 / 未运行 / 无法检查）；
  仅在被拒绝时提供"打开系统设置"，因为 macOS 不会再次询问。较慢的旧读取不会覆盖较新的结果。
- 声明：`Info.plist` 新增 `NSAppleEventsUsageDescription`，并随 `en` / `zh-Hans` 的 `InfoPlist.strings` 本地化
  （英文须与 `Info.plist` 一致，由测试固定）；发布签名新增 `scripts/release/DevIsland.entitlements`，其中只有
  `com.apple.security.automation.apple-events`。加固运行时下没有它 macOS 连询问都不会出现；它本身不授予任何
  访问。`release.yml` 签名后校验该权利存在，"Codesign with Developer ID" 步骤的固定哈希随之更新。本地 ad-hoc
  构建不启用加固运行时，无需该权利。
- **已知限制**：TTY 设备名会被系统复用，会话的标签页关闭后若新标签页拿到同一设备，被选中的是新标签页；
  读取与选中之间的几毫秒内有标签页关闭时，按位置的引用可能落到相邻标签页；Ghostty 在报告设备之前只能按文件夹
  推断；同一终端有多个进程时，查询授权的是首个匹配进程，脚本则由系统按包标识投递；终端在运行中自我升级后，
  AppleScript 自身的术语缓存是否更新未验证，新属性可能要到 Dev Island 重启后才可见；OpenCode 会话不带设备，
  Hermes CLI 会话带设备、同样按设备匹配。
- **验证范围**：脚本用到的每个术语都已对照本机 Terminal（macOS 27.2）与 Ghostty 1.3.1 的脚本定义文件（sdef）
  由测试核对；两段脚本对这两份字典编译通过，但编译只说明语法，因为 AppleScript 把未知单词当作变量接受。
  步骤顺序、授权分支、匹配规则与参数传递由测试覆盖，测试不向其他应用发送 Apple 事件。**未做真机验证**：真实
  选中标签页需要用户在 macOS 提示中点"允许"；Terminal 的 `tty` 取值格式、`selected` / `frontmost` 的实际效果、
  Ghostty 的 `focus` 效果与其 `tty` 的取值格式均未实测。

## 终端标签页精确跳转：无需系统权限的四家（v7.2.17 新增）

- 依据（2026-11-14 核对，均为厂商一手资料）：iTerm2 [URL scheme](https://iterm2.com/documentation-url-scheme.html)
  "Brings a specific session to the front…The sessionid parameter takes the value of the session's
  ITERM_SESSION_ID"（处理器自 v3.5.0 起存在，只匹配无斜杠的 `iterm2:reveal`）；Warp 更新日志 2026.05.27 与源码
  `focus_env.rs` 的 `WARP_FOCUS_URL`（公开 URI 文档尚未收录）；WezTerm
  [`cli activate-pane`](https://wezterm.org/cli/cli/activate-pane.html) 与 `WEZTERM_UNIX_SOCKET`；kitty
  [remote control](https://sw.kovidgoyal.net/kitty/remote-control/) 的 `focus-window --match id:`。
  **四家终端均未在开发机安装，未做真机验证**；验证范围是校验、参数、顺序与桩工具进程测试。
- 托管启动器新增 9 个可选请求头：`X-Dev-Island-ITerm-Session`（`ITERM_SESSION_ID`）、
  `X-Dev-Island-Warp-Focus`（`WARP_FOCUS_URL`）、`X-Dev-Island-WezTerm-Pane` / `-WezTerm-Socket`
  （`WEZTERM_PANE` / `WEZTERM_UNIX_SOCKET`）、`X-Dev-Island-Kitty-Window` / `-Kitty-Listen` / `-Kitty-PID`
  （`KITTY_WINDOW_ID` / `KITTY_LISTEN_ON` / `KITTY_PID`）、`X-Dev-Island-Term`（`TERM`），以及
  `X-Dev-Island-Multiplexer`（`STY` / `ZELLIJ` 存在时只发固定词 `screen` / `zellij`，不发其值）。
  启动器内容变更由监听器启动时自动修复，无需重新连接。只有托管启动器发送这些头：OpenCode 插件与 Hermes
  原生观察者不发送，它们的会话没有标签页目标。
- **启动器头注入防护**：curl 按字节发送 `-H` 文本，含换行的环境变量值可结束头部并夹带另一个请求。启动器在
  使用前对 `launcherHintVariables` 中的每个变量执行 `case "${NAME:-}" in *[[:cntrl:]]*) NAME= ;; esac`，
  含任何控制字符的提示整体丢弃；不派生进程。此前的 4 个终端头同样受保护。
- 新类型 `TerminalTabTarget`（`iTermSession` / `warpSession` / `wezTermPane` / `kittyWindow`）与
  `SessionJumpContext.terminalTab`。只读取**宿主终端自己的**标识（按 `terminalBundleIdentifier` 判定），
  其他终端继承来的变量一律不信；出现任何 tmux、GNU screen 或 Zellij 迹象时为 `nil`（复用器内的变量属于
  其 server 启动时的标签页）。kitty 不设置 `TERM_PROGRAM`：当 `TERM == "xterm-kitty"` 且带有合法的
  `KITTY_WINDOW_ID` 与 `KITTY_PID` 时，宿主判定为 kitty（即便继承了别的终端的包标识；自称
  `net.kovidgoyal.kitty…` 的变体保持原样）。校验：iTerm `w<1–6 位>t<…>p<…>:<UUID>` ≤64 字节；Warp `<warp|warppreview|warposs|warpdev|
  warplocal>://session/<32 位小写十六进制>`，不接受其他任何 URL 形态；WezTerm/kitty 的 id 为 1–9 位数字，
  socket 为已规范化的绝对路径 ≤900 字节且无控制字符；kitty 只接受 `unix:` 地址且必须带 `KITTY_PID`。
  与 `jumpContext` 其余字段一样仅存内存，不进入 SQLite、历史、日志或诊断。
- `TerminalTabNavigator`（内部）在点击时只面向**承载该会话的终端、且它仍在运行**。进程级绑定只对 WezTerm
  与 kitty 成立（见下）；iTerm2 与 Warp 的链接投递给该应用包，由 Launch Services 选定接收进程：
  - iTerm2：版本 ≥3.5 且应用包声明了 `iterm2` scheme 时，打开 `iterm2:reveal?sessionid=<值>`。
  - Warp：应用包声明了该链接的 scheme 时原样打开（各渠道 scheme 不同，Stable 不接 Preview 的链接）。
  - 两者都用 `NSWorkspace.open(_:withApplicationAt:)` 投递给该应用包，`createsNewApplicationInstance = false`、
    `promptsUserIfNeeded = false`，不经默认处理程序，不另起新实例（复用正在运行的那一个）。投递前用
    `NSRunningApplication(processIdentifier:)` 重新确认进程仍在；若终端恰在确认与投递之间退出，Launch
    Services 会重新启动它，该次结果不计为成功。终端在 Hook 之后重启过时，链接会交给新进程，新进程不认识
    该会话标识而忽略它。
  - WezTerm：socket 文件名必须是 `gui-sock-<正在运行的 WezTerm pid>`，运行包内
    `wezterm cli --no-auto-start activate-pane --pane-id <N>`，环境带 `WEZTERM_UNIX_SOCKET`。
    **已知限制**：该命令只在窗格所属窗口内切换标签页与窗格，WezTerm 没有无需权限的方式把那个 OS 窗口
    提到最前；开着多个 WezTerm 窗口时，随后的 App 激活带到前台的可能是另一个窗口。
  - kitty：`KITTY_PID` 必须等于正在运行的 kitty pid，运行包内
    `kitten @ --to unix:<socket> --use-password=never focus-window --match id:<N>`。需要用户配置 unix 监听
    socket（kitty.conf 的 `listen_on unix:…` 或 `--listen-on`）并允许远程控制（`yes` / `socket` /
    `socket-only`）；只开 `allow_remote_control` 而无监听 socket 时没有目标，仅激活 App。
    `allow_remote_control password` 模式不支持（有 socket 但请求被拒，仅激活 App）。
  - WezTerm / kitty 的 socket 只按上述文件名 / pid 规则与"当前用户所有的 socket"校验，不另行确认由该进程持有。
  - 同一终端有多个进程时（`TerminalTabTarget.hostProcessIdentifier`：kitty 的 `KITTY_PID`、WezTerm socket
    名中的 pid），被询问并被激活的是标识所指的那个进程；该 pid 只在已匹配包标识的进程之间做选择。
  - 工具取自应用包 `Contents/MacOS/`，解析符号链接后仍须位于该目录内，为 root 或当前用户所有、组/其他不可写的
    可执行普通文件；socket 必须是当前用户所有的 socket。经 `BoundedChildProcess` 运行：仅参数、不经 shell、
    2 秒截止、输出 ≤4 KiB、独立进程组；子进程只继承 PATH、TMPDIR、HOME 与语言环境。
- 顺序（`SourceAppResolver.activateAppAwaitingHandoff` 新增 `selectTab` 注入点）：仅当解析出的宿主就是会话
  上报的终端时才执行；有 tmux 精确目标时只选 tmux 窗格、不选标签页；标签页步骤的成败**不影响**随后的 App
  激活；取消后既不执行该步骤也不激活。这四家不使用"自动化"（Apple Events 授权）或辅助功能权限。
- Terminal.app 与 Ghostty 的标签页选择需要"自动化"授权，自 v7.2.18 起作为默认关闭的显式开关提供（见上节）；
  VS Code 系与 Zed 只能到窗口。

## 复审修复：审批安全、快捷键、预览与判活（v7.2.16）

对 v7.2.12–v7.2.15 四次提交做了对抗式复审，确认 17 处缺陷，本节是修复后的现行契约；与之冲突的旧条目已在
原处改写。

**文件改动预览只在能交代全部输入时出现**
- `AgentFileChange` 仅当 `tool_input` 的**全部**顶层键都属于
  `file_path` / `path` / `old_string` / `new_string` / `edits` / `content` / `replace_all` / `description`
  时才构造，且必须恰好有一个路径键、恰好一种形状（`old_string`+`new_string`、`edits[]`、`content` 三选一）；
  `edits[]` 每项只允许 `old_string` / `new_string` / `replace_all`。带有其他键的输入（MCP 工具的
  `owner`/`repo`/`branch`、`mode`、`expected_replacements`、NotebookEdit 的 `notebook_path`/`cell_id`/
  `edit_mode` 等）**不产生预览**，审批卡照旧显示原始输入 `detail`。预览取代原始输入，因此宁可不显示，
  也不显示不完整的内容。
- `replace_all` 必须是布尔值（否则无预览）。新增 `editCount` 与 `editsReplacingEveryOccurrence`：任一编辑
  为"全部替换"时，卡片在文件名下以提醒色写明"替换文件中所有匹配之处"（部分编辑如此时写明数量），
  VoiceOver 同样读出。行数仍是单次出现的行数。
- `edits[]` 不再只读前 32 项：全部计入 `addedCount` / `removedCount`，显示不下的计入 `hiddenLineCount`。
- 换行按 `Character.isNewline` 切分，CRLF、单独 CR 与 LF 各算一次行尾。行只显示文本、不显示行尾，
  因此一次编辑的新旧两侧必须只用**同一种**行尾，否则无预览（如 CRLF 改 LF）。只有一侧以行尾结束时，
  该行尾保留为一个空的末行，显示为新增或删除的一行。行是否相同按 **UTF-8 字节**比较（规范等价的
  不同字符算改动）。任何一处编辑若没有任何新增/删除行（新旧相同、或差异无法用行表示），整个请求无预览。
- 删除行与新增行**逐行配对**：与它在改动块顶部或底部等距的那一行（行数相等时即同一行），取共享前缀更长者。
  成对的行超过 240 字符或 960 UTF-8 字节时，窗口取在两者**首个差异处**之前至多 40 字符且至多 240 字节处，
  被截的一侧加"…"，差异本身总在窗口内。路径另有 1,024 字节上限（一个字符可带任意多组合符号）。
- VoiceOver 摘要为"文件名：新增 N 行，删除 M 行，位于 <目录>，<整文件写入或全部替换的说明>"。

**审批卡布局与快捷键**
- 审批卡测量"卡片高度 − 阅读区高度"，把阅读区上限设为
  `min(210, max(60, panelTaskListMaxHeight − 4 − 其余部分))`（`ActionRequestReadingMetrics.cap`），
  使"始终允许"、其规则说明、"拒绝 / 仅允许一次"与理由入口在长命令下仍全部位于 320 pt 列表内。规则说明
  原样显示、不截断，超过约三行时在原位滚动。
- 理由入口的快捷键为 **⌃R**（v7.2.51 起；此前为 ⌘R）。D 上的任何组合键都不绑定：`⌥⌘D` 是 macOS 的
  "开关程序坞隐藏"。
- 理由编辑框**不绑定 Esc**：`Esc` 仍然永远只收起岛（草稿保留，重新展开后仍在）。"取消"只能点击。
  例外仅有输入法组字时的那一次 Esc，它归输入法（v7.2.20）。
- 聚焦的理由编辑框、问题的自由文本编辑框都对**自己所在的卡片**响应 ⌘↩，不论该卡是否为主请求。
  SwiftUI 会先解析已绑定的快捷键、后询问聚焦的编辑框，因此任一卡片上有打开的理由草稿
  （`DenialReasonDraftCache.hasOpenDraft(otherThan:)`）或处于自由文本作答的问题
  （`QuestionAnswerDraftCache.hasFreeTextOpen(otherThan:)`）时，其他所有卡片都不绑定面板快捷键，
  并在列表顶部写明"正在另一张卡片上书写回复，快捷键已暂停"。打开后留空的理由编辑框随面板收起而关闭。
- **快捷键暂扣**（`RequestShortcutHold`）：请求不是由用户在面板内处理而离开队列时（过期、在 Agent 侧
  已回答、会话结束），所有审批卡暂不绑定面板快捷键。普通情况暂扣 2 秒；若离开的请求正在被书写
  （理由草稿打开，或问题处于自由文本作答），则一直暂扣到用户点击列表顶部的那行说明、在面板内作答
  （含"在 Claude 中继续"）或收起后重新展开面板为止；面板内的其他点击不解除暂扣（它可能正落在消失的
  编辑框原处）。用户在面板内或用系统级快捷键作答导致的离开不暂扣，连续处理多个请求仍然即时。
- 系统级快捷键（v7.2.51 起为 `⌃Y` / `⌃N`）同样受保护：`TaskStore.frontActionRequestLeftUnattendedAt` 记录队首请求
  最近一次**自行离开**的时间（过期、Agent 侧撤回或会话结束；用户作答或"在 Claude 中继续"不算）。
  `GlobalDecisionShortcutPolicy.action(for:in:frontLeftUnattendedAt:now:)` 在其后 2 秒内只展开岛、不作决定。
- `AgentDenialReason` 只拒绝真正的控制码（Unicode 类别 Cc，换行与制表符除外）；格式字符（ZWJ 表情、
  波斯语 ZWNJ、零宽空格等）是普通文本。但用户看不见的内容不能当作用户的话发出：理由必须至少有一个
  可见字符（既非空白也非 default-ignorable），且标签字符（U+E0000–U+E007F）只允许出现在旗帜序列中。
  单独的 CR 归一为换行。草稿非空却无法发送时，编辑框下方写明原因。

**会话标题**
- 携带 `sessionTitle` 的事件不参与被动队列合并（`isReplaceableState` 为 `false`），按序送达。
- 提示词只读前 16 KiB，切点落在字符边界；被切断的最后一行丢弃（整段只有一行时保留并加"…"），
  标题中不会出现 U+FFFD 或半行文本。
- 没有项目标题行的"等待中"会话行显示"项目 · 会话标题"。

**终端判活的进程见证**
- 托管启动器新增请求头 `X-Dev-Island-Agent-PID: $PPID`。监听器在 Hook 仍在进行时用
  `sysctl KERN_PROC_PID` 读取该进程及至多 3 级祖先的短名、父进程号与启动时间，取最近的非 shell 进程为
  `AgentProcessIdentity`（pid + 启动时间），仅存内存，随会话丢弃。
- `sweepVacantTerminals` 在终端判定为 `vacant` 时，若该进程仍存在且启动时间相同，则视为 `occupied`
  （不结束、清零计数）。v7.2.15 时见证只能保留会话、不能结束会话；**自 v7.2.20 起**，已确立的见证进程确已退出
  可以在终端仍被占用时结束会话（见 v7.2.20 一节），当时记录的"被杀的 Agent 只能等 24 小时 TTL"由此解决。
  读不到或尚未确立的见证仍完全按 v7.2.12 的终端规则处理。

## 拒绝附理由与会话标题（v7.2.15 新增）

- 依据：官方 [Hooks](https://code.claude.com/docs/en/hooks)（2026-11-07 获取的 `hooks.md` SHA-256 同 v7.2.14，
  `55757f0fbe69bc20bb184c53c41f9d606e15bb4f8c3cd2a9b088c06b4357b906`）：`PermissionRequest` 的 `decision.message`
  "For `deny` only: tells Claude why the permission was denied"；`PreToolUse` 的 `permissionDecisionReason`
  "For `deny`, shown to Claude"；`UserPromptSubmit` 输入带 `prompt`，`SessionStart`/`UserPromptSubmit` 在用户
  设过自定义名称时带 `session_title`。Codex 官方 Hooks 文档的 PermissionRequest 拒绝示例同样使用 `message`，
  并声明 `updatedInput`/`updatedPermissions`/`interrupt` 会失败关闭。
- 新类型 `AgentDenialReason`：用户写给 Agent 的理由。去掉首尾空白、`\r\n` 归一为 `\n`；为空、超过
  1,000 字符或 4,000 UTF-8 字节、或含换行/制表符以外的控制码（类别 Cc；格式字符允许，见 v7.2.16）时为 `nil`（**拒绝而不截断**）。只随这一次
  决定发送一次，不保存、不记日志、不进入通知或诊断。
- 新响应 `AgentActionResponse.permissionDeniedWithReason(AgentDenialReason)` 与
  `.planRejectedWithReason(AgentPlanReview, AgentDenialReason)`。权限请求（Claude Code、Codex、Qwen 共用 codec）
  编码为 `{"behavior":"deny","message":"Denied in Dev Island. The user said: <理由>"}`，不带 `interrupt`，
  也不带其他字段；计划驳回编码为 `permissionDecision: "deny"` +
  `permissionDecisionReason: "Plan rejected in Dev Island. The user said: <理由>"`，从不回传 `updatedInput`。
  无理由的拒绝/驳回保持原固定文案。
- `TaskStore.respond(to:denyingWith:)`：仅对待处理的 `.permission` 与 `.planReview` 请求生效；问题请求、
  已解决或已过期请求返回 `false`。不计入当日审批数。
- 岛内审批卡在决定按钮下方提供"拒绝并告诉 <Agent> 原因…"（计划为"拒绝并说明要改什么…"，主请求快捷键
  ⌃R，v7.2.51 起，此前为 ⌘R；计划未渲染完成前不可用）。展开后决定行被替换为理由编辑框 + "取消" + "拒绝并发送"
  （编辑框内 ⌘↩）；编辑期间"仅允许一次 / 始终允许 / 批准计划"均不可达，⌘↩ 只在编辑框聚焦时发送理由。
  草稿按请求保存在内存中，请求结束即丢弃。
- 新类型 `AgentSessionTitle`（`text` + `origin: .named | .prompt`）与 `AgentTask.sessionTitle`、
  `LocalAgentEvent.sessionTitle`。Claude Code 的 `session_title` 产生 `.named`（总是覆盖）；否则
  `UserPromptSubmit.prompt` 的第一行产生 `.prompt`（只填补空缺，后续提示词不再改标题）。只读取提示词前
  16 KiB；跳过 `<pasted_content …>` 粘贴块；以 `<` 开头（Agent 自己注入的消息）、无参数斜杠命令、
  "continue"/"继续" 不产生标题；去除控制/双向/零宽字符，折叠空白，≤80 字符 / 320 UTF-8 字节，截断处加
  "…"。子代理事件不产生标题；字段类型异常时按缺失处理，从不丢弃事件。
- `sessionTitle` 与 `currentActivity` 一样**仅存内存**：`AgentTask` 的 Codable 键不含它，SQLite、历史、
  导出、诊断、日志与系统通知都不出现；持久化的 `title` 仍是项目文件夹名，会话结束即丢弃。面板行优先显示
  它（有标题的单个会话也会显示项目标题行），审批卡头部显示"项目 · 会话标题"；收起的刘海栏仍显示项目名。
  Codex 继续使用其被动监控已有的首条用户消息标题。

## 始终允许：接受 Claude Code 自身建议的规则（v7.2.14 新增）

- 依据：官方 [Hooks — PermissionRequest](https://code.claude.com/docs/en/hooks#permissionrequest)，
  2026-11-07 获取的 `hooks.md` SHA-256 为 `55757f0fbe69bc20bb184c53c41f9d606e15bb4f8c3cd2a9b088c06b4357b906`。
  输入可带可选 `permission_suggestions`；`decision.behavior: "allow"` 时可带 `updatedPermissions`，
  文档明确"hook 可以把收到的某条 suggestion 原样作为 `updatedPermissions` 回传"。
- `AgentActionRequest.suggestedAllowRule: AgentPermissionRule?`：仅 `kind == .permission` 保留；仅当
  `PermissionRequestHookCodec(offersSuggestedAllowRule: true)`（目前只有 Claude Code）时从
  `permission_suggestions` 中取**第一条** `type == "addRules"`、`behavior == "allow"`、`destination` 为
  `session` / `localSettings` / `projectSettings` / `userSettings` 之一的条目。`rules` 1–8 条，
  `toolName` 非空 ≤128 字符，`ruleContent` 可省略或为字符串 ≤512 字符；拒绝控制字符与双向/零宽
  格式字符（用户看到的必须是原样文本）；原条目按 sortedKeys 重编码后 ≤4 KiB。`setMode`（含
  `bypassPermissions`）、`replaceRules`、`removeRules`、`addDirectories`、deny/ask 规则**永不提供**。
- 新响应 `AgentActionResponse.permissionAllowingRule(AgentPermissionRule)`。Claude Code 编码为
  `{"behavior":"allow","updatedPermissions":[<原条目>]}`；Dev Island 从不自己拼规则、不改
  `destination`，规则由 Claude Code 自己写入它指定的位置。共享 codec 在
  `acceptsPermissionUpdates == false`（Codex、Qwen）时把该响应**降级为普通一次性允许**，从不放大。
- `TaskStore.respond(to:acceptingSuggestedRule:)` 只接受与待处理请求自身 `suggestedAllowRule`
  完全相等的规则；其他规则、无建议的请求、非权限请求、已解决或已过期请求都返回 `false`。
  接受计入当日审批数。
- 岛内审批卡在有建议时于"拒绝 / 仅允许一次"上方显示"始终允许"（主请求快捷键 ⌃A，v7.2.51 起，此前为 ⇧⌘↩），
  并在其下原样写明规则与保存位置（本次会话 / 本项目本地设置 / 本项目共享设置 / 所有项目）。
  系统级的 ⌃Y 仍只是一次性允许。

## 审批请求的文件改动预览（v7.2.13 新增）

- `AgentActionRequest` 新增 `fileChange: AgentFileChange?`（初始化器参数默认 `nil`，既有调用不变）。
  `PermissionRequestHookCodec` 按 `tool_input` 的**形状**而非工具名构造它，Claude Code、Codex 与
  Qwen Code 共用：路径键 `file_path` 或 `path`，加上 `old_string`+`new_string`、
  `edits[]`（每项 `old_string`+`new_string`）或 `content`。其他输入（如 `command`），以及带有这些键
  之外任何键的输入，不产生预览，仍只显示 `detail`（完整规则见 v7.2.16）。
- `AgentFileChange` 只做展示：`kind`（`edit` / `write`）、`fileName`、`directory`（位于会话 `cwd`
  内时为相对路径，否则保留末两级目录）、`lines`（`removed` / `added` / `context` / `separator`）、
  `addedCount`、`removedCount`、`hiddenLineCount` 与 `summary`（如 `+3 −1`）。旧文本与新文本两端
  相同的行是上下文，每侧至多保留 2 行；多处编辑之间用 `separator` 分隔。
- 上限：至多 160 行，单行至多 240 字符的窗口（v7.2.16 起成对改动行在差异处取窗）；路径至多 256 字符且不得含控制字符；行内控制字符替换为
  空格。超出的改动行计入 `hiddenLineCount`，总数仍计入 `addedCount` / `removedCount`。
- **不读磁盘上的文件**，因此没有行号；不新增数据流：预览与请求已携带的 `detail` 来自同一份
  `tool_input`，随请求只存在于内存，不进入 SQLite、历史或日志。`detail` 仍保留原始渲染文本。
- 岛内审批卡在 `fileChange` 存在时显示 `FileChangePreview`（文件名、目录、增删行数、带 `+` / `−`
  标记的行），否则沿用命令文本框。标记本身承载含义，色带只是强化；VoiceOver 读出
  "文件名：新增 N 行，删除 M 行"、所在目录与说明（v7.2.16）以及每行的"新增 / 删除"前缀。

## 终端判活与活动 Hook 时限（v7.2.12 新增）

- **问题**：Hook 设计为 fail-open，Agent 被杀、崩溃或终端标签页被关闭时不会发出结束事件；
  此前这类会话会以 Running/Waiting 留在岛上，直到 `LocalSessionTable.staleTTL`（24 小时）。
- `TerminalSessionLiveness.verdict(forTTY:)` 只读元数据：对会话上报的 TTY 做 `lstat` 取设备号，
  再用 `sysctl KERN_PROC_TTY` 取以它为控制终端的进程短名（`p_comm`）。设备不存在、没有进程、
  或只剩固定 shell 名单（`login`、`zsh`、`bash`、`sh`、`fish`、`dash`、`ksh`、`tcsh`、`csh`、`nu`）
  为 `vacant`；出现任何其他进程名为 `occupied`；设备名不合规、不是字符设备或内核查询失败为
  `unknown`。僵尸进程不计。TTY 只接受 `tty` 开头、至多 16 字节的字母数字设备名，可带 `/dev/` 前缀。
  不打开终端、不读内容、不读参数或环境、不落盘、不写日志。
- `LocalAgentConnector.terminalLivenessCandidates(now:quietFor:)` 只返回上报过 TTY、状态为
  running/waiting、且最后事件早于静默期的会话；`endSessionWithVacantTerminal(id:observedUpdatedAt:now:)`
  仅当会话自观察以来未被任何事件触碰时，按 `.sessionEnd` 语义结束它，否则返回 `nil`。
- `TaskStore` 每 30 秒（容差 10 秒）调用 `sweepVacantTerminals`：静默期 45 秒，需连续两次
  `vacant` 才结束会话；`occupied`、`unknown`、被触碰或已消失都会清零计数（v7.2.20 起，`occupied` / `unknown`
  且已确立的见证进程确已退出时也计入）。结束时撤回该会话
  仍在等待的岛内请求，并按普通快照发布。睡眠或关停期间不执行。适用来源为
  `usesTerminalFallback` 的 Hook 连接器，**不含** Codex（另有会话日志对账）、Hermes 与 OpenClaw
  （原生观察者，不经终端）。没有 TTY 的桌面端会话不受影响。
- **活动 Hook 时限**：`LocalAgentDescriptor.activityHookEvents` 声明"每次工具调用触发一次、只承载
  展示活动"的启动器事件令牌（Claude Code：`PreToolUseActivity`、`PostToolUse`），不得与
  `actionHookEvents` 相交。启动器对这些事件走独立分支 `send 0.5`，其余被动事件仍为 `send 2`，
  同步决策事件不变。实测：App 未运行约 13 ms/次，运行中约 16 ms/次；进程被冻结时由每次 2 秒
  降为 0.5 秒。超时只丢一次活动刷新，下一次事件自然纠正。

## Claude Code 当前工具活动（v7.2.11 新增）

- `AgentTask` 新增临时字段 `currentActivity: AgentToolActivity?`（`tool` / `subject` / `detail` /
  `stage`，并派生 `headline` 与 `summary`，例如 `Read sidebar.tsx · 741 lines`）。与 `jumpContext`
  一样只活在内存：Codable 的 `CodingKeys` 不含它，SQLite 历史不写入也不读出，文件名、命令描述
  等文字随实时会话消失。各片段按完整字符与 UTF-8 字节双重限长（tool 64/256、subject 96/384、
  detail 48/192），空白与控制字符折叠为单个空格；文件只显示最后一个路径组件。
- Claude Code 连接器新增 `PostToolUse` 被动 Hook，并在 `PreToolUse` 下于既有
  `AskUserQuestion|ExitPlanMode` 同步组之外追加一个 `matcher: ""` 的被动组
  （`LocalAgentDescriptor.passiveHookGroups`，命令行 `--event PreToolUseActivity`）。两者都是
  fire-and-forget：无 `timeout` / `statusMessage`，启动器走 0.5 秒活动分支（v7.2.12，原为两秒被动分支），
  `|| true` 兜底，不得拖慢或阻塞 Claude Code。同步组的命令、matcher、100 秒 `timeout` 与
  `statusMessage` 不变；缺少被动组的旧安装呈现为 Update，卸载同时删除两组。
- 启动器对每个请求附带 `X-Dev-Island-Hook-Mode: passive|action`。监听器对声明 `passive` 的
  请求跳过 `decodeActionRequest`，只入被动生命周期队列并立即返回 `{}`；因此 catch-all 组送来的
  `AskUserQuestion` / `ExitPlanMode` 载荷不会打开第二个无人可答的决定。该头只会收窄权限，
  缺失（旧启动器）或伪造 `action` 都不扩大任何能力。
- 标准化：`PreToolUse` / `PostToolUse` 对普通工具映射为 `.running` 并携带
  `LocalAgentEvent.toolActivity`；`AskUserQuestion` / `ExitPlanMode` 的 `PreToolUse` 为
  `.ignored`（决定由同步 Hook 拥有），其 `PostToolUse` 为不带活动的 `.running`；缺少
  `tool_name` 或带 `agent_id` 的子 Agent 工具事件为 `.ignored`。`tool_input` / `tool_response`
  按宽松方式解码（非对象或字段类型不符时为空摘要），绝不因此丢弃生命周期事件。文案由
  `ClaudeToolActivityPresentation` 生成：Read 取 `file.numLines`，Edit 统计 `structuredPatch`
  的 `+n −m`，Write 取输入内容行数，Grep/Glob 取 `numLines` / `numFiles`，Bash 优先 Claude 自己的
  `description`、否则只取命令首行，MCP 工具沿用 `server: tool` 展示名。
- 连接器：`.running` 事件把 `toolActivity` 写入 `currentActivity`（不带活动的 running，如
  `UserPromptSubmit`，视为新轮次并清空）；`.waiting` 保留触发它的工具；`.completed` /
  `.failed` 清空；`sessionEnd` 随任务移除。`LocalAgentConnectorReceipt.isActivityRefresh`
  标记“已运行会话仅更换活动”的变更。
- 节流：`TaskStore` 对 `isActivityRefresh` 的发布使用 `LocalActivityPublishThrottle`
  （每个 source 最少间隔 250 ms，即每秒最多 4 次活动重绘与历史写入）：窗口内第一次立即
  发布，其后合并为一次尾部 flush；任何状态变化仍立即发布并取代待定 flush。监听器队列对
  相邻同会话 running 事件的既有合并不变。

---

## 本地待办提交有效期（v7.2.10 新增）

- 统一的 `finishActionRequest` 在实际消费 continuation 的 MainActor 同步边界重新核对
  `expiresAt`；无需等待异步 timeout 清理任务先运行。只有当前仍有效的非空响应才可提交。
- 已过期的 permission allow/deny、question 或 planReview 响应都降为 `nil`，清除当前
  请求并返回 `false`；不记录批准数、不恢复会话为 running、不产生成功回执。
  已有面板回执在 false 时撤回，全局快捷键也不会广播成功。
- `nil` 的主动原生 fallback、取消、超时和停机清理维持原语义：存在时清理一次并返回 true，
  重复调用返回 false。仅处理指定 request ID；同会话其他有效请求和其他来源不受影响。
  Codex 的原生 fallback 状态合并保留。公开 API、请求身份、传输协议和超时设置不变。
- 回归直接持有测试 MainActor 跨过截止时间，并在 timeout 任务尚未执行前同步提交；不操作
  真实厂商请求。具体复现、测试与普通 App 安装记录见
  `build/pending-request-validity-20261025/verification.md`。

## Codex / Claude 恢复可靠性（v7.2.9 新增）

- Codex IPC 已连接但本机会话 owner 尚未就绪时，在原有最多 16 个根会话范围内，以
  2 / 4 / 8 秒间隔追加最多三轮只读发现；与活动驱动的发现共用单一执行者。相同源投影
  和内部 proof 变化引起的重复发布不得跳过间隔或补充预算；只有新增根会话或源时间推进
  才属于新的任务活动。scope 变化、连接 epoch 更替和 stop 取消旧等待；成功恢复
  后停止。快照超时使用同一有限恢复路径，不重试答案、审批或其他用户决定。
- 优先 socket 存在但无法建立连接时，可继续已有受支持的备用路径；仅连接阶段的
  endpointUnavailable / deadlineExceeded 可触发。路径不安全、对端身份/签名/版本不符、
  初始化或 wire 错误仍立即失败；每次失败关闭对应 descriptor，不放宽信任边界。
- Hook 被动队列只合并队尾相邻、同会话、同 cwd/jump context 且没有代际、观察者、
  子任务或构建回执信息的普通状态。ignored、sessionEnd、子任务和 action barrier 保留
  FIFO 顺序；原有每来源 256 容量上限及满队列降级规则不变。
- 生产同步 Hook 在首次读取 HTTP body 前获取内存 admission ticket，读取和事件屏障后、
  MainActor 最终登记以及响应前都检查其有效性。sleep / shutdown / listener 替换撤销旧
  ticket，完整 sleep→wake 后也不可复用；唤醒后的新请求才可进入。缺失或过期请求返回
  原生 UI fallback，不发送决定。ticket 不来自 JSON、不持久化，不改变请求 Hashable 身份。
- 公开 LocalHookServer.start 保持兼容；TaskStore 的生产接线使用内部强类型 ticket 入口。
  本轮回归与普通 App 重启验收记录于 `build/recovery-reliability-20261025/verification.md`；
  自动化 sleep/wake fixture 不等于真实系统睡眠、厂商升级或 Claude 活跃会话恢复验收。

## Codex 21828 与原生 composer 回答识别（2026-10-25）

- 精确准入新增 `26.1021.31345 / 21828`，保留既有 reviewed pairs；相邻版本、混用 build、
  fixture peer 不获得额外能力。公开 API 签名、IPC method/version 与发送负载不变。
- 原生回答投影支持最多 128 段纯 text 的换行拼接，完整输入（包含分隔换行）不超过 1 MiB。
  上下文仅按最后一个精确 `\n## My request:\n` 标记移除，尾部必须是完整 JSON 回答 envelope；
  原题 ID、题干、turn/targetTurn 与 accepted steering 校验保留。未知输入/附件不被忽略，
  后续 turn 与特殊 comment 输入不在本轮完整同步范围内；没有新内容存储或读取来源。
- 155 项相关回归和生产只读握手通过。普通 blocking/审批仍保留结果未确认语义，禁止自动
  重发；静态协议和回归不代替真实用户决定验收。详见 `docs/codex-desktop-ipc-notes.md`。

## 外置插件迁移后的重启提示（2026-10-06，已安装并通过限定页面验收）

- T7 所有权与两项实际迁移已在用户明确同意后完成；配置、绑定、原文件归档和私有回退副本
  已核验。Hermes 审批保持开启，OpenClaw 保持关闭。真实新代际活动和用户决定仍另行验收。
- OpenClaw 外置位置说明使用同一重启会话的 `hasPendingRequest` 和严格的
  `hasReceivedCurrentOpenClawPluginActivity`。请求进行中、已受理、结果未知或已有当前插件活动时，
  只保留外置位置及保持连接说明，抑制重复重启指令；独立旧连接卸载提醒使用相同门槛。
- 普通 Hook 活动、Gateway 可达和重启已受理都不能改写为当前插件活动。结果/连接检查说明保持
  原语义；配置变化沿用既有重置流程，使必要的重启指引重新可见。重启、审批与权限行为不变。
- 新增状态推进回归覆盖已受理/未知、当前活动与配置变更，79 项相关测试及四项源码策略通过。
  静态 Settings 接线、通用生产签名和精确候选隔离启动通过；生产包 `eb60d7d7…` 已安装，
  原 `3cb351e3…` 保留为核验备份。安装时间为 2026-10-06T10:01:30.620609Z。
- root 通过 CUA 重开确切安装路径后，以已有已受理回执核对真实简中设置：OpenClaw 仍显示
  “等待更新后的插件活动”和“已请求安全重启，等待更新后的插件活动。”；位置只显示
  “插件文件位于你选择的外置磁盘，请保持磁盘连接。”，无重启按钮或重复指令。
  OpenClaw 审批仍关闭；Hermes 审批仍开启，并显示“已启用 · 等待 Hermes 审批请求”。
  本次页面核对未点击重启、修复、检查或发送，也未改偏好。此为已有已受理回执的限定页面
  验收，不证明新代际活动、真实决定、未知结果页面或完整四工具对齐；后两类状态仍按测试
  与各自证据边界区分。详情见 [核心体验进展](vibe-core-experience.md) 及 T7 QA 的
  `vibe-plugin-migration-20261006/restart-guidance/installed-observation.json`。

## Codex 原生问题阅读位置（2026-10-06，重排修复已安装并通过限定原生验收）

- 阅读位置使用与编辑器相同的题目语义身份。切换题目或题干/选项含义变化后，稳定的
  顶部锚点立即无动画回顶；不通过重建整块 ScrollView 实现，不排队延迟滚动。
- 同题快照 revision、答案草稿、可用性、语言和阅读字号变化不触发回顶；真实
  NSTextView、焦点、选区与 marked text 按已有规则保留，输入法组词期间暂缓应用字号。
- 语言、字号或面板尺寸改变布局时，只有重排前输入区域与各层阅读视口存在可见交集，
  且编辑器是实际 key window 的 first responder，才可保持其可见。合并的下一次主线程
  回调重新核对同一编辑器、视图层级、焦点和代际，完成布局后以最小外层滚动位移恢复
  输入区域；不无条件滚到底部，不重建编辑器，不改草稿、选区、marked text 或内部滚动。
  已离屏或未聚焦的输入框不获此资格；用户主动滚动、单纯视口原点变化、失焦、层级替换
  或编辑器拆除取消待执行的恢复，迟到回调不能拉回阅读位置。该保持规则使用布局通知，
  不增加轮询定时器；输入区域高于外层视口时不强制调整。
- 状态原因移到固定操作区，与恢复/发送操作保持可见；等待快照仍延迟 800ms 展示，
  不改发送条件、回执语义、原生读写协议或任何权限。较大字号仍不放大按钮。
- 修复后的 661 项 AppLib 测试与 21 项定向测试通过；定向测试含 10 项重排保持、
  4 项阅读布局、7 项编辑器回归。正向几何用例注入焦点资格，默认资格另测非 key window
  拒绝；原生 setMarkedText 用例不代替真实系统输入法验收。
- 旧编辑器基线已完成真实 QA 按钮与键盘操作，覆盖分页回顶、草稿保留、发送负载、
  重复提交抑制及状态刷新等路径，发送使用内存 transport。真实窗口发现：同一编辑器、
  焦点和选区虽保留，组合刷新、语言、字号与高度变化后，文档高度从 1134 增至 1312，
  偏移仍为 944，输入框完全移出阅读视口。这是本次保持修复的已记录失败；基线不是全通过。
- 旧编辑器的离屏矩阵包含 72 张状态图与 4 张回执图，已完成目视与元数据复核，覆盖
  中英文、两档字号及 400×300/310；固定提示与按钮无重叠截断，阅读区 129–162pt。
  旧生产候选的隔离启动检查有 8 样本并正常退出；这些结果均不构成新修复的动态验收。
- 新 `window-menu-v3/candidate-v1` QA 可执行文件 `ed8d6ae8…` 已绑定构建前后相同的
  433 项生产输入及 52 个链接对象，包含新编辑器 `801b9637…`。系统权限等待解除后，
  实际 key window 验收确认字号重排所需的 153pt 最小恢复，最终输入区完整可见且距底21pt；
  同一编辑器、草稿和选区保留。主动滚离后字号变化保持545pt；非 key 重排与重入保持934pt，
  不抢焦点、不发生迟到恢复。实际翻题/语义替换回顶、键入、快捷发送与检查状态不重发通过。
  新生产包 `3cb351e3…` 通用构建、严格签名和解锁状态隔离启动通过（8样本、正常退出）；
  已备份旧版、安装并重新打开；真实中文设置与待处理队列核对完成，未发送真实答案。
  系统 IME、VoiceOver、精确提示时序和外层回执停留时间仍未验收。
  QA 的回调计数与内存确认不代表厂商发送、真实导航或外层回执验收。
  捕获到的导航测试失败发生在滚动/懒布局仍在变化时，测试改为有界等待
  实际几何稳定后保留原断言，不重发导航。具体证据以 [核心体验进展](vibe-core-experience.md) 为准。

## Agent 连接操作的无障碍名称（2026-10-05，已安装）

- 设置中的重复连接、启用、修复、检查和断开操作包含所属 Agent 名称；欢迎页失败重试
  也包含 Agent。界面上的短文案、动作和禁用条件保持不变。
- Codex 行首连接与详情连接的名称及稳定标识区分上下文；活动上报检查与普通连接检查
  分别命名。互斥位置的修复按钮可共用同一 Agent 标识，不得同屏重复。
- 631 项 AppLib 回归、独立审阅和四项源码策略校验通过。普通通用 App 已安装；真实简中
  AX 树确认 Hermes/OpenClaw 操作可辨，并以 AX 索引完成只读检查。未将源码审阅等同
  全条件状态或 VoiceOver 语音验收；本轮未改变插件、权限或执行真实决定。

## Codex 未读完成后续提醒（2026-10-05，回归通过并已安装）

- 独立默认关闭，只复用现有最多 16 个本机根会话订阅，不增加历史、子任务或第 17 个
  会话的读取。启用期间，同一 owner/epoch 内明确观察到同一轮次 running → completed，
  且当前 owner 快照的会话级 `hasUnreadTurn` 为 true，才可成为候选。初始已完成快照
  不补发；running 状态的未读标记、failed/interrupted/未知状态均不构成完成。
- 未读字段只来自现有完整 owner 快照，允许同 revision 的新状态。v3
  `thread-read-state-changed` 不绑定轮次，也不能由 App 校验原生账户 context；只作为
  已有候选的有界、限频刷新提示，丢弃原始布尔值和 context，不调用标记已读等写接口。
  连续 patch 可临时保留亲见的 running 前提；stream/history gap 清除该前提。
- 提醒采用独立 1/2/3/5 分钟设置。发送前通过既有只读 follow 路径重取合格快照，再检查
  同一候选、owner/epoch、最新轮次、明确 completed、true 未读、当前根任务已完成，
  且没有已观察到的待回答请求或 pending replacement。未知或失败取消，不自动重试通知。
  协议没有快照请求关联 ID；只能证明请求之后收到合格观察，不能声称源端为该请求
  重新采样，或原子保证用户阅读与通知显示的先后。
- Core 维护唯一有界终态去重表。完成候选被 false/unknown、新轮次、丢失 owner、
  睡眠、关闭偏好或通知尝试退休后，同 revision 的迟到 true 不能复活；去重身份跨
  睡眠、重连与启用切换保留，满容量拒绝新身份，不通过淘汰旧身份再次提醒。
- `TaskStore.onCodexCompletionReminderContextChange: (() -> Void)?` 为不参与观察跟踪的
  单一通知协调回调；任务（含静默快照）、待处理 Hook 变化和关闭入口同步触发。
  `TaskStore.permitsCodexCompletionReminder(for: TaskIdentity, turnID: String? = nil, now: Date = .now) -> Bool`
  只检查当前 awake/monitoring、根任务 completed 与没有当前待处理请求，不能单独
  建立候选或代替 Core 的轮次证明；传入轮次与已知被动日志轮次不一致时拒绝。
  明确的新 running Hook／不同轮次日志是正向失效
  证据；后续状态再次 completed 也不能使旧 native 候选通过此门而复活。
- 通知层只维护单一最近截止时间、核对操作与不可变投递票据；票据绑定候选及
  enable/awake/emission 代际，迟到 add 回调只撤回自己的准确通知 ID，不影响新轮次。
  没有候选时不轮询。启动清理只涉及明确带自有 marker 的提醒命名空间。
  通知使用固定通用文案，不包含回复、题目、路径或账户内容。打开通知、岛、卡片或
  Codex 不写入也不推断原生已读；后续合格快照撤回已失效提醒。
- 静态协议证据与限制：T7 QA `vibe-recovery-20261005/codex-read-state-review.md`；
  独立设计：同目录 `codex-completion-reminder-design.md`。这些记录不等于真实通知验收。
  完整回归 1,922 项通过，构建、安装及默认关闭的中文设置已核对；当前系统通知权限
  关闭，真实未读通知送达仍待验收。包与验证记录见 `vibe-reminders-20261005/verification.md`。

## 返回 Agent 的结果与失败恢复（2026-10-05）

- `TaskNavigationResult` 区分 `handoffRequested`、`fallbackOpened`、`unavailable`、`cancelled`。
  `TaskStore.navigateToTask(_:)` 保留既有目标验证和选择顺序，但返回真正的本地打开结果。
  深链接或宿主激活获受理、Finder/浏览器备用入口打开均不证明准确会话已到达。
  旧 `jumpToTask(_:) -> Bool` 保持仅宿主交接为 true 的兼容语义。
- 普通任务、Codex 原生问题与 Hermes/OpenClaw 原生回退共用展示代际约束；成功请求后
  才清高亮并收起，失败保留当前面板与草稿并提供直接打开来源的说明，不发送答案。
  每次请求独立持有防收起状态，返回/关闭立即释放旧请求；旧回调不能关闭新页面、
  弹出过时错误或释放新请求的保持状态。错误提示关闭后释放其自己的保持状态。
- 原生问题选项的 VoiceOver 标签保持标题，提示包含完整选项说明，选择状态单独提供。

### 等待跳转与明确通知定位（2026-10-05，普通 App 已安装）

- 岛面板与历史页使用 `TaskStore.navigateToTaskAwaitingHandoff(_:) async -> TaskNavigationResult`。
  tmux 查询、选择与实际宿主激活返回前不会提前把请求报告为成功。正常 pane 选择失败仍
  可以激活原宿主；取消则返回 `cancelled`，不再选择其他目标、激活应用或打开目录。
  同步 `navigateToTask`／`jumpToTask` 保持立即深链接、App 激活与备用入口语义，
  不在返回后排入后台 tmux 操作。
- 新导航、离开请求界面、睡眠与关闭使旧导航失效。进程取消沿用有界 process-group
  清理，stdout 不保留；失效的返回结果不会清除新请求、关闭新面板或弹出失败提示。
  取消只能阻止尚未准入的命令及后续 App 操作，不能撤回已提交 tmux compound command
  内部的动作，也不能撤销已提交给 Launch Services 的打开请求。
- 通知点击与明确的显示岛快捷键产生独立 UUID 导航意图；相同目标的再次点击也能定位。
  原生问题编辑器退出时保留 coordinator 中的草稿，不回答、不标记原生已读。
  自动关注仍走既有展开路径，不因后台事件退出正在输入的编辑器。
  定位只使用实际显示行：子任务有真实待办行时优先该行，否则可定位已有父会话；
  已消失或无可显示目标时返回当前列表，不猜另一个会话，也不等待未来同 ID 任务。
- 完整回归 2,010 项、五项重复生命周期／进程检查、四项源码规则检查和独立复核通过；
  406 项生产输入从测试到双架构构建保持一致，普通 App 已安装。原生界面确认 Codex
  问答就绪和面板正常开合；真实通知点击、用户 tmux 会话及原生决定仍未验收。
  证据记录于 T7 QA `vibe-navigation-20261005/verification.md`，不声明精确 viewer 到达。

## 当前轮次清单与 Claude 子任务（2026-10-05，App 已安装；新 observer 真实验收待补）

- `CodexTaskChecklist` 为非 Codable 内存类型，绑定 session 与 turn，最多 32 步 / 8 KiB。
  `TaskStore.codexTaskChecklists` 最多 64 项，独立于任务、历史和通知。
  `codexTaskChecklistsEnabled` 默认 true，`setCodexTaskChecklistsEnabled` 关闭后即时清除，
  停止提取与保留步骤。只沿用现有 task activity 的目录与读取预算。
- `update_plan` 参数只是候选；同一显式开始的运行轮次内，精确 `call_id` 的
  `function_call_output` 为 `Plan updated` 后才更新步骤。无开始、换轮、失败、跳读、
  未读完的尾部不能沿用旧清单。结束轮次保持原始进度而非自动全勾选，最多保留五分钟。
  App 重启允许恢复同样满足完整绑定与时效条件的当前清单；不会产生完成提醒。
- 岛内只读展开清单，显示原生步骤状态和完成数，关闭设置不会改变 Codex 工作。
- Claude Code 显式 `SubagentStart` / `SubagentStop` 使用 owner `session_id` + `agent_id`。
  必须先观察到父会话与子任务开始；内部 helper 的孤立 Stop 不生成行。
  子任务不会改写主会话生命周期、取消主请求、增加根计数或产生额外完成通知。
  `SubagentStop` 只表示结束回复，不是成功回执。详细边界见 Claude Hook 文档。
- OpenClaw 初始子运行由 `subagent_spawned`、`sessions_spawn` 的成功
  `after_tool_call` 结果和已接纳的 `trigger=user` 父运行三方关联。必须保留原生
  子 session key，不能与独立审批身份脱节。状态只读，不能取消父审批或完成父任务。
  未关联与已接纳缓存各 128；每父会话 Swift 子行最多 32。未知结束、重置、观察器
  替换沿各自作用域退役，后台心跳不能占用永久关联额度。丢失早到结束事件必须阻止
  旧运行重试恢复成 Running。详见 `openclaw-hooks-notes.md` 的 3.1.0 合同。

### 清单设置与最终回复预览隔离（2026-10-05，已安装）

- 仅切换清单不重建 monitor／文件 cursor／parser，不重置 recap cutoff、首次快照标志
  或观察开始时间。设置独立的内容 revision 通过现有有界读取 pass 生效；不增加
  reader、读取范围、预算、全文重读或轮询定时器。
- 已在读取中的旧 revision 返回时只去除 `taskChecklist`，保留仍属于当前监测代际的
  metadata 与一次性 `completionRecap`。不能丢整份回执后指望再次读取补回正文。
- 关闭清空步骤及尚未确认的 call/result，保留仍有效、明确观察到的 turn start 元数据。
  重新开启只接纳此后开始的已确认 plan 更新；缺 start、真实 source gap、换轮或替换
  文件不能通过开关恢复资格。同 App 中后续新 parser 仍沿用重新开启的 call 时间下界。
- 共享读取框架的半条逻辑记录跨内容 revision 完成时，只否决该行的清单提取；不得为
  清空半条 plan 粗暴丢整行，从而漏掉同时使用该框架的 metadata／最终回复。
- 新 App／monitor 初始就启用清单时，仍可沿现有有界 bootstrap 恢复完整绑定的当前
  plan。真正关闭再开启 recap、关闭再开启监测及新 App 仍沿各自全新资格边界，
  不借用旧运行的 recap cutoff。此增量不新增或声称独立的 sleep/recap 语义。
- 设计及独立审阅：T7 QA `vibe-checklist-preferences-20261005/design.md` 与
  `design-review.md`。2,020 项完整回归及五组稳定性检查通过；通用 App 已安装。
  测试后仅更新独立审阅过的安全脚本静态断言，运行时／打包输入未变化。
  原生设置确认清单开启、最终预览关闭及完整中文说明；未改偏好或进行真实决定。
  证据：同目录 `verification.md`。历史版本真实收据门槛仍未通过。

## 完成结果回顾与轮次排序（2026-10-05）

- `CodexCompletionRecap` 是独立的非 Codable 内存值，绑定 `TaskIdentity` 与 `turnID`，
  含 `markdown`、`isTruncated`、`completedAt`、`expiresAt`；不扩展 AgentTask 历史字段。
- `TaskStore.codexCompletionRecaps` 最多 64 条、五分钟；
  `codexCompletionRecapsEnabled` 默认 false，通过 `setCodexCompletionRecapsEnabled` 控制。
  仅接纳开启后完整观察到开始与成功结束的根轮次，不补读历史或子任务正文。
- 展开回顾是用户主动的只读操作；异步 Markdown 渲染绑定同一会话与轮次，隐藏、
  替换、过期撤销旧结果。链接只保留文本，跳转只调用既有任务导航。
- Hermes 官方有效 `turn_id` 进入 `LocalAgentEvent.generationId`（至多 256 字节），
  专用 `rejectsSupersededGenerationRestart` 默认为 false，仅 Hermes 显式启用。
  已知被替代的旧轮次不能再启动或覆盖新待办；缺少 ID 的旧上下文沿用原行为。
  此策略不从 idle/时间猜测成功，也不改变 Cursor 既有重开语义。

## Codex 父子任务活动增量（2026-10-03，App 已安装；真实分组已观察）

- `AgentTask` 新增 `parentIdentity: TaskIdentity? = nil`，初始化参数默认 nil，
  既有调用兼容。构造时拒绝跨来源、无效及自指父身份；该字段不在 `CodingKeys`
  中，编码不保存它，历史解码不能恢复或注入父子归属。
- Codex 被动读取仅接受 UUID 子 ID 与明确的直接父 ID：
  `session_meta.parent_thread_id`，或旧版
  `source.subagent.thread_spawn.parent_thread_id` 加正整数 `depth`。
  子 ID 与父 ID 必须原值通过边界，不能靠 trim 接受带空白/换行的 ID。两处父 ID
  同时存在必须一致；再次出现的 header 不能更换或移除已知父身份。
  `session_id` 是整棵会话树的根 ID，不能当直接父；`forked_from_id`、cwd、标题、
  nickname、role、agent path 不证明父子关系。无明确父身份的 subagent，以及
  memory/chronicle/compact/review 后台来源继续排除，不晋升成普通任务。
- 子任务标题仅使用固定 Explorer / Worker / 通用 Subagent 标签。子任务用户消息与
  委派正文不提取成 title、activity 或历史；任意 role/nickname/path 不用作显示名。
  原始有界 JSON 仍可能在解析时瞬间包含正文，不能宣称从未进入内存。根会话既有的
  首条用户消息短标题规则保持不变；不读取结果全文作为子任务预览。
- `CodexSubagentRelationshipCache` 仅在本次 App 运行内保存至多 4,096 对身份。
  可见任务过期或关闭被动监控不会把已知 Hook 子任务变成根；live task、Hook 和
  pending request 保护其记录，满额时淘汰最旧且不受保护的记录，全受保护则不接纳
  新缓存记录。关系不能由后到快照改写。缓存不保存正文、路径、标题，也不写磁盘。
- Reconciler 在较新 Hook 状态及 pending 保护路径上保留已验证关系。已识别子任务
  不参与独立任务历史、派生 progress、基于历史的活动统计或生命周期通知；真实请求仍使用自己的
  source/session/request 身份、期限与原有决定路径。若 Hook 先产生历史，再识别为
  子任务，下次成功的 Codex 快照事务按精确 source + ID 清除该派生任务和进度行；
  失败回滚保留待清理状态，较旧快照 revision 不能重新写入。不得删同 ID 的其他
  Agent 记录或厂商原始 session 文件。
- `TaskFamilyPresentation` 去重后仅把 `parentIdentity == nil` 作为根，沿已知同源
  链最多追溯 16 层。父缺失、环、跨来源或超深链不成为额外根会话。子树按创建时间
  与 ID 稳定排序，在父卡片下以只读折叠列表显示；根负责胶囊任务计数、主任务选择
  与整体状态，子任务开始/结束不能推断父任务开始/结束。已有独立请求卡的子身份
  从只读列表排除，避免重复；真实待处理请求仍保留在 attention 区。
- `CodexDesktopQuestionService.trackedSessionIDs(in:)` 只选择最近更新的至多
  16 个 UUID 根会话。父子活动展示不能扩大原生问答订阅或挤占根会话额度；不能
  从父关系推断存在可回答的子会话问题。只读子活动列表没有决定或精确跳转操作。
  `SessionDeepLinkPolicy` 拒绝 Codex 子任务精确线程链接；独立 attention 的恢复
  操作沿既有 host App 激活/本地目录回退，不宣称定位子会话。实际 App 激活与
  精确会话落点是不同验收项。
- 官方固定证据：[`SessionMeta` / `SubAgentSource`](https://github.com/openai/codex/blob/06f97622f8529feef0d230fc37519c36c6bb2eeb/codex-rs/protocol/src/protocol.rs#L3121)
  与 [`Thread` 的 session/parent/fork 区分](https://github.com/openai/codex/blob/06f97622f8529feef0d230fc37519c36c6bb2eeb/codex-rs/app-server-protocol/src/protocol/v2/thread_data.rs#L216)。
  本增量不宣称 Claude/Hermes/OpenClaw 子任务分组、结果全文预览或四工具完全对齐。
  源码边界已经落地；新增回归、原生布局、普通 App 打包与真实运行验收结论待补。

## 核心日常体验增量（2026-09-30，集成验收中）

- 单次待办提醒通过 `TaskNotificationPreferences.followUpRemindersKey` 控制，默认关闭；
  `followUpReminderMinutesKey` 初始 1 分钟，仅允许 1/2/3/5。设置更改调用
  `TaskNotifier.refreshFollowUpReminders()`；开启按原通知授权入口请求 macOS 权限。
  该偏好独立于即时通知、自动展开与声音开关，不扩大任何 Agent 读取或写入能力。
- `PendingRequestReminderSnapshot` 仅投影真实有效 Hook 请求、已连接且仍 editing 的
  可见 Codex 原生问题，以及独立启用、ready 且 pending 的 Hermes/OpenClaw 审批。
  tutorial、旧轮次、发送中、等待确认、未知结果、过期、不支持及断线状态不能提醒。
  不从普通 Waiting 卡推断原生请求仍有效，不延长 Hook 或厂商期限。
- `PendingRequestReminderPolicy` 使用内存 request identity 计时，不保留问题/命令正文。
  每个身份每次 App 运行至多提醒一次；OpenClaw 以 kind + nativeID 去重，bridge 重连
  不重提醒。最多 4,096 个去重身份，满后停止给新身份排提醒，不淘汰旧身份导致重发。
  同时到期合并一条通用通知，点击只展开岛、不发送答案或决定。到点必须重新读取当前
  pending 快照；已答/撤回/不可用清掉计时，停用/睡眠/退出取消，唤醒重新等待完整间隔。
  不使用通知中心未来触发器或后台轮询；启动先完成旧带标记提醒清理，再允许新计时，
  保留其他即时任务通知。清理使用独立 generation 与 5 秒单调时限，超时关闭提醒门禁
  并显示暂不可用，不阻塞 App 启动；旧回调不能执行清理。用户重试/修改提醒偏好或启用
  提醒后的 App 激活可开始一轮新清理，普通待办刷新、超时自身不得自动循环重试。
  `retryFollowUpReminderSetup()`、`followUpReminderIssue` 与
  `.islandReminderAvailabilityChanged` 提供设置页的重试与状态接口。
- 四类来源的回执必须在当前面板视口连续完整可见 1.2 秒后才能移出。滚离视口、
  隐藏面板或打开 Codex 编辑器时，不得偷偷消耗列表回执时间。Hook 回执按独立 UUID
  保留，同一来源连续完成不能用 source/session 键覆盖前一条。新待办或其他尚未展示完
  的回执继续阻止整体收起；发送/未知结果不使用成功回执样式。
  单条回执超过视口高度时，不推断已完整阅读、不自动到时消失；用户主动收起岛仍能
  清理它，且不影响其他尚待回答的请求。大字号不能造成永远无法离开的回执面板。
- `IslandExpandedTextSize` 的本地偏好为 `island.appearance.expandedTextSize`，支持
  `standard`/`larger`，未知值回退 standard；larger 只为展开阅读正文增加 2pt。
  收起胶囊、计数与操作按钮保持原尺寸。通过展开面板的 Environment 传递，不修改
  全局系统字号或 Agent 内容。Hook 命令、长题干和选项使用有界滚动阅读区，决定按钮
  留在固定区；完整命令不能靠 lineLimit 省略关键参数。
- 原生答案编辑器换字号必须保留同一 NSTextView、答案草稿、选区与 IME composition；
  marked text 期间推迟字体变更，提交候选后应用。偏好变化不抢焦点、不提交答案；
  中英文长文、完整命令末尾、较大字号和固定操作栏由真实挂载视图夹具验收。
- `SettingsPresentation.requestedAgentSource` 与 `agentRequestID` 表示导航请求；每次
  同源请求也递增 ID，不能因源相等而忽略。`SettingsWindow.bringToFront(showHistory:agentSource:)`
  保留具体 Agent，切至 Agents 后展开并滚动到该行。Welcome 中已发现或已配置的
  Hermes/OpenClaw 入口只发出该导航，复用完整设置行，不执行配置变更、授权或审批。
- 这批增量的源码与隔离测试不代表普通 App、真实通知中心或四工具同时运行已经验收。
  当前证据继续记录在 [核心体验进展](vibe-core-experience.md) 和当日 QA 中。

## Codex 原生问答接线（开发中，尚未通过回传验收）

- 用户已确认沿用 Codex 原生问题，通过 Desktop 本地通信层接入岛内回答。
  [设计稿](design/codex-native-questions.md) 和其中的可操作原型描述目标行为，
  不代表已发布 App 已支持此能力。
- 原生问答使用独立 coordinator/adapter；同步阻塞题与异步题分别编码，
  不复用同步 Hook 的固定超时、Waiting/Running 转换和一次性 continuation。
- 正式发布前需完成按题型的原生闭环验证；接线 API 已在下文登记。特别核对异步回合
  绑定、两端竞争与结果未知时不重发。观察到问题不等于已具备安全提交能力。
- 本次登记 `TaskStore.codexQuestions: CodexQuestionCoordinator`：内存中的独立可观察
  问题/草稿/回执容器，不改 `tasks` 状态，不写历史，不使用 Hook continuation。
  `openCodexQuestion(conversationID:) -> Bool` 仅打开校验过的本地会话 UUID 深链接。
- 桌面连接与现有 Codex 会话监测开关共同启停；只跟随已有本机会话，当前用户 Unix
  socket 与已签名 OpenAI 桌面 peer 必须匹配。未知版本仅回原生；不启动 router、
  新模型回合或新的 App，不改权限/信任配置。关闭监测、睡眠与退出取消订阅。
- 发送只由用户明确操作触发；单次发送与结果确认分开，断线/超时不重发。异步
  follower 接口没有原子回合参数，不能承诺跨端恰好一次或原子回合绑定。当前开发
  App 仅为精确 Desktop `26.924.20706` / `11431`、`26.924.22138` / `11645`、
  `26.928.21956` / `12404`、`26.930.21537` / `12776`、
  `26.930.51102` / `13100`、`26.930.61225` / `13232`
  开放异步单次提交供用户实际验收；
  双端竞争窗口与原生 UI 同样存在，以最近权威快照、原题/owner/epoch/回合校验缩小。
  阻塞题写入继续关闭。已有真实答案获原生已答确认；发送入口及其余回归未核对前，
  不标记岛内双向回传发布验收通过。
  以上精确配对已完成安装签名、协议静态复核及生产 transport 只读连接验收；
  此证据不等于真实用户岛内发送或两端竞态验收，未知后续版本仍回原生。

- 原生已回答状态触发连续完整可见约 1.2 秒「已回答」回执：表单替换编辑区，列表显示独立回执。
  新待办不打断回执，只阻止收起；发送/等待确认/回执期间暂停 hover 自动收起。
  明确离开仍有效，内容淡出完成后再清理选择，且不持久化回答历史。
- 点击「自行回复」复用原生编辑器的一次性显露/聚焦请求；普通刷新或重开草稿不抢焦点。
  分页、返回、离开、隐藏与锁定取消旧请求，不改变草稿或发送语义。
- 历史回收先结算已有问题状态，再回收、再接纳新问题；旧轮次记录不占当前轮次的
  入场预算。权威快照明确换轮次后，异步旧题可回收，已终态的阻塞题还需从原生请求中
  消失。未提交草稿、发送中、等待确认、结果未知均保留；没有新增发送或重试路径。
  首次看到的历史异步题及已经回答的题不重新加入待办。同轮次已撤销阻塞题仍保留身份。
- `setPresentationRetention(groupIDs:owner:)` 为每个显示窗口分别保护列表、当前编辑页及
  可见/淡出回执；列表转回执先转交保护，再释放。回执结束、真正隐藏或卸载才释放 owner。
  此状态只存在内存，不增加定时器或设置。
- 原生服务继续只跟随最多 16 个根会话。退出订阅时释放完整快照，草稿与未决问题继续
  使用已有条目保存 owner/revision 下界；同 owner 拒绝旧 revision，新 owner 可重新计数，
  已退休 owner 不能复活。dirty 集合按当前 scope 清理，即使尚未收到过快照也不残留。
  已确认已答的异步题不因后续刷新尚未完成而永久占用缓存。每次退出再进入使用新的观察 token，
  旧 discovery、快照投影、刷新和发送前检查不能恢复新订阅状态。epoch、owner、revision
  及写入能力校验保持有效。当前轮次 128 组、总条目 128、缓存 32 的限制仍在；真实草稿、
  未决状态或显示内容占满时不得强制淘汰来腾出空间。
- 快照先结算已保留问题的确认状态，再发布完成/运行回调；回调导致退出订阅仍保留确认
  回执。回调后核对完整快照、epoch 与 scope token，再接纳新问题，避免同步回调重入的
  新快照被旧快照覆盖；同 owner、同 revision 的不同内容也必须核对。

## Claude 额度恢复事件（2026-10-06）

- 官方 `Notification.quota_auto_resume_fired` 明确表示额度暂停后的任务已继续，映射为
  `running` 并清除旧等待提示；`quota_auto_resume_stale` / `quota_auto_resume_disabled`
  不证明继续，仍显示等待。带 `agent_id` 的恢复事件不改变主会话或其请求。
- 复用已安装的 Notification Hook，不新增轮询、配置或授权。事件要求 Claude Code
  v2.1.234+；依据 [官方 Notification](https://code.claude.com/docs/en/hooks#notification)
  及 10 月 5 日归档原文。本轮在线重取返回 403，未声称重新获取最新文档或实测真实额度重置。
- 会话在待关注区和项目区之间移动时使用对应的行锚点，滚动定位也使用同一映射，避免
  复用旧状态卡片；业务身份不变，普通阶段和时间更新不重建行。
- 岛内处理后的 Claude 状态按现有 `updatedAt` 合并规则保留，另一会话带来的旧行不能
  将其恢复为等待；显示和 SQLite 使用同一合并结果。新的原生事件与会话移除仍然生效。

## Codex 官方安装布局兼容（2026-09-26）

- 自动发现同时支持官方应用中的 `Contents/Resources/codex` 与新版 ChatGPT 的
  `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`，仅使用固定应用目录。
  父应用、嵌套 CLI bundle 和实际可执行文件分别核验 OpenAI 签名及精确身份；拒绝路径
  中的符号链接、非普通可执行文件、PATH shim 和错误签名，不因父应用已签名而信任替换的子程序。
- 明确授权的版本白名单为 `0.153.4`、`0.158.0-alpha.2`，readiness 复用同一白名单；
  邻近 alpha、stable 或未来版本仍走手动审阅，不自动扩大支持范围。
- `0.158.0-alpha.2` 的官方 schema 与独立 HOME/CODEX_HOME 协议实验确认了原有
  `hooks/list`、`config/read`、`config/batchWrite` 边界：只 upsert 目标 `trusted_hash`、
  保留无关条目、拒绝旧 `expectedVersion`，并经新进程读取相同 key/hash/command 的信任。
  实验禁用网络，未创建 thread/turn，未写用户配置。真实 Allow/Deny 与系统无障碍
  发布证据仍待更新，不能以本次兼容实验或旧版本收据替代。

## 一次连接与快速设置（2026-09-26）

- Welcome 保留缺省的三个稳定连接，并直接显示本机已发现或已配置的 Hermes/OpenClaw
  Preview 入口。两者的 Connect/Check connection 只导航到完整设置行，复用既有原生
  同意、启用及安全重启流程；不通过 Welcome 通用 installer 安装，也不自动授权。
  `.islandOpenSettingsRequested` 可携带 `userInfo["agentSource"]: String`；
  `SettingsWindow.bringToFront(showHistory:agentSource:)` 的可选源必须属于本地 registry。
  请求保留至 Welcome 完成退出，再展开该 Agent；同源重复请求也会重新定位。

- 首次启动为一页 Quick setup：连接、活动状态和开始按钮在同一页；可跳过连接，通知与
  登录启动为可选设置。真实岛交互演示通过 Explore the island 自愿进入，演示不产生
  Agent 连接回执，也不作为真实接入验证。
- Settings 中已添加的 Preview Agent 与其他 Agent 同页展示并保留 Preview badge；
  已发现但未连接的工具直接展示，其他 Agent 收在 Add an Agent，诊断位于 Connection help。汇总统计配置状态，
  不把 Preview 配置成功计作稳定支持或真实厂商验收。
- 明确 Connect/Repair 负责该连接所需的准备及可自动执行的厂商启用。Hermes 在一次
  操作内准备受管文件再调用官方 enable，已准备的插件直接提供同一个“连接并启用”入口。
  原生授权仍由用户作出：Codex 连接/修复后需要授权时直接进入精确命令审阅，已有授权
  不重复弹窗；不支持的版本保留 Codex CLI `/hooks` 手动路径。只读检查不授予信任。
- OpenClaw 缺少 conversation-access grant 时仍需明确同意；原生插件策略不被放宽。
  已配置的默认本地连接提供明确的“安全重启并连接”动作，使用经审阅 CLI 的
  `gateway call gateway.restart.request`，以固定 reason 调用与 `gateway restart --safe`
  相同的原生安全协调器并读取结构化回执，等现有工作排空后再加载；不自动调用或强制停止。
  请求受理不代表恢复成功，必须等待新作用域内当前插件的活动回执；未知结果不自动重试。
  未审阅版本或自定义部署保留手动帮助，详情见 [OpenClaw 契约](openclaw-hooks-notes.md)。
- 安全重启请求现保存安装绑定的小型恢复收据：请求 UUID、时间、accepted/unknown，
  以及默认 profile 身份、完整配置和七个受管文件的 SHA-256。调用子进程前记录 unknown，
  仅明确原生受理结果可升级 accepted；返回后再次核对相同安装。重开 App 时在后台以
  双轮稳定快照和现有 current 检查匹配；accepted 仅显示等待活动，unknown 保持结果未确认。
  更新/断开/配置不匹配清除收据，当前插件活动只清本次等待，不清安装收据；不自动重启。
  `OpenClawRestartReceipts.restoreDefaultProfile()` 必须在非 MainActor 工作队列运行；
  `invalidate()` 只清小型 UserDefaults 记录。不存配置正文、路径、凭据、任务或命令内容。
  全配置比较采用保守边界：无关设置变化也使收据失效。没有旧版持久收据的历史请求不被推断恢复。
- 活动验证沿用真实本机回执，不发测试提示词、创建厂商会话或伪造“已收到活动”。本轮
  流程简化不改下述历史验收结论，不代表完整 vendor live 测试或提高 Preview 发布等级。

### OpenClaw 当前插件活动回执（2026-10-05，App 已安装；真实插件加载待验收）

- `localHookEventSources` 仍表示普通认证活动；新增独立的
  `hasReceivedCurrentOpenClawPluginActivity`，诊断仅在安装仍为 current 且新回执有效时
  确认 OpenClaw 连接。旧插件活动继续显示任务，但不消除更新／重启等待提示。
- 构建标签在七文件模板生成时固定；模块常量及每次原生回调资格共同校验。
  旧保留模块、混用模块、reset-only 和 schema-1 不得借新 token 获得当前构建资格。
- 每个认证接收在首次 body await 前绑定实际 serve incarnation 与独立 activation
  generation；队列合并同时替换许可。同步撤销及最终投影阻止旧请求／状态回调恢复证据。
  配置操作前、已接受的非 current 安装检查、每次 serve/token 替换、退出均撤销相应作用域。
- 设置、欢迎页、重启请求开始／结束／恢复均显式传递此新事实；不能用 Gateway 可达、
  restart accepted 或旧 raw event 代替。只显示“已收到当前插件活动”等历史措辞，
  不声明持续在线、重启完成、所有旧模块卸载或抵抗同 UID 的代码证明。
- 一个内存回执；不写入任务／历史／日志／偏好，不增心跳、定时轮询或逐事件包文件读取。
  原有重启请求收据仍只恢复等待。证据保存在 T7 QA `vibe-openclaw-loaded-build-20261005`。
- 2,044 项测试、五组稳定性检查、20 轮本机 HTTP 回执测试及独立审阅通过；409 项构建
  输入在最终全量测试至通用包之间完全匹配，签名和隔离启动通过。普通 App 已正常安装重开。
  尚未更新／重载真实 OpenClaw 插件；没有产生新的真人审批收据。慢 body 和同 epoch
  强制自动重试竞态未做专门真实 HTTP 验收，不把源码／机制覆盖写成实测。

## Hermes 与 OpenClaw 观察型预览连接器（v7.2.0）

### 可选 OpenClaw 原生审批（2026-09-29，开发验收）

- `TaskStore.openClawApprovals: OpenClawApprovalCoordinator` 与
  `openClawNativeApprovalsEnabled` 独立于观察连接。设置另行明确同意，默认关闭；
  关闭、断开、睡眠及退出撤销 send permit 并等待现有本机通道停止。已交付的决定不能撤回。
- `setOpenClawNativeApprovalsEnabled(_:)`、`refreshOpenClawNativeApprovals()`、
  `respondToOpenClawApproval(entryID:revision:choice:)` 只操作该内存容器，不制造任务或改写
  对话历史；一次响应同时绑定 bridge instance、原生完整 ID、完整请求 revision 和选项。
  `openOpenClawApproval(sessionKey:) -> Bool` 优先打开真实 session key 对应的受信 Control UI
  路径，没有 key 时打开默认本机 Control UI 首页，再回退原生 App；不生成虚构会话。
- 现有受管插件增加 `approvals.mjs`、`approvals-protocol.mjs`，共七个源文件；不增加
  Launcher。默认只创建私有 Unix socket，不启动审批 helper。App 明确启用并完成
  同用户 peer/进程/受管源码校验后，Gateway 内公开 SDK helper 才连接审批流。
  协议 v1 为四字节 BE 长度 + JSON，最大 256 KiB/64 条完整快照；凭据不传给 App。
- 仅审阅过的 OpenClaw `2026.6.6` / `8c802aa` 默认本机 Gateway 支持 execution/plugin
  审批，选项为 `allow-once` / `deny`。转发审批、远端 node 或未知原生 schema 回原生处理。
  原生 ready 和同实例完整快照同时成立才可提交；不完整状态与超时不推断成功。
- 公开 `registerGatewayMethod` 扩展在单一同步 handler 内以完整 ID 读取原生 manager
  快照、核对 revision/choice/expiry 后解析同一 ID，无前缀匹配；提交一次性 armed token
  与 helper 连接身份匹配。保留原生 waiter/tombstone/定向 resolved 广播，不声称支持私有
  forwarder 或 iOS 回调等价行为。
- 只有相关 `confirmed` receipt 表示决定已被原生接收。消失/已由别处处理为中性状态，
  结果未知保留回原生入口、不自动重发。确认回执实际可见 1.2 秒后清理，四来源共用
  待办、数量及收起策略。详情可选择并滚动，决定按钮固定在可见区。
- 新增访问与原观察器的 conversation-access grant 分开；现有 grant 不自动开启审批。
  隔离协议/状态/布局测试与真实用户决定验收分别记录，Preview 等级及发布门禁不变。

### 可选 Hermes 桌面原生审批（2026-09-29）

- 原有观察连接不自动启用审批。设置中另行明确确认，默认关闭；仅启用偏好持久化。
  审批内容、原生令牌、请求 ID 与变更摘要只在内存，不进入历史、日志或通知。
- 仅支持已核对安装及默认本机 backend。进程、启动身份、活跃 lease 与 runtime/durable
  ID 匹配后，仅向原生 waiting 会话读取 pending，不激活/恢复会话、不宣告审批客户端或创建任务。
- 官方隔离 `-I -c` bootstrap 与已审阅 `-m` 启动分别校验；只有经验证仍存活的 backend
  没有当前 lease 时才显示等待活动，不能将死进程/无效身份当作空闲。默认空 profile 仅在
  精确默认 home 且非隔离 profile 的元数据下接受。
- 岛上显示完整可滚动命令与说明；只提供原生明确支持的 once/deny，不默认选择，不绑定
  确认快捷键；与 Hook/Codex 共用待办顺序和总数。发送携带所见 revision，发送前重读精确
  请求及身份，变更则要求重新审阅，不替换为另一个队列请求。
- 精确 `request_id` 且 `all:false`，`resolved == 1` 才显示确认回执，`0` 或已消失只表示已结束。
  仅相关确认结果保留本次 once/deny 选择，分别显示「已允许本次执行」或「已拒绝执行」；
  刷新或重复点击不改变已确认的选择。回执可见 1.2 秒后移出；未知回执保留原生窗口入口，
  不自动重发或表示执行成功。
- `session.active_list` 返回后再次核对身份和操作许可，再解释空队列或请求已结束；检查
  期间 lease 替换或许可撤销不能被当作成功。已发送请求的关联确认回执仍允许原 lease
  因执行完成而结束，不因此把有效确认降为未知。
- 启动、唤醒、Hook 活动、打开面板及明确检查触发有界校准，无周期轮询。关闭、断开、
  睡眠或退出会撤销后续操作、取消传输并隔离旧结果；不能撤回已交付决定。
- Hermes 裸 URL 不绑定 profile owner，回退只激活 Hermes App，不宣称精确会话落点。
  当前真实 once/deny、跨客户端竞态及重连验收独立于隔离单测，Preview 等级不提高。

### Hermes 原生插件与单 App 接入（v7.2.4）

- 原生插件 API 审阅固定于 Hermes `8fe53200c7fcb65ef0650d6ede59b28d5cd761e9`。
  复用六个生命周期/审批观察事件，插件进程内运行，只拷贝身份与分类字段；不序列化
  历史、提示词、工具参数或原始错误。插件不返回审批结果。
- 用户明确 Connect/Repair 时，先准备默认 profile 的 `plugins/dev-island/` 三个受管文件，
  事务迁移精确旧 shell Hook，再通过官方命令启用；文件准备自身不直接改 `plugins.enabled`
  或 shell consent。文件事务失败不得调用启用。没有单独下载或
  可见 QA Launcher。共享旧 shell launcher 对 Hermes 直接退出，防旧内存 callbacks 重复发。
- “连接并启用”明确说明会启用插件，详情解释进程内加载与本机数据范围；连接或修复调用固定 argv
  `hermes --profile default plugins enable dev-island`。有限时子进程、无 shell、无继承的
  profile/project 环境；命令可能即时通知 Desktop/Gateway 加载，不自动重启或补全额外授权。
  `.awaitingActivation` 的已准备插件可直接重试启用，无需先展开详情或另开终端。
- `.awaitingActivation` 与 `.current` 区分准备/启用。当前配置启用且本进程收到真实事件后
  diagnostics 才为 Connected；配置禁用不能被旧 receipt 覆盖。异步结果必须匹配 row 与
  页面 operation ID 后才能更新 UI。激活前清旧 receipt，保留官方命令返回前到达的新事件；
  命令超时后也保留本次新事件，不把已保存 enabled 当作命令完成或热加载成功。
  文件事务失败回滚也清旧证据，提示重开 Hermes，因为恢复字节不等于恢复已撤销的运行对象。
  官方 CLI 可通过其插件管理器准备环境/下载依赖；仅 observer 传输承诺纯 loopback。
  桌面恢复也先验证完整受管插件与 enabled/disabled。
- `LocalHooksInstaller.install(...)` 返回可丢弃的 `InstallationResult.runtimeFilesChanged`；
  Hermes 仅源文件或运行 marker 实际替换时为 true。已 enabled 且运行文件变更才提示可能
  需要稍后重开，因为官方重复 enable 不强制 reload；无改动修复、仅旧配置迁移或首次启用
  不出现此提示。新活动回执使提示隐藏，不自动退出或重启当前会话。
- native 发送队列与网络时限有界，认证文件每次安全读取，不跟随代理/重定向。运行 marker
  与源文件身份变化永久停止旧 worker；断开优先撤销 marker，并通过原有全局多文件事务
  清理 owned 文件及精确插件配置引用。已发送的请求不保证撤回，重启 Hermes 才完全卸载代码。
- 仅默认 profile、标准 Hermes 安装布局；命名 profile、新 Bot 自动发现留待后续。
  新原生插件的桌面运行验收独立于以下历史 shell-Hook 证据。切换插件不会补齐上游 API
  失败早退遗漏的 `on_session_end`，不随 App 安装候选厂商补丁，Preview 与发布门槛不变。

### OpenClaw 原生运行观察与显式访问确认（v7.2.3）

- Schema 2 使用公开 `before_agent_run` 上下文分类，只接受 `trigger === "user"` 的
  对话 run。读取 `runId/sessionKey/sessionId/workspaceDir/trigger`，不检查该 Hook
  的 prompt/history payload；通过公开 `api.agent.events.registerAgentEventSubscription`
  订阅 lifecycle。普通 main key 上的 heartbeat 同样被排除，不再用 bootstrap 猜运行状态。
- OpenClaw 要求 `plugins.entries.dev-island.hooks.allowConversationAccess=true`
  才投递该 Hook。此权限让插件能接收提示词与历史，即使观察器不读正文也必须单独明确告知。
  `LocalHooksInstaller.install(..., allowOpenClawConversationAccess: Bool = false)`
  默认不扩权；缺少已有受管 grant 时抛出
  `LocalHooksInstaller.OpenClawAccessError.conversationAccessApprovalRequired`。
  Settings 仅在用户主动 Connect/Update 后显示中英访问说明，明确同意才用 `true` 重试。
  取消、关闭或离开不写连接配置；检查/刷新不弹窗。复核期间保留 row 和整页 mutation 锁。
  全局 plugins 禁用、deny 或不含此插件的限制性 allowlist 抛出 `nativePluginPolicyBlocked`，
  不扩大插件策略，不修改 Gateway 认证。
- `run:start` 只创建已分类 run；可信 lifecycle end 对应 `run:end`，显式取消对应
  `run:cancelled`。error 可能只是 fallback 的中间尝试，缺失/模糊终态对应
  `run:unobserved`，仅移除该 run，不宣称成功或失败；不得用投递结果或超时猜完成。
  运行 ID 与 transcript session ID 分开，终态必须匹配已观察 run，结束旧 run 不得结束
  同会话内的新 run；observer ID、来源序号与 reset 保护拒绝迟到状态。原生 new/reset
  清除会话并保留旧 run 的重置保护。Schema 1 六类事件只计传输到达，不改任务。
- 包仍位于 `~/.openclaw/hooks/dev-island/`，五个受管文件为 `HOOK.md`、`handler.js`、
  `openclaw.plugin.json`、`index.js`、`observer.mjs`。仅写原 named internal Hook enabled、
  精确 `plugins.load.paths` 项、named plugin enabled 及明确批准的 conversation grant。
  旧 Hook marker 不足以声明已有同名 native plugin 配置的所有权。安装、更新、移除和
  Disconnect All 共同预检/比较/回滚，保留额外文件及其他设置；拒绝同名冲突、遮蔽插件、
  JSON5、重复键及明确禁用的全局 Hook。文件上限 256 KiB、`0600`，新建目录 `0700`。
- 发送白名单为 schema/event/session key、observer ID、来源序号及可选 run ID、transcript
  session ID、cwd。trigger 只在 Gateway 内判断；正文、历史、工具参数、错误与配置不发送。
  唯一网络目的地为认证数字 loopback，不 await，按会话排序，队列 ≤64；HTTP 一秒 abort
  不代表执行终态。每个已接受 start 预留终态队列位；运行表 ≤512，
  待发送 reset 按会话合并 ≤256，保留来源时序，reset 入队前不接受同会话新 start；不丢弃
  活动/reset 保护来腾空间。soft reset 可保留 transcript ID，新 run 不要求其变化。
  有效 user start 因队列/run 表容量或待发送 reset 无法接受时，同会话已活动 run 全部
  发 `run:unobserved`，此会话在原生 reset 前不再接受 start；缺口会话集合最多 1,024 条。
  再新增缺口将超限时，撤回所有已活动 run 并全局停止接受 start，须 Gateway 重启加载
  新 observer 才恢复；不得由剩余已知 run 的结束推断未观察并发 run 的完成。无定时状态
  猜测、消息发送、审批应答或全局发现扩权。
- 既有 schema-1 真机证据只证明先前 Hook 的加载、到达及 QA reset，不证明新原生观察器。
  2026-09-26 已明确批准 conversation access、安装五文件包并执行官方安全重启，
  Gateway PID 51344、RPC 健康。独立 synthetic QA 用户 run 禁用外部投递和 message tool，
  真实岛任务记录分别观察到 Running → Completed，以及精确原生 `chat.abort` 后的
  Running → completed/Stopped；两次原生 `sessions.reset` 均成功，GUI 确认 QA 卡片移除。
  证据位于 T7 的 `CodexFiles/DevIsland-Optimization/qa/openclaw-native-live-20260926/`，
  详见 `docs/openclaw-hooks-notes.md`。真实 heartbeat 未主动触发，排除仍仅有合成测试覆盖；
  Preview 与既有 release gate 不变，这些局部真机验收不构成整体 release-ready 声明。

### 历史 Hermes shell 发送端载荷过滤（v7.2.2，已由 v7.2.4 原生传输替代）

- 面向已有 Agent 的用户只分发一个 Dev Island.app；连接组件随 App 内置并自动维护，
  QA Launcher 与测试用 Hermes 副本不是安装依赖。Bundle 依赖校验必须先确认
  `Contents/Helpers/IslandHookPayload` 是实际存在的非链接普通 Mach-O 文件，再检查
  Universal 架构与仅系统依赖；缺失及非 Mach-O helper 的发布夹具必须拒绝。
  设置和欢迎引导说明组件已内置；Hermes/OpenClaw 连接或更新成功后展开厂商激活步骤，
  复制按钮只复制固定命令，不执行、代为同意或重启厂商进程。Hermes 六项首次原生授权
  仍在终端完成，授权后新建桌面会话。候选厂商补丁不随 Dev Island 自动安装。
- 六条受管 Hook 命令字符串保持不变；共享 POSIX 启动器仅在 `/hooks/hermes` 分支调用
  原生 Foundation/Darwin 辅助程序。App 内来源为 `Contents/Helpers/IslandHookPayload`，
  复制到 `~/Library/Application Support/island-app/bin/dev-island-hermes-payload`；
  可执行文件上限 4 MiB、当前用户所有、权限 `0700`，沿用原子写入、拒绝链接与并发漂移检查。
  不修改 Hermes 原生 allowlist、自动同意设置或已获同意的命令身份。
- 原始 stdin 仅在内存中有界读取，输入上限 32 MiB；辅助程序硬时限两秒，输出上限
  16 KiB。只输出与固定 `--event` 匹配的 `hook_event_name`、≤ 256 UTF-8 bytes 的
  `session_id`、可选的绝对 `cwd`（≤ 4,096 UTF-8 bytes）、严格布尔类型的
  `extra.completed/failed/interrupted`，以及适用时唯一的 `extra.surface=smart` 标记。
  Prompt、历史、工具输入、审批命令、错误文本及其他用户/厂商正文均不得进入发送结果。
- 辅助程序本身不发网络请求；缺失、失败、超时、输入无效或超限时不发请求，绝不回退
  原始载荷。仅成功过滤后的 JSON 交给现有 curl，另有两秒 HTTP 时限；服务器 1 MiB 上限
  与其他来源的启动器行为不变。超出辅助程序边界的事件仍被丢弃，不宣称无限历史可观测。

### Hermes 桌面运行状态恢复（v7.2.1）

- Hermes 的 `pre_llm_call` 在用户每轮开始时触发，不是工具执行期间的心跳。
  岛在执行中重启时，可在启动、唤醒或手动连接重试时做一次有界实时读取。
- `HermesDesktopRuntimeProbe` 在 v7.2.4 验证完整受管原生插件及官方 enabled/disabled（此前为六项 shell 同意），再校验默认 profile
  的进程登记、桌面会话租约、当前用户和进程启动身份。只访问数字 `127.0.0.1`，通过
  Hermes 原生临时令牌调用只读 `session.active_list`，不创建或恢复对话。
- TaskStore 只为缺失的 `working`/`starting` 会话恢复 Running；Idle、Waiting 与历史
  SQLite 均不用于恢复。窄解码器丢弃标题和 preview，显示固定 Hermes 名称；不新增通知。
  新 Hook 始终优先，读取期间到达 Hook 或发生断开、睡眠、关闭会使旧读取失效。
  真实 Hook 接管该会话后将其移出恢复候选，真实完成 Hook 决定其最终状态。
  关闭时取消并等待探测退出，测试与快照实例默认不启动探测；每个来源仍受 128 会话上限约束。
- 2026-10-05 起，仅在该恢复周期仍有候选时，每 15 秒串行核对原先恢复的身份；
  后续快照不能加入新会话，保留原始创建时间，不重复发送开始通知。确认 Idle、Waiting
  或缺失后中性移除，不制造成功、失败或审批。没有候选时不设置刷新定时器。
- 不可用的读取立即撤回可见恢复行，只保留有界内存候选，按 5、15、30 秒最多重试三次。
  读取中被新 Hook 取代与不可用分开处理；自上次有效快照累计三次冲突后中性结束
  该周期，避免其他活跃会话的 Hook 使旧 Running 永久保留。有效快照重置冲突预算。
  睡眠清空并取消，唤醒通过原有入口开始新周期；代际与取消检查阻止旧结果发布或重新设时。

### Hermes Hook 运行行的中性收尾（2026-10-05，App 已安装；新 observer 真实验收待补）

- 新 observer 的可选 Desktop origin 仅含自身 PID、进程启动时间和固定 surface，
  与有效 vendor turnID 一起作为内存范围元数据。旧 observer 和缺元数据的事件
  保持原有处理，不因 App 更新失去既有恢复／审批能力，也不加入新轮询。
- 新能力只面向已接受的根 Running Hook；本机重新核对当前用户、审阅过的默认
  Desktop 后端、进程、租约与 runtime，并对 native 读取前后身份求交集。
  sessionId 单独匹配不授予收尾资格，CLI／非默认 profile 不加入。
- 同一 Hook 代际先见证 native working/starting，再相隔至少 15 秒独立收到两次
  同身份 idle，期间没有新任务事件、审批或失效，才静默滤掉旧 Running 活动行。
  不生成 Completed／Failed、通知、历史记录或时间戳更新；absence／nil／初始
  idle 不构成结果。原始 connector 行保留，新接受活动立即解除该行的展示过滤。
- Connector 返回同次 actor 处理的全量有界任务及逐行已接受 revision／代际／origin；
  TaskStore 丢弃旧 publication，不能组合新任务数组与旧 metadata。在 await 前的
  逐任务原始事件序号用于否决在途读取；最终被拒的旧事件不能解除当前过滤或重置预算。
  过滤条件核对、写入与发布均在同一 MainActor 同步段内完成。
- 新公开只读 receipt 类型为 `LocalAgentConnectorRow`（`task: AgentTask`、
  `acceptedRevision: UInt64`、`acceptedContext: UInt64?`、`generationID: String?`、`action: LocalAgentEvent.Action`、
  `runtimeOrigin: LocalAgentRuntimeOrigin?`）与 `LocalAgentConnectorReceipt`
  （`publicationRevision: UInt64`、`acceptedMutation: Bool`、`rows: [LocalAgentConnectorRow]`、
  `tasks: [AgentTask]`）。`LocalAgentConnector.applyWithReceipt(_: LocalAgentEvent?, now: Date = .now, context: UInt64? = nil)`
  原子返回 receipt；原 `apply` 保留并返回其 tasks。publication 在每次调用时推进，
  实际接受变更的 row revision 使用 connector 单调计数，不因 TTL 删除后重入而复用。
  全部 owner rows 的元数据来自同一 actor 快照，仍至多 128 行；TaskStore 桥不新增公开 API。
  context 仅由本机 TaskStore 指定，原 `apply` 与其他来源默认为 nil；不读取载荷中的
  同名字段，不持久化。只在实际接受行变更时更新 acceptedContext；拒绝／no-op 不能
  给旧行补上当前 pipeline 资格，不能把 raw ingress 代际当作 accepted 代际。
- 与恢复共用单一串行 sampler，读取启动间隔至少 15 秒，无范围时零轮询。
  最多 16 个 Hook 候选；通常 30 秒复核，首次 idle 后至少 15 秒再确认。
  每任务／轮次在连续两小时内最多 244 次尝试，4,096 项预算账本只存内存，
  睡眠、同轮重复事件、重连不重置。预算耗尽只停止观察，不推断状态。
- 睡眠／断开／授权与运行身份变更使旧观察失效；关闭取消并等待现有 sampler。
  原生接口没有 turnID 或 queued-work 字段，未送达 Hook 的新工作及采样前已结束的
  快速失败仍不可准确辨认。本增量不改变原生准确结果与返回会话的已知支持边界。
- 最新文件判定与兼容读取分开：`isInstalled`／当前 UI 更新判定继续要求最新完整文件；
  内部 `HermesPluginInstaller.readCompatibleEnabledFingerprint(configURL: URL? = nil) -> ReadCompatibleObserverFingerprint?`
  仅允许最新或冻结的已审 V1 三文件
  整套精确匹配，维持目录、权限、标记、启用和撤销检查。V1 不取得新 origin 校验资格。
  不以删除字段、局部 marker、混搭文件或宽泛语法匹配代替完整已审版本。
  fingerprint 只包含安全读取所得的各文件 SHA-256、权限和 stat 身份／版本信息，
  不跨 await 保留配置正文；既有 Snapshot 写事务比较语义不变。
- 设计与最终实现证据分别位于 T7 QA
  `vibe-reminders-20261005/next-hermes-reconciliation-design.md` 和
  `vibe-hermes-running-20261005/verification.md`。完整回归 1,970 项通过，最后阶段预算
  修复后另有 53 项重叠定向复验；405 项构建输入前后一致，双架构普通 App 已安装。
  原生设置确认 Codex 问答就绪、Hermes 审批开关保持开启；Hermes 尚需 observer 更新，
  当时无运行中的 Desktop 可执行程序，审批连接不可用，不作为 V1 实时连接通过证据。
  未改厂商配置或重启 Hermes，新 origin 的真实重复轮次／漏收尾验收仍待补。

### 历史 Hermes shell-Hook 桌面本机验收（2026-09-26）

- 在默认 profile 的两个独立 synthetic QA 会话中，实际观察到首次完成、第二轮
  Running → Completed，以及原生 Stop 后的 completed/Interrupted。两会话同时 Running
  时正常退出岛，再从 T7 启动同一构建，GUI 恢复两张固定 Hermes Agent 名称的 Running
  卡片；停止 QA A 后 QA B 继续 Running，随后正常完成。
- 现有 Smart 审批策略将两次执行同一个 T7 自建固定输出脚本的请求自然升级为人工确认。
  原生 Deny 与 Run once 均出现岛内 Waiting/需要审批，作出决定后恢复 Running 并
  Completed。Deny 保持脚本 `0600` 未执行；Run once 仅成功输出固定标记。未修改审批
  策略或原生 Hook 同意，配置与同意文件指纹不变。这不是 smart 自动裁决抑制的真机验收，
  也不能把拒绝工具后的正常完成算作 failed turn；岛仍不提供审批应答或停止控制。
- 仅对白名单中的两个自建 QA 身份调用精确原生 `session.close`，均返回 `closed: true`；
  GUI 卡片数 4 → 3 → 2，移除 QA 卡片并保留会话历史。厂商关闭流程先发 interrupted
  `on_session_end` 再 finalize，因此保留的 QA 行最终均为 completed/Interrupted；不声称
  保持关闭前的 Completed 阶段。证据位于 T7
  `CodexFiles/DevIsland-Optimization/qa/hermes-native-live-20260926/`，详见
  `docs/hermes-hooks-notes.md`。
- 另一次正常退出岛后，前后确认 7824 无监听，新建 QA C 的纯文本回合仍正常返回固定
  回复。最终重启岛时，精确 SQLite 查询无 QA C 行，GUI 仅保留两个原有 Codex 卡片，
  Idle 不被误恢复为 Running。随后精确原生关闭 QA C 返回 `closed: true`，保留历史，
  GUI 仍为两卡；三个 QA 均已关闭。`listener-off.json` 只证明连接被拒绝时 fail-open，
  不代替黑洞超时验收；这次最终重启与前述双会话运行恢复是两次独立检查。
- Desktop GUI 显示 `v0.21.5+2291 (+1)`；此记录不证明运行进程加载了磁盘 vendor HEAD，
  既有源码 pin 不变。Desktop 长历史、默认日常实例的 failed turn 修复部署、黑洞超时
  fail-open、断开配置后重启 Hermes，以及 CLI/TUI/gateway 真机验收仍待完成；独立
  原生运行时与 T7 Desktop 候选检查见下节。
  已安装 helper 与运行 App 内 helper 的 SHA 一致，额外合成 stdin 检查将 2,097,465 bytes
  过滤为 184 bytes，仅含事件/会话/目录；prompt/history 标记未保留，exit 0。此检查不发
  HTTP，不是原生 Desktop 长历史验收；未向模型提交大历史。Preview 与现有 release gate
  不变；本轮仅补验收证据，不改变生产 API、契约版本或宣称整体 release-ready。

### Hermes 隔离原生运行时与失败候选修复（2026-09-26）

- 另以 vendor checkout `8fe53200c7fcb65ef0650d6ede59b28d5cd761e9` 为隔离测试基线，
  不替换既有源码 pin，也不推断 Desktop 运行代码版本。T7 独立 HOME/config/cache、
  空工具集合和精确随机 loopback provider 运行真实 `AIAgent.run_conversation`；未使用
  真实凭据、用户历史或远端模型，未改原生同意/allowlist。
- 测试进程观察原生生命周期回调，再调用原生 serializer 和现有已打包 helper；原始长
  历史 `pre_llm_call` 从 2,098,011 bytes 过滤为 228 bytes，正常结束，未保留原始正文。
  此路径不经过 Desktop 注册、launcher transport 或真实岛 HTTP 服务。
- HTTP 400 和重复 HTTP 500 的失败结果在 API retry loop 后直接返回，绕过 finalizer
  而无结束 Hook；原始失败证据保留。较早 500 的 body 为 `invalid_request_error`，属
  非重试错误；另有 `server_error` 连续两次请求证明真实重试耗尽。
- T7 候选 patch 只对该分支严格 `failed is True` 补原生 `on_session_end`，保留
  `_persist_disabled` 条件、固定原因且不传原始错误。未改生产源码的 Swift decoder
  将候选 400/耗尽 500 归一化为 Running → Failed；成功、长历史及 500→200 恢复均
  恰好一次 Completed 结束；禁用持久化的成功与失败均无 Hook。补丁未安装到用户日常 Hermes。
- 证据与补丁在 T7 `CodexFiles/DevIsland-Optimization/qa/hermes-isolated-runtime-20260926/`。
  preflight、其他 transport 和重试退避期间 Stop 等仅 interrupted 早退不在候选范围内；
  此原生运行时测试本身不证明 Desktop 注册与传输；另一次 Desktop 候选验收见下节。
  不据此声称全生命周期通过。Preview、契约版本及发布门禁均不变。

### Hermes T7 独立 Desktop 候选失败验收（2026-09-26）

- T7 独立 `Hermes DevIsland QA.app` 使用唯一 Bundle ID、独立 `HERMES_HOME` 和
  Electron userData，启动上述 vendor commit 的 T7 archive 与单文件候选补丁；校验
  source `PYTHONPATH`、父进程身份、backend PID/启动时间及独立 spawn ledger。
  用户日常 Hermes 安装未打补丁；此验收不等于候选已部署到日常实例。
- 用户仅为 QA profile 的 `pre_llm_call`、`on_session_end`、`on_session_finalize`
  三条精确命令手动完成原生同意；QA 客户端只读核对 allowlist，不写入或自动批准。
  不据此声称日常 profile 六项同意，不扩展默认 profile 安装器支持范围。只创建新的
  固定标题/合成 prompt QA 会话，保存其 stored/runtime ID 后才准许 submit/close；
  临时 token 仅在内存中，SQLite 只查这些精确身份的 status/current_phase/updated_at。
  模型仅为本地 loopback fixture；原生 Hook 经已安装 launcher/helper 与真实认证
  loopback listener 到达现有岛构建，未使用远端模型或用户对话内容。
- `candidate-400-v2` 恰好一次 streaming HTTP 400，原生 complete 事件状态为 error，
  岛 Running → Failed / `Turn failed`。`candidate-500-exhausted-v2` 恰好三次 500，
  其中两次 streaming，同样 Running → Failed。`candidate-500-recovered` 的响应为
  500/500/200、其中两次 streaming，原生 complete 与岛 Running → Completed，未出现
  中间 Failed。三份新结果均通过精确请求计数与状态断言，未放宽为“至少 N 次”。
- 两个 500 用例的外层 API 尝试上限为 2；首个无 delta 的 streaming 5xx 额外发一次
  non-stream unmask probe，60 秒窗口抑制下一次 probe。因此物理请求是两次外层
  尝试加一次探测，不是三次外层重试。`fixture-stream-probe-notes.json` 固定源码
  依据；provider 证据保存精确状态计数及 streaming 总数，不记录逐请求 stream 顺序。
- CUA 分别核对精确 QA 路由内的原生格式拒绝、服务器错误与合成完成回复，岛 GUI
  显示对应失败/完成。两个通过的失败用例 native close 均为 true，GUI 卡数 6 → 5；
  关闭保留历史，数据库失败行随后变为 completed/Interrupted，故保留关闭前失败证据。
  恢复用例 native close 也为 true，GUI 卡数同样 6 → 5。Desktop 记录的是每轮观察到
  一条 `message.complete` 与状态序列，不直接证明终端 Hook 的发射次数。
- 旧 `candidate-400` 因合成 context 上限不足而初始化失败，零 provider/Hook；旧
  `candidate-500-exhausted` 虽正确进入 Failed，但原预期漏算 probe，仍保留 `ok:false`。
  新用例使用独立身份，未改写旧证据。结果和 GUI 记录位于 T7
  `CodexFiles/DevIsland-Optimization/qa/hermes-desktop-failure-20260926/`。
- 单独的清理证据确认 QA Desktop 正常退出、backend 与本地 provider 停止；原实例
  五项配置/同意/vendor/launcher/helper 指纹全同，原四个应用进程仍存活。两个 QA
  App 的签名和归档内容通过校验后移除可启动副本，在 T7 保留可恢复归档，CUA 确认
  QA launcher 消失。详见 `final-process-and-fingerprint-check.json` 与
  `archive-cleanup.json`，不从回合终态推断清理完成。
- 仅覆盖候选的严格 failed API retry-loop 终局；preflight、其他 transport、重试退避
  期间 interrupted-only 早退、Desktop 长历史、黑洞超时和日常实例部署等边界不变。
  Preview、源码 pin、契约版本与现有 release gates 均不变。

### 历史 Hook 协议与安装（Hermes 已由 v7.2.4 替代）

- 注册表增加 `hermes`（Hermes Agent `0.21.5`，commit
  `749220ef0007f8d87bd1531f1c24b0fe93816385`）与 `openclaw`（OpenClaw `2026.6.6`，
  commit `8c802aa683510c7f7503597b54c3021733245e59`）；两者保持 `.preview`，没有岛内审批响应。
- Hermes 默认 profile 只维护 `~/.hermes/config.yaml`。六事件为 `on_session_start`、
  `pre_llm_call`、`pre_approval_request`、`post_approval_response`、`on_session_end`
  与 `on_session_finalize`；`on_session_end` 是本轮结果，finalize 才移除会话。smart 自动
  审批与缺少生命周期 session ID 的旧审批载荷不得制造人工注意力。原始 stdin 可含敏感
  内容，须先经过上述原生辅助程序过滤；认证 loopback 只传输白名单身份与类别字段。
- YAML 使用精确 Yams `6.2.2`（`a27b21e0c81c5bf42049b897a62aaf387e80f279`）完整校验，
  只编辑显式 managed block、保留其余字节；不支持结构、重复键、受管块漂移与不安全文件失败关闭。
  首次同意需在终端运行 `hermes --profile default --cli`，由 Hermes 自己询问；桌面后台无
  交互终端时会跳过未同意的 Hook，授权后须新建桌面会话或重启桌面版。
  `hermes hooks list` 只查看；禁止写 allowlist 或 `hooks_auto_accept`。
  移除配置后须重启 Hermes 才能卸载内存中的 callbacks。
- OpenClaw 的文件、权限与原生 run 语义以本节 v7.2.3 契约为准。
  用户可从设置明确请求安全重启或运行 `openclaw gateway restart --safe` 激活变更，Dev Island 不自动重启 Gateway；
  不提供终端 fallback、精确会话深链接或岛内审批操作。
- Settings/Welcome 为两者展示各自激活指引，不得弹 Codex 授权流程。Hermes 的同意状态
  不独立验证；精确配置存在且本进程收到经过认证与解码的 Hermes Hook 后才显示
  **Connected**（已收到活动），否则为 **Configured**（等待首次活动）。桌面恢复、历史与
  其他来源事件均不构成 Hermes 连接证据；收到 smart 忽略事件仍证明传输到达，但不产生
  人工注意力。Settings、Welcome 与 Support 共用此来源证据，已到达时不再重复首次同意
  指引；CLI 无本进程到达证据，仍保持 Configured。OpenClaw 的连接确认自 2026-10-05
  起要求上文独立的当前插件活动回执；通用到达仍只证明通道活动，不能替代构建证据。
  到达也不证明 Hermes 六项全部获准。新增
  `TaskStore.resetLocalHookActivationEvidence(for: String? = nil)`；成功 install/update/uninstall
  后清除变更前缓存的到达证据，Disconnect All 清除全部。监听器重试/新周期也清除旧
  到达证据；迟到的状态回调只清除其边界之前的事件，`.listening` 不得清除新事件。
  重置同时失效报告缓存和旧异步诊断结果，即使重置前后事件集合都为空也不得重新发布。
  仍在内存中的旧 handler 可以再次
  发出事件，更新或移除后必须重启 Gateway 才实际生效；到达证据不代替真实会话验收。
- 隔离 fixtures 覆盖 Hermes 配置、载荷与命令 argv，以及 OpenClaw 配置、原生插件
  的 Node 执行与 loopback。2026-09-25 已在本机完成 Hermes 六项原生同意，并实际观察到
  岛重启后恢复桌面运行卡片；该历史证据范围仅限上述观察，后续验收见本节
  2026-09-26 Hermes 桌面本机验收。同日 OpenClaw schema-1 的官方安全重启确认 PID 变更、
  RPC 健康及有效 handler；
  `deliver: false` QA 运行到达后，原生 `sessions.reset` 移除了 QA 卡片。`chat.send` 的
  `/stop` 未发 stop Hook；另一个普通 main-key 卡片在 Gateway 全部活动计数为零时仍在，
  暴露了旧协议的背景分类与无投递终态缺陷。上述历史证据不作为 schema-2 验收，不记录
  非 QA 身份或正文。品牌素材仍受独立发布门禁约束。

## Codex 监控合并前评审修正（v6.95.0）

对 v6.92–v6.94 做五视角评审（能耗、安全隐私、正确性、应用与本地化、文档与门禁）后的修正。
读取内容、上限与合并规则不变；本节只改表现、策略与一致性。

- `CodexSessionPhase`：解析器写入 `currentPhase` 的是稳定标记（`codex.response.finished` /
  `.interrupted` / `.failed`），不再是英文句子。`CodexSessionMonitoringPresentation.responseStatus(_:phase:)`
  与 `displayPhase(for:)` 负责本地化；紧凑岛条与通知正文都经此映射，其他 Agent 的阶段原样透传。
  真实失败显示"本轮回复失败"，用户自己中断显示"本轮回复已中断"。
- 用户自己中断（`turn_aborted`）不再触发"需要关注"通知：`TaskNotificationKind.decide` 对
  `CodexSessionPhase.isInterruption` 的 `.failed` 返回 nil；真实失败仍通知。
- 快速扫描同时覆盖本地日历与 UTC 日历的最近三日目录（实测 Codex 以本地日期命名
  `YYYY/MM/DD`）；`Limits.localTimeZone` 仅供测试注入。
- 历史持久化去重：Codex 快照只在 id/标题/状态/阶段/等待消息/创建时间/目录变化时写 SQLite，
  仅 `updatedAt` 变化不重写；Clear History 与退出时重置该签名。监控循环以 `.utility` 优先级
  运行，状态值不变时不写 `@Observable` 属性。关闭监控不再留下已结束的占位 task。
- `CodexHookAuthorization.review()` 在 `CODEX_HOME` 与 Hook 安装目录不一致时抛出新的
  `CodexHookAuthorizationError.unsupportedHome`，App 给出独立文案而非"未安装 Codex"。
- 授权表单：新增一句说明将在 `config.toml` 中仅为这些条目保存信任记录；Cancel 绑定 Esc；
  标题带 header trait；签名 CLI 在 `.task` 中后台定位一次，仅在定位到时才显示"复制启动命令"。
- Welcome 第四步 Codex 信任指引改为"审阅并授权"；删除 5 个已无引用的旧引导文案键。
- `LocalLiveReadinessProbe.verifiedCodexVersion` 改为 `0.153.4`，与授权接受的版本一致。
- 时间戳解析：两个静态 `ISO8601DateFormatter`，小数位数不是 3 位时先归一化再解析。
- `Package.resolved` 恢复为 CI 工具链解析结果（含 CSQLite / SQLCipher.swift 钉子、不含
  swift-configuration）；本机 Swift 6.3.2 的 `swift package resolve` 不改写该文件。
- 门禁：授权写入端遵守与只读探针相同的进程/日志/shim 禁令；解析器不含英文短语；岛条与通知
  经本地化映射；readiness 与授权版本钉一致；对应回归测试就位。

## 持续打开的 Codex 日志写入通知（v6.94.0）

真机发现 Codex 长期保持 rollout writer 打开。目录级 FSEvents 与 FileEvents 两种模式
都可能仅在文件关闭时交付事件；仅依赖它们会让新一轮运行继续显示为上一轮已结束。
隔离持久 writer 的两次 append/fsync 及真实目录 metadata 差分均已复现此问题。

- 原单条 FSEvents 订阅保留，用于目录/候选发现；不读取事件携带的路径。
- `CodexSessionLogMonitor.fileWatchTargets` 仅传递已经有界发现的候选相对路径及 device/inode。
  `CodexSessionLogWatcher.updateFiles(_:)` 最多建立 64 个活跃候选订阅：从根目录逐级
  `openat` + `O_NOFOLLOW`，最终 `O_EVTONLY` + `fstat` 核对普通文件与身份，不读取文件内容。
- 每个候选由 `DispatchSourceFileSystemObject` 监听 write/extend/attrib/delete/rename/revoke。
  同一身份复用订阅；先取消已移除或身份变化的旧订阅，再验证并建立新订阅。旧描述符由
  自己的 cancel handler 异步关闭，排空前可能短暂与新描述符并存。关闭监控或退出取消所有
  订阅。失败明确降级，不能声称持续监控正常。
- FSEvents、文件通知和重新订阅信号共享一次性合并窗口，首次变化后最多等待一秒，不因
  后续写入无限延期；没有新事件时不再设置定时器。新的文件订阅完成后补一次读取，以覆盖
  前一次读取与订阅建立之间的写入。读取/遍历上限与原状态合并规则保持不变。
- 此上限仍只覆盖最多 64 个候选；超过范围的会话不承诺实时跟踪。性能验收不能把
  FSEvents 零事件当成无日志活动，须同时核对只读 metadata 前后差分。

## Codex 会话监控事件驱动化（v6.93.0）

v6.92 的只读监控以 1 秒 / 3 秒定时轮询驱动，违反“稳态不设定时器、不轮询”的能耗原则。
本节把读取时机改为事件驱动；读取内容、上限、解析与合并规则沿用 v6.92，不变。

- `CodexSessionLogWatcher`：对 `~/.codex/sessions`（或 `CODEX_HOME/sessions`）建立唯一一条
  FSEvents 订阅，只用目录级事件与标志位，不请求、不读取、不记录任何事件路径；内核按
  `coalescingLatency = 1.0` 秒合并突发，监听器自身不设周期性定时器。根目录尚不存在时改盯其父目录
  `~/.codex`，根出现后订阅自动移到根上；父目录也不存在时不向上盯任何目录（无 Codex 的
  机器不产生监听唤醒），等待 `refresh()`。根被删除或改名产生 root-changed 事件并重建订阅。
  订阅目标按目录 device/inode 绑定，不把不存在的路径当成有效订阅；`refresh()` 返回当前
  可用性，失败后允许后续显式刷新恢复，但不自行重试。重订阅完成后补发一次变化信号，覆盖
  旧订阅结束与新订阅建立之间的写入。
- `CodexSessionChangeSignal`：actor，把突发事件折叠成一次唤醒，并让监控循环在“有变化”
  或“到期”二者先到时醒来；取消立即释放等待者。
- `CodexSessionMonitorSchedule`：无观察时不设截止；否则取最早到期时间（运行中 30 分钟、
  已结束 2 小时，与监控器过滤共用常量），且不早于 `minimumDelay = 1.0` 秒。上一轮因 2 MiB
  预算未读完（`CodexSessionLogMonitor.hasDeferredReads`）时安排 1 秒后的一次补读，而非等事件。
- `TaskStore` 监控循环：`poll()` → `watcher.refresh()` → 发布 → `signal.wait(until:)`；
  FSEvents 拒绝订阅时状态从 `.available` 降为 `.unavailable`，不回退为定时器。Codex Hook
  快照到达且监控状态为 `.notFound` 时通过 `codexSessionMonitorNudge` 唤醒一次，让刚安装的
  Codex 立即被发现。关闭/切换/退出仍走原有代际与取消栅栏。
  `.changed` 唤醒后的读取强制有界全目录发现，避免十秒缓存漏掉旧目录内重开的任务；到期及
  预算补读仍可复用发现缓存。真实审批取消或超时时立即重新合并已读取的终态，再由原监控
  owner 完成历史写入，不等待下一次磁盘变化。
- 门禁：`verify-security-invariants.sh` 断言 TaskStore 不再含周期性 `Task.sleep` 轮询、
  监听器不含路径读取/日志/网络/授权调用；`verify-performance-analysis.sh` 固定 1 秒合并、
  30 分钟 / 2 小时保留与 1 秒最小间隔及对应回归测试。

## Codex 独立会话监控与显式授权（v6.92.0）

本节依据用户要求重新设计 Codex 接入，取代下方 v6.91 的“打开桌面版并粘贴 `/hooks`”引导。
`/hooks` 是 Codex CLI 管理入口，不能作为桌面聊天指令发送。

- `TaskStore.codexSessionMonitoringEnabled`、`codexSessionMonitorStatus` 与
  `setCodexSessionMonitoringEnabled(_:)` 独立控制只读会话监控。普通启动默认启用；预览、
  单元测试 fixture、性能 QA 与 production-hermetic 启动保持 inert，不读真实会话文件。
- 新 `CodexSessionLogMonitor` 只读 `sessions/YYYY/MM/DD/rollout-*.jsonl` 的近期活动，包括旧会话续聊；发现、候选数、
  读入字节、单行、内存与状态保留均有界。跳过链接、非普通文件、子代理与供应商后台会话，
  按源事件时间而非扫描时间更新任务，允许取消，退出时必须结束监控任务。最多 64 文件 / 2 MiB
  内容每轮；文件系统变化或距上次全量发现 ≥10 秒时做有界全量扫描（最多 8,192 目录项），
  其余补读只查最近三日与已追踪文件；超限报告降级。读取时机自 v6.93 起由文件系统事件与
  到期截止驱动，见上节。
- 只提取会话 ID、轮次 ID、工作目录、受限标题和生命周期状态；不保存/记录原始对话或工具输出，
  不读取认证文件，不调用网络或续跑用户任务。新监控是独立的数据源，原有元数据健康探针
  `LocalAgentActivityProbe` 继续保持不读文件内容。
- 会话元数据本身不代表运行；本轮开始/活动、结束、中断分别生成相应观察。旧轮次结束不得覆盖
  新轮次运行；未知格式不推测状态。日志不创建审批请求、不决定 Allow/Deny，也不证明 hooks 已信任。
- hooks 与日志用 source + session ID 合并成同一张卡；真实未决审批优先。历史装载（含延迟发现）不触发
  完成通知，重复扫描不刷新时间或重复通知。关闭监控只撤掉观察数据，保留真实 hook 会话与审批。
- Codex 授权必须先展示当前 Dev Island 精确 hook 定义，由用户在 App 内明确确认；仅使用
  OpenAI 签名 CLI 的 `hooks/list` 提供的 key/hash，写入前复验定义未变，再经 Codex 配置 API
  更新这些条目的 `trusted_hash` 并复查。不得自动授权、伪造 hash、授予其他 hooks 信任、改变
  Codex 的 sandbox/approval 模式或接管会话。API 不兼容、定义变化与验证失败必须明确失败，
  可提供 CLI 人工审阅作为回退。此用户确认路径取代 v6.91 的“永不更改信任”产品限制；只读
  `CodexHookTrustProbe` 本身仍不得写配置。
- `CodexHookAuthorization.review()` 返回不可变 `CodexHookAuthorizationReview`；用户确认后
  `authorize(_:)` 校验 5 分钟有效期、配置版本和精确定义，再写入与复查。当前支持经核对的
  `codex-cli 0.153.4`，其他版本明确回退。`verifiedExecutableURL()` 只复用签名校验路径发现。

## Codex 一步信任引导（v6.91.0）

- Settings › Agents 的 Codex 卡在 `installationState == .current` 且信任未验证时，显示
  `CodexTrustGuidance`：一句固定说明、从 `LocalAgentDescriptor.codex.hookEvents` 派生的条目名
  （不得硬编码）以及"打开 Codex 并复制 /hooks"按钮。按钮只把 `reviewCommand` 放进系统剪贴板并按
  bundle id `com.openai.codex` 激活 Codex；Dev Island 不得向 Codex 输入、启动线程或改动信任。
  Codex 未安装时剪贴板仍被填充并显示固定提示。
- App 重新成为活跃应用时，卡片在信任未验证的前提下自动重跑既有 `refreshVendorActivationIfNeeded()`
  只读探针；不新增 `LocalAgentConfigurationExecutor.run(` 调用（SettingsView 仍为 4 处、
  OnboardingView 仍为 2 处）。Welcome 第四步的 Codex `configured` 分支复用同一按钮。

## 本地 Agent Hook 心跳（v6.91.0）

- `LocalAgentActivityProbe` 只对已知供应商（codex → `~/.codex/sessions` 与 `archived_sessions`
  下的 `rollout-*.jsonl`；claude-code → `~/.claude/projects` 下的 `*.jsonl`）做元数据枚举：
  最多 8,192 个目录项，只读文件类型与修改时间，树内符号链接一律跳过，符号链接根只解析一次；
  不得打开、读取或复制任何会话文件。未知供应商返回 `unsupported`。
- `TaskStore` 在 `ingestLocalAgentEvent` 入口按 source 记录最后一次 Hook 事件到达时间（仅内存）。
  `refreshReportingHealth(now:probe:)` 在后台任务里读取 Hook 诊断与活动探针，只把
  `LocalAgentReportingSnapshot` 这种低基数结果发布到 MainActor；只在面板展开、状态菜单打开与
  Settings › Agents 出现时按需刷新，不得引入定时器或轮询。
- `LocalAgentReportingSnapshot.derive` 是纯函数：只评估 connected/configured 的 Agent；活动在
  120 秒窗口内且既无窗口内 Hook 事件也无该 source 的在岛会话 → `not-reporting`；有事件或有在岛
  会话 → `reporting`；活动过期或不存在 → `idle`；不支持 → `unknown`。不新增
  `LocalAgentHookConnectionState` 枚举值。
- 展示只允许 Agent 显示名与固定文案（Codex 指向其 `reviewCommand`，其余指向 Settings › Agents），
  出现在空闲岛、状态菜单一行与 Settings › Agents 提示卡；不得包含路径、会话 ID 或文件名。
  CLI `local-hook-status` 追加 `[CLI] activity <source>=recent|stale|none|unsupported` 行，
  既有行保持逐字节不变。

## 托管本地 Hook 启动器（v6.90.0）

- 每个命令式连接器写入 Agent 配置的 Hook 行必须精确为
  `"${HOME}/Library/Application Support/island-app/bin/dev-island-hook" --route /hooks/<source> --event <Event> --port 7824 || true`。
  行内不得出现端口以外的传输细节：协议 Header、授权 Header 文件、终端/tmux 提示、超时与
  重定向全部只存在于启动器内。`/hooks/<source>` 路由继续充当管理条目 marker，因此旧的内联
  curl 行与新行由同一 marker 识别、更新与卸载；`|| true` 保证启动器缺失时 Agent 仍 fail-open。
- 启动器由 `LocalHooksInstaller.launcherScript()` 从注册表渲染为无模板变量的静态 POSIX `sh`
  程序：动作事件表（`actionHookEvents`）与不带终端提示的路由（`usesTerminalFallback == false`）
  是唯一的注册表输入；`--route/--event/--port` 参数须通过字符集校验，否则直接 `exit 0`。
  动作事件使用 `/usr/bin/curl -m 95` 并保留 stdout，其余事件 `-m 2` 并丢弃输出；授权值每次调用
  从 `-H @<private-header-file>` 读取，绝不缓存。
- `LocalHookLauncher` 只接受当前用户拥有、单硬链接、`0700`、不超过 64 KiB 且字节精确等于模板的
  普通文件为 `current`；字节不同为 `stale` 并原地修复；链接、他人拥有、错误 mode、多硬链接或
  超限一律 `unsafe`，只报告不替换。父目录 `bin` 为 `0700`，写入沿用 `ManagedConfigFile` 的
  原子替换与提交前复验。
- 只有生产监听器（`LocalHookAuthorizationStore.rotate()` 路径）在每次授权轮换成功之后非致命地
  自愈启动器；注入授权的测试、hermetic 与 QA 监听器不得写入它，两个 QA 隔离门禁把
  `island-app/bin/dev-island-hook` 列为禁止出现的产品状态。启动器写入失败不得让监听器
  `unavailable`。
- 无显式 `configURL` 的生产 `install()` 先确保启动器为 `current` 再写配置；JSON 安装先移除
  所有事件下的管理条目再追加当前集合，旧事件下遗留的内联 curl 行不得残留。
- 迁移语义：升级到本版本后，旧内联 curl 行显示为 update-required，用户在 Settings 更新一次；
  Codex 因定义变化需在 `/hooks` 重新信任**一次**，此后 Dev Island 升级不再改动该行。
  `CodexHookTrustProbe` 继续以 `hookCommand(for:)` 为期望定义。

## 可信代码身份单实例接管（v6.84.0）

- 普通 Finder/LaunchServices 启动必须在创建 IslandWindow、启动本地服务或写入 LaunchHealth 前，
  枚举当前用户会话中同 `Bundle.main.bundleIdentifier` 的 App 进程；除 Bundle ID、PID 与终止状态外，
  只允许 Security.framework 由动态 PID 解析有效代码签名的 identifier、Team ID 或 CDHash。不得读取
  其他进程命令、窗口内容、可执行路径、环境、偏好、IPC 或用户数据，也不得记录代码身份。
- SwiftUI root `Settings` Scene 必须在 gate 前保持 inert。根 `App.body`、Scene builder、AppDelegate
  stored-property initializer 与任何 pre-gate closure 求值都不得构造绑定 `TaskStore.shared` 的
  `SettingsView`，也不得以其他方式触发 TaskStore、SQLite、Keychain、listener、通知或产品窗口。
  Settings 的真实内容只能在当前进程已确定继续作为 owner 后延迟创建；只证明
  `applicationDidFinishLaunching` 回调内部 gate 早于 `IslandWindow()`，不足以证明该边界。
- 当前进程与候选签名 identifier 都必须精确等于自身 Bundle ID。非 ad-hoc 签名必须通过
  `anchor apple generic`、精确 identifier 与证书 OU 要求，双方再以同一非空 Team ID 建立跨版本
  Developer ID 边界；只有 signing flags 明确标记为 ad-hoc 时，才允许用非空且完全相同的 CDHash
  信任同一运行 Mach-O slice 的 byte-identical QA 副本。Team/hash 混合、非 ad-hoc 且无 Team、
  缺失或不一致全部忽略。
  当前自身身份无法证明时 fail open。
- ad-hoc CDHash 是 Security.framework 为当前实际运行的 Mach-O slice 返回的代码身份，不是整个
  Universal executable 的 SHA-256。即使 App tree byte-identical，native arm64 与 Rosetta x86_64
  仍有不同 CDHash，必须互不信任并 fail open；live QA 必须记录进程架构和对应 slice CDHash，不能
  用 Universal executable hash 或另一架构的 CDHash 代替。
- 选择策略必须确定且有界：同 Bundle 候选最多 32 个，超限直接 fail open；可信 live candidate 中
  最低正 PID（最早实例）获胜。只有比当前 PID 更早的可信进程可要求当前实例 yield。选出 winner 后
  必须由同一 PID 再解析一次代码身份，并要求与首次身份逐字一致；进程消失、PID reuse 或身份漂移
  都必须 fail open。
- 当前实例只有在 AppKit 成功激活精确、二次验证后的 winner 后才能退出。当前为最早可信实例、
  winner 消失或激活失败时继续启动，不能让两个实例同时退出，也不能激活不可信的同 Bundle App。
- yield 实例必须在 Island、status item、TaskStore bootstrap、通知、更新器与 launch-health marker
  之前终止；其 `applicationWillTerminate` 不得 shutdown 未启动的共享服务或改写 launch-health。
- `production-launch-smoke` 的精确参数+环境双重 opt-in 必须绕过单实例 gate。这样 CI/维护者可在
  已安装 App 运行时验证冻结 Production artifact，而不会激活、退出或读取用户 App 状态；该绕过
  仍保持 TaskStore、SQLite、Keychain、Hook、Manus、通知、Welcome 与 Sparkle 全部 inert。
- 启动普通 live owner 来验收真实 listener 的测试不具备上述 hermetic 性质。单独设置
  `CFFIXED_USER_HOME` 不隔离当前用户的 login Keychain；普通 `TaskStore.bootstrap()` 仍可能读取
  shipping `manus_api_key` 并启动 Manus 网络生命周期。因此这类 run 必须明确标记为 ordinary-live、
  预先处理真实凭据/网络风险，且不得称为 hermetic 或用来证明 Keychain/网络零访问。
- 本 gate 不授权 IPC、不接收跨进程 payload，也不终止其他进程。未包含 gate 的旧二进制在新版
  已运行后主动启动，仍不能由新版安全强退；本地不同 CDHash 的 ad-hoc 版本也会 fail open。正式
  跨版本唯一 owner 依赖同 Team 的 Developer ID 签名链，不能用 Bundle ID 或产品资源冒充。
- `single-instance-identity-v2-20260831` artifact 因 root Settings Scene 在 gate 前可能构造
  TaskStore-backed SettingsView 的 pre-gate Scene 风险拒绝。其签名、依赖闭包、回调内反汇编和
  进程结果只能保留为诊断材料，不能升级为 v6.84 接受证据，也不能与后续样本合并统计。
- 修复 inert root Scene 后的 `single-instance-identity-v3-20260831` 是当前 authoritative artifact；
  `live-identity-matrix-v6` 在锁屏、arm64、ordinary-live 范围内通过。20/20 个 LaunchServices 副本
  PID 均消失，耗时 min/median/p95/max 为 231/235.5/302/1,155 ms；每轮始终只有一个 App owner
  和一个 `127.0.0.1:7824` listener，owner 的完整观察 socket 集没有其他 INET socket，duplicate
  private home 每轮前后为空。不同 ad-hoc CDHash impostor 的 activation count 保持 `0 → 0`，未被
  激活或终止，真实 App 继续作为唯一 listener owner。该结论只接受同一 arm64 slice 的本地进程级
  仲裁、服务/状态隔离与不同-CDHash 拒绝，不把 ordinary-live run 描述为 hermetic。
- v3 仍不证明同 Team Developer ID 跨版本仲裁，也不覆盖 native arm64 与 Rosetta x86_64 的跨-slice
  互信；后者按契约必须 fail open。显示全程 locked，因此可见 winner 激活、窗口/焦点路由、动效与
  VoiceOver 仍待解锁验收。LaunchServices 启动返回的 PID 可观察消失，但 harness 不拥有可 `wait()`
  的 child process，真实退出码（包括是否为 0）不可观察；不得用 PID 消失或另一次 hermetic smoke
  的 status 0 冒充这 20 轮的退出码证据。

---

## 注意力队列与稳定排序（v3.9.0）

- 跨状态优先级保持 `Waiting > Failed > recent Completed > Running > old Completed`（v7.2.46 起失败也只在新鲜的 60 秒内领头，之后与更早的结果同列）。
- `pendingActionRequests` 的追加顺序是需要人工介入会话的权威队列；同一会话只取
  最早请求的位置，后续排队问题不得让该会话重新跳动。
- 有交互请求的 Waiting 会话排在没有交互请求的 Waiting 会话之前；队列内按请求
  到达顺序，其他 Waiting 与 Running 按创建顺序稳定显示。
- Waiting/Running 的 `updatedAt`、阶段文字或持续时间刷新不得改变行顺序；Failed 与
  Completed 已终止实时进度，仍按状态转换时间展示最新结果。
- 面板级键盘快捷键只属于 `pendingActionRequests` 中最早的未解决请求；用户在面板内解决后下一项
  自然接管（请求自行离开时先暂扣，见 v7.2.16 的 `RequestShortcutHold`）。v7.2.51 起：`⌃Y` 允许或批准，`⌃N` 只用于存在拒绝语义的审批/Plan Review，`⌃↩` 用于问题的下一步与提交，
  `⌃T` 只用于回到 Claude Code 的问题/Plan Review（此前依次为 `⌘↩`、`⌘D`、`⌘↩`、`⌘O`）；`Esc` 永远只收起岛，不得作出
  Allow、Deny、Approve、Reject 或 Submit 决策（输入法组字时的那一次 Esc 原样交给输入法，岛不收起，v7.2.20）。
- 系统级快捷键（v6.87.0；v7.2.51 起按键为 `⌃Y` / `⌃N`，且只在队首请求的两个决定按钮显示在屏幕上时
  才注册，见本文档开头 v7.2.51 一节）：通过 Carbon `RegisterEventHotKey` 注册，不依赖辅助功能授权，
  注册期间在任何 App 前台时都作用于 `pendingActionRequests.first`。
  只有 `.permission` 请求可被快捷键直接 Allow / Deny；`.question` 与 `.planReview`
  不得盲目 Approve、Reject 或 Submit。
  队首请求自行离开后的 2 秒内，快捷键不作决定（v7.2.16）。
  快捷键成功交付决策后必须发布 `islandGlobalDecisionApplied`，面板据此显示与岛内点击相同的
  回执。开关键 `island.shortcuts.globalDecisions` 默认开启，关闭后立即注销热键。
- 项目分支标签（v6.87.0）：本地会话的 TaskCard 在 Agent 名之后显示项目当前 git 分支。
  `ProjectBranchReader` 是 App 内唯一打开用户项目文件的路径：从 `taskURL` 目录最多向上
  8 层查找 `.git`（目录或 `gitdir:` 文件），以 O_NOFOLLOW 描述符读取当前用户拥有、
  至多 4 KiB 的普通 `HEAD` 文件；只返回 ≤64 字符的 control-free 分支名或 7 位 detached
  前缀。结果只在 `ProjectBranchCache` 内存中保留、每项目至多 30 秒刷新一次，不得进入
  SQLite、日志、诊断或状态菜单；远程任务与非 git 目录不显示任何内容。
- 今日活动汇总（v6.88.0）：`TaskStore.todayActivity: DailyActivitySummary?` 与
  `refreshTodayActivity(now:)` 只暴露当天开始的会话数、`updated_at - created_at` 的总
  活跃秒数与当日 Allow 次数。会话数与时长经 `SQLiteStore.dailyActivity(dayStart:dayEnd:)`
  只投影两列时间戳并沿用 bounded-row 谓词与 verified-read 边界；Allow 次数由
  `DailyDecisionCounter` 在 `finishActionRequest` 的 `.permission(.allow)` /
  `.planReview(.allow, _)` 分支按本地日分桶写入偏好，上限 100,000。刷新只在 bootstrap、
  面板展开与状态菜单打开时触发，不得轮询；`clearStoredTaskHistory` 必须同时重置计数器。
  展示层只允许数字与固定文案，不得包含会话、项目或工具名称。
- 一个会话存在可处理的 `AgentActionRequest` 时，决策面替代该会话的普通可点击 TaskCard；
  决策面必须保留 Agent、安全的本地 Session 指纹和会话标题。不得同时堆叠两张重复
  会话卡，也不得把决策按钮嵌入跳回会话的 Button。请求解决后恢复普通 TaskCard。
- 展开面板的总数使用 `session/sessions`，不得回退到含义模糊的 `total` 或 task/session
  混用；与收起岛、History 和 VoiceOver 的术语保持一致。
- 这保证 5–20 个并行会话持续更新时，只有优先级变化、新人工请求或请求解决会改变
  列表结构；普通心跳和阶段更新不得导致 reshuffle。
- 同步动作请求默认等待 90 秒，调用方即使传入更长或非有限 timeout，也不得超过
  120 秒；非法非有限创建时间回退当前时间。
- 内存队列全局最多 32 项，同一 `TaskIdentity(source,sessionId)` 最多 4 项。重复 ID、
  过期请求或容量溢出必须立即以 `nil` 恢复调用方，让 Agent 使用原生交互；不得先保存
  continuation，也不得改变已有队列顺序。
- 所有队列内展示文字同时受可见字符和 UTF-8 字节限制。截断必须保留完整 Swift
  `Character`；一个由大量 combining scalar 组成的字素不得绕过字节上限。

---

## 岛内决策面的焦点、键盘与辅助功能（v6.13.0）

- `IslandWindow` 启动和程序化展开时必须保持 non-key，不能因为 Agent 请求自动出现而抢走
  编辑器焦点。只有初始展示完成后、用户直接左键点击真实可见轮廓，窗口才允许成为 key；
  hover、scroll、键盘事件、右键和透明宿主区域都不得触发。收起岛时，若岛自身是 key，
  必须释放键盘交互并退出激活状态；Settings、Welcome 或 DEBUG 窗口为 key 时不得误伤。
- borderless 岛窗口必须暴露稳定 AX 名称 `Dev Island`。该名称只声明辅助技术可识别的窗口
  目的地；不得据此宣称 status-level borderless window 一定出现在标准 Window 菜单。
- 审批、AskUserQuestion 与 Plan Review 仍只有最早未解决请求拥有面板级快捷键。真实窗口
  路由要求先由用户点击岛进入键盘交互，再允许面板快捷键到达 SwiftUI 控件；
  自动展开本身不构成用户同意，也不得执行任何决策。例外只有系统级的 `⌃Y` / `⌃N`：用户按下它们本身就是决定，
  且只在权限请求的两个按钮显示在屏幕上时才注册（v7.2.51）。
- progressive AskUserQuestion 使用独立的 `QuestionAnswerDraft` 规则：单选替换旧值，多选逐项
  toggle，每题可改用互斥的自由文本答案，Back 保留全部草稿；Next 仅在当前题答案有效时
  前进，最后一题只有在每一题均有有效答案时才能 Submit。选项输出必须按问题顺序和可见
  选项顺序 canonicalize，不能按 Set 的非确定顺序发给 Claude Code；自由文本保留原文。
- 用户点击 AskUserQuestion 的“自行回复”时，才生成一次性输入框聚焦请求；输入框挂载后仅在
  当前窗口可见、为 key 且仍可编辑时消费，并沿现有滚动容器露出整个输入框。请求不进入草稿
  缓存，切题、收起、模式切换或失效时取消；普通挂载、草稿恢复与 Agent 更新均不得触发。
- Reduce Motion 下，决策面只使用短 opacity 过渡，按钮不 scale，问题前进/返回不得使用
  空间移动；任务自动定位与 Settings 回顶必须直接跳转而非动画滚动。Increase Contrast 下，
  决策卡、等待强调线、正文、选项、代码块、边界和主次按钮必须使用明确增强分支。
- Reduce Motion 的约束同时覆盖产品通用交互：岛的 bar↔panel 宽高/圆角不得用“更短动画”
  代替真正的无空间移动，而应无动画切换轮廓并只让内容 opacity 淡入；收起岛 hover 不得扩大
  占位，所有复用 `PressableButtonStyle` 的任务行、图标按钮和 Welcome 连接动作不得 press-scale。
  普通模式使用统一的轮廓 morph（v7.2.23 起为响应 0.6 秒、回弹 0.25 的弹簧，收起 0.4 秒无回弹）与轻微按压反馈。
- AX 树、窗口级 key-equivalent 测试和静态截图只能证明结构、路由与视觉分支，不能替代
  VoiceOver 实际朗读顺序、系统 Reduce Motion / Increase Contrast 开关下的人工验收或
  跨机器可访问性结论。

---

## 产品级 Increase Contrast 角色系统（v6.38.0）

- `InterfaceContrastPolicy` 是自定义深色界面的唯一高对比解释层；它必须同时读取 SwiftUI
  `colorSchemeContrast` 与 `NSWorkspace.accessibilityDisplayShouldIncreaseContrast`，不能再由
  Welcome、Settings、History、岛或决策面各自猜测系统状态、复制灰阶或只增强局部页面。
- 次级正文、三级说明、hairline、展开岛边界和 idle 点阵必须使用统一的 adaptive role。
  标准外观下必需文字在 `#111111` 抬升表面上的对比度不得低于 4.5:1；Increase Contrast
  下每个安静角色都必须比标准态更明亮或更不透明。Running、Waiting、Completed 与 Failed
  的饱和状态色继续表达任务语义，不得仅因高对比设置而全部变成装饰性高亮。
- 展开岛的静态轮廓边界使用 adaptive `islandBorder`；标准态保持 0.5pt 的克制层级，Increase
  Contrast 下至少为 1pt。收起岛继续融入物理 notch，不得因为边界增强产生独立悬浮胶囊。
- `DEV_ISLAND_FORCE_INCREASED_CONTRAST=1` 只允许存在于 `#if DEBUG`，用于离屏标准/高对比
  同状态成对回归；Release 二进制不得包含这个强制入口。DEBUG 快照可以证明像素分支、无裁切
  和几何稳定，不能替代用户从系统设置切换 Increase Contrast 后的真实窗口与 VoiceOver 验收。

---

## macOS 状态菜单实时摘要与隐私边界（v6.31.0）

- 菜单首行、状态按钮 tooltip 与 VoiceOver value 必须来自同一个 `StatusMenuSnapshot`，并由
  同一时刻的 `TaskStore` 任务、本地监听器、Manus 凭据与连接状态计算；不得让三个入口各自
  拼接文案而产生互相矛盾的状态。
- 摘要沿用岛内“需要用户动手优先”的规则：Waiting > Failed > 最近完成 > Running > Idle。
  非空时在优先状态后追加全部任务的总会话数，例如
  `1 session needs attention · 3 sessions total` / `1 个会话需要关注 · 共 3 个会话`；总数
  不能被误解为当前优先状态的数量。
- 状态按钮使用 `withObservationTracking` 响应 `TaskStore` 变化，不得增加永久轮询 timer。
  只有“最近完成”会因时间流逝改变优先级，因此仅为最早完成态到期边沿安排一次可取消刷新；
  新状态到达后必须取消旧回调并重新计算。
- 状态按钮的 AX label 固定为 `Dev Island`，AX value 只包含聚合摘要、本地 Agent 低基数健康
  与 Manus 低基数连接状态，AX help 说明其会打开状态菜单。任务标题、Session ID、路径、
  URL、工具输入和 provider 原始错误不得进入 tooltip、菜单或辅助功能值。
- 打开菜单时仍以当前快照重建信息行和本地化动作；该代码/单测契约不等于 VoiceOver 实际
  朗读、真实菜单视觉、系统语言切换或状态变化时序已完成人工验收。

---

## TaskStore 公开 API

```swift
@MainActor
@Observable
public final class TaskStore {

    // MARK: - Observed state (C 的 View 只读)

    public private(set) var tasks: [AgentTask]
    public private(set) var pendingActionRequests: [AgentActionRequest]
    public private(set) var connectionStatus: ConnectionStatus
    public private(set) var apiKeyStatus: APIKeyStatus
    public private(set) var localHookServiceStatus: LocalHookServiceStatus
    /// SQLite 中最近 200 条只读快照；不得合并回 tasks。
    public private(set) var storedTaskHistory: [AgentTask]
    public private(set) var storedTaskHistoryTotalCount: Int
    public private(set) var storedTaskHistoryStatus: StoredTaskHistoryStatus

    // MARK: - Actions

    /// 验证并保存 API key,启动所有服务。
    /// 若已有 credential，保存 candidate 前必须 join 正在进行的 Disconnect，
    /// 并使用旧 credential 确认旧 tunnel/Webhook ledger 已完整清理；失败时
    /// 保留旧 key 与 cleanup owner。抛出 ManusError.unauthorized 若 candidate 无效。
    public func configureAPIKey(_ key: String) async throws

    /// 清除 API key,停止所有服务,清空 Manus tasks。
    /// 先失效配置代际并 detach 服务，在凭据仍可用时确认远端 Webhook 已删除，
    /// 然后才允许删除 device-only Keychain。远端 cleanup 失败时抛错、保留
    /// credential 与 cleanup owner，并进入可重试的 cleanup-pending degraded 状态；
    /// Keychain 删除失败时也不得声称 key 已移除。
    public func clearAPIKey() async throws

    /// 打开经过策略验证的任务目的地。Manus 只允许与同一 task ID 对应的
    /// `https://manus.im/app/<id>`；本地 Agent 只允许 Finder 打开真实存在的普通目录。
    /// 文件、App/Bundle、远程 file URL、自定义 scheme、跨源或含凭据/端口/query/
    /// fragment 的 URL 均不调用 Launch Services。裸 id 仅在匹配唯一时执行。
    public func openTaskInBrowser(id: String)
    public func openTaskInBrowser(source: String, id: String)
    public func openTask(_ task: AgentTask)

    /// 按全局身份解析任务。
    public func task(with identity: TaskIdentity) -> AgentTask?

    /// 跳回任务所在的会话(v1.4.0 新增,J2 交付；v2.5.0 / v5.9.0 加强)。
    /// 受管本地 Hook 优先激活实际发出事件的终端；同步兼容入口立即激活，
    /// 不排后台 tmux 工作。无可信上下文时仍做来源 app 级激活；
    /// 解析不出或激活失败时回退到 openTaskInBrowser 的行为
    /// (本地任务 → Finder 打开项目目录,Manus → 浏览器)。
    public func jumpToTask(id: String)
    public func jumpToTask(source: String, id: String)
    /// 返回 true 表示已请求某个正在运行的宿主 App 激活（v7.0.0）；调用方据此把
    /// 激活留给宿主，而不是在收起岛时交还给点击前的前台 App。
    /// v7.1.0：若解析出的宿主对该来源有经审阅的深链接（`SessionDeepLinkPolicy`：
    /// Codex Desktop `codex://threads/<会话 id>`、Claude Desktop
    /// `claude://claude.ai/epitaxy/<app 会话 id>`（由 App 自己的会话索引按 CLI 会话 id 查得）、
    /// Cursor `cursor://file/<已验证的项目目录>`），先经同一个 `openDestination`
    /// 打开该链接以定位到具体会话；链接只由已验证的 UUID 形 id / 目录拼装，
    /// 绝不使用 `taskURL` 或任何厂商文本；终端宿主与其他来源仍走 App 级激活。
    @discardableResult
    public func jumpToTask(_ task: AgentTask) -> Bool

    /// 返回本地实际交接结果；不把 Launch Services 接受等同于目标会话已到达。
    public func navigateToTask(_ task: AgentTask) -> TaskNavigationResult

    /// 产品界面等待 tmux 查询/选择及宿主激活结果；取消静默返回且不执行备用跳转。
    public func navigateToTaskAwaitingHandoff(_ task: AgentTask) async -> TaskNavigationResult

    /// 通过 Manus API 停止任务。
    public func stopTask(id: String) async throws

    /// 处理一个正在阻塞本地 Agent 的审批或计划审阅。计划批准会自动携带队列中
    /// 保留的完整原始输入；重复点击或超时后调用返回 false。
    @discardableResult
    public func respond(to requestID: UUID, decision: AgentActionDecision) -> Bool

    /// 回答 Claude Code AskUserQuestion；每题答案为合法选项或有界非空自由文本，完整匹配请求。
    @discardableResult
    public func respond(to requestID: UUID, answers: [AgentQuestionAnswer]) -> Bool

    /// 不替用户作答，立即返回 `{}`，让 Agent 显示自己的原生交互界面。
    @discardableResult
    public func deferActionRequestToAgent(_ requestID: UUID) -> Bool

    /// App 退出时同步 detach ingress/待恢复的 Hook continuation，
    /// 再 await 同一个低基数、single-flight 服务清理结果。
    public func shutdown() async -> TaskStoreShutdownResult

    /// 立即取消当前重试退避并重新启动本机 Agent 监听器。
    public func retryLocalHookService()

    /// 刷新只读历史页面；不得触发 TaskTransition、通知或岛状态变化。
    @discardableResult
    public func refreshStoredTaskHistory() async -> Bool

    /// 原子删除 SQLite 中的任务/进度记录；不移除当前内存中的活跃会话。
    /// 返回 false 表示存储不可用或事务失败。
    @discardableResult
    public func clearStoredTaskHistory() async -> Bool

    // MARK: - Events (v1.4.0 新增,J1 交付)

    /// 任务状态跃迁回调。B 侧(通知投递)在 app 启动时赋值一次。
    /// - 主线程(MainActor)回调,`tasks` 已更新完毕后触发
    /// - 每个状态发生变化的任务触发一次;新出现的任务也触发
    ///   (oldStatus == nil);任务移除不触发
    /// - 同一批快照里多个任务变化 → 逐个回调,顺序不保证
    /// - Debug Sandbox 的 debug 系列 mutator 同样触发,便于 B 测通知
    public var onTaskTransition: ((TaskTransition) -> Void)?
}

/// 一次任务状态跃迁(v1.4.0 新增)。
public struct TaskTransition: Sendable {
    public let task: AgentTask          // 跃迁之后的任务状态
    public let oldStatus: TaskStatus?   // nil = 该任务首次出现
    public let newStatus: TaskStatus    // 与 task.status 相同,便于 switch
}

public struct AgentActionRequest: Identifiable, Hashable, Sendable {
    public static let defaultTimeout: TimeInterval       // 90 seconds
    public static let maximumTimeout: TimeInterval       // 120 seconds
    public static let maximumTitleCharacters: Int        // 256
    public static let maximumTitleBytes: Int             // 1,024
    public static let maximumMessageCharacters: Int      // 1,024
    public static let maximumMessageBytes: Int           // 4,096
    public static let maximumDetailCharacters: Int       // 4,096
    public static let maximumDetailBytes: Int            // 16,384
    public static let maximumQuestions: Int              // 4
    public enum Kind: String, Hashable, Sendable { case permission, question, planReview }
    public let id: UUID
    public let source: String
    public let sessionId: String
    public let kind: Kind
    public let title: String
    public let message: String
    public let detail: String?
    public let questions: [AgentQuestion]
    public let planReview: AgentPlanReview?
    public let createdAt: Date
    public let expiresAt: Date
    public var taskIdentity: TaskIdentity
}

public enum AgentActionDecision: String, Hashable, Sendable {
    case allow, deny
}

public struct AgentQuestion: Identifiable, Hashable, Sendable {
    public static let maximumQuestionCharacters: Int     // 512
    public static let maximumQuestionBytes: Int          // 2,048
    public static let maximumHeaderCharacters: Int       // 64
    public static let maximumHeaderBytes: Int             // 256
    public static let maximumOptions: Int                 // 8
    public let question: String          // Claude answers 对象的 wire key
    public let header: String
    public let options: [AgentQuestionOption]
    public let allowsMultipleSelection: Bool
}

public struct AgentQuestionOption: Identifiable, Hashable, Sendable {
    public static let maximumLabelCharacters: Int        // 128
    public static let maximumLabelBytes: Int             // 512
    public static let maximumDescriptionCharacters: Int  // 512
    public static let maximumDescriptionBytes: Int       // 2,048
    public let label: String
    public let description: String?
}

public struct AgentQuestionAnswer: Hashable, Sendable {
    public static let maximumFreeTextCharacters: Int     // 4,096
    public static let maximumFreeTextBytes: Int          // 16,384
    public let question: String
    public let selectedLabels: [String]
    public let freeText: String?
    public init(question: String, selectedLabels: [String])
    public init(question: String, freeText: String)
    public func canonicalized(for question: AgentQuestion) -> AgentQuestionAnswer?
    public var wireValue: String { get }
}

public struct AgentQuestionSubmission: Hashable, Sendable {
    public let questions: [AgentQuestion]
    public let answers: [AgentQuestionAnswer]
}

public struct AgentPlanReview: Hashable, Sendable {
    public static let maximumMarkdownCharacters: Int     // 65,536
    public static let maximumMarkdownBytes: Int          // 262,144
    public static let maximumInputBytes: Int              // 262,144
    public let markdown: String
    public let originalInputJSON: Data
}

public enum AgentActionResponse: Hashable, Sendable {
    case permission(AgentActionDecision)
    case question(AgentQuestionSubmission)
    case planReview(AgentActionDecision, AgentPlanReview)
}
```

**B 侧通知建议映射**(契约不强制,B 自行决定打扰度):

| 跃迁 | 建议动作 |
|---|---|
| 任意 → `.waiting` | 通知「需要你的审批/输入」+ `waitingMessage` |
| 任意 → `.failed` | 通知「任务失败」 |
| `.running` → `.completed` | 通知「任务完成」(可选,默认关,减少噪音) |
| 首次出现(oldStatus == nil) | 不通知(避免 app 启动时快照轰炸) |

---

## 数据模型

```swift
public struct AgentTask: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let source: String          // "manus"
    public var title: String
    public var status: TaskStatus
    public var currentPhase: String?
    public let createdAt: Date
    public var updatedAt: Date
    public let taskURL: String
    public var waitingMessage: String?
    public var jumpContext: SessionJumpContext? // 仅活跃会话内存；SQLite 不持久化
    public var identity: TaskIdentity  // (source, id),跨 agent 全局唯一
}

public struct SessionJumpContext: Codable, Hashable, Sendable {
    public let terminalBundleIdentifier: String?
    public let terminalProgram: String?
    public let tty: String?
    public let tmuxSocketPath: String?
    public let tmuxPane: String?
}

public struct TaskIdentity: Hashable, Codable, Sendable {
    public let source: String
    public let id: String
}

public enum TaskStatus: String, Codable, Sendable {
    case running, waiting, completed, failed
}

public enum ConnectionStatus: Equatable, Sendable {
    case connected
    case disconnected
    case reconnecting
    case degraded(reason: String)
}

public enum APIKeyStatus: Equatable, Sendable {
    case notConfigured
    case valid
    case invalid
}

/// 本地 Agent Hook 监听器健康状态；与 Manus connectionStatus 相互独立。
public enum LocalHookServiceStatus: Equatable, Sendable {
    case starting
    case listening
    case retrying(attempt: Int, limit: Int)
    case unavailable
    case stopped
}
```

### Manus 传输错误（v3.2.0 加固）

```swift
public enum ManusError: Error, Sendable {
    case unauthorized
    case rateLimited(retryAfter: TimeInterval)
    case httpError(statusCode: Int, responseBytes: Int)
    case decodingError(underlying: Error)
    case invalidURL
    case invalidResponse
    case networkUnavailable
}
```

- `URLSession` 返回非 `HTTPURLResponse` 时必须失败关闭为 `invalidResponse`，禁止强制转换
  导致 App 崩溃。
- 设置页只把错误映射为固定、可操作的产品文案；不得显示 provider 原始错误、URL、
  路径、响应内容或标识符。
- Unified log 只允许低基数操作名、事件类别、状态码、计数与退避时间；API key、
  Task/Session/Webhook ID、URL、路径、外部进程输出和原始 Error 描述均禁止进入日志。

### Manus 出站信任边界（v4.2.0 加固）

- 正式 App 与真实验收 CLI 共用 `ManusCredentialPolicy`：API key 必须是 16–512 字节的
  可打印 ASCII；不固定 provider prefix，但换行、空白、控制字符和无界输入不得进入 Header。
- v1 task ID 与 v2 webhook ID 只允许 1–256 字节 ASCII 字母/数字/`_`/`-`；路径分隔符、
  dot-segment、percent escape、空白、控制字符与超长输入必须在创建 `URLRequest` 前失败。
- webhook 注册 URL 必须逐字匹配小写 `https://<id>.trycloudflare.com/webhook`，不得携带
  userinfo、非默认端口、query、fragment 或其他 path。
- 生产 `ManusAPIClient` 只能使用无持久 Cookie/缓存的 ephemeral session，request/resource
  timeout 分别为 15/30 秒，并拒绝所有 redirect。HTTP 响应必须保持原请求的 HTTPS
  host 与 effective port；注入测试 session 也不能绕过响应 origin 校验。
- 非有限、负数或过大的 `Retry-After` 不得控制生命周期；单次退避上限固定为 300 秒。
- 以上失败必须发生在响应解析或状态发布之前。请求构造失败不得调用 transport，且 Keychain
  中不再满足策略的旧值启动时标记为 invalid，不得继续启动 Manus 服务。

### Manus realtime 生命周期（v3.3.0 加固）

- `ConnectionStatus.connected` 只表示当前进程的本地 WebhookServer 私有 challenge、
  cloudflared 进程和 Manus webhook 注册同时成功；单独存活的任一层不得作为 realtime
  connected 状态。
- WebhookServer `start` 必须在 2 秒 deadline 内通过随机私有 loopback route 证明 7823
  由当前实例监听，端口冲突不得启动 cloudflared 或远端注册。探针只接受精确
  `Content-Length` 与 challenge bytes，响应最多 256 字节、禁止 redirect/代理/Cookie/
  缓存；不得使用会累计完整响应的 `URLSession.data`。注册前后与 heartbeat 都要重验，
  失效后删除已注册 webhook、停止 tunnel 并降级 polling-only。
- cloudflared 启动后若 URL 获取或 webhook 注册失败，必须立即停止该子进程；首次启动
  失败还要回滚本地 WebhookServer，不得留下未注册的公共 tunnel。
- cloudflared 启动 stderr 必须由独立 reader 持续排空，不依赖主线程/run loop 或取消不敏感
  的 AsyncStream。取得 URL 前最多读取 1 MiB，超量、静默超时、Task 取消、提前 EOF 或非法
  URL 均停止子进程并失败关闭；取得 URL 后继续只排空不保留、不记录，避免长时 pipe 填满
  阻塞 tunnel。只接受完整小写 `https://<safe-label>.trycloudflare.com`，相似后缀、危险 label、
  端口、凭据与其他 scheme 不得进入注册。
- PATH fallback 必须在进程内解析，禁止额外执行 `which`；只接受绝对目录中由 root/当前用户
  拥有、group/other 不可写的 regular executable，并解析到具体目标。停止先发 SIGTERM，固定
  短宽限后对仍运行的子进程发 SIGKILL；不得因外部工具忽略终止而卡住 App 或验收清理。
- wake 恢复必须把失败返回给 `TaskStore`。失败后当前服务代际关闭 WebhookServer、清理
  transport 并进入 `.degraded(reason: ManusRealtimeTrust.pollingOnlyReason)`；一次成功的
  polling 只证明 API 可达，不得把 polling-only 模式提升为 `.connected`。
- heartbeat 发现进程死亡后只在新进程和新 webhook 都成功时恢复 realtime；任一步失败
  只通知一次降级并停止 replacement process，不得靠“进程还活着”掩盖注册缺失。
- heartbeat 必须是 tokenized current/retiring retained operation，而不是可被新代句柄覆盖的裸
  `Task`。start/stop/suspend/wake 在进入后续 transport 生命周期前，必须先 retire 当前 heartbeat、
  cancel 所有 launch 并停止其已附着 process、strict join 全部 retiring heartbeat，然后再快照并
  drain heartbeat 尾部发布的 retained lifecycle callback；callback 恰好在 heartbeat 返回前登记时
  也不能越过 successor promotion 屏障。
- `onRealtimeUnavailable` callback 必须以独立 token 持有到真实结束，并用 TaskLocal 只识别当前
  callback。callback 自己调用 `stop()` 时只排除这个精确 callback，避免 callback ↔ single-flight
  stop 自等待；任一外部 `stop()` 则必须在共享 stop operation 成功或失败后继续 strict join 全部
  retained callbacks，之后才能返回或抛错。新的 start/wake 也不得在 retiring callback 尚未结束时
  提升 replacement transport。
- launch operation 必须在调用 cancellation-unaware 的 `process.start()` **之前**保存具体 process
  ownership。stop/supersession 因而可以立即终止仍阻塞于 URL/readiness/registration 的 process，
  同时保留 launch task 以等待晚到 registration ID 的持久化与补偿删除；不能只依赖
  `activeTransport`，因为 provider 接受前它按契约仍为空。
- Manus 接受注册并返回 ID 后，必须在任何 post-registration readiness / lifecycle 检查前立即
  把该 ID 加入 authoritative recovery envelope 的持久 cleanup ledger；旧 `webhookId` / `webhookIds`
  只做兼容镜像。启动、wake 或 heartbeat replacement 在删除全部遗留 ID 前不得注册新
  callback。多个交错注册都必须保留各自 ID，后到 ID 不得覆盖仍待删除的旧 ID。
- 每次 `webhook.create` 在跨越 provider 网络边界**之前**，必须按
  `set envelope → preferences.synchronize() → decode/readback → compatibility mirrors` 顺序提交单一 versioned
  `webhookRecoveryStateV1` envelope。权威单元同时包含 known ID ledger、unresolved token，以及
  token 对应的 exact callback URL SHA-256、`startedAt` 和空 `discoveredWebhookIDs`；不得持久化完整
  public URL。旧 `webhookId` / `webhookIds` / token / attempt 键仅为兼容镜像，envelope 存在时不得
  参与恢复决策。409 Conflict、429/rate-limit、取消、timeout、transport loss、5xx 与不可解码
  success 都按 outcome unknown 保留；损坏、超限、重复 ID/token 或交叉引用不一致同样 fail closed。
- `GET https://api.manus.ai/v2/webhook.list` 是账号级 recovery inventory，并与 start/stop 共享一个
  retained single-flight。它只为没有 live launch owner、没有已绑定 ID 的 attempt 做归属：listed
  row 必须为 `active`，完整 HTTPS URL 的 SHA-256 必须与持久 digest 精确一致，且 `created_at` 位于
  `startedAt ± 300s`。同一 digest 若对应多个本地 unresolved attempt，则归属有歧义，全部 marker
  保留且删除零项；inactive、窗外、无关 row 也不得删除。唯一 attempt 可以接收多个 exact provider
  matches 并全部清理。provider 未承诺 read-after-create 一致性，因此空 list 不能解除 marker，
  list 失败也必须保留 recovery state。
- 所有 matched IDs 必须先与 attempt binding、known ID ledger 一起按上述 flush/readback 顺序提交到
  同一 envelope，之后才允许第一个 provider delete。若删除失败，`discoveredWebhookIDs` 跨进程保留，
  下次 start/stop 直接重试这些 exact IDs，不再依赖新的 list 归属。只有 2xx + JSON `ok:true`，或
  来自精确官方 origin、`ok:false` 且 `error.code == "not_found"` 的 404，才证明 delete 后置条件；
  每个 ID 成功后原子移除，最后一个 discovered ID 清除时才解除对应 token/attempt。旧版只有 token
  而没有 callback digest 的 marker 无法安全归属，继续 fail closed，绝不做账号级批量删除。
- cleanup 必须先让对应 cloudflared process 不可达，再调用 provider delete；本地 ID 只有在
  provider 返回 2xx 且 JSON 明确 `ok == true`，或上述严格 404 `not_found` 后才可清除。其他
  `ok:false`、缺失/非法确认、transport 或 HTTP 失败都保留 ID 并抛出 `webhookCleanupFailed`，供
  下一次 start/wake/stop 重试。
- stop/suspend 与正在进行的注册允许 actor 重入，但必须使用生命周期代际淘汰旧结果。`stop()`
  先 cancel 已登记 launch、立即停止它在 `process.start()` 前附着的具体 process，并在有界
  `launchCancellationGrace` 内等待 registration operation。若 cancellation-unaware provider call
  仍未结束，stop 必须 fail closed 为 cleanup failure，保留 launch ownership、credential 与持久
  unknown-outcome marker，而不是无界卡住或假装可以释放 credential；若已过期注册随后返回 ID，
  必须先持久化、再停止对应进程并共享同一 per-ID deletion operation 完成补偿删除。cleanup failure
  必须优先于 superseded 结果返回；heartbeat 删除失败不得启动 replacement，并降级 polling-only。
- credential-releasing `stop()` 在首次 suspension 前必须快照 entry-time deletion
  operations 和 deletion-attempt sequence：先让 active/launch process 不可达并 join 入口时删除，
  再在有界 grace 内等待 registrations；已完成的晚到 ID 继续 drain deletion，未完成的 unknown
  outcome 则保留 marker/ownership 并让本次 stop 失败。只有前述步骤闭合后，才对本轮从未真正
  尝试的 persisted sibling IDs 发起删除。一个 joined ID 失败不能把其他 ID 误标为已尝试；一个已在进行的
  deletion 结果未知时，`stop()` 不能提前返回并释放 credential。每个 exact token 只在
  自己的 operation 结束时退役，只有成功才能清除该 ID。不论具体 error 如何
  在并发 join 中传递，credential-releasing stop 必须在 reconciliation 后执行 terminal gate：known
  ID、unresolved token、attempt、launch、deletion 与 listing ownership 全部为空，且 recovery
  envelope 未标记 corrupt，才能成功。任一状态仍存在都必须 fail closed 为可重试 cleanup failure。
- 当前 Release 的 `ManusRealtimeTrust.liveV2AcceptanceComplete` 固定为 `false`，因此公共
  realtime 保持 fail-closed；polling-only 服务仍必须用当前 credential 创建不具备 listener/
  registration 能力的 cleanup-only manager，恢复同一 preferences ledger 并在 Disconnect 或换 key
  时删除遗留 ID。该 owner 只恢复清理能力，不能打开公共数据流。

### Manus 官方 Webhook v2 契约（v3.6.0 加固）

- 注册、枚举、删除、公钥分别固定为 `POST /v2/webhook.create`、`GET /v2/webhook.list`、
  `POST /v2/webhook.delete`、`GET /v2/webhook.publicKey`，origin 为
  `https://api.manus.ai`，鉴权 Header 为 `x-manus-api-key`；不得从偏好或环境覆盖。
- 公钥响应必须声明 `algorithm == "RSA-SHA256"` 并提供可导入且至少 2,048-bit 的 RSA PEM；只在当前
  `ManusAPIClient` 内存中缓存一小时，不落盘，不允许远端配置替换 API origin。
- 每次 tunnel URL 建立后、注册前，WebhookServer 必须先绑定完整外部 HTTPS URL 与当前
  公钥；注册测试请求之前未完成绑定时一律拒绝。
- replay trust generation 必须由 **exact external URL + canonical RSA public-key identity**
  组成。公钥 identity 使用 Security.framework 导入后导出的 canonical RSA bytes 的 SHA-256，
  因此同一密钥的 PKCS#1 与 SubjectPublicKeyInfo PEM 形态属于同一 generation；仅格式变化不得
  清空 live replay IDs。URL 任一字节变化或真实 RSA key 变化才以原 capacity 原子建立新窗口。
  非法 URL / key 必须在提交前失败，旧 authenticator、URL、generation 与 replay window 均保持。
- HTTP 请求认证成功后仍携带当时的私有 generation token；若 actor suspension 期间 trust tuple
  已轮换，`markEventForDelivery` 必须返回 `staleTrustGeneration`、HTTP 401 且零 delivery。旧代
  `event_id` 不得进入或占用新代 replay window；随后由新 tuple 验证的相同 ID 仍是首次 delivery。
- Header 固定为 `X-Webhook-Signature` 与 `X-Webhook-Timestamp`。验签内容固定为
  `{timestamp}.{registered_url}.{sha256_hex(raw_body)}`，使用 RSA PKCS#1 v1.5 + SHA-256。
  时间差大于 300 秒、缺失/非十进制时间戳、非法 Base64、URL/正文不一致均返回 401。
- Payload 固定为 `event_id / event_type / task_detail`；只接受官方登记的
  `task_created`、`task_stopped`。旧猜测 `event / data / task_progress` 必须拒绝。
- `webhook.delete` 的 HTTP 2xx 只表示 RPC 返回；只有可解码 JSON 中 `ok == true` 才确认远端
  callback 已删除。`ok: false`、缺失 `ok`、类型错误或空/非法 JSON 都是 `invalidResponse`，调用方
  必须继续保留 webhook ID 与 credential-backed cleanup 能力。
- 已验签事件按 `event_id` 做有界内存去重。每个 ID 必须保留到该次已认证签名的真实
  `timestamp + 300s` 到期点；同 ID 的更新签名会延长保留期。1,024 个仍有效 ID 占满窗口时，
  新 ID 返回 503 失败关闭，不得 FIFO 驱逐仍可重放的旧 ID；重复 ID 继续幂等返回 200。
- `task_stopped` 只允许 Running/Waiting 向 Waiting/Completed 前进；已有 Completed/Failed 的
  Manus 任务是单调终态，旧 `ask` 或其他重放事件不得把它重新推回注意力队列。
- 官方文档核对不替代真实账号验收。Release gate 只有在 signed test delivery、创建、
  完成、ask、删除和失败清理全部取得可复现证据后才可通过代码评审打开。

### Manus 真实账号验收工具（v4.1.0 加固）

- `IslandCoreCLI` 默认与其他子命令均不得访问 Manus；只有显式
  `manus-live-acceptance` 可以创建临时 Quick Tunnel 和 Webhook。Key 只从
  `readpassphrase(..., RPP_REQUIRE_TTY)` 读取，不接受参数、环境变量、管道或重定向输入。
- timeout 默认为 600 秒，只允许显式设置为 60–1800 秒。CLI 输出只包含固定 checkpoint
  和低基数结果，不得打印 API key、公共 URL、Webhook/Task/Event ID、payload、服务端文案
  或原始 Error。
- 注册请求 in-flight 时由当前 `WebhookServer` 成功验签并解码的首次事件只记录为
  `signed_registration_probe`，不得冒充 `task_created`。`finish/ask` 只有在同一运行先收到
  相同 task 的 `task_created` 才能计入，关联 ID 只保存在进程内且不进入 Snapshot/输出。
- 成功必须同时证明 trust anchor、signed probe、registration accepted、同运行 created、
  stopped(finish)、stopped(ask)、远端 Webhook 删除和两个本地 transport 停止；少一项均不得
  exit 0。
- `SIGINT`、`SIGTERM`、timeout、注册/验收异常都必须进入不继承取消状态的 cleanup task。
  已知 Webhook ID 时尝试删除；注册可能已成功但拿不到 ID，或删除失败时，必须输出固定
  `manual_webhook_review_required` 并失败退出，不能谎报清理完成。
- cloudflared 子进程只继承受控 `PATH`、`TMPDIR` 与可选 `LANG/LC_ALL`；不得继承 HOME、
  API keys、tokens、代理配置或 DYLD 注入变量。
- 以上只是安全的验收工具，不是验收结果。真实账号未授权、未跑完整证据前，
  `ManusRealtimeTrust.liveV2AcceptanceComplete` 继续固定为 `false`。

### Manus polling 生命周期（v3.4.0 加固）

- `PollingFallback` 必须由 actor 隔离任务句柄，不得使用 `nonisolated(unsafe)`；每次
  start/stop 更新生命周期代际并取消旧 Task。
- connector 可能不响应 Swift Task cancellation。fetch 在 stop、restart、断开或换 key
  后晚到时，必须在任何 snapshot、网络状态或授权回调之前校验 polling 代际；旧结果不得
  写入 `TaskStore`、SQLite 或连接状态。
- `TaskStore` 对 polling snapshot、network error/restored、unauthorized 与 realtime event
  再校验 Manus service generation，形成 connector 和 store 两层 stale-callback 防护。
- 连续离线只发送一次 network-error 边沿；恢复只发送一次 restored 边沿并继续 snapshot。
  `401 unauthorized` 必须停止本轮 polling、把 API key 标记为 invalid、连接标记为
  disconnected，并关闭同代 realtime tunnel；不得继续显示旧的 connected 状态。

### Manus 账户配置生命周期（v3.5.0 加固）

- 每次 Connect / Disconnect 都更新独立的 configuration generation。验证请求可忽略
  Task cancellation，但只有最新代际可以保存 Keychain、启动服务或发布账户状态。
- 两个并发 Connect 采用 latest-operation-wins；先发请求晚到时返回取消，不得覆盖后发
  key。Disconnect 在验证期间发生时，晚到验证不得重新写 key 或重启网络。
- `configureAPIKey` 首先 join 已存在的 credential-removal operation；若旧 Disconnect cleanup
  失败，candidate 不得开始拥有配置。candidate 可先完成只读验证，但替换已有 key 前必须使用
  旧 manager / 旧 credential await 所有旧 Webhook 删除；cleanup 失败时不得调用 Keychain save，
  必须保留旧 key、旧 `APIKeyStatus` 与 cleanup-pending 状态。只有 cleanup 成功才可覆盖 credential。
- 每次启动新 key 前必须同步 detach 旧 connector / poller / tunnel、使旧回调失效，并
  await 旧资源清理；旧 key 的晚到 snapshot 不得进入新账户的 live tasks。
- 替换 key 的旧 callback cleanup 成功后，必须先退役旧 tunnel/poller/connectors、清除
  Manus snapshot 并发布 `.disconnected`，再尝试保存 candidate。若 Keychain save 失败，
  candidate 服务不得启动，旧服务也不得 resurrect；必须 read back 持久源：仍有
  credential 时为 `.valid`，无 credential 时为 `.notConfigured`，read-back 也失败时才
  保守保留旧 `APIKeyStatus`。之后 Configure/Disconnect 必须可重试，不得对已退役
  tunnel 二次 stop。
- 即使 realtime gate 关闭，已验证 credential 的 polling-only 生命周期也必须用内部
  `CleanupOnlyWebhookServer` 装配普通 `TunnelManager(client:server:preferences:)`，从 production
  preferences suite 恢复权威 `webhookRecoveryStateV1` envelope；该 server 永远报告 unavailable，manager 不会
  启动 listener、cloudflared 或 registration，只为 Disconnect/换 key 保留删除能力。
- `clearAPIKey()` 是 async throwing、同一时刻单 operation 的边界：先同步 detach、失效旧回调、
  停止 poller、移除 live Manus tasks，再在 credential 仍在 Keychain 时 await tunnel 的完整
  remote cleanup（包括 join late registration）。cleanup 失败时不得调用 Keychain delete；必须
  保留原 `APIKeyStatus`、credential 与 tunnel cleanup owner，并让 `ConnectionStatus` 使用固定
  `Remote callback cleanup pending; retry disconnect` reason。presentation 只把该精确 reason 映射为
  双语 `Remote callback cleanup pending — retry Disconnect`，不得显示其他 provider/raw reason；
  下一次 Disconnect 必须重试。
- 只有 remote cleanup 成功后才允许删除 Keychain。若 device-only Keychain 删除本身失败，网络
  已断开但仍保留之前的 `APIKeyStatus` 并抛错；只有两段都成功才显示 `.notConfigured`。较新的
  Configure generation 永远拥有新 credential，旧的 suspended Disconnect 不得将其删除。
- shipping `TaskStore` 只能使用 live `ManusAPIClient` 与 device-only `KeychainStore`；
  客户端/存储注入边界为 module-internal，仅供 inert `@testable` 生命周期测试，不能成为
  Release 的环境变量、偏好或任意 Keychain namespace 覆盖入口。

### 正常 Quit 的服务清理屏障（v6.85.0）

- `TaskStore.shutdown()` 必须是可 await 的 terminal single-flight 事务，并只返回
  `TaskStoreShutdownResult.completed` / `.cleanupPending` 两种低基数结果。首个调用者
  在首次 suspension 前设置 shutdown generation，取消并中立恢复所有 action-request
  continuations，detach local listener/connector 和 Manus ingress，移除 sleep/wake observers，并发布
  stopped 状态。启动中的 bootstrap 也必须加入同一所有权屏障，不得在 detach 后晚到
  重建 SQLite、listener 或 Manus 服务。
- 完整 shutdown operation 必须被 `TaskStore` 持有并 memoize；并发/后续调用者只 join
  同一 task，调用者 cancellation 不得取消该共享 cleanup。事务按所有权 join 入口时
  in-flight Disconnect removal、sleep suspension、poller、tunnel 与 local listener；同一资源不得
  fire-and-forget 或重复 stop。
- 已登记但尚未进入 cleanup body 的 Disconnect 也必须被 shutdown terminal generation
  supersede 并 join；它不得在 Quit 后开始独立删 Keychain。已入队但未运行的本地
  listener retry/restart task 必须被保留所有权，shutdown 先 join 该 hop、再 stop 具体 server，
  防止 stop 返回后的晚到 restart。
- `PollingFallback.stop()` 必须先推进 generation、cancel 并 await 已持有 poll task，即使
  connector 不响应 cancellation，晚到 snapshot 也必须被拒绝。外部 `LocalHookServer.stop()` 必须
  await readiness 和 serve-loop tasks；callback-owned 内部 stop 只适用下述精确 self-exclusion，
  且后续外部 stop 仍需补齐 strict join。`WebhookServer.stop()` 必须 await serve task。外部 stop
  返回后原 loopback 端口必须可立即重绑，不能依赖进程退出回收。
- start/restart 不得在 cancel 后丢弃旧 task handle。`PollingFallback` 必须用 tokenized
  current operation + retiring operations 持有被替代的 cancellation-unaware polls；
  `LocalHookServer` 必须对 current/retiring serve 与 readiness operations 保持同样所有权。
  外部 stop 必须快照、cancel 并 await **当前与全部已退役 operations**，不能只 join 最新句柄而让
  早先 superseded poll/serve/readiness 在屏障后存活或重占端口。每个 operation 只能由
  自己的 tokenized completion 从 retiring set 移除。
- `LocalHookEventDelivery` 也必须按 source 保留 tokenized current/retiring drain ownership。
  listener stop 先停止接收、清空所有 queued entries，并让每个 queued synchronous action barrier
  以 `false` 中立返回；随后 cancel 且 join 当前和 superseded drains。callback 内部触发 stop 时，
  TaskLocal 只排除拥有该 callback 的精确 drain/server generation，不能把它从 retiring ownership
  中删除。
- 真实 Hummingbird listener 的 callback-owned stop 必须请求 graceful service-group shutdown，
  让当前 HTTP action route 完成并返回 `{}` 后释放端口，不能用直接 task cancellation 撕裂响应。
  这个内部 stop 不是 no-more-side-effects 边界；后续无 TaskLocal 身份的外部 stop（包括生产
  `TaskStore.shutdown()`）仍必须 strict join 被精确排除的 delivery 与 server generation，且重复
  external stop 看到的 current/retiring 集合必须已经归零。
- shutdown 不是 Disconnect，不得删除 device-only Keychain credential。任一 remote callback
  cleanup 失败时返回 `.cleanupPending`，并必须保留 credential 与 authoritative
  `webhookRecoveryStateV1` envelope，供下次启动重试；其他 listener/poller 仍继续停止。
- `AppDelegate.applicationShouldTerminate` 对普通 owner 返回 `.terminateLater`，将上述
  shutdown 与独立两秒 hard timeout 绑定到同一 private token。cleanup completion 与 timeout
  竞争同一 finish-once reply；超时不得等待一个未响应的 task-group child，也不得触发
  credential/ledger 清除。cleanup 返回 pending 或两秒超时都允许 AppKit 退出，只是未完成
  的远端清理保留为下次启动责任。`applicationWillTerminate` 不得再启动第二个 shutdown。
- 同一 flight 进行中的重复 AppKit 询问共享它的 pending reply，不得再起第二轮 cleanup。但一个
  已经 reply 过的 flight 之后 AppKit 仍再次询问，只可能是那次终止已被放弃（例如被发送方取消
  的 Apple event Quit）：必须释放旧 token、重新起一轮 cleanup/timeout/reply 来回答这次请求，
  不得让此后的每次退出都永久等待一个已被消费的 reply；旧 flight 的迟到回调继续被 token 拒绝。
- `yieldedDuplicate`、`performanceQA` 和 `hermeticLaunchSmoke` 三种无产品服务所有权的进程
  必须立即 `.terminateNow`，不得调度 cleanup/timeout/reply，也不得因退出路径构造
  `TaskStore.shared`。

### 本地用量快照与共享额度提醒（v2.6.0 新增，v7.2.8 更新）

```swift
public struct AgentUsageWindow: Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Hashable, Sendable { case primary, secondary }
    public let kind: Kind
    public let usedPercent: Double       // 仅接受 0...100 的有限值
    public let durationMinutes: Int
    public let resetsAt: Date?
}

public struct AgentUsageSnapshot: Equatable, Sendable {
    public enum Provider: String, Codable, Hashable, Sendable { case codex; case claudeCode = "claude-code" } // v7.2.19
    public let provider: Provider
    public let observedAt: Date
    public let windows: [AgentUsageWindow]
    public func isStale(at: Date, maximumAge: TimeInterval) -> Bool
}

public struct CodexLocalUsageReader: Sendable {
    public init(codexDirectory: URL, maximumTailBytes: Int, maximumCandidateFiles: Int)
    public func latestSnapshot() throws -> AgentUsageSnapshot?
}

// IslandCore：沿用已有 Codex 文件活动来源，回调不携带正文、路径或会话身份。
@MainActor public final class TaskStore {
    public var onCodexUsageActivity: (() -> Void)?
}

// IslandAppLib：全 App 共享同一观察与刷新拥有者。
public enum AgentUsageLoadStatus { case idle, loading, available, unavailable, failed }
@MainActor public final class AgentUsageController {
    public static let shared: AgentUsageController
    public var isEnabled: Bool { get }
    public var status: AgentUsageLoadStatus { get }
    public var snapshot: AgentUsageSnapshot? { get }
    public var referenceDate: Date { get }
    public func start()
    public func stop()
    public func refresh()
    public func refreshPresentationClock() // 只更新显示，不读盘或发通知
}
```

行为约定：

- **Local Usage Insights** 默认关闭；岛与 Settings 只能消费同一共享 controller 的本地快照，
  不能每个视图各自建立读盘、提醒或订阅拥有者。`start()`/`stop()` 对应用生命周期负责，
  `refresh()` 是明确手动刷新入口；关闭功能必须取消相关工作、丢弃迟到结果并清空摘要。
- `TaskStore.onCodexUsageActivity` 是已有 Codex 日志变更的无内容提示，由 App 的共享
  用量 controller 消费；不新增目录 watcher、厂商 RPC 或消息。活动触发的读盘启动间隔
  至少 60 秒，允许合并已有变化，禁止永久 idle 用量轮询。显式手动刷新可独立执行。
  没有新的活动或用户操作时，不得为了“额度可能重置”定期读取文件。
- `referenceDate` 仅用于显示新鲜度与过期提示；显示时钟不得读取文件、修改供应商百分比、
  触发重置通知或制造新快照。sleep/stop/禁用必须取消相关待处理工作，wake 重新建基线。
- Reader 每次最多遍历 8,192 个目录项，过程中只保留按 mtime/path 稳定排序的最近 24 个
  rollout 候选，不得先积累完整文件清单。每个候选必须通过 no-follow descriptor 的普通文件、
  当前用户 owner 与 group/other 不可写校验；使用首次 `fstat` 固定 offset/length 后以 `pread`
  精确读取至多 512 KiB，文件并发增长不得越过该边界。只寻找厂商写入的
  `event_msg/token_count/rate_limits`；解码模型没有任何 prompt/response/path/ID 字段，非用量
  内容不建模、不记录、不返回。遍历超限、文件替换/缩短或读取异常均只让该可选摘要失败关闭。
- `observedAt` 必须来自真实供应商事件时间，绝不能以文件 mtime 替代；mtime 只排序候选。
  未来、缺失或距今超过 15 分钟的事件不得触发提醒，缺少/过期的 resetAt 不得当作可用窗口。
  unavailable/stale 必须明确显示，不得由任务数、token 数或定时器推算/归零额度。
- 公开模型只允许数值窗口与时间戳，禁止路径、account/session ID、prompt、response、
  credits balance 或凭据穿过该边界。当前没有 account identity，不得宣称多账号隔离或
  某个具体账号已恢复；只描述当前本地供应商观测。
- 用量通知是**独立且默认关闭**的选项，依赖用量洞察开启（Claude Code 的提醒依赖"Claude Code 用量"开启，v7.2.19）；阈值只允许 50/80/90%，
  默认 80%，非法偏好归一到默认值。通知沿用 macOS 授权/专注模式，不增加自动授权流程。
- 内存纯策略以窗口 kind/duration/resetAt 为周期身份，快照时间须严格递增；重复/乱序、
  未知、过期读数无事件。同周期阈值提醒最多一次，之后可在真实 100% 时升级一次耗尽提醒；
  99.6% 不因显示四舍五入被判定耗尽，同周期百分比下降不清除已提醒 level。
- enable/re-enable/wake/restart/threshold-change 均静默建立新鲜 baseline，不补发旧提醒。
  新周期提醒要求同 kind/duration 的旧周期已达到阈值，并由旧 reset 已过、新供应商事件、
  新 reset 更晚且使用率下降至低于 100% 的证据说明
  “检测到新的额度周期”；不能靠时间到点宣称供应商已恢复，更不能把百分比自动设为零。
- 通知只含固定 provider/window 文案、数字用量/阈值及 Usage Settings 路由，不含 task、title、
  path、会话、问题、回答或凭据；点击仅打开用量设置。只有偏好与阈值持久化，观测和去重
  均仅在内存；已投递通知由 macOS 存储，disable/reconfigure/sleep/stop 时请求清理，
  startup 清理上次运行遗留的额度通知。不新增 SQLite、日志或诊断记录。
- 用量摘要仍不参与任务注意力排序。本节的读盘路径仅覆盖 Codex，Claude Code 用量见 v7.2.19 一节；策略测试、读盘/调度验证、普通 App
  展示与系统通知送达分别记录，不互相替代真实用户决定或完整发布验收。

#### 用量设置的一次性测试通知（v7.2.8 新增）

- 只有用户在 Usage Settings 明确点击才可发送一次测试通知，绝不自动发送；内容明确
  标为测试，不能制造真实额度事件，也不能修改 Local Usage Insights 或 Usage Alerts 偏好。
  该能力只增加 AppLib 内部行为，不新增 Core API 或公开授权 API。
- 系统授权为 `.notDetermined` 或 `.denied` 时，先显示需要权限或打开系统设置的状态，
  不能由测试发送动作隐式请求权限；只有独立的明确授权按钮可调用授权请求。
  AppLib 内部 `TaskNotifier.requestUsageTestAuthorization` 承担该显式授权入口。
- `UNUserNotificationCenter.add` 成功后只显示“已交给 macOS”（handed to macOS），
  不能声称 delivered/seen；只有实际通知点击回调才能进入 opened 状态，并打开用量设置。
  测试不能作为真实额度通知、用户已看到通知或完整发布验收的证据。
- 测试使用独立 `usage-test-` 前缀与布尔测试标记，只保留一个当前 UUID，最多一个测试
  通知；身份与状态只存内存。sleep/stop，或两个用量开关都已关闭（v7.2.19）时清理测试通知与状态。
  旧 add 完成回调只能清理自身精确 ID，不能误删新测试；前台展示必须再次检查当前 UUID
  与生命周期，已失效测试不能重新展示或恢复状态。
- 测试声音必须经过现有全局声音偏好与声音门控。内容只含固定测试文案与路由/测试标记，
  不含真实 provider 数据、额度百分比、task/session 详情、prompt、answer、path、account
  或 credential；不新增数据库、日志、诊断或网络目的地。macOS 管理通知展示和保留。
- 本节定义实现边界，不声称测试、安装、系统通知送达或真实点击验收已经完成；这些结论
  必须引用独立的本轮验证记录。

---

## 商业 License 验证与断开式存储底座（v3.0.0 新增）

这组公开 API 只定义未来商业授权的安全边界，不代表 App 已经开始收费、激活或授予
付费权益。当前 App target 不实例化 `CommercialLicenseVerifier` 或
`CommercialLicenseDocumentStore`，默认 verifier 没有生产 trust anchor，因此商业模式
必须保持关闭。

```swift
public struct TrustedCommercialLicenseKey: Sendable {
    public let id: String
    public init(id: String, rawRepresentation: Data) throws
}

public enum CommercialLicenseTrustError: Error, Equatable, Sendable {
    case invalidKeyIdentifier
    case invalidPublicKey
    case duplicateKeyIdentifier
}

public struct VerifiedCommercialLicense: Equatable, Sendable {
    public let licenseID: UUID
    public let generation: Int64
    public let tier: String
    public let features: [String]
    public let issuedAt: Date
    public let notBefore: Date
    public let expiresAt: Date?
    public let signingKeyID: String
    public func grants(_ feature: String) -> Bool
}

public enum CommercialLicenseEvaluation: Equatable, Sendable {
    case commercialModeDisabled
    case missingDocument
    case valid(VerifiedCommercialLicense)
    case rejected(CommercialLicenseRejection)
}

public struct CommercialLicenseVerifier: Sendable {
    public static let expectedIssuer: String
    public static let expectedProductID: String
    public init()
    public init(trustedKeys: [TrustedCommercialLicenseKey]) throws
    public func evaluate(document: Data?, now: Date = .now)
        -> CommercialLicenseEvaluation
}

public enum CommercialLicenseDocumentStoreError: Error, Equatable, Sendable {
    case invalidDocumentSize
    case storedDocumentTooLarge
    case storedDocumentRejected
    case rollbackRejected
    case conflictingGeneration
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case deleteFailed(OSStatus)
    case unexpectedData
}

public struct CommercialLicenseDocumentStore: Sendable {
    public static let maximumDocumentBytes: Int
    public init()

    @discardableResult
    public func importDocument(
        _ document: Data,
        using verifier: CommercialLicenseVerifier,
        now: Date = .now
    ) throws -> CommercialLicenseEvaluation

    public func evaluateStored(
        using verifier: CommercialLicenseVerifier,
        now: Date = .now
    ) throws -> CommercialLicenseEvaluation

    public func delete() throws
}
```

行为约定：

- `CommercialLicenseVerifier()` 没有 trust anchor，必须返回
  `.commercialModeDisabled`；不能从环境变量、偏好、远端或 License 文件注入公钥。
- `importDocument(_:using:now:)` 是唯一公开写入入口。只有 verifier 对同一组原始字节
  返回 `.valid` 才能保存；disabled、missing、rejected、空文档、超限文档以及存储错误
  都不得覆盖上一份有效文档。
- 签名 payload 必须包含严格大于零的 `generation`。相同 `licenseID` 的后继文档只能进入
  更高 generation；相同 generation 只接受完全相同的原始字节；更高 generation 的签名
  `issuedAt` 也不能倒退。旧文档即使已经过期，仍须先完成不授予权益的 authenticated-claims
  比较，不能因为当前失效而丢掉回滚下界。
- store 的 load/authenticate/compare/save 与 `delete()` 在进程内共享一个临界区；当前 App
  只允许一个进程写该 Keychain account。Security.framework 没有 generic-password CAS，未来
  若 helper/CLI 也写入，必须先增加独立的跨进程所有权协议。
- 已存文档若损坏或不能被当前 trust set 认证，导入必须抛出 `.storedDocumentRejected` 且
  保持原字节，不得静默覆盖后绕过 revision 下界。正常 key rotation 必须在旧/新公钥共同
  受信期间先写入新 generation；紧急恢复只能走用户可见的显式 `delete()`/重新激活流程。
- verifier 与 store 共用 32 KiB 文档上限。store 不向调用方暴露 bearer 文档字节；
  `evaluateStored(using:now:)` 只返回语义化 evaluation。
- 默认 Keychain service 为 `app.devisland.Island`、account 为
  `commercial_license_v1`，可访问级别固定为 `WhenUnlockedThisDeviceOnly`，并显式设置
  `synchronizable = false`；shipping API 不开放任意 service/account 覆盖。
- `CommercialLicenseDocumentStore` 通过 module-internal storage backend 隔离平台存储；公开
  initializer 始终装配上述 shipping Keychain adapter。普通 `swift test` 只能注入进程内存
  backend，并仅对 shipping adapter 的纯 query/attribute builder 验证 device-only 与
  non-synchronizing 策略；随机 service/account 仍会访问真实登录 Keychain，不能作为 hermetic
  fixture。任何真实 `SecItem*` 验收都必须是独立、显式、可处置的隔离 macOS 测试账户或 VM
  门禁，不得运行在维护者日常登录会话或普通 PR 测试图中。
- `delete()` 是幂等的显式删除边界；错误只能携带低层状态码，禁止包含 License 字节。
- 在产品所有者确认 Merchant of Record、设备数/离线宽限/退款恢复、MIT 商业关系，且
  完成 production key custody 与 provider sandbox 评审前，App 不得连接此底座。

---

## Provider-neutral 商业激活核心（v4.0.0 新增）

这组 API 只建立 `激活码 → 未可信签名文档 → 离线验签 → Keychain` 的客户端安全
边界。它不包含 URL、支付商、账户、邮箱、设备 ID、生产公钥、激活 UI 或商业政策；
shipping App 仍不得实例化该服务。

```swift
public struct CommercialActivationCode: Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible
{
    public static let minimumUTF8Bytes: Int // 16
    public static let maximumUTF8Bytes: Int // 128
    public init(_ value: String) throws
    public func withUnsafeUTF8Bytes<Result>(
        _ body: (UnsafeBufferPointer<UInt8>) throws -> Result
    ) rethrows -> Result
}

public enum CommercialActivationCodeError: Error, Equatable, Sendable {
    case invalidLength
    case invalidCharacters
}

public enum CommercialActivationTransportRejection: Equatable, Sendable {
    case codeRejected
    case rateLimited
    case serviceUnavailable
}

public enum CommercialActivationTransportResponse: Equatable, Sendable {
    case licenseDocument(Data)
    case rejected(CommercialActivationTransportRejection)
}

public protocol CommercialActivationTransport: Sendable {
    func exchange(activationCode: CommercialActivationCode) async throws
        -> CommercialActivationTransportResponse
}

public enum CommercialActivationHTTPSTransportError: Error, Equatable, Sendable {
    case invalidEndpoint
    case unavailable
    case invalidResponse
    case responseTooLarge
}

public struct CommercialActivationHTTPSTransport: CommercialActivationTransport {
    public static let activationPath: String // /v1/activate
    public static let licenseContentType: String
    public static let requestTimeout: TimeInterval // 10 seconds
    // No public initializer or factory until provider approval.
    public func exchange(activationCode: CommercialActivationCode) async throws
        -> CommercialActivationTransportResponse
}

public enum CommercialLicenseActivationFailure: Equatable, Sendable {
    case commercialModeDisabled
    case transportUnavailable
    case licenseRejected
    case secureStorageUnavailable
}

public enum CommercialLicenseActivationOutcome: Equatable, Sendable {
    case activated(VerifiedCommercialLicense)
    case rejected(CommercialActivationTransportRejection)
    case failed(CommercialLicenseActivationFailure)
    case superseded
    case cancelled
}

public actor CommercialLicenseActivationService {
    public init(
        verifier: CommercialLicenseVerifier,
        store: CommercialLicenseDocumentStore,
        transport: any CommercialActivationTransport
    )
    public func activate(code: CommercialActivationCode) async
        -> CommercialLicenseActivationOutcome
    @discardableResult
    public func cancelPendingActivation() -> Bool
}
```

行为约定：

- 激活码按 UTF-8 字节计数，长度必须为 16–128，只允许 ASCII 字母、数字、`-._`；
  backing value 不公开，普通与 debug 描述必须始终脱敏。
- 接受后的字节必须保存在单一专用分配中；`CommercialActivationCode` 的值拷贝只共享
  该分配，不得产生新的 secret-bearing `Data`。最后一个引用释放时必须通过
  `memset_s` 主动清零，transport 仍只能在非逃逸闭包内临时读取字节。
- 该保证只覆盖 `CommercialActivationCode` 自己持有的内部副本，无法清除调用者传入的
  Swift `String`，也不能阻止未来 provider transport 在闭包内主动复制请求体；未来 UI
  必须构造成功后立即清空输入状态，provider-specific 评审必须限制请求体生命周期并禁止
  持久化或记录。
- verifier 无 trust anchor 时必须在调用 transport 前返回
  `.failed(.commercialModeDisabled)`，避免 keyless build 消耗一次性激活码。
- transport 只返回签名文档或 `codeRejected / rateLimited / serviceUnavailable` 三种
  低基数拒绝；具体 endpoint、支付/账户数据、设备绑定和重试策略不属于此契约。
- 同一 service 同时只允许一个 pending operation。新请求使旧请求 `.superseded`；显式
  取消使当前请求 `.cancelled`。即使 transport 不响应取消并晚到，也不得写 Keychain。
- 文档有效期必须在 still-current operation 取得 commit 所有权后，使用当时重新读取的时间
  判断；不得复用网络请求开始前的时间，让长时间在途响应绕过过期边界。用于确定性测试的
  clock 只能通过 module-internal initializer 注入，公开激活 API 不允许调用者覆盖时间。
- 文档只能交给 `CommercialLicenseDocumentStore.importDocument`；验签失败、超限或篡改
  以及签名 generation 回滚/冲突必须归一化为 `.licenseRejected` 并保留旧文档，Keychain 错误归一化为
  `.secureStorageUnavailable`，transport 原始错误不得穿过结果或日志边界。
- App 接入前仍需产品所有者批准 provider、seller、试用/退款、设备/恢复和离线宽限，
  加入 code-reviewed production 公钥，并完成 provider sandbox 与真实 UI 验收。

HTTPS transport 约定（v6.81）：

- 只接受 syntactically public DNS 的 `https://<host>/v1/activate`；端口只能省略或为 443，
  userinfo、其他 path、query、fragment、IP、single-label 和 reserved/local suffix 均拒绝。
- 使用 ephemeral URLSession 与系统 TLS/hostname validation；禁用 proxy、cookie、cache、ambient
  URL credential、connectivity waiting 和 redirect，request/resource timeout 固定 10 秒。
- 激活码只能在 `application/octet-stream` POST body；URL/header 不得出现 code。成功响应必须是
  exact final URL、HTTP 200 和 `application/vnd.devisland.license`。400/401/404、429、5xx 继续
  映射为三种低基数拒绝，其他状态/网络错误不得携带原始细节。
- 200 response 的 declared length 与逐字节 unknown-length stream 必须共享 verifier/store 的
  32 KiB 上限；第 32 KiB+1 字节到达前失败，不得先完整缓冲。caller cancellation 必须取消
  URLSession work 并保持 CancellationError 语义。
- 该类型不 hard-code endpoint，App/AppLib 不得构造。真实 provider DNS/TLS/service、一次性兑换、
  重放/枚举/速率限制、政策、production key 与 UI 验收完成前，商业模式继续关闭。

v6.82 endpoint construction / cancellation 追加约定：

- `CommercialActivationHTTPSTransport` 不得暴露 `public init` 或 `public static func`；当前 endpoint
  initializer 只能是 module-internal，且 `IslandCore` shipping source（定义文件之外）、App、AppLib
  均不得构造。未来 provider 接入必须通过一次单独源码评审添加 no-URL factory，并把唯一 endpoint
  固定在源码；UI、preferences、environment、remote config 或其他 runtime input 不得提供 URL。
- caller cancellation 不得只让外层 Swift Task 返回 `CancellationError`。URLProtocol 攻击夹具必须
  在 response 延迟期间观察其底层 `stopLoading`，证明 URLSession request 已收到取消；actor 的
  late-response commit invalidation 仍是独立的第二层防线，不能被 transport 合作式取消取代。

---

## 商业激活 pre-provider loopback sandbox（v6.75.0）

- `CommercialActivationSandboxTests` 只属于 `IslandCoreTests`；shipping App、`IslandAppLib` 与
  `IslandCore` 生产源码不得包含它的 server、transport、ready route 或 runtime 开关。
- 每次正向闭环使用进程内新生成的 Ed25519 key、合成 License、内存 document backend 与随机
  numeric `127.0.0.1` 端口，通过真实 Hummingbird TCP/HTTP `POST /v1/activate` 驱动生产
  `CommercialLicenseActivationService`、验签与 verify-before-save 逻辑。测试不得访问登录
  Keychain，也不得读取 production trust anchor、provider secret、账号、支付或设备数据。
- 测试 transport 只接受精确 `http://127.0.0.1:<port>/v1/activate`；HTTPS、`localhost`、非
  loopback 地址、userinfo、其他 path、query 与 fragment 均在连接前拒绝。URLSession 必须使用
  ephemeral 配置，禁用 proxy/cookie/cache/redirect，并保持 32 KiB response bound。
- 正向用例必须证明真实 HTTP 请求体只含 bounded activation-code bytes、返回文档通过生产 verifier
  后写入内存 backend；未签名响应必须归一化为 `.licenseRejected` 且零存储。该闭环验证的是
  provider-neutral 客户端 wiring，不验证 TLS、一次性兑换、重放/枚举防护、速率限制、退款/撤销、
  设备限制、恢复、生产 key custody、真实 Keychain 或任何 seller/provider 行为。
- `Package.swift` 对 Hummingbird 的新增直接依赖只服务测试 target。每次 fresh Production build
  仍须复核最终 App 的 Mach-O 依赖闭包与 build-flavor marker，证明 test server/fixture 没有进入
  shipping Bundle；在 provider、商业政策与生产 trust anchor 获批前，商业模式继续关闭。

v6.76 追加失败关闭矩阵：

- endpoint 必须显式包含 `1...65535` 的端口；省略端口或端口 `0` 与其他非精确 endpoint 一样
  在创建 transport 时拒绝。
- 真实 loopback HTTP `400 / 401 / 404` 只映射为 `codeRejected`，`429` 只映射为
  `rateLimited`，`500...599` 只映射为 `serviceUnavailable`；provider response body 不得进入
  outcome、日志或存储。
- `3xx` 即使携带同源 loopback `Location` 也不得跟随；测试必须证明 redirect target 零请求。
  其他未知状态和超过 32 KiB 的 `200` response 均归一化为 `transportUnavailable` 且零存储。
- 这组状态映射仍只是 test-only transport 对 provider-neutral contract 的攻击夹具；它不是未来
  production transport 的实现模板。production transport 必须在读取期间限制 response bytes，
  不能先完整缓冲；真实 provider 接入还必须使用 HTTPS，并完成证书/域名、timeout、重试、一次性
  code 与滥用防护评审。

v6.77 追加真实 HTTP operation ownership 矩阵：

- cancellation 回归不得仅依赖 URLSession 合作式取消。测试 transport 的显式攻击模式必须在
  detached、有 2 秒 request/resource timeout 的任务中继续 loopback 请求，让外层 activation task
  被取消后仍真实收到签名 response；该模式只允许存在于测试 target。
- 显式 `cancelPendingActivation()` 必须在 request 已到达 server、签名 response 确实返回后仍得到
  `.cancelled`，document backend 保持 `.missingDocument`。
- latest-operation-wins 回归必须让旧、新两个 request 与两个签名 response 都真实完成；旧 operation
  固定得到 `.superseded`，只有新 operation 能进入 verify-before-save 并成为唯一存储文档。
- request/response 到达使用 recorder 计数与最长 1 秒 bounded wait 确定，不用任意 sleep 猜测客户端
  时序；server 的合成 response delay 固定受控在 0...2,000 ms。该测试证明 activation actor 的
  commit ownership，不证明未来 provider 的取消协议、退款撤销或跨进程存储仲裁。

v6.78 追加 pre-cancelled zero-ownership 边界：

- 已在进入 `activate` 前取消的 caller 不拥有新的 activation operation。可信配置预检后必须直接
  返回 `.cancelled`，不得先 invalidate/supersede 当前 pending operation，也不得创建 transport task
  或发送请求；避免一个已经失效的 UI/调用方消耗一次性 activation code。
- 受控 transport 回归必须证明 pre-cancelled 调用的 request count 保持不变，原 pending operation
  后续仍能成为 `.activated` 并完成唯一 verify-before-save。
- 真实 loopback 回归必须在原 request 已到达 server 后发起 pre-cancelled 第二调用，最终 recorder
  仍只有 1 个 request / 1 个 response，原签名 response 激活成功。该契约不改变 provider-specific
  timeout/retry/cancellation 协议，也不允许 production transport 使用 detached 请求。

---

## v1 限制

- 岛内双向操作当前对已验证官方返回协议的 Codex / Claude Code
  `PermissionRequest`、Claude Code `AskUserQuestion` 单选/多选，以及 Claude Code
  `ExitPlanMode` Markdown 计划审阅开放
- MCP Elicitation 与自由文本表单仍未开放岛内提交
- 没有附件下载
- 只支持单 Manus 账户
- session id 只在单个 source 内唯一。UI 列表、通知、高亮、跳回必须使用
  `TaskIdentity` / `AgentTask`,不得把裸 `id` 当全局 key
- Manus Webhook create/stop 与所有 snapshot reconcile 必须使用 `TaskIdentity(source,id)`；
  connector snapshot 只接受与声明 source 相同的行，重复复合身份按稳定首见顺序保留
  `updatedAt` 最新值。错误来源、重复行或同 ID 的其他 Agent 不得被注入、删除或改状态
- `openTaskInBrowser` 由 C 调用 `TaskStore.openTask(_:)`,不是通过 AgentConnector；所有入口
  都必须先经过 `TaskDestinationPolicy`，不得直接把 `taskURL` 交给 `NSWorkspace.open`
- 终端型受管 Hook 只增加 bounded host/TTY/tmux headers；Loopback 层重新校验后写入
  `SessionJumpContext`。上下文不会进入 SQLite、日志或诊断。tmux 跳回只执行固定候选中
  解析后的 root/当前用户所有、group/other 不可写普通 executable，不继承 `HOME` 或其他
  无关环境；参数数组不经过 shell。查询 stdout 在运行中持续排空且最多 4 KiB，每个命令
  使用 2 秒 monotonic deadline 和独立进程组，超时、管道超限或异常先 TERM 再 KILL 整组；
  无 tmux 或切换失败时仍退回宿主 App 激活
- 普通非 tmux tab 的精确选择：iTerm2、Warp、WezTerm、kitty 自 v7.2.17 起使用终端自带机制，无需系统权限；
  Terminal.app 与 Ghostty 自 v7.2.18 起经用户在设置中明确开启的 Automation 授权提供，默认关闭；开关关闭时
  不查询也不申请授权，不为一次任务点击静默申请

---

## Claude Code 本地连接器(v1.1.0 新增)

`TaskStore` 公开 API 不变。新增 C 侧可用的 IslandCore 公开类型:

```swift
/// hooks 安装器 — SettingsView 的 Claude Code 行直接调用
public enum ClaudeHooksInstaller {
    public static func isInstalled(settingsURL: URL? = nil) -> Bool
    public static func install(settingsURL: URL? = nil, port: Int = defaultPort) throws
    public static func uninstall(settingsURL: URL? = nil) throws
}
```

行为约定:

- `tasks` 里现在会出现 `source == "claude-code"` 的任务(TaskCard 已有 "C" logo 分支)
- claude-code 任务的 `taskURL` 是项目目录的 `file://` URL；只有目标仍是存在的普通目录时
  `openTaskInBrowser` 才会交给 Finder，文件、可启动 Bundle、远程 host 与失效路径均拒绝
- `stopTask` 对 claude-code 任务是 no-op(本地会话无法远程停止)
- `clearAPIKey` 只清 Manus 任务,不影响本地会话
- 本地管线(`LocalHookServer`,127.0.0.1:7824)随 app 启动,与 Manus key 无关
- 监听器每轮最多尝试 5 次；正式退避固定为 5/10/15/20 秒。耗尽后进入
  `unavailable`，系统唤醒调用 `ensureRunning()` 开启新一轮；监听健康时该调用必须幂等，
  不重启端口或重新发布 `starting`

---

## Codex / Cursor 本地连接器(v1.2.0 / v1.3.0 新增)

API 形态与 Claude Code 完全一致,仅安装器与 source 不同:

```swift
public enum CodexHooksInstaller {   // 写 ~/.codex/hooks.json
    public static func isInstalled(hooksURL: URL? = nil) -> Bool
    public static func install(hooksURL: URL? = nil, port: Int = ClaudeHooksInstaller.defaultPort) throws
    public static func uninstall(hooksURL: URL? = nil) throws
}

public enum CursorHooksInstaller {  // 写 ~/.cursor/hooks.json(扁平 entry + 顶层 version: 1)
    public static func isInstalled(hooksURL: URL? = nil) -> Bool
    public static func install(hooksURL: URL? = nil, port: Int = ClaudeHooksInstaller.defaultPort) throws
    public static func uninstall(hooksURL: URL? = nil) throws
}
```

行为约定(在 claude-code 约定基础上):

- `source == "codex"`(TaskCard "Cx" logo)/ `source == "cursor"`(TaskCard "Cu" logo)
- Cursor 只订阅 fire-and-forget 事件,没有 waiting 态;`stop.status == "error"` → failed,`"aborted"` → completed(phase "Aborted")
- Cursor 的会话键是 `conversation_id`(sessionStart/sessionEnd 上的 `session_id` 值相同)
- Codex 与 Claude Code `PermissionRequest` 使用同步 Hook。Dev Island 默认等待 90 秒、绝对
  上限 120 秒，并返回官方
  `hookSpecificOutput.decision.behavior` 的 `allow` / `deny` 结构；超时、取消、睡眠或会话结束返回 `{}`，
  保留 Codex 自己的原生审批界面；App 退出时返回“即将回来”的固定应答，启动器在 12 秒内等 Dev Island
  重新监听后再问一次，没有回来则同样回到原生界面（v7.2.27）
- 所有岛内同步动作共用全局 32 项、单一 `(source,sessionId)` 4 项队列上限；容量溢出
  立即返回 `{}`，不得保留 continuation。队列内展示文字同时按字符与 UTF-8 字节限长
- Claude Code 的同步 `PreToolUse` 决定 Hook 只用 `AskUserQuestion|ExitPlanMode` matcher 触发，
  不会拦截其他工具调用；其他工具只经由另一组 fire-and-forget 的 `matcher: ""` 观察组与
  `PostToolUse` 被动 Hook 上报当前活动（见 v7.2.11），不等待任何决定；岛内完成 1–4 个单选/多选或逐题自由回答后返回官方 `permissionDecision: allow` 与
  `updatedInput.questions/answers`。`AgentQuestionAnswer` 保留 `selectedLabels` 初始化器，新增
  互斥的 `freeText` 初始化器；`canonicalized(for:)` 由 TaskStore 和 Hook 输出共用，逐题核对
  原题，未知/重复选项仍拒绝，多选按原选项顺序以 `", "` 连接。自由文本只检查非空及产品
  上限（4,096 个 Character / 16,384 UTF-8 bytes），拒绝超限而不静默截断；换行、逗号、
  前后空白均原样保留，纯空白拒绝。不将文本伪装成选项，不以字面值 Other 代替用户文本，也不设置
  用于整张问题卡通用回复的 `response` 字段。超时和已解决请求仍不能再次提交。
  协议依据为官方 [Hooks](https://code.claude.com/docs/en/hooks#allow-with-updatedinput) 与
  [SDK 自由文本说明](https://code.claude.com/docs/en/agent-sdk/user-input#support-free-text-input)：
  后者明确每题自定义文本写入 `answers[question]`，并在单选/多选示例中均提供自定义回答。
  2026-10-06 获取的文档 SHA-256 分别为 `883bebba1486461a6dc62c66647320783d56ddc638a7422509d0123708b43ce4`
  和 `bdff732e3af50c0c28252d84dd0a82c2496092ff55032a4271a5ecf9e4740341`；此为实现依据，不等于真实厂商发送验收。
  `ExitPlanMode` 保留并展示注入的完整 Markdown，批准时
  原样返回完整 `updatedInput`，拒绝时返回 `deny`。非法、重复、不完整、超长或不一致
  内容失败关闭；“Continue in Claude”和超时立即返回 `{}`

---

## 本地会话与历史资源边界(v5.1.0 新增)

- 所有本地 Agent 的标准化事件共用同一入口限界：`sessionId` 与可选 `generationId`
  各最多 256 UTF-8 bytes，必须非空且不含控制字符；可选 `cwd` 必须为绝对路径、不得
  含控制字符且最多 4,096 bytes；phase 最多 256 个完整字符 / 1,024 bytes，message 最多
  1,024 个完整字符 / 4,096 bytes。非法身份必须整项拒绝；展示文字只能在完整 grapheme
  边界截断，不能产生无效 UTF-8。
- 每个本地连接器的实时会话表最多 128 项。容量压力必须先淘汰终态，再淘汰最旧
  Running；Waiting 最后淘汰，且 128 项全为 Waiting 时拒绝最新到达者，保留更早的人工
  阻塞。相同时间戳必须使用稳定 arrival ordinal 和 ID tie-break，确保排序与淘汰可复现；
  淘汰后同步删除 generation bookkeeping。
- 派生标题最多 256 个字符 / 1,024 bytes，派生 task URL 最多 16 KiB。实时会话继续只由
  内存驱动；SQLite 历史不得被恢复进活跃岛。
- SQLite 在打开数据库以及每次任务/进度写入的同一事务中执行确定性修剪：最多保留
  最新 5,000 个任务与 20,000 条进度。任务淘汰必须同步删除对应孤立进度；修剪持久历史
  不得删除或中断当前 Running / Waiting 内存会话。**Clear History** 仍可显式提前删除
  两张历史表。

---

## SQLite 历史行内容信任边界(v5.2.0 新增)

- SQLite 不是可信输入源。所有新任务行在事务写入前再次验证：source 最多 64 bytes 且仅
  小写 ASCII 字母/数字/连字符；task ID 最多 256 bytes、非空且无控制字符；标题最多
  1,024 bytes且非空；phase 最多 1,024 bytes；task URL 最多 16 KiB 且无控制字符；
  waiting message 最多 16 KiB；时间必须为有限值。
- 进度行的 source/ID 使用相同边界，type 最多 256 bytes 且非空，message 最多 16 KiB。
  单项写入超限必须零写入；批量 snapshot 中任一项非法时必须回滚同事务内已经准备的
  合法前缀，不能留下半批历史。
- 打开 current 或迁移后的数据库时，SQLite 必须先以 `typeof` 与
  `length(CAST(... AS BLOB))` 做一次类型/UTF-8 bytes 清理，再执行 5,000/20,000 容量修剪
  与孤立进度清理。正常事件写入只执行 O(1) Swift 字段验证，不得为每个事件重复进行
  全表内容扫描。
- **View History** 查询必须再次在 SQL `WHERE` 层使用同一类型/字节谓词，之后才能让
  SQLite.swift materialize 字符串。这样即使当前进程运行期间数据库被外部修改，超大行也
  不会进入 Swift/UI；`totalCount` 只统计可安全读取的行。读取仍不写数据库或恢复 live 岛。

---

## SQLite 文件生命周期边界(v5.3.0 新增)

- App-owned 最终数据库目录必须为当前有效用户拥有的真实目录，不得是符号链接或其他文件
  类型，并在任何数据库访问前收敛/复验为 `0700`。父级系统目录可以遵循 macOS 自己的
  路径布局；本契约只声明 Dev Island 拥有的最终 `island-app` 目录。
- `tasks.sqlite` 必须为当前有效用户拥有、link count 精确为 1 的普通文件，权限固定
  `0600`。既有符号链接、目录、设备/FIFO/socket、其他用户文件或多硬链接必须在 SQLite
  打开、schema 检查、自动修剪和 **Clear History** 之前失败关闭，不得修改链接目标或 peer。
- SQLite 的 `-wal`、`-shm`、`-journal` sidecar 使用同一普通文件/owner/link-count 边界；
  既有安全文件收敛为 `0600`，任何链接或非普通入口在主库访问前拒绝。
- 当前 SQLite.swift 未暴露 `SQLITE_OPEN_NOFOLLOW`。`SQLiteFileBoundary` 必须用
  `O_DIRECTORY|O_NOFOLLOW` 锚定最终目录，再以目录 descriptor 为根通过 `openat` 打开主库，
  并分别保留目录和主库的 device+inode anchor。SQLite 连接建立后及维护事务后，两条路径的
  identity、owner、类型和 mode 仍须一致，主库 link count 仍须为 1，否则连接不得进入
  `SQLiteStore.db`。
- 既有 sidecar 的检查、打开和权限收敛必须相对目录 anchor 使用 `fstatat/openat/fchmod`，
  禁止在 `lstat` 后通过会跟随替换路径的 `chmod` 操作；目录被替换时不得接触替换目录中的
  同名 sidecar。
- 文件边界错误只能把私有历史标为 unavailable；本地 Hook 监听和实时内存会话仍需继续，
  且日志只能记录低基数存储失败，不得包含路径、owner 或原始系统错误。

---

## SQLite 运行期文件边界(v5.4.0 新增)

- `SQLiteStore` 必须与 `Connection` 同生命周期强持有 prepared directory/database
  descriptors；不得在 `open()` 返回时释放 anchor。
- 每次 history read、task/progress write、retention 与 **Clear History** 均须先复验主路径并
  检查已有 sidecar，SQLite 操作完成后再次复验。写事务的提交前检查失败必须抛错并回滚；
  read 的返回前检查失败不得把已经 materialize 的行交给调用者。
- 运行中出现目录/主库 identity 漂移、链接、非普通 sidecar、错误 owner 或 link count 时，
  该 store 必须关闭 Connection、释放 anchor 并记住 terminal unavailable 状态。后续调用
  继续抛出低基数文件边界错误，不得把 nil connection 误报成空历史或成功清除；App 重启并
  在安全路径重新 open 后才恢复持久化。
- 持久化失败不得移除当前内存会话、停止本地 listener 或中断 Agent；只读历史和清除入口
  必须呈现 unavailable/失败。

---

## Settings 主路径与微交互(v5.5.0 新增)

- Agents 设置页同时出现本地与云端分组时，必须按 **Local Agents → Cloud Agent** 排列；
  readiness 卡片要求更新 Claude Code/Codex 时，对应操作应位于首屏，不得被可选 Manus
  配置挤到折叠线以下。搜索仅命中某一组时仍只显示该组。
- `LocalAgentRegistry` 中全部八个 `settingsSubtitle` 必须在 English 与简体中文 catalog 中
  有审阅文案；简中界面不得回退为英文连接器说明。
- Welcome、审批/问答/Plan 操作、Settings 导航与工具入口使用同一 0.10–0.16 秒低位移
  hover/press 反馈。开启 Reduce Motion 时保留颜色/描边反馈，但不得执行 hover scale。
- 禁用按钮不得显示 pointing-hand cursor；**Quit Dev Island** 保留 `⌘Q`，但因不删除设置、
  历史或凭据，必须作为中性应用命令呈现，不使用破坏性红色。

---

## 声明式连接器框架(v1.5.0 新增,J3 冻结)

> 本地 agent 的唯一事实来源是注册表。B 侧(设置页列表改版)对接以下 API,
> 不再逐家 import 安装器;三个旧安装器 enum 保留为兼容壳,行为不变。

```swift
/// 所有本地 agent 的注册表 — 设置页按此渲染行(顺序即显示顺序)。
public enum LocalAgentRegistry {
    public static let all: [LocalAgentDescriptor]          // 当前含 claudeCode, codex, geminiCLI, qwenCode, copilotCLI, kimiCode, openCode, cursor
    public static func descriptor(for source: String) -> LocalAgentDescriptor?
}

/// 一个本地 agent 的全部元数据(一行表数据)。
public struct LocalAgentDescriptor: Sendable {
    public let source: String            // task.source / logo 资产键(AgentLogo-<source>)
    public let displayName: String       // "Claude Code"
    public let settingsSubtitle: String  // 设置行未启用时的副标题
    public let releaseStage: AgentReleaseStage // stable / preview
    public let hookActivationRequirement: HookActivationRequirement
    public let configPath: String        // "~/.claude/settings.json"(展示用,~ 未展开)
    public let capabilities: AgentCapabilities
    public let actionHookEvents: Set<String>
    public let hookMatchersByEvent: [String: String]
    public let standalonePluginRenderer: (@Sendable (Int) -> Data)?
    public var configURL: URL            // configPath 展开 ~ 后的实际路径
    // 其余字段(hookEvents / hookEntryStyle / appCandidates / decodeEvent)
    // 为核心侧内部驱动用,B 侧无需触碰
}

public enum HookActivationRequirement: Equatable, Sendable {
    case none
    case reviewInAgent(command: String)
    public var reviewCommand: String?
}

public struct AgentCapabilities: Codable, Equatable, Sendable {
    public let lifecycleEvents: Bool
    public let permissionRequests: AgentInteractionSupport
    public let questionRequests: AgentInteractionSupport
    public let planReviews: AgentInteractionSupport
}

/// 通用 hooks 安装器 — 设置页行的 Enable/Disable 直接调用。
public struct LocalHooksInstaller: Sendable {
    public static let defaultPort: Int   // 7824(原 ClaudeHooksInstaller.defaultPort 仍可用)
    public init(_ descriptor: LocalAgentDescriptor)
    public func isInstalled(configURL: URL? = nil) -> Bool
    public func hasManagedEntries(configURL: URL? = nil) -> Bool
    public enum OpenClawAccessError: LocalizedError, Equatable, Sendable {
        case conversationAccessApprovalRequired
        case nativePluginPolicyBlocked
    }
    public func install(
        configURL: URL? = nil,
        port: Int = Self.defaultPort,
        allowOpenClawConversationAccess: Bool = false
    ) throws
    public func uninstall(configURL: URL? = nil) throws
}

/// 跨注册表移除所有 Dev Island Hook。写入前准备全部编辑；中途失败时回滚，
/// 且绝不覆盖操作期间出现的外部配置更改。
public enum LocalAgentHookMaintenance {
    public static func hasManagedHooks() -> Bool
    public static func removeAllManagedHooks() throws -> LocalAgentHookRemovalResult
}

public struct LocalAgentHookRemovalResult: Equatable, Sendable {
    public let removedSources: [String]
    public var removedCount: Int
    public var wasNoOp: Bool
}

/// 只读 Hook 配置健康状态；不包含路径、文件内容或会话数据。
public enum LocalAgentHookConnectionState: String, Equatable, Sendable {
    case connected, configured, updateRequired, disconnected
}

public struct LocalAgentHookConnection: Equatable, Sendable {
    public let source: String
    public let displayName: String
    public let state: LocalAgentHookConnectionState
}

public struct LocalAgentHookHealthSnapshot: Equatable, Sendable {
    public let agents: [LocalAgentHookConnection]
    public var connectedCount: Int
    public var configuredCount: Int
    public var updateRequiredCount: Int
    public var disconnectedCount: Int
}

public enum LocalAgentHookDiagnostics {
    public static func snapshot() -> LocalAgentHookHealthSnapshot
    public static func snapshotResolvingVendorActivation() -> LocalAgentHookHealthSnapshot
}

public enum LocalAgentCLIReadinessState: String, Equatable, Sendable {
    case verified, reviewRequired, checkFailed, unavailable
}

public enum LocalAgentActivationReadinessState: String, Equatable, Sendable {
    case notRequired, verified, reviewRequired
}

public enum LocalHookListenerReadinessState: String, Equatable, Sendable {
    case listening, unavailable
}

public struct LocalLiveReadinessSnapshot: Equatable, Sendable {
    public let listener: LocalHookListenerReadinessState
    public let agents: [LocalAgentLiveReadiness]
    public var readyAgentCount: Int
    public var isReady: Bool
}

public struct LocalLiveReadinessProbe: Sendable {
    public static let verifiedClaudeCodeVersion: String
    public static let verifiedCodexVersion: String
    public func snapshot() async -> LocalLiveReadinessSnapshot
}

public enum HermeticLocalListenerCheckState: String, Equatable, Sendable {
    case verified, unavailable
}

public struct HermeticLocalListenerReadinessHarness: Sendable {
    public init(timeout: TimeInterval = 3)
    public func run() async -> HermeticLocalListenerCheckState
}
```

行为约定:

- **B 侧设置页渲染循环**:`ForEach(LocalAgentRegistry.all, id: \.source)` → 每行用
  `LocalHooksInstaller(descriptor)` 做开关;当前 `SettingsView` 已按此实现,可直接参考
- 核心侧新增 agent 只改注册表,不会破坏 B 侧代码;设置页自动多一行
- 三个旧安装器(`ClaudeHooksInstaller` / `CodexHooksInstaller` / `CursorHooksInstaller`)
  是注册表的薄兼容壳,API 与行为不变,新代码不要再用
- `LocalAgentConnector` 是唯一的本地连接器实现(表驱动);`ClaudeCodeConnector` /
  `CodexConnector` / `CursorConnector` 三个类型已删除(它们从未进入契约)
- Gemini CLI 只订阅五个低频 lifecycle/notification 事件；
  `PermissionRequest` 能力固定为 `.observeOnly`，`actionHookEvents` 为空，B 侧只能展示
  “回 Gemini CLI 处理”的等待状态，不得渲染岛内 Allow/Deny。真实 v0.57.0 验收前
  对外状态为 Preview
- Qwen Code 固定到 `@qwen-code/qwen-code@0.22.0` 与上游 commit
  `e38665674e2978f98cd35e7c6f6eac057741647f`；只订阅七个低频 lifecycle、attention
  与 `PermissionRequest` 事件。其 command Hook 超时单位是毫秒，安装器写 `100000`，
  启动器内层 curl 仍以 95 秒失败中立；Allow/Deny 使用官方结构化 `decision.behavior`。
  真实登录 CLI、Hooks UI/debug 与端到端验收前 `releaseStage == .preview`
- GitHub Copilot CLI 固定到 `@github/copilot@1.0.80`、tag commit
  `ef627e1baad937d3c8da45f8a5541c6fc3c97b6a` 与 GitHub Docs Hook reference
  commit `be8d08aa6e3a95d7f531c6a00cbeff883e4e9814`；使用独立的
  `~/.copilot/hooks/dev-island.json` version-1 文件与六个低频 PascalCase Hook。
  权限/elicitation 只显示固定类别文案；因官方 reference 未公开完整
  `permissionRequest` 输入 schema，能力固定 observe-only，禁止渲染岛内 Allow/Deny。
  真实 v1.0.80 登录会话验收前 `releaseStage == .preview`
- Kimi Code CLI 固定到 `@moonshot-ai/kimi-code@0.38.0`、release commit
  `0999454bdcb5ddd98f39bffee434dcf0a810f394` 与默认 agent-core-v2 引擎；只订阅
  `SessionStart / TurnStarted / PermissionRequest / PermissionResult / Stop / StopFailure /
  Interrupt / SessionEnd` 八类低频 Hook。`PermissionRequest/Result` 均为
  fire-and-forget，能力固定 observe-only，禁止渲染岛内 Allow/Deny；`TurnStarted` 用于
  避免把可阻塞的 `UserPromptSubmit` 放进常规运行路径。配置位置为
  `~/.kimi-code/config.toml`，完整文档在写前/写后用固定 TOML 解析器校验，但不得
  重新序列化；只编辑显式 Dev Island managed block。损坏 TOML、残缺 marker、未包裹
  旧条目或未知受管字段失败关闭。默认 v2 真实登录验收前
  `releaseStage == .preview`；`KIMI_CODE_LEGACY_FLAG` 模式不在本 Preview 契约内
- OpenCode 固定到 OpenCode / `@opencode-ai/plugin` `1.18.23`、commit
  `13c27598d35f6f91fa4763a0b61a220ab7fcb263`；使用完整文件归属的
  `~/.config/opencode/plugins/dev-island.js` 与 `.standaloneJavaScriptPlugin`。
  插件只转发 schema version、七类低频事件、session ID、cwd 和
  `busy/idle/retry` 白名单状态；title、prompt、message、tool args、permission
  metadata 与 raw error 禁止进入 envelope。`retry` 仍为 Running，只有
  `permission.updated` 进入人工注意力。发送不 await、1 秒 abort、错误忽略，App
  离线不得阻塞 Agent。Preview 禁止修改上游 `permission.ask` output，能力固定
  observe-only
- Standalone plugin 安装只允许缺失路径或携带精确 Dev Island marker 的 256 KiB 内
  regular file，最终权限固定 `0600`；未归属冲突、symlink、目录与 device 失败关闭。
  Disconnect All 删除完整受管文件并参与 prepare/compare/rollback；后续失败恢复原字节
  与权限，但外部重建的文件或 dangling symlink 必须保留并报告冲突
- 所有 JSON、TOML、YAML、standalone plugin 与 managed Hook pack 配置写入共用 `ManagedConfigFile` 文件事务边界。
  结构化配置最大 4 MiB；目标必须是当前用户拥有、单链接的 regular file，最终父目录
  必须由当前用户拥有且不可被 group/other 写入。配置目录 symlink 会先解析到具体目录再
  绑定 descriptor，以兼容安全的 dotfiles 布局；dangling/不安全父目录、目标 symlink、
  hard link、目录/device、错误 owner 和超限文件一律失败关闭。只读状态检查可有界跟随
  最终链接来识别遗留 Dev Island marker，但该路径不得被报告为 installed，也不得修改
- 文件读取、提交前复验、临时文件创建与最终 rename 必须绑定同一个 no-follow 父目录
  descriptor。写入先比较最初 snapshot 的 device/inode 与完整字节，再在同目录创建私有
  临时文件、`fsync` 文件并 `fsync` 目录；缺失配置用 `RENAME_EXCL`，已有配置必须用
  `RENAME_SWAP` 将被替换文件保留在私有 staging 名下，验证它仍与最初 snapshot 完全一致后
  才删除。删除必须先原子移动到私有 quarantine、验证 snapshot 后才 unlink；若最终窗口出现
  外部替换，必须无覆盖恢复其原字节，无法安全恢复时保留 quarantine 并失败关闭。缺失配置
  默认 `0600`，已有配置保留原权限。Disconnect All 的提交与回滚使用同一 snapshot，不得在
  compare 与 write 之间回退到无条件路径写入
- 单个与批量卸载都只移除命中本 Agent endpoint marker 的 command；如果用户命令与
  Dev Island command 位于同一个 group，保留用户 handler。包含受管 marker 的损坏
  配置失败关闭并保持原字节，不得静默显示为已断开
- Settings 的 **Disconnect All…** 不影响 Manus；跨文件提交前必须先完成全部解析，
  后续写入失败回滚已写文件。回滚时若文件已被外部修改，必须保留外部内容并要求人工检查
- `LocalAgentHookDiagnostics.snapshot()` 只读注册表中已知配置并区分 current、stale 与 absent；
  不创建/修复文件，不返回路径或内容。Welcome、Settings、Support 与
  `local-hook-status` 使用 `snapshotResolvingVendorActivation()`，但公开结果仍只有四种
  低基数状态，不含路径、命令、Hash 或 Hook 正文
- Codex 的 `hookActivationRequirement == .reviewInAgent(command: "/hooks")`。
  配置文件 current 先映射为 `.configured`；只有只读 Codex App Server `hooks/list`
  探针证明每个精确的 Dev Island source path、event 与 command 均 `enabled == true`，
  且 `trustStatus` 为 `trusted` 或 `managed`，才提升为 `.connected`。不可用、超时、
  schema/解析错误、discovery error、缺失、停用、未信任、已修改或定义不匹配全部保持
  `.configured`
- Codex 信任探针只能执行安装在官方 `com.openai.codex` App 内、Team ID
  `2DC432GLL2` 签名的嵌入式二进制，不搜索 PATH；子进程固定为
  `app-server --stdio`、最小环境、三秒与 2 MiB 上限、stderr 丢弃。原始响应只在内存中
  短暂存在并尽力清零；禁止写配置、修改信任、创建线程或记录输出
- Welcome、Settings、CLI 和 Support 必须使用同一语义；未验证时提示在 Codex
  `/hooks` 审阅或确认，Settings 可显式 **Check again**
- `local-live-readiness` 是显式只读工程验收入口：Claude Code 与 Codex CLI 只有精确
  命中当前真实审阅版本才标记 `verified`，版本漂移只进入 `review-required`，不得据此
  宣称不兼容或自动修改配置。Codex 版本只执行与信任探针相同的 OpenAI 签名 App 内嵌
  二进制；Claude 只解析已知本机安装位置，stdout 4 KiB/2 秒上限、stderr 丢弃、原始
  字节清除。未安装保持 `unavailable`；spawn、timeout、输出超限、非零退出等探测执行
  失败统一进入 `check-failed`，不得误报为版本需要兼容性复核。Settings 使用“暂时无法
  验证，请重新检查”，CLI 只输出 `check-<source>-version-again` 低基数动作
- 外部监听准备度使用 `POST /_dev-island/readiness-v1` + 一次性 UUID challenge；服务端
  拒绝 `Origin`，响应只回显固定前缀与 challenge。它只证明 App 的 loopback Hook 协议
  可达，不替代真实 running → waiting → 决策 → resumed/completed 会话验收
- `local-hermetic-listener-check` 是维护者显式启动的最小 transport 夹具：只在随机空闲
  loopback 端口注入内存随机授权，传入空 Agent descriptor 列表，因此没有任何
  `/hooks/<source>` route，也不读取/轮换生产授权文件、Agent 配置、Keychain、SQLite 或任务。
  只有 listener 自身 readiness、外部 challenge-response 与 stop 后路由消失全部成立才返回
  `verified`；底层 framework 日志被关闭，CLI 只允许固定低基数结果。该结果不能冒充生产 App
  正在监听、managed Hook 已更新、Codex 已信任或真实 Agent 会话已验收

---

## 本地 Agent Loopback 浏览器请求边界(v6.14.0 加固)

- 所有 `/hooks/<source>` POST 必须同时满足：连接命中 numeric `127.0.0.1`、请求不含
  `Origin`，并携带精确 `X-Dev-Island-Hook: v1`。缺失、错误值或 Origin-bearing 请求
  统一返回中立 `{}`，不得解码 body、交付 lifecycle 或调用同步决策闭包。
- 该 Header 不是 same-user 身份认证 Secret；本机同用户进程仍属于既有信任边界。
  它的目的在于把 browser fetch/XHR 从 simple request 提升为必须 CORS preflight 的请求，
  同时让普通 HTML form POST 无法满足路由契约。监听器不得返回
  `Access-Control-Allow-Origin` 或允许该 Header 的 CORS 响应。
- `LocalHooksInstaller` 生成的全部 Hook 行所指向的托管启动器与 OpenCode 完整插件必须使用
  同一常量。旧 managed command/plugin 因逐字节不匹配显示 update-required；不得为了兼容
  旧 Header-less 定义而在服务端降级接受。
- 真实 HTTP 回归必须覆盖合法 curl/URLSession 往返、携带正确 Header 但含恶意 Origin、
  缺失 Header、错误 Header 以及 OPTIONS preflight 不获授权；拒绝路径的 lifecycle/action
  计数必须保持不变。安装器回归还必须覆盖全部 command-hook descriptor 和 OpenCode
  插件逐字节固定输出。

---

## 本地 Agent Loopback 跨用户授权边界(v6.15.0 加固)

- 固定 `X-Dev-Island-Hook: v1` 只承担浏览器非 simple-request 协议标记；每个 listener
  epoch 还必须用 `SecRandomCopyBytes` 生成新的 256-bit 随机值，并以
  `X-Dev-Island-Authorization: v1.<64 lowercase hex>` 常量时间校验全部
  `/hooks/<source>` POST。缺失、旧值、错误长度/前缀/大小写或不匹配值统一返回 `{}`，
  且不得解码 body、交付 lifecycle 或调用同步动作。
- 随机值只允许写入
  `~/Library/Application Support/island-app/local-hook-authorization.header`。文件必须通过
  descriptor-backed 原子替换边界生成，最终为当前用户所有、单硬链接、regular file、
  `0600` 且不超过 128 bytes；链接、错误 owner/type、超限、父目录可写或并发替换均失败
  关闭。随机源或文件边界失败时 listener 必须保持 `unavailable`，不得退回无授权监听。
- 托管启动器内的 curl 只能以 `-H @<private-header-file>` 运行时读取，不得把随机值写入
  Agent 配置、启动器行或 argv。OpenCode 插件只保存相同相对路径，每次事件通过 Bun Blob slice
  有界读取最多 129 bytes、严格解析单行 Header 后再发请求；文件缺失/异常时静默 fail-open
  到 Agent 原生体验，不得发送无凭据请求。
- 监听重启/自动重试会先轮换文件；旧 listener 仍由 epoch gate 禁止交付，旧凭据不能命中
  新 listener。旧 managed command/plugin 因缺少私有文件读取自动显示 update-required。
- 该凭据隔离同一台 Mac 上的其他 OS 用户，但不声称防御当前登录用户下的恶意进程：后者
  可读取 `0600` 文件，仍处于本地用户信任边界。凭据不得写日志、SQLite、诊断、插件源码、
  Agent 配置、通知或网络目的地。

---

## PR CI 脱敏诊断文件边界(v6.2.0 新增)

- PR/`main` CI 使用 11 个固定顺序且具稳定 ID 的门禁；品牌资产门禁必须进入诊断，失败时
  `firstFailure.id == "brand"`，不得被误报为只有后续步骤 `skipped` 的 `incomplete`。
- Checkout 固定 `persist-credentials: false`。诊断在 `RUNNER_TEMP` 下创建随机 `0700` 父目录，
  只把生成器新建的 `0700` bundle 路径交给 artifact step；bundle 恰有两个 `0600` 文件。
- security/test 原始日志只通过单次 `NOFOLLOW | NONBLOCK` descriptor 读取：必须为当前用户
  所有、单硬链接、group/other 不可写的 regular file；安全日志上限 2 MiB，测试日志上限
  16 MiB。读取以初始 descriptor size 做精确 `pread`，前后复验 device/inode/size/mtime/ctime，
  禁止再按 path `read`/`binread`。
- 缺失、空、symlink、hard link、权限不安全、超限或读取中变化的日志不得使 always-run
  诊断失败；schema v2 以低基数 `sourceStatus` 和 `available: false` 安全降级，仍生成脱敏包。
  原始日志、任意错误/断言正文、环境、Secret 与用户 App 数据不得进入 JSON、Markdown 或
  上传 artifact。
- 失败 artifact 仍只在 `failure()` 上传，Action 固定完整 commit SHA、缺包即失败、保留
  14 天；这份 artifact 是排障证据，不替代远端 required check 和 branch protection。

---

## 本地 Agent 双向 Hook 交付顺序(v6.3.0 加固)

- 同一同步 Hook payload 同时解码出 lifecycle event 与 `AgentActionRequest` 时，
  `LocalHookServer` 必须先 `await` lifecycle 交付与 TaskStore snapshot 提交，再把请求加入
  `pendingActionRequests`。不得恢复为未等待的 MainActor `Task`，否则旧 Waiting snapshot
  可能在用户 Allow/Deny 后晚到并覆盖已恢复的 Running 状态。
- 不产生动作请求的 passive lifecycle Hook 继续保持 fail-open：HTTP `{}` 响应不得等待
  MainActor 或 SQLite，避免启动器 2 秒 curl 预算因历史持久化抖动而耗尽；后台交付前仍需复验
  当前 listener epoch。只有同步决策 payload 才进入上面的严格等待顺序。
- action decoder 返回的 `source` 必须逐字等于当前 descriptor/endpoint source；若同一
  payload 也能解码 lifecycle event，两者的 session ID 必须相同。任一不一致只返回 `{}`，
  不得交付配对 lifecycle、调用决策闭包或把请求排进其他 Agent/会话。
- 用户决策仍只解析一次 continuation；超时、取消、休眠、shutdown、重复 ID、全局/单会话
  容量溢出和会话终止保持中立回退。只有同会话最后一个请求解决后才可乐观恢复 Running。
- 真实 loopback 回归必须覆盖：生命周期 handler 被刻意暂停时 action queue 仍为空；释放后
  Waiting task 先建立；Allow 返回精确 vendor JSON；队列清空且 session 最终为 Running。
  另需用被刻意暂停的 passive handler 证明 HTTP `{}` 不等待持久化，并证明错 source/session
  的 action 连配对 lifecycle 也不会交付。
  该自动化证明本地 HTTP/TaskStore/wire 闭环，不替代真实签名 Agent 与解锁 UI 的人工验收。

---

## 本地 Agent lifecycle 跨请求顺序与容量(v6.4.0 加固)

- passive Hook 不得再为每个 HTTP 请求创建无界 unstructured delivery task；同一 Agent
  source 只允许一个 drain 顺序调用 lifecycle handler，不同 source 使用独立 drain，避免
  一个慢连接器阻塞其他 Agent 的人工请求。
- 同 source、同 session 尚未开始处理的 passive 状态只保留最新事件，并维持该 session
  在跨会话队列中的首次位置。最终 Stop/SessionEnd/Running 等状态因此不会被更旧的排队
  snapshot 回写覆盖；正在处理的事件不被替换。
- 每个 source 最多排队 256 个 lifecycle/barrier 项，外加一个正在处理的事件。容量已满时
  新 passive 事件中立丢弃并使用低基数日志；action barrier 优先淘汰最早 passive 项，若
  队列全部为 action barrier 则本次动作立即返回 `{}`，不得继续占用内存或 continuation。
- actionable payload 的 barrier 必须排在该 source 所有更早 passive 事件之后；只有 paired
  lifecycle（若有）交付完成且 listener epoch 仍有效，才可调用决策闭包。决策返回后仍需
  再验 epoch，旧 listener 不得向 vendor 输出晚到决定。
- 确定性回归必须覆盖：真实 HTTP 的 SessionStart 被暂停时，后到 PermissionRequest 不得
  越过；同 session passive 合并且 handler 最大并发为 1；不同 source 可并行；两项容量下
  passive flood 被限制、最早 passive 让位给 action、全 action 队列中立失败且最终交付
  顺序稳定；listener epoch 失效后排队 lifecycle/action 均不得交付。

---

## 自动更新运行期状态与失败关闭(v6.5.0 加固)

- `AppUpdateConfiguration` 仍是构造 Sparkle 的前置完整信任门；keyless、缺字段、弱化字段、
  非精确 feed 或错误 key 的 App 不得创建 updater runtime，也不得写自动检查偏好。
- 生产 runtime 必须使用 `SPUStandardUpdaterController(startingUpdater: false)`，建立观察后
  显式调用 throwing `SPUUpdater.start()`。不得恢复为 `startingUpdater: true`，否则启动失败
  无法进入 Dev Island 状态机且可能出现延迟的开发者配置 alert。
- 产品状态固定为 `unavailable / starting / ready / checking / failed`，不得携带 raw Error、
  URL、路径、feed body 或下载详情。start 失败时清空 runtime、禁用 Check Now/自动检查开关，
  只显示固定重启建议；错误不写日志、诊断或持久化。
- runtime generation 必须拒绝失败实例已排队的 KVO 回调。`start()` 只执行一次；手动检查在
  调用 Sparkle 前原子切换为 checking 并关闭重复入口，只有 `canCheckForUpdates=true` 才回到
  ready。自动检查偏好只在 runtime 成功启动后才可读写，并以 runtime 返回值为准。
- 回归必须覆盖 keyless 零 runtime、成功启动幂等、手动检查去重、busy→ready、启动失败、
  失败后的晚到 callback、失败状态控件隔离与自动检查偏好同步；菜单/Settings 中英文只使用
  固定低基数状态文案。

---

## 自动更新发布私钥进程边界(v6.6.0 加固)

- tagged Release 不得直接调用 `generate_appcast`。唯一入口是仓库自有
  `run-sparkle-appcast-generator.sh`，且 Sparkle 私钥只能通过
  `--ed-key-file -` 的 stdin 交付；不得进入 argv、文件、日志或生成器环境。
- 包装器读取 GitHub 注入的 `SPARKLE_PRIVATE_ED_KEY` 后，必须先转入新的非导出 shell
  变量，再清除 Sparkle/Apple/P12/临时 Keychain 的全部已知凭据环境变量。不得让第三方
  Sparkle 进程继承未来误加到同一步骤的其他发布凭据。
- 生成器必须由 `env -i` 启动，只允许固定的 `/usr/bin:/bin` PATH 与 `C` locale；不得传递
  `HOME`、GitHub token、runner metadata、签名凭据或任意 workflow 环境。generator 必须是
  非符号链接的普通可执行文件，feed 必须是非符号链接目录，tag 必须通过有界 SemVer 形态校验。
- `env -i` 下的仓库自有 supervisor 必须保留为 generator 的直接父进程并等待其退出，不能
  `exec` 覆盖自身；这样 generator 通过 macOS 直接父进程检查时只能看到清洁 allowlist，不能读到
  最初由 GitHub 注入包装器的私钥环境。supervisor 只通过继承 stdin 转交 key，并转发终止信号。
- 确定性真实子进程夹具必须同时检查生成器自身和父进程环境、完整 argv 与捕获日志，证明
  私钥只按原字节出现在 stdin；缺 key、不安全 tag 与 symlink generator 必须在签名前失败关闭。

---

## 自动更新 Ed25519 密码学闭环（v6.69.0 加固）

- Release 凭证预检不得只接受 32-byte 公钥形态。必须让
  `SPARKLE_PRIVATE_ED_KEY` 经 pinned Sparkle `sign_update --ed-key-file -` 的 stdin-only 通道
  签固定 `VERSION` payload，再由配置的 `SPARKLE_PUBLIC_ED_KEY` 通过 CryptoKit
  `Curve25519.Signing.PublicKey` 验证；错配或不可用私钥必须在证书导入和产物构建前失败关闭。
- 完整资产验证不得信任 workflow 环境中的第二份公钥。必须从 versioned ZIP 的精确
  `Dev Island.app/Contents/Info.plist` 条目有界提取即将交付用户的 `SUPublicEDKey`，并要求其为
  canonical base64 32-byte Ed25519 公钥；缺失、畸形或换成另一把合法公钥均失败。
- `sparkle:edSignature` 必须验证 versioned ZIP 的完整字节；feed 尾部 `edSignature` 必须验证
  `length` 声明的精确 Appcast byte prefix。CryptoKit 输入只允许 owner-owned、单硬链接、不可
  group/other 写的普通文件，通过 `O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC` descriptor 有界读取并比较
  前后 identity/size/time metadata；不得把 Base64 可解码或 64-byte 长度当作密码学成功。
- 确定性 RFC 8032 fixture 必须证明真实公私钥正例，并拒绝 unrelated 64-byte archive/feed
  signature、已签 feed prefix 篡改、App 内公钥错配与 credential 公私钥错配。该闭环证明发布
  资产密码学一致性，仍不替代 Developer ID/公证、GitHub attestation 或旧版到新版安装验收。

---

## 自动更新 disposable old-to-new 真实闭环（v6.70.0 加固）

- PR CI 在依赖解析后、tag Release 在任何凭据加载前，必须离线编译 pinned Sparkle 2.9.6
  checkout 的真实 `sparkle-cli`；不得下载第二份源码、使用未固定 CLI 或读取生产 Sparkle key。
- 一次性 v1/v2 `Dev Island.app`、RFC 8032 测试 key、signed feed/ZIP 只允许进入随机 `0700`
  临时根。HTTP 仅绑定随机 `127.0.0.1:0`，文件名 allowlist、单文件 64 MiB、header 16 KiB；
  updater 使用私有进程 home、无代理环境、90 秒进程组 deadline，超时必须 TERM→KILL。
- 正向链必须真实完成 feed 下载、feed/ZIP Ed25519 验签、解压、App code-sign validity 与原路径
  bundle replacement，并以新 plist version、新 executable marker 和 strict code-sign 复验结果。
- 四条互斥负向链必须保持旧 App version/executable hash/signature 不变：feed 用另一 key、archive
  用另一 key、旧 App 内嵌另一 public key、以及 archive 本身正确签名但其中 App executable 在
  codesign 后被改写。前两类签名归属还必须由 pinned `sign_update --verify` 独立交叉验证。
- pinned Sparkle 源码必须先复制到 macOS 当前用户的随机 `0700` 临时根；只有 SHA-256 与
  `2.9.6 @ ac2def288cbff5cfc7df3ffef6abdf45b72bcb0a` 同时匹配，才允许移除无关远程 package
  引用，并把 cache root、helper launch-job 环境覆盖到一次性 runtime HOME。构建与运行必须使用
  两个不同的私有 HOME、`__CFPREFERENCES_AVOID_DAEMON=1` 和原生 ad-hoc helper 签名；不得读取
  或写入维护者真实 HOME/cache/preferences，也不得调用 `defaults write/delete`。失败清理只允许
  精确匹配当前随机临时根下的 `Autoupdate`/`Updater` 完整命令路径，禁止名称级进程终止。
- Sparkle 在旧 Ed25519 key 已认证 archive 时明确允许 Apple code-sign identity rotation；因此
  本门只证明代码签名有效性/破坏拒绝，不得声称 signer equality。生产完成仍要求同一受控
  Developer ID Team、clean tag、公证/Gatekeeper 与真实已安装旧 Release → 新 Release 验收。

---

## Settings 控件节奏与视觉证据(v6.7.0 精修)

- General、Notifications、Usage 与 Updates 中的原生 switch 必须使用同一全宽双列行：标题与
  副标题固定从左边线开始，switch 固定在卡片右边线；文案长度、语言或换行不得改变控件的
  水平位置。不得恢复为由原生 `Toggle` label 自身宽度决定整行尺寸的布局。
- 可见标题/副标题与 switch 的可访问名称必须保持单一语义：屏幕文字不得被 VoiceOver
  重复读取，switch 仍需提供本地化标题与副标题 hint。截图只能证明静态对齐，不能替代
  VoiceOver 顺序、键盘焦点或真实窗口交互验收。
- Production 更新页版本号只允许来自 App Bundle。DEBUG 离屏截图可以显式注入产品版本，
  避免把 Swift 测试宿主版本误呈现为 Dev Island 版本；该注入不得改变 runtime updater。
- 视觉门禁必须同时覆盖 English 的 General / Notifications / Usage / Updates 与简体中文
  六个 Settings 页面，并在接受前检查当前运行生成的 PNG，不得沿用旧截图作结论。

---

## 本地 CLI 版本探针调度稳定性(v6.8.0 加固)

- 版本准备度必须区分内容结论与执行结论：精确版本为 `verified`；可正常读取但版本漂移或
  输出格式无法解析为 `review-required`；未安装为 `unavailable`；spawn 失败、timeout、
  stdout 超限、非零退出或其他进程边界失败为 `check-failed`。瞬时系统负载不得再向用户
  宣称“版本需要兼容性复核”，所有非 `verified` 状态仍保持 fail-closed
- Production 的 Claude/Codex 版本探针继续保持单次 2 秒、stdout 4 KiB、stderr 丢弃、
  nonblocking drain、monotonic deadline 与进程组 TERM→KILL；不得通过放宽生产边界掩盖
  测试机调度压力。
- 快速退出回归验证的是 `waitpid` 与 stdout 完整读取，不得再把“每个新进程必须在 0.5 秒内
  获得调度”混入同一断言。该回归每个子进程使用 5 秒隔离预算，12 次总耗时仍须小于
  15 秒；挂起和忽略 TERM 的独立测试继续使用 50 ms timeout，保留硬终止证明。
- PR CI 在完整 `swift test` 之后必须使用同一已构建测试二进制重复该回归 20 轮，共启动
  240 个真实子进程。成功时只追加一个低基数 PASS；失败时只输出失败 case/断言，不追加
  第二个 XCTest aggregate count，确保脱敏诊断仍报告权威的 616 项全量总数。
- 稳定性 runner 必须使用私有随机临时目录并在退出时删除逐轮原始日志；不得上传原始
  子进程输出、环境或本机路径。任何一轮失败都必须让既有 `tests` gate 失败，后续命令
  不得把先前完整套件或稳定性失败重新变绿。
- Settings 的 `check-failed` 文案必须引导用户重新检查，英文与简体中文保持相同语义；
  CLI 只能输出 `action=check-<source>-version-again`，不得退回
  `action=review-<source>-version`。

---

## 本地准备度重试语义与视觉层级(v6.9.0 精修)

- `check-failed` 只表示本轮只读检查没有完成，不是用户配置错误，禁止计入
  `%lld setup action(s) remain`。当它是唯一未验证项时，Settings 必须显示独立的
  `Live check incomplete` / `实时检查未完成`，详情只陈述暂时无法验证具体 Agent，
  恢复动作由相邻 `Check again` / `再次检查` 按钮唯一表达，不重复堆叠 CTA 文案。
- retry 状态使用静态 cyan 九宫格 ring 与更弱边框，区别于 amber 设置注意状态和持续旋转的
  checking 状态；不得通过常驻动画制造仍在检查的假象。文字必须承担完整语义，颜色不能是
  唯一提示。
- 同一 snapshot 里若还存在 listener 离线、CLI 缺失、版本复核、Hook 更新/启用或 Codex
  trust 等已知设置阻塞，必须优先计数并显示这个具体动作；瞬时 check failure 不得遮蔽可立即
  修复的真实阻塞。对应 Hook 修改仍会使旧 snapshot 失效，下一次由用户显式重新检查。
- 英文与简体中文必须各有当前源码离屏截图，确认 720 × 520 Settings 视口内标题、详情、按钮、
  点阵和边框不裁切、不漂移。截图不能替代 VoiceOver 顺序、键盘焦点、真实 Reduce Motion 或
  交互验收。
- oversized-output 子进程回归与 fast-exit 回归一样，只证明有界 drain/终止而不考核测试机调度；
  使用 5 秒测试隔离预算和 5.5 秒总上限。Production 默认仍由独立回归锁定为 2 秒。

---

## tmux 后台子进程清理调度稳定性(v6.10.0 加固)

- Production tmux 每条查询/选择命令继续保持 2 秒 monotonic deadline，失败时仍激活宿主终端；
  不得为了让测试在繁忙机器上变绿而延长用户点击路径。该默认值必须有直接单元回归，不能只靠
  CI 文本搜索。
- 后台 descendant 清理回归验证的是：leader 正常退出后，共享 POSIX runner 仍对完整进程组
  发出 KILL，且后台 child 最终消失。它不考核临时 shell 是否在 2 秒内首次获得 CPU，因此使用
  5 秒测试隔离预算和最多 5 秒的 child 消失观察窗。
- tmux 无限输出回归同样只验证 4 KiB drain 上限与有界组终止，使用 5 秒测试预算和 5.5 秒总上限；
  忽略 TERM 的独立硬 deadline 回归继续使用 100 ms，不能被宽化。
- PR CI 在权威全量套件及 240 个 version-probe 子进程之后，必须复用同一测试二进制再执行 tmux
  descendant 清理 20 轮。逐轮日志只存在于随机私有临时目录并在退出时删除；成功只输出一个
  低基数 PASS，失败只输出 case/断言，不追加第二个 XCTest aggregate count。

---

## 解锁性能证据与显示会话判定(v6.11.0 加固)

- Performance sampler 不能只检查 `CGSSessionScreenIsLocked` 是否存在：macOS 在正常未锁定
  会话里可能省略该 key。省略时，只有同一 CoreGraphics current-session dictionary 同时证明
  `kCGSSessionOnConsoleKey=true` 与 `kCGSessionLoginDoneKey=true`，才允许判定为 unlocked；显式
  locked 永远优先，缺字典、非 console 或 login 未完成均为 unknown 并失败关闭。
- 显示会话分类器必须是可独立运行、自带确定性 fixture 的源码组件。locked、显式 unlocked、
  正常 omitted-key、login 未完成和非 console 五类边界均需由 CI 执行，不得只靠文本搜索。
- Sampler 每次运行只编译一次探针，并在 App 启动前、warmup 后、每个一秒 CPU/RSS 样本前和
  最终样本后复核。任一时点 locked/unknown 都必须以 exit 5 使 append-never 证据失败；不能让
  App Nap 或 compositor pause 产生虚假的低 CPU 结论。
- 成功摘要除既有 `screen_locked=false` 外，必须记录
  `screen_state_initial=unlocked` 与 `screen_state_final=unlocked`。显式 smoke override 只能用于
  harness 集成，locked/unknown 摘要不得作为产品或 Release 性能证据。
- 解锁性能验收必须保留隔离 Performance QA App 的哈希、四场景原始 CSV/App log/summary、
  至少一轮展开 20 会话长样本、Time Profiler trace 与真实界面截图。合成分析、锁屏 smoke 或
  单张截图都不能替代这组证据；视觉帧节奏、VoiceOver、Reduce Motion 与长时 30 分钟趋势是
  独立验收门，必须分别由后续证据关闭，不能从本条基线自动推定通过。

---

## 连续开合帧节奏与 Instruments 隔离(v6.12.0 加固)

- 性能夹具必须提供 `transition-running-20`：20 个 Running 会话在一秒稳定后，以 800 ms
  间隔交替展开/收起。每次边沿必须记录 iteration、目标状态与 monotonic uptime；marker 写入只能
  进入独立 utility queue，不能让 `xctrace --target-stdout` 的 deferred 保存反压 UI 主线程。
- 连续开合不能只用 CPU 或静态展开截图验收。必须保留 60 秒 Animation Hitches 原始 trace、
  TOC、App log，以及 hitches/render/update/GPU/frame-lifetime/potential-hang/hang-risk 导出；结论
  必须区分 App update、render、GPU 与 compositor-only 帧，不能把单一颜色或 `potential-hangs`
  行直接解释成产品根因。
- Marker cadence 是独立的主线程调度证据。若 trace narrative 在一段窗口内缺少本应按 uptime
  出现的主队列 marker，而 App log 仍保持有界间隔，该窗口必须登记为 trace/model data gap，
  不能伪装成已定位的业务调用栈；同样也不能因此忽略真实 render/update 长帧。
- Xcode 26 `Power Profiler` 不支持 macOS 目标。macOS 能耗基线必须显式记录该限制，并使用同口径
  Activity Monitor trace 对比 idle 与 expanded-running-20 的 CPU time、稳定期 CPU、physical
  footprint、idle wakeups、App Nap、preventing-sleep 与磁盘写入；这些数据不能改称电池续航结论。
- Leaks/Allocations 只能附加到主 App 带 `com.apple.security.get-task-allow=true` 的隔离
  Performance QA 签名。依赖闭包必须先无调试 entitlement 深签，再只重签外层 App；该 entitlement
  不得进入 Sparkle helper/XPC 或普通生产构建，构建脚本与生产/夹具交叉门禁必须扫描全部 Mach-O。
  泄漏报告必须分别统计 Apple 系统框架责任帧与 Dev Island 责任帧，不得用“总字节很小”宣称
  绝对零泄漏。
- `Package.resolved` 是 App 源码身份的一部分。PR/Release checkout 必须先证明它已被 Git
  跟踪且为普通非链接文件，再允许一致性 resolve；完整测试和两个架构的 App build 均必须使用
  `--only-use-versions-from-resolved-file`，禁止 SwiftPM 在测试或产物边界自动修复锁文件。
  `build-app.sh` 另限制锁文件为 1 byte–1 MiB，并在双架构编译后复核 SHA-256 未漂移；缺失、
  符号链接、空/超限、过期解析或构建中变化全部 fail closed。Performance QA、production app
  与普通开发测试继续使用物理隔离的 SwiftPM scratch。所有测量输出 append-never，并绑定最终
  已签名 executable SHA-256；带空格的 T7 路径是受支持路径，调用分析器时必须完整引用。
- `VERSION` 同时进入 `CFBundleShortVersionString`、`CFBundleVersion`、Cask、归档名、Appcast、
  SBOM 与下载者验证器，因此必须经过唯一共享验证器。文件必须是当前用户拥有的普通非链接、
  单硬链接、不可 group/other 写、1–64 bytes，内容只能是一行带单个结尾换行的 canonical
  `major.minor.patch`；major 最多 4 位，minor/patch 最多 2 位，除零外禁止前导零。缺失不得
  回退旧版本，`v` 前缀、预发布 suffix、多行、空白与 sed/path 字符全部在编译和凭据加载前
  失败。当前 Release 只支持 Apple bundle 两字段共用的数字正式版本；未来 prerelease 必须先
  单独冻结 marketing/build version 与 Sparkle 比较策略，不能把 `-beta` 直接塞入 Info.plist。

## Debug QA 构建与解锁交互证据边界（v6.29.0 加固）

- `build-app.sh` 只接受精确 `CONFIG=debug|release`。普通 Release App、DEBUG-only Sandbox 与
  Performance QA 必须分别使用固定 flavor `app-production`、`app-debug`、
  `app-performance-qa`；默认位于仓库 `.build`，显式外置根必须通过 v6.49.0 scratch 边界。
  三者不得共享 bundle build graph，也不得回退到无 flavor 的普通 `.build`。
  该边界同时避免长生命周期 production → DEBUG 切换进入 SwiftPM 无编译子进程的内部等待。
- Debug Sandbox 只能在 `#if DEBUG` 中存在，但审批、问答和 Plan Review 必须继续经过生产
  `TaskStore.pendingActionRequests`、`AgentActionRequest` 与响应路径，禁止为截图另造旁路 UI。
  真实交互 QA 启动 Debug App 时必须使用 T7 上独立的 `CFFIXED_USER_HOME`，且不得更新真实
  Claude/Codex managed Hook、读取生产历史或把 Debug App 当作可分发构建。
- 解锁验收必须保留真实 AX 状态与合成安全截图，并明确记录交互结果：Codex `⌘↩` Allow Once
  后 waiting → running；Claude 第一题单选、第二题多选、Back 草稿保持、再次前进和 `⌘↩`
  最终提交后 waiting → running。该证据证明窗口与键盘路径，不替代真实 CLI Hook 或 VoiceOver。
- Support 诊断的真实 Save Panel 验收必须覆盖 Escape 取消、同名覆盖确认后取消、成功写入、
  只读目录失败与零残留；成功文件保持 owner-only `0600`、单硬链接、仅聚合内容。Settings
  打开时运行实例必须为 regular activation policy，关闭后恢复 accessory，以证明 Dock 租约闭环。

## 三种 App 构建风味的可执行产物边界（v6.39.0）

- Production、Performance QA 与 Debug 不只隔离 SwiftPM scratch；`build-app.sh` 必须在双架构
  lipo 完成后直接检查最终 `IslandApp` 可执行文件。Production 不得包含任何 Performance 或
  DEBUG-only 标记；Performance QA 必须包含全部三个 Performance 标记且不得包含 DEBUG-only
  标记；Debug 必须包含全部三个 DEBUG-only 标记且不得包含 Performance 标记。
- Performance 固定标记为 `DEV_ISLAND_PERFORMANCE_READY uptime=`、
  `DEV_ISLAND_PERFORMANCE_SCENARIO` 和 `DEV_ISLAND_PERFORMANCE_TRANSITION iteration=`；
  DEBUG-only 固定标记为 `DEV_ISLAND_FORCE_INCREASED_CONTRAST`、`Seed 3 (preview set)` 和
  `Sandbox-injected waiting prompt`。新增 fixture 或 Sandbox 入口必须先更新同一共享矩阵，不能
  依赖 `CONFIG`、Bundle ID、scratch 名称或调用者声明推断真实产物内容。
- `scripts/ci/verify-performance-fixture-isolation.sh` 是唯一共享验证器：单 App 模式验证三种
  flavor，双 App 模式额外绑定 production / Performance QA Bundle ID 与
  `DevIslandPerformanceFixture` plist 标记；`--self-test` 必须覆盖每个标记泄漏或缺失的 21 个
  负向用例。安全静态门禁还必须证明每条 App 构建路径都会调用该验证器。
- 该维护者检查只在本地或 CI 对刚构建的最终可执行文件运行 `/usr/bin/strings`，只查询上述
  固定低基数字面量。原始 strings、源码内容或匹配上下文不得写入日志或证据；它不读取已安装
  App、任务、会话、路径、Keychain、Agent 配置或任何用户数据，也不访问网络。
- 三种本地 QA App 即使全部通过 marker、Universal、依赖闭包与签名检查，也仍分别是
  ad-hoc 验证包；不得把 Performance QA 或 Debug 分发，不得据此宣称 Developer ID、公证、
  Gatekeeper、真实 Agent、VoiceOver 或系统开关验收已经完成。

## 离线法律文件与签名 App 字节绑定（v6.40.0）

- 仓库根目录 `PRIVACY.md` 与 `TERMS.md` 是当前 App 行为对应的唯一工程审阅原文。每份文件
  必须是当前用户拥有、单硬链接、group/other 不可写、1–512 KiB 的普通 UTF-8 文件；中英文
  只能由一个精确分隔符连接，一级标题必须匹配文件类型，双方 `Last updated` / `最后更新`
  日期必须相同，并保留双语 draft/草案披露与两个已审阅联系地址。
- `scripts/release/verify-legal-documents.rb` 必须通过 no-follow descriptor 读取并复验 file
  identity/size/mode/owner/nlink/mtime/ctime。自测覆盖 source symlink、hard link、可写 mode、
  超限、无效 UTF-8、缺失中文、双语日期漂移、重复分隔符、Bundle 字节漂移与额外文件共
  10 个负向用例；错误只报告低基数边界，不回显法律正文。
- `build-app.sh` 在依赖解析前先验证原文，在签名前把两份文件原样安装到
  `Contents/Resources/Legal/`，再要求该目录精确只有 `PRIVACY.md` 与 `TERMS.md` 且逐字节等于
  根目录来源。不得把可能落后于当前数据流的在线页面、构建机绝对路径或重新手写的摘要冒充
  随 App 交付的法律副本。
- Settings 的 **Privacy & Support** 必须在诊断/历史动作之前提供两份离线入口。展示层只从
  `Bundle.main/Legal` 读取，重做 512 KiB/普通文件/非链接/UTF-8/双语结构/标题/日期检查；解析
  失败只显示固定重装提示，不展示路径或原始错误。Markdown 出站链接只允许两个已审阅
  `mailto:` 地址与无 userinfo/port 的 `https://devisland.app`，相对路径、`file:` 与其他 origin
  仅保留可读文字，不得离开 App。
- 当前文档仍明确标注 owner/legal review draft。把它们离线打包证明“当前二进制里能读到哪份
  原文”，不代表律师审阅、网站发布、购买时同意、Seller/Merchant of Record、价格、退款或
  商业政策已经获批；未来 consent、checkout 与 activation UI 必须复用同一版本化入口后才能发布。

## Welcome 最终决策页出口收敛（v6.41.0）

- Welcome 第 1、2 页保留低权重 `Skip tour`，让已理解产品的用户快速退出；第 3 页已经进入
  通知偏好与 **Start Dev Island** 决策，不得再并列提供语义重复的 `Skip tour`。
- 最终页只保留标准窗口关闭、`Back` 与唯一主动作 **Start Dev Island**。关闭继续代表不请求
  通知授权，主动作继续由窗口 owner 在退出动画后请求授权；本轮不改变偏好写入或权限时序。
- `OnboardingNavigationPolicy` 必须对页码与总页数 fail closed，只有合法且非最终页返回
  `showsSkipAction=true`。负页码、单页流程和最终页均不得产生隐藏但仍可被点击/朗读的 Skip。
- Welcome 的 280 ms 无回弹方向过渡保持不变：向前从右侧进入、向后从左侧进入；Reduce Motion
  继续只使用 opacity。本轮静态截图与纯策略测试不冒充真实点击、焦点、VoiceOver 或帧节奏验收。

## App 内法律资源 descriptor 原子读取边界（v6.42.0）

- `Bundle` 只负责解析固定 `Legal/PRIVACY.md` 与 `Legal/TERMS.md` 路径；展示层不得再使用
  `URL.resourceValues` 后另行 `Data(contentsOf:)` 的 check-then-read 路径。每次打开必须通过一次
  `O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK` 获得唯一 descriptor，并只从该
  descriptor 有界读取。
- 首次 `fstat` 必须固定普通文件、单硬链接、1–512 KiB、group/other 不可写且无 set-ID bit。
  读取超过上限的第一个字节即失败；不得依赖预先声明的文件大小分配或映射无界内容。
- 读取结束后必须同时复验 descriptor 和原路径的 `dev/inode/mode/nlink/size/mtime/ctime`，并要求
  实际字节数等于首次固定的大小。任何修改、换 inode、换链接、路径消失或 metadata 漂移都只
  返回既有固定“重新安装已签名版本”提示，不得向界面或日志泄漏路径、errno 或文档片段。
- 定向回归必须覆盖正常单链接文件、symlink、hardlink、group/other 可写 mode、1–512 KiB
  上下界与打开后原子替换；静态安全门禁同时禁止法律展示层重新出现 `Data(contentsOf:)` 或
  `resourceValues(forKeys:)`。这些测试证明本地读取边界，不替代 Developer ID、公证或律师审批。

## PR CI hermetic App 真实启动与正常退出（v6.43.0）

- PR CI 不能再以“Universal 构建 + 静态 Bundle 扫描”代替 App 实际可启动。隔离 Performance QA
  构建完成后必须从最终 `.app` 内的真实 `IslandApp` 可执行文件启动 `idle` 场景，等待首个
  `DEV_ISLAND_PERFORMANCE_READY`，随后连续取得 8 个一秒存活样本；readiness 缺失、提前退出或
  任一样本无法读取都必须让同一 `performance-build` gate 失败。
- 启动必须使用本次私有临时目录作为 `CFFIXED_USER_HOME`。Performance QA 的编译期分支继续
  禁止 SQLite、Keychain、本地 Hook、Manus、通知、Welcome 与更新网络，因此门禁不得读取或
  修改当前用户/runner 的真实 App 偏好、Agent 配置或凭据，也不得读取 `DiagnosticReports`。
- 采样结束不能再由 trap 的 SIGTERM 冒充正常退出。Sampler 必须以精确 PID 构造
  `NSRunningApplication` 并调用 AppKit `terminate()`，最多等待 5 秒，随后要求 child 的真实
  exit status 为 `0`；Bundle ID 广播、杀死同名进程、非零退出或超时都失败关闭。失败路径的
  trap 只负责回收本次 PID，不能把强制清理记为通过。
- Summary 必须绑定原始 launch PID、Bundle ID/版本、可执行 SHA-256、机器/系统、显示会话、
  `isolated_user_home=true`、`normal_termination=true`、`app_exit_status=0` 与 8 项 sample count。
  锁屏/unknown 仅可在 CI smoke 显式 override 下检查进程存活，summary 仍保留真实屏幕状态，
  且不得用于 CPU、内存、帧节奏、能耗、首帧或 Release 性能宣称。
- 所有可能位于外置盘的脚本、App 与证据路径必须作为一个 shell 参数安全传递；尤其分析器必须
  通过 `"$QA_ANALYZER"` 调用，不能把 `/Volumes/T7 Shield/...` 拆成多个 token。静态性能门禁
  必须固定该引用形式；T7 含空格路径下的一次真实 smoke 是本契约的回归证据。
- 这条门禁证明 hermetic 构建的依赖加载、AppKit/SwiftUI 初始面、状态栏、readiness 与正常退出
  路径；它不执行 production TaskStore bootstrap，不替代签名/公证后最终 App、真实 Keychain、
  Agent 链路、解锁视觉、VoiceOver、通知、声音或跨机器性能验收。

---

## Performance 证据文件 descriptor 所有权（v6.44.0）

- CSV、App log 与 summary 必须在 App 启动前作为一个 append-never 集合声明。三条路径必须
  无换行/回车、彼此不同并位于同一当前用户拥有、不可 group/other 写且非 symlink 的最终目录；
  普通预存在文件、目录或 symlink 在创建任何前序文件前拒绝。
- Sampler 固定 `umask 077`，并在单个 Bash `exec` 中对三条 final component 启用
  `noclobber` 后分别打开 descriptor 7/8/9。该 O_EXCL 语义是并发安全边界：两个同时运行的
  claimant 只能有一个取得完整集合，loser 不得截断 winner 或用户既有字节。成功文件必须始终
  为当前用户、普通单硬链接、`0600`。
- 每个 descriptor 打开后立即从 `fstat` 固定 `device:inode` token；路径与仍打开 descriptor
  在 readiness 读取、采样结束、分析前后和 summary 写入后都必须回绑同一 token。路径被 rename、
  替换、改成链接、换 owner/mode/nlink 或超限时，即使 writer 仍持有旧 inode 也必须失败关闭。
- App 的 stdout/stderr 只能写已固定 App-log descriptor；CSV header/行和 summary 只能写各自
  固定 descriptor，不得恢复 `>"$QA_*"` 或 `>>"$QA_*"` 路径重开。CSV 最大 32 MiB、App log
  最大 1 MiB、summary 最大 128 KiB；warmup 与采样时长各自最多 86,400 秒。
- 分析器不能对公共 CSV 路径做多次不相关读取。Sampler 必须以
  `RDONLY|NOFOLLOW|NONBLOCK` 打开第二个 reader，将其 `dev/inode` 与 writer token 绑定，再用
  单次有界 `pread` 生成私有 `0700` sampler 目录内的精确快照；读取前后 descriptor/path 的
  owner/mode/nlink/size/mtime/ctime 必须稳定，只有该快照进入统计分析。
- 自测必须真实覆盖含空格私有目录、任一预存在目标、symlink、两个并发 claimant 只有一个
  winner、reserve 后路径替换连同分析快照拒绝，以及 readiness App log 被 FIFO 替换时的
  nonblocking 拒绝。该文件边界证明证据不会被普通竞态或链接重定向，不证明 App 性能、远端
  CI 已执行或恶意同用户在脚本退出后无法删除用户自己的文件。

---

## Performance readiness App-log 原子读取（v6.45.0）

- Readiness 轮询不得再通过 `awk "$QA_APP_LOG"`、`cat`、`sed`、`head` 或 `tail` 反复打开公共
  App-log 路径。每轮只能以 `RDONLY|NOFOLLOW|NONBLOCK` 打开 reader，将 device/inode 与仍打开的
  App-log writer descriptor 8 绑定，并在 1 MiB 上限内单次 `pread` 到私有 `0700` sampler 目录。
- Reader 必须在读取前后复验 owner/mode/nlink/size/mtime/ctime，并把公共路径重新绑定到同一
  metadata。公共路径被替换为 FIFO、symlink、目录、超限普通文件或另一 inode 时必须立即失败，
  不得先进入阻塞读取或把攻击者字节交给 readiness parser。
- Readiness parser 只读取上述私有快照。允许 marker 尚未出现；一旦出现必须恰好一条
  `DEV_ISLAND_PERFORMANCE_READY uptime=<bounded decimal>`，重复、空值、非十进制或附加内容全部
  失败关闭。marker uptime 必须不早于 launch uptime，且差值不得超过 5.5 秒；负数、非有限值、
  反向时间与超窗值不得写入 summary。
- 静态性能门禁必须拒绝恢复任何针对公共 App-log 路径的文本解析，并固定私有快照、严格 marker
  parser 与 launch-window 计算。确定性 fixture 同时覆盖有效 marker、malformed、duplicate、
  反向/超窗时间和 FIFO 替换；真实锁屏 smoke 仍只证明 harness 整合，不构成性能或视觉结论。

---

## Performance 输入 App 私有快照与执行身份（v6.46.0）

- Sampler 不得在校验公开 Performance QA App 后再从该可替换路径启动。所选 App 只作为输入：
  其主 executable 与 `Info.plist` 必须通过 descriptor-backed
  `RDONLY|NOFOLLOW|NONBLOCK` 有界读取，要求当前用户 owner、单硬链接、不可 group/other 写，
  executable 为 1–256 MiB 且可执行，plist 为 1 Byte–1 MiB；每个 SHA-256 读取前后都必须复验
  dev/inode/mode/nlink/size/mtime/ctime 以及公共路径回绑。
- 复制前必须通过所选 App 的 strict deep 签名；随后只能用 `ditto` 将 Bundle 冻结到随机私有
  `0700` sampler root。复制后必须再次取得所选 executable/plist 的稳定哈希，要求复制前后源
  哈希不变并与私有副本逐字节哈希相等；所选 App 和私有副本还须各自通过 strict deep 签名。
- 真正进入 Bundle metadata 读取、6-Mach-O 依赖闭包、Performance marker 验证与进程 launch 的
  只能是私有 App。`QA_SELECTED_BINARY` 公共路径禁止出现在 launch command；私有 executable/plist
  必须在启动前和 App 正常退出后重新绑定初始哈希与安全 metadata，防止 sampler 自己的临时输入
  在采样期间漂移。
- 所选公开 App 也必须在启动前与正常退出后重新绑定复制时固定的 executable/plist 哈希并再次
  通过 strict deep 签名。它在运行中被替换、修改或失去签名时，本次采样即使私有副本正常退出也
  必须失败关闭，summary 保持空；不能让 summary 描述一个已不再对应本轮选择输入的 Bundle。
- 成功 summary 同时记录私有 `executable_sha256`、来源 `selected_executable_sha256` 与
  `isolated_app_snapshot=true`；两个哈希必须为相同的 64 位小写十六进制。PR CI 的 8 样本 smoke
  必须执行这些运行时断言。7 类确定性 fixture 覆盖普通输入字节变化以及 symlink/FIFO 拒绝；
  单独的真实替换攻击必须证明来源 `Info.plist` 被原子替换后 exit 3 且不发布 summary。
- 该边界证明被启动的 Performance QA executable/plist 与被审计、被摘要绑定的私有副本一致，
  不把公开 QA 路径变成不可变存储，也不证明锁屏 CPU/RSS、首帧、动效、VoiceOver、Developer ID、
  公证或生产 App 的真实体验。

---

## PR CI Performance summary 进程内交付（v6.47.0）

- Sampler 成功时的 stdout 必须只包含同一份已写入 descriptor 9 并完成最终 metadata 回绑的
  `QA_SUMMARY_CONTENT`；被测 App 的 stdout/stderr 固定进入 descriptor 8，且 App launch 时关闭
  descriptor 7/9，不能向 workflow 的 stdout 或 summary writer 注入字节。Summary 继续受
  128 KiB 上限约束。
- PR CI 必须在启用 `set -euo pipefail` 的同一个 Bash `run` step 中，以带引号 command
  substitution 将 sampler stdout 一次性捕获到 `performance_summary`。Sampler 非零退出必须使
  assignment 和 step 直接失败；不能用 `|| true`、管道尾命令或后置文件读取抹掉 producer 状态。
- `isolated_user_home`、`isolated_app_snapshot`、正常退出、status 0、8 samples 以及来源/私有
  executable SHA-256 相等断言只能读取该 shell 变量。Sampler 退出后，workflow 禁止再对
  `${RUNNER_TEMP}/dev-island-launch-smoke.summary.txt` 使用 `grep`、`sed`、`awk`、`cat`、`head`
  或 `tail`；公开路径即使被残留 QA descendant 替换，也不能改变已捕获的 acceptance input。
- 公开 CSV/App log/summary 仍只用于 runner-temporary 调试并且不进入失败诊断 artifact；进程内
  summary 变量随 step 结束消失，不写 GitHub output、environment、cache 或 artifact。它只包含
  已有低基数 fixture/机器/聚合指标，不新增用户数据流。
- 静态性能门禁必须固定 command substitution 与 here-string 消费方式，拒绝 public-summary
  post-exit reopen；确定性 fixture 同时放置失败内容的可替换 public summary，再证明所有成功
  断言和哈希只来自不可受其替换影响的 producer output。该边界不证明远端 GitHub workflow
  已执行，也不解决当前 `main` 未强制 CI/review 的仓库设置阻塞项。

---

## 本地 listener 无副作用 transport 夹具（v6.48.0）

- `local-hermetic-listener-check` 只使用随机 loopback 端口、进程内 256-bit 随机授权和空 Agent
  descriptor 集合；不得创建生产 Header 文件，也不得暴露任何 `/hooks/<source>` route。
- 成功必须同时证明 listener 启动、外部 challenge-response 和 stop 后路由不可达。底层
  Hummingbird 日志保持关闭；CLI 固定五行低基数 stdout、零 stderr。权威入口连续运行十轮，
  但该夹具不替代正在运行的 App、managed Hook、Codex `/hooks` 信任或真实会话验收。

---

## App SwiftPM 外置 scratch 边界（v6.49.0）

- `DEV_ISLAND_SWIFT_SCRATCH_ROOT` 只改变 App 的 SwiftPM build graph 根；最终子目录仍由构建
  脚本固定为 `app-production`、`app-debug` 或 `app-performance-qa`。未设置时继续使用仓库
  `.build/<flavor>`，CI/tag 行为不变。
- 最终 scratch 在任何 `swift build` 前必须经过 `app-build-output-boundary.rb prepare-scratch`。
  已有目录必须为当前用户拥有、非链接、不可 group/other 写的真实目录；新目录只能在一个已存在
  且同样安全的直接父目录下以 `0700` 创建。仓库内只允许 `.build/<flavor-or-child>`，并拒绝
  仓库根/祖先、`.build` 根、`.git`、源码目录、文件系统根、symlink、不安全权限和缺失多级父目录。
- 这条边界允许维护者把完整 SwiftPM checkout/artifact/build database 放到 T7，避开 File
  Provider 把仓库内旧 `.build` 文件变为 `dataless` 后普通读取永久等待的问题。不得删除或复用
  已知 dataless graph；Production、Debug 与 Performance QA 仍须使用三个固定 flavor 物理隔离。
- 外置 scratch 只包含公开依赖 checkout、构建中间产物与编译缓存，不读取或复制 Agent Hook、
  Codex trust、Keychain、SQLite 或任务内容；它不是发布产物，保留/删除由维护者控制。

---

## Production App hermetic 真实启动门禁（v6.50.0）

- 编译期 hermetic Performance QA App 不能代替真正的 Production Bundle。`production-launch-smoke`
  只接受精确 `app.devisland.Island`、无 Performance plist marker 且通过 build-flavor、依赖闭包与
  strict deep 签名检查的 App；所选 executable/plist 先经 descriptor 稳定哈希，再把整个 Bundle
  冻结到随机私有 `0700` sampler root，只有该副本可以启动。
- Production 隔离模式必须同时收到且只收到一次
  `--dev-island-hermetic-launch-smoke-v1`，并从环境精确收到
  `DEV_ISLAND_HERMETIC_LAUNCH_SMOKE=v1`。缺失任一半、重复参数、lookalike 或其他环境值都按普通
  Production 启动处理；该模式不授予能力，只让 `TaskStore.shared` 选择
  `TaskStore(bootstrap: false)`，并跳过 LaunchHealth、TaskNotifier、Sparkle 与 Welcome。普通
  Finder、LaunchServices 与用户命令行启动行为不得改变。
- 真实 Production 路径仍必须构造可见岛、`StatusItemController` 和 shipping SwiftUI/AppKit
  surface。两者布局完成后才可从非主线程输出一次
  `DEV_ISLAND_PRODUCTION_READY uptime=<monotonic>`；readiness 缺失、重复、格式错误、反向/超窗、
  提前退出或状态栏未构造都失败关闭。
- Sampler 使用私有 `CFFIXED_USER_HOME`，固定零 warmup、8 个一秒存活样本且禁止 CPU/RSS
  threshold。readiness 后及每个样本都必须证明精确 PID 没有网络 socket，隔离 HOME 内没有
  `tasks.sqlite` 或 `local-hook-authorization.header`；正常退出后再次检查无产品状态。采样结束
  必须用精确 PID 的 `NSRunningApplication.terminate()`，在 5 秒内得到真实 status `0`。
- 成功 summary 必须明确包含 `scenario=production-launch-smoke`、
  `launch_profile=production-hermetic`、`production_services_isolated=true`、
  `isolated_user_home=true`、`isolated_app_snapshot=true`、8 项 sample count、正常退出以及相等的
  selected/private executable SHA-256。锁屏 override 只证明 loader、UI 构造、8 秒存活与退出，
  这些 CPU/RSS 样本禁止用于性能、丝滑度、首帧、能耗或 Release 宣传。
- PR CI 的 `app-build` 必须在 Universal Production 构建后执行该 smoke；tag Release 必须在 App
  公证、staple、Gatekeeper 校验之后、DMG 打包之前对同一 notarized App 再执行一次。workflow 的
  acceptance 仍只读取 sampler 的有界 stdout shell 变量，不得在 producer 退出后重开 public
  summary。该门禁不读取真实 Keychain、SQLite、Hook/Agent 配置、任务、通知历史或 crash report，
  也不替代真实 Agent、真实用户数据迁移、Developer ID 分发、解锁视觉、VoiceOver 或跨机器验收。

---

## Settings Agent Hook 配置 I/O 主线程隔离（v6.51.0）

- **Agent Connections** 打开时的单 Agent `isInstalled` / managed-entry 扫描、全部 Agent 的
  `hasManagedHooks` 汇总，以及用户触发的 Enable / Update / Disable 都可能读取和解析最大 4 MiB
  JSON/TOML 或 256 KiB 插件，并在写入路径执行 file/directory `fsync`；这些动作不得直接运行在
  SwiftUI MainActor。Settings 必须统一通过 `LocalAgentConfigurationExecutor` 进入 detached worker，
  主线程只接收 `.absent` / `.current` / `.updateRequired`、成功布尔值与既有固定错误文案。
- 初次状态固定为 `.checking`，读取完成前只显示有界 ProgressView，不得短暂呈现可能错误的 Enable
  或 Disable。后台刷新使用 latest-operation-wins token：新 refresh 可取代旧 refresh，晚到旧结果
  不得覆盖界面；mutation 独占同一行，执行期间第二次 refresh/mutation 必须被拒绝。
- Enable / Update / Disable 返回后必须重新从 descriptor-backed 配置边界读取实际状态；只有写入
  未抛错且实际状态等于动作期望值才显示成功。外部进程在写后立即修改配置时必须保留实际状态并
  显示固定失败文案，不能凭用户点击目标伪造 Connected。
- mutation/refresh 开始必须使旧 Codex activation probe token 失效；晚到的 Hook trust 结果不能覆盖
  新配置状态。视图离开时只让 UI token 失效，不强制取消已经进入原子写边界的操作；重新打开后
  必须从磁盘重新检查。
- `LocalAgentHookMaintenance.removeAllManagedHooks()` 继续使用既有 prepare-first/rollback 事务并在
  detached worker 执行；完成后的全局 managed-Hook 汇总同样不得回到主线程扫描。中英文忙碌态、
  ProgressView 无障碍标签、状态机竞态和 MainActor→非主线程真实断言必须由本地化与 XCTest 固定。
  该边界改善 Settings 响应性，不代表真实 Claude/Codex Hook 已获用户更新或信任。

---

## Settings Agent 配置全局操作所有权（v6.57.0）

- `SettingsView` 必须在 pane switch 之上持有唯一 `LocalAgentConnectionsOperationState`。单 Agent
  Enable / Update / Disable 与 **Disconnect All…** 是同一个配置表面的互斥 mutation；不得由每个
  row 或当前 Agent pane 各自维护忙碌状态。切到 General、Support 等页面再返回时，在途操作仍须
  保持可见和不可竞争，不能因为子视图重建而恢复可点击按钮。
- mutation 开始后，全部 Agent 配置动作、Codex trust **Check again**、readiness **Check this Mac**
  和全局维护动作都必须拒绝竞争执行。完成必须同时匹配 operation ID 与 mutation kind；晚到、
  错类型或旧视图结果不得释放另一项操作的所有权。
- 每次合法完成增加一次 `completionGeneration`，让当前或重新创建的 Agent pane 统一重扫单行状态、
  managed-Hook 汇总并废弃旧 readiness。UI 不得依赖已销毁 row 的本地 completion 才恢复真实状态。
- **Disconnect All…** 的跨文件 prepare/write/rollback 仍由既有安全事务负责，但 View 不得直接创建
  detached 维护任务；它必须通过共享 `LocalAgentConfigurationExecutor`。worker 只返回
  no-changes、断开数量或 failed，不能把配置路径、原始错误或用户拥有的 Hook 内容带回主线程。
- 新 mutation 清除旧维护提示；提示和 ProgressView 使用固定中英文低基数文案。该状态机契约可以
  证明无并发产品写入和无晚到解锁，不能替代解锁后的切页手感、真实大配置耗时、VoiceOver 或
  Animation Hitches 验收。

---

## Manus 签名窗口重放与终态单调性（v6.58.0）

- Webhook 必须先完成 RSA、完整注册 URL、原始正文与 300 秒时间窗验签，再解析并登记
  `event_id`。replay retention 使用本次认证时间戳的精确 `signedAt + maximumClockSkew`，不能按
  首次到达时间猜测，也不能只保留首次签名；同 ID 携带较新有效签名时必须把 expiry 向后延长。
- 最多保留 1,024 个仍在有效签名窗口内的 ID。容量已满时，新 ID 必须以 HTTP 503 拒绝，让
  provider 稍后重试；不得通过 FIFO/LRU 驱逐仍有效 ID。已保留 ID 的重复投递继续返回 200 且
  不进入 `StateReconciler`，避免 provider 因非 2xx 反复放大重复请求。
- 清理只允许移除 `expiry < acceptedAt` 的条目；签名恰在 300 秒边界仍有效，因此相同边界上的
  replay ID 也必须继续保留。该窗口只在 WebhookServer actor 内存中存在，不写日志、SQLite、
  UserDefaults 或诊断。
- 即使攻击者捕获多个不同 event ID，`StateReconciler` 也必须把 Manus Completed/Failed 作为
  单调终态：任何后来的 `task_stopped(ask/finish)` 都不再改写它。Running/Waiting 仍可正常前进到
  Waiting/Completed，漏掉 create 时也继续允许恢复一个新的 Manus task。
- 单元回归必须固定：重复拒绝、较新签名延长、容量饱和失败关闭、终态不回退和
  Waiting→Completed。Security 静态门禁还必须拒绝 FIFO 驱逐，并固定 503 delivery 行为。
  当前 Release 的 Manus realtime gate 仍为关闭；该代码/测试契约不等于真实账号已验收或可商用。

---

## Manus replay 真实 HTTP transport 回归（v6.59.0）

- `WebhookServer` 的 Production 公开构造必须始终使用固定 1,024 项 replay window。只有
  IslandCore module-internal 的测试构造可以注入更小正整数 capacity；IslandCore/CLI 的任何生产
  call site 都不得传入或覆盖该值，避免测试 seam 变成运行时弱化入口。
- transport 回归必须启动真实 Hummingbird loopback listener，为不同官方 v2 JSON body 生成真实
  RSA-2048 PKCS#1 v1.5 + SHA-256 签名，并经 `/webhook` HTTP route 发送；不得直接调用 router
  closure、伪造认证结果或只测试 `WebhookReplayWindow.register`。
- 同一个已签名事件首次请求必须返回 200 且恰好 delivery 一次；第二次必须仍返回 200，但 delivery
  计数不变。填满两个 live ID 后，第三个不同 ID 必须从真实 route 返回 503 且不 delivery。
- 饱和响应后再次发送最早 ID 必须继续返回幂等 200 且不 delivery，直接证明 HTTP 层没有为了给
  第三个事件腾位置而驱逐 live ID。每个测试使用随机空闲端口、ephemeral/no-proxy URLSession，
  完成与异常路径都停止 server，不依赖公网 Manus、Cloudflare、用户 Key 或真实任务。
- Security gate 必须固定测试名、Production capacity 构造和无生产覆盖 call site。该回归证明
  本机签名 transport 行为，不等于真实 Manus 注册、provider retry 策略、Cloudflare 转发或公网
  realtime 已验收；Release gate 继续保持关闭。

---

## Manus Webhook trust generation 与 cleanup transaction（v6.85.0）

- Webhook trust identity 固定为 **exact external URL + canonical RSA public-key identity**。
  RSA key 只有经 Security.framework 成功导入、明确至少 2,048-bit，并从 canonical external
  representation 计算 SHA-256 后才可提交；同一 key 的 PKCS#1/SPKI PEM 等价，真实 key 或 URL
  改变才原子轮换 generation 和 replay window。所有 candidate 验证先于状态写入。
- 每个认证成功的 HTTP 请求必须携带认证时的私有 generation UUID 到 replay registration。若期间
  `configure` 已提交新 tuple，旧请求返回 `staleTrustGeneration` / HTTP 401、零 delivery、零新代
  replay 占位；这条跨 actor suspension 边界必须由真实 Hummingbird POST + RSA 签名回归覆盖。
- 所有 Manus 已接受的 registration ID 都是 cleanup capability。返回后必须与对应 unresolved
  attempt 的解除一起原子写入 `webhookRecoveryStateV1`；legacy `webhookId` / `webhookIds` 仅继续
  镜像。replacement 前必须逐个删除所有旧 ID，交错生命周期产生的新 ID 不能覆盖正在删除或失败
  待重试的旧 ID。
- outcome unknown 的 attempt 可通过官方 `GET /v2/webhook.list` 保守恢复。严格 DTO 最多 1,024
  项，拒绝重复/不安全 ID、非 canonical HTTPS URL、未知状态、非法 Int64 时间、缺字段、错类型、
  redirect、超限列表或正文。归属只允许 `active` + exact callback digest + `startedAt ± 300s`，且
  同 digest 只能有一个 unresolved attempt；歧义、空 list、inactive、窗外与无关 row 均保留 marker
  且删除零项。并发 start/stop 必须共用 list single-flight。
- matched IDs 必须先作为 `discoveredWebhookIDs` 与 ledger/attempt 一起原子持久化并 readback，再
  删除。失败 ID 跨重启直接重试而不再次 list；最后一个 ID 经 2xx `ok:true` 或精确 official 404
  `not_found` 清除后，才可解除 attempt/token。legacy token-only 或 corrupt envelope 继续 fail closed。
- 一个 ID 的并发 stop/wake/heartbeat/late-registration cleanup 必须 join 同一个
  `WebhookDeletionOperation`。provider delete 只有 HTTP 2xx + JSON `response.ok == true` 才成功；
  先停止对应 process，确认后才清本地 ID。失败保留 ID，单次 stop 不做无界循环，并以
  `webhookCleanupFailed` 返回；heartbeat 不得注册 replacement，只能通知一次并退到 polling-only。
- credential-releasing stop 只有在全部已登记 registration operations 已完成、accepted IDs 已先
  持久化再 rollback、reconciliation 已闭合，且 known IDs、unresolved tokens/attempts、launch、
  deletion、listing ownership 全空且 envelope 未损坏时才可成功。超过有界 grace 仍未结束的
  cancellation-unaware operation 继续由 manager 持有，但当前 stop 立即以 cleanup failure 返回并
  禁止 credential release；晚到 ID 仍走补偿删除。即使旧 start 本应 `lifecycleSuperseded`，delete
  failure 也优先返回，确保调用方不会把 supersession 误当作已安全释放 credential。
- `TaskStore` 的 Disconnect **与换 key** 都必须执行 **delete-before-credential-release**。
  `clearAPIKey()` detach 当前服务、停止 poller、移除 Manus snapshots，在 Keychain credential 仍
  存在时 await 上述 tunnel stop；`configureAPIKey` 则先 join 已有 removal，并在 candidate Keychain
  save 前用旧 manager 完成同一 cleanup。失败时保留旧 credential / APIKeyStatus 与 cleanup owner，
  固定进入 `Remote callback cleanup pending; retry disconnect`；Settings 将其本地化为可操作的
  Retry Disconnect 文案，重试成功后才允许删除或覆盖 Keychain。
- realtime gate 关闭不能丢失 ledger ownership：polling-only 服务必须用内部
  `CleanupOnlyWebhookServer` + 普通 `TunnelManager` 装配一个永不启动 listener/tunnel/registration
  的 owner，从 shipping preferences 恢复遗留 ID，并让 Disconnect 或换 key 使用当前 credential
  清理。没有 credential 时不得假装旧 ID 已清理。
- 定向回归必须覆盖 canonical-equivalent key 不 reset、URL/真实 key reset、弱于 2,048-bit key 与
  非法 candidate 原子拒绝、旧代请求交错拒绝、多 ID 重叠持久化、遗留 ID 阻止 replacement、
  `ok:false` 不确认删除、strict 404 `not_found` 幂等完成、registration bounded fail-closed + late-ID
  compensation、active-only exact-digest `±300s` recovery、同 digest 歧义/空 list fail-closed、
  discovered-ID 跨重启重试、heartbeat cleanup failure、cleanup-only ledger、
  credential 保留/Disconnect 重试，以及 replacement key 在旧 cleanup 前零 Keychain overwrite。
  普通测试只使用 loopback、合成 key、隔离 preferences 与进程内 Keychain backend。
- 这些事务在代码和 hermetic 测试中闭合，不是 Manus/Cloudflare 公网证据。当前仍缺真实账号
  create → signed delivery → list/delete 以及 read-after-create/read-after-delete 一致性证据；
  `ManusRealtimeTrust.liveV2AcceptanceComplete` 继续固定为 `false`。没有新的真实账号 accepted 包，
  Release 仍只允许声明 polling-only fallback，不能宣称 realtime 或 Manus 集成可商用。

---

## Plan Review Markdown 单次后台渲染（v6.52.0）

- Claude `ExitPlanMode` Markdown 除 65,536 个 Swift `Character` 外必须同时受 262,144 UTF-8
  bytes 上限约束；单个由大量 combining scalar 组成的 grapheme 不得绕过真实内存边界。
- 展开岛的一秒动态路径只负责 duration/countdown。Plan Review 的块级解析与 Foundation
  inline Markdown → `AttributedString` 必须经 `PlanMarkdownRenderingExecutor` 在 detached worker
  中完成，并作为 immutable `PlanMarkdownDocument` 返回；`ActionRequestSurface` 的 body、
  `PlanMarkdownView` 和一秒重绘路径不得再调用两类 parser。
- 每个 request ID 只启动自己的 render generation；operation ID + request ID 同时匹配才可交付。
  新请求、视图离开或取消必须让旧结果失效，晚到 document 不得替换当前审批面。
- 单份 document 最多允许 512 个块进入 SwiftUI。空文档或超过 512 块必须产生不可决策的安全态，
  不得构造病理性 view tree，也不得截断后仍让用户误以为看到了完整计划。
- render 完成且 document 完整非空之前，Approve 与 Reject（含它们的快捷键，v7.2.51 起为 `⌃Y` / `⌃N`）必须保持 disabled；
  **Continue in Claude**（`⌃T`）始终可用，让用户回到原生完整计划。加载态使用固定双语文案和
  ProgressView AX label，不显示 parser 错误或原始数据。
- DEBUG/QA 离屏快照可以显式注入同一 renderer 生成的最终 document，因为静态 host 不推进异步
  run loop；Production 默认字典必须为空并走真实后台路径。该入口不得接受手工拼装的替代视觉。
- 真实非主线程断言、latest-wins、离开失效、512 块上限、未完成前键盘拒绝及 combining-grapheme
  byte 攻击必须由 XCTest 和 performance CI 固定。代码/锁屏启动证据仍不能替代解锁大计划的
  Animation Hitches、滚动、VoiceOver 与真实 Claude Code 验收。

---

## 展开面板叶子时钟隔离（v6.53.0）

- `NotchPanelView`、`ScrollViewReader` 与 `LazyVStack` 必须完全 clock-free；不得重新引入面板级
  `TimelineView`，也不得把同一个 `context.date` / `now` 注入全部任务行和决策面。
- Running/Waiting 的可见 duration 只允许由对应 `TaskCard` 的一秒本地时钟更新；Completed/Failed
  必须使用 `updatedAt` 生成静态终态时长，不能保留永久 tick。任务行仍以同一 reference date
  生成可见文字和 AX label，避免 VoiceOver 读到与屏幕不一致的时长。
- `AgentActionRequest` 的 countdown 只允许在请求 header 子树内更新。Permission、Question、
  Plan Review 正文、选项、滚动内容、按钮、键盘路由和渲染 operation 不得因秒针重新求值。
- 面板尚未 live 或已开始收起时，任务行与请求头的本地时钟都必须 paused；DEBUG/静态 QA 可
  显式传入固定 `Date`，从而得到确定截图且不安装周期时钟。duration/countdown 必须继续使用
  monospaced digits、秒级显示、向上取整的到期剩余量及零下限。
- `PanelClockPresentation` 是唯一格式/调度语义：Running/Waiting 使用当前时刻，终态冻结于
  `updatedAt`，负时钟偏差归零，超过一小时使用 `h:mm:ss`。纯策略 XCTest 与 performance CI
  必须同时固定以上规则和容器无时钟边界。
- 该代码契约证明结构性失效范围从整棵面板缩到单行/请求头，不等于真实 unlocked 滚动、
  Animation Hitches、VoiceOver 或能耗已经验收。

---

## Welcome 连接配置操作所有权（v6.54.0）

- Welcome 的初始 Hook 健康扫描与 Add/Update/Update all 不得自行创建散落的 detached task；两条
  路径统一通过 `LocalAgentConfigurationExecutor` 进入后台 worker，SwiftUI MainActor 只接收
  低基数 snapshot、目标失败集合和固定本地化错误文案。
- 初始/重复扫描使用 latest-wins refresh ID。新的 mutation 必须先废弃所有在途 refresh 的 UI
  所有权；旧扫描可以完成只读工作，但不得覆盖安装后的新状态。一个 Welcome surface 同时只允许
  一个 mutation，期间所有其他连接动作 disabled，批量操作的全部目标共同显示 working 状态。
- Add/Update/Update all 必须在后台完成全部 descriptor-backed 安装后重新读取完整 Hook snapshot；
  只有写入未抛错且最终状态为 `connected` 或有明确 vendor trust gate 的 `configured` 才算成功。
  `updateRequired`、`disconnected`、snapshot 缺项及写入异常都显示固定失败态，不得根据点击目标猜测
  Connected。Codex 是否从 Configured 提升为 Connected 继续只由既有只读 trust probe 决定。
- Welcome 离开或窗口关闭时必须使 refresh/mutation ID 失效并清空 presentation busy 状态，晚到结果
  不得写回已离开的 UI。已经进入 managed-config 原子事务的 worker 不被强制取消，避免在安全写入
  中途制造部分状态；重新打开后从磁盘重新扫描。
- `OnboardingConnectionOperationState`、纯 mutation 分类 seam 与 performance CI 必须固定刷新取代、
  mutation 独占、离开失效、写后复验和 View 内零直接 installer/detached 调用。该契约证明调度与
  状态可信边界，不等于锁屏下已经完成真实大配置点击延迟、视觉动效或 VoiceOver 验收。

---

## Support 诊断导出 I/O 主线程隔离（v6.56.0）

- **Copy / Save Diagnostics** 的 bounded Hook 状态读取，以及 Save 确认后的 file open/write、
  `fsync`、close 和 atomic rename，不得在 SwiftUI MainActor 上执行。Settings 必须通过
  `SupportDiagnosticsIOExecutor` 进入 detached worker；主线程只负责抓取已存在的低基数 App
  状态、展示 `NSSavePanel`、更新剪贴板，以及接收 `.saved` / 固定 `ExportError` 结果。
- 同一个 Support surface 同时只能有一个 Copy 或 Save operation。operation ID 从报告生成覆盖到
  Save Panel 取消/确认和后台 descriptor transaction 完成；切换设置页或视图离开会废弃 UI
  所有权，晚到报告、panel callback 或写入结果不得再修改已离开的界面。
- 已经进入 descriptor-backed 原子文件事务的写入不在视图离开时强制取消：它可以安全完成到用户
  已确认的位置，但完成结果不得回写旧 surface。取消 Save Panel 必须立即释放 operation ownership，
  不能让 Copy/Save 按钮永久 disabled。
- Copy 与 Saved/失败提示分别使用 feedback ID。旧的两秒/四秒延迟只能清除自己创建的反馈；即使
  用户连续得到逐字相同的提示，旧计时器也不得误清新结果。离开 Support 会同时废弃反馈身份。
- `SupportDiagnosticsOperationState`、`SupportDiagnosticsFeedbackState`、后台 executor 与 bounded
  worker outcome 必须有确定性 XCTest；performance/security CI 必须拒绝 Settings 重新直接调用
  `SupportDiagnosticsExporter.write`。真实测试须从 `@MainActor` 进入并观察 worker 的
  `Thread.isMainThread == false`。
- 该契约只证明阻塞文件系统调用与晚到 UI delivery 的调度边界。当前屏幕锁定时的源码测试和
  hermetic 启动不能替代真实慢盘/网络卷、Save Panel 交互、动画帧节奏或 VoiceOver 验收。

---

## Dock 重试与进程夹具调度隔离（v6.32.0）

- `DockVisibilityCoordinator` 的生产行为继续使用主线程 `16/32/64 ms` 指数退避并最多自动
  重试三次。重试调度器必须可注入，回归测试以确定性队列逐项排空，不得用固定
  `Task.sleep` 猜测 AppKit/主线程何时获得调度。
- 当 Settings/Welcome 租约变化使期望 activation policy 回到已应用状态时，必须立即轮换
  `retryID`；已经排队的旧回调只能因 generation 不匹配而退出，不能再制造一次无意义的
  AppKit 写入或主线程唤醒。
- Codex Hook trust 的 production 默认 timeout 继续固定为 3 秒，50 ms 超时回归也保持不变。
  所有需要观察真实子进程启动/退出、后台 descendant 或 PID 发布的隔离进程夹具统一使用
  5 秒调度预算，让新进程在高负载测试机上先获得一次运行机会；这包括 immediate-exit
  fixture。该预算不得进入 production 默认值，也不得代替独立 50 ms timeout 硬终止回归。
- 进程组测试仍必须实际读到 fixture 写出的 PID，并证明 descendant 已退出；不能把 PID 缺失
  当作成功。PID 未发布使用明确的 `FixtureError.pidNotPublished`，不得以网络超时错误伪装。
- 确定性 Dock 回归、Codex 五轮进程边界与全量测试只证明代码和测试调度边界；真实
  Settings/Welcome 打开关闭时的 Dock 动画、Command-Tab 与系统窗口体验仍以解锁实机证据为准。

---

## GitHub 仓库审计失败分类与诊断隐私（v6.33.0）

- `audit-github-repository-controls.sh` 的在线路径继续保持 GET-only，不得写 branch protection、
  Actions、security settings、Secret、workflow、tag 或 Release。PR CI 与 tag Release 都通过
  `verify-security-invariants.sh` 执行同一离线 fixture gate。
- `gh api` 失败不得统一冒充“缺少仓库管理员读取权限”。只允许输出低基数分类：
  `GitHub API network unavailable`、`GitHub authentication required`、
  `repository administration read access required`、`GitHub API rate limited` 或
  `unexpected GitHub API failure`；受控 endpoint label 可以保留，原始错误不得回显。
- `gh` stderr 可能含请求 URL、账户名、上游正文或其他运行环境细节，必须只写入本次 owner-only
  私有临时目录。诊断仅在 1 byte–64 KiB 时参与分类，成功后立即删除，失败退出时由 trap 清理；
  超限、空内容或无法读取统一进入 unexpected，不允许把原始内容拼入终端或证据包。
- 确定性 fake-`gh` fixture 必须覆盖 success、connection reset、HTTP 401、HTTP 403、HTTP 404、
  rate limit 与未知失败，并为每类注入禁止外泄的 sentinel。每个失败只允许一行固定分类；
  URL、token-like query 与 sentinel 任一出现在输出中都必须让安全门禁失败。
- 分类只说明本次在线读取为何不能形成控制结论，不把 network/rate-limit 当成仓库配置失败，也不
  把认证/权限失败伪装成已发现的 B/A/S finding。只有完整 snapshot 进入离线 validator 后，
  才能输出可作为 Release blocker 的固定 finding code。

---

## 权威测试 SwiftPM 构建图隔离（v6.34.0）

- PR CI 与 tag Release 不得直接调用无 `--scratch-path` 的 `swift test`。唯一入口为
  `scripts/ci/run-authoritative-tests.sh`，固定使用 `.build/tests-authoritative`；开发者默认
  `.build`、`.build/app-debug`、`.build/app-production` 与 `.build/app-performance-qa` 都不能
  与权威测试共享 `build.db`、checkout 或测试产物。
- `.build` 与 `.build/tests-authoritative` 在使用前必须是当前用户拥有的真实目录，不得是
  symlink 或 group/other writable。缺失时以 owner-only mode 创建；类型、owner 或 mode 漂移
  必须在 SwiftPM 启动前失败，不能静默回退默认 scratch。
- 权威入口先以 `--disable-keychain --only-use-versions-from-resolved-file` 在隔离 scratch 完成
  全量测试，再让 local-version 20 轮、hermetic listener CLI 10 轮、tmux 20 轮、Codex trust
  5 轮与 sleep/wake 20 轮复用同一构建图；其中 65 次 XCTest 重跑全部带同一
  `--scratch-path` 和 `--skip-build`，listener 夹具直接执行该图中已构建的唯一 CLI。成功路径
  只保留第一轮 XCTest aggregate count 与五条低基数 PASS，不重复编译或让稳定性脚本意外
  读取默认 `.build`。
- PR 失败诊断的 tests 复现命令和 tag Release 必须调用同一 wrapper；workflow 内出现直接
  `swift test` 视为绕过并由安全门禁拒绝。依赖解析仍可在前置独立步骤使用默认 SwiftPM
  workspace，但必须先完成且不得与权威测试共享数据库。
- fake-`swift` fixture 必须证明准确 66 次调用：1 次 full suite + 20 次 local-version + 20 次
  tmux + 5 次 Codex trust + 20 次 sleep/wake。每次都必须含精确 authoritative scratch；后 65
  次还必须包含 `--skip-build --filter`。调用数、filter 分布、顺序或路径任一漂移都失败。
- hermetic listener 夹具不调用 SwiftPM；它必须精确运行已构建 CLI 10 次，每次 stderr 为零且
  stdout 逐字等于五行 allowlist。任何 Hummingbird 日志、端口、路径、额外状态或非零退出都失败。
- 该隔离关闭的是开发构建、App 构建、依赖操作与权威测试互相持有 SwiftPM 数据库的风险；
  不把一次干净 fixture 通过解释为 runner 永不故障，也不替代 648 项真实执行、进程压力回归、
  Universal App 构建或真实产品体验验收。

## 权威测试单写者锁（v6.35.0）

- 固定 scratch 意味着同一工作树只能同时存在一个权威测试运行。入口必须在 SwiftPM 启动前
  打开 `.build/tests-authoritative.lock` 并通过 `/usr/bin/lockf -s -t 0 9` 立即取得 BSD
  advisory lock；不得等待另一个运行释放锁，也不得在竞争失败后改用默认或随机 scratch。
- 锁文件必须是当前用户拥有的真实普通文件，固定 `0600`、零字节、单硬链接且不得为 symlink。
  文件跨运行保留以维持 lock ordering；锁本身只随 descriptor 9 的生命周期存在，不写 PID、
  路径、测试名、GitHub context、Secret 或任何产品/用户数据。
- 第二个权威入口必须只输出一条固定低基数错误并在执行任何 `swift` 命令前退出。首个运行继续
  持有锁覆盖 full suite、全部 65 次 `--skip-build` 回归与 10 次 hermetic listener CLI 回归，
  不能在 full suite 后提前释放。
- 并发 fake-`swift` fixture 必须真实暂停首个 full-suite 调用、启动第二个 wrapper，并证明第二个
  在一秒边界内失败、Swift 调用数仍为 1；释放首个运行后，完整总数仍必须精确为 66。
- 独立临时 checkout 夹具必须拒绝 lockfile symlink、目录冒充、多硬链接、非 `0600` mode 与
  非空内容；每类只能产生一条固定错误，且不得执行 Swift 或进入稳定性脚本。
- 该锁关闭同一 checkout 内 CI、诊断复现或人工命令之间的 `build.db` 争用；不同 GitHub runner
  的独立 checkout 不共享锁。它不替代 hosted runner/tag 验收，也不授权终止其他开发进程。

---

## Welcome 全屏分步教程（2026-09-23；2026-09-24 舞台改版）

- 用户于 2026-09-23 选定：Welcome 不再是一扇悬浮小窗，而是覆盖岛所在整块屏幕的分步教程。
  `OnboardingWindow` 的 frame 等于 `WelcomeTutorialAnchors.stageFrame`（`screen.frame` 去掉顶部菜单栏带，
  高度为 `screen.frame.height − menuBarHeight`，纯函数 `WelcomeTutorialLayout.stageFrame`），
  `level = .floating`：在用户的普通窗口之上、菜单栏（`.mainMenu`）与岛（`.statusBar`）之下。macOS 26 的
  菜单栏是透明的，窗口在菜单栏带内画的任何东西都会透出来（2026-09-24：浅色底把白色菜单栏图标抹掉了），
  因此教程窗口止于菜单栏下缘、**永不在菜单栏带内绘制**，菜单栏在任何壁纸上都保持原生。
  窗口不可移动、无阴影。
- 舞台（2026-09-24 改版，取代 0.96 近不透明底与光晕）只画两样东西：
  **透视浅底** `Palette.Window.stage`（Sand s50 · 0.70）自上而下到 `stageDeep`（Sand s100 · 0.78），
  桌面透出、只作纹理不可读；Reduce Transparency 下两档 alpha 均为 1.0（成为不透明的 s50→s100 纸面）；
  实机调校只调 alpha，不下移色阶。**深色底板** `stagePlate`（Sand s800 · 0.97；Increase Contrast 为
  s850 · 1.0；Reduce Transparency 为 alpha 1.0；2026-09-24 实机判定 s850 时收起的岛与搁板融成一团，
  故取岛色阶之上三档）是当前指向区域的背景：`UnevenRoundedRectangle` 只圆下角，
  顶边恒贴画布 y = 0（菜单栏下缘），像从菜单栏后面伸出来；展开面板时包住面板（四周 `plateInset` 16，
  下角 38 = `NotchMetrics.panelCornerRadius` 22 + 16），目标在菜单栏带内（收起的岛、状态栏按钮）时是一块
  40pt 高、下角 20 的搁板（目标两侧各 `shelfInset` 14，并加宽到包含连接线 x），无目标时收回菜单栏带
  （高度 → 0、淡出）。底板无环、无阴影、无渐变。不再有 `stageBloom` 光晕、`guide` 描边与聚光环；
  不用毛玻璃，不画其他渐变、色块或弧线。舞台与底板上永远没有文字；所有文字都在卡片的不透明
  `canvas` 上。
- 连接线（stem）是 2pt、不透明、与底板同色（`stagePlate`）的竖线，从底板下缘到卡片上缘，长
  `connectorLength` 28；一枚 2×14 的浅色脉冲 `stageSignal`（Sand s50，底板上 ≥ 10:1）沿线从底板向卡片
  行进，周期取 `Motion.runningOrbitPeriod`（1.8s），经 `StatusPhase.cyclePhase` 与岛上点阵共用同一
  墙钟相位；每周期后 25%（`Motion.guideTravelDwell`）隐藏停留，首尾各 10% 行程淡入/淡出
  （纯函数 `WelcomeTutorialLayout.pulse(phase:)`）。这是舞台上唯一的循环。
- 教程共七步，一张卡片贯穿（眉标/页脚/七点进度由 `WelcomeTutorialCanvas` 持有）：
  **认识你的岛**（真实岛的紧凑条显示三条示例会话；主动作 `expand(highlighting:)` 被动展开、不抢
  焦点，用户亲手点岛展开同样推进）→ **面板**（示例三行；主动作"给我看一个请求"）→ **轮到你**
  （示例审批请求出现在真实岛的面板里，用户在岛上点「仅允许一次」或「拒绝」；岛播放自己的回执后
  出现带两个选项的示例提问，用户在岛上选择并提交；随后会话"已继续工作"，卡片主动作为「继续」；岛被
  Esc/点外部收起时卡片显示"帮我打开"）→ **菜单栏**（收起岛，搁板挂在状态栏按钮下方，主动作
  「开始接入」`"Start setup"`，此步不显示「跳过演示」）→ **接入**、**提醒方式**、**点亮你的岛**
  （设置三步；进入接入步即结束示例，真实岛此后只显示 `TaskStore` 的真实内容；最后一步搁板再次落在
  真实的岛下方）。「跳过演示，直接接入」结束示例、收起岛并进入接入步。
- 卡片（760 / 520 / 32 不变）是纸面说明卡：无图标与 "Dev Island" 页眉、无步骤名页脚、无拉长的分页胶囊；
  每步都有眉标（示例期间「示例 · 正显示在你的岛上」，其后为步骤名），一个 `display` 标题、一句 `lead`、
  一个黑色主胶囊，教学列 `minHeight` 152 使第 1–4 步卡片等高；右上角 28pt 关闭按钮（内缩 14）；页脚左侧
  七个等大 5pt 圆点记录进度（当前 `ink` 实心、已完成 `textTertiary` 实心、未到 `hairlineStrong` 描边），
  右侧唯一安静动作：第 1–3 步「跳过演示，直接接入」、第 4–5 步无、第 6–7 步「返回」。卡片描边为
  `Palette.Window.ring`，阴影 `shadow` 0.06 r2 y1 + 0.14 r32 y16。
- 示例只存在于 `IslandCoordinator.tutorialDemo`（`IslandTutorialDemo`：`AgentTask` /
  `AgentActionRequest` / `AgentQuestion` 等公开值类型，由 `WelcomeDemoContent` 按当前语言构建，
  请求 id 固定、任务 URL 非 `file://`、`currentPhase` 为 nil），永不进入 `TaskStore`、不落库、
  不通知、不执行任何 Agent，也不使用任何 DEBUG 夹具或 release 禁用标记（`IslandTutorialDemoTests`
  固定）。`IslandRootView` 只在 presentation 接缝把示例替换为可见内容；对示例请求的
  Allow/Deny/Submit/Defer 与行点击经 `recordTutorialDemoResponse` 记入 `tutorialDemoResponse`
  并返回 true 让岛播放回执，绝不调用 `store.respond`/`jumpToTask`。示例期间面板不显示今日
  汇总与 Hook 健康提示。真实会话的关注请求永远优先：`expand(highlighting:)` 遇到非示例身份即
  `endTutorialDemo()`；示例进行中 hover 离开不自动收起（`scheduleCollapse` 守卫）。
  引导结束（完成、关闭、Esc、Cmd-W）与画布消失都调用 `endTutorialDemo()`。
- 锚点由 `WelcomeTutorialAnchors` 承载（屏幕 frame、菜单栏高度、岛轮廓 screen rect、
  状态栏按钮 frame）：`AppDelegate.beginOnboarding` 注入并通过
  `IslandWindow.onSilhouetteScreenRectChanged` 实时更新，`bringToFront` 后再读取一次状态栏按钮 frame，
  `completeOnboardingFlow` 解除订阅。屏幕坐标换算与底板/卡片/连接线放置是纯函数
  `WelcomeTutorialLayout`，由 `WelcomeTutorialLayoutTests` 固定：带内目标 → 搁板（目标 ±14，0…40，
  圆角 20）且卡片顶边在阅读线 `readingLine` 68（= 40 + 28）；面板目标 → 包板（±16，底边 +16，
  圆角 38 = `NotchMetrics.panelCornerRadius` + `plateInset`）且卡片顶边 = 底板下缘 + 28；卡片居中于
  目标之下并夹在画布边距 24 内；贴右边时连接线离卡片圆角 32 且搁板加宽到包含连接线；卡片超高时贴底
  且不画连接线；无目标时卡片水平居中、顶边仍在阅读线 68、无底板无连接线；状态栏按钮 rect 为 nil、空或
  不在菜单栏带内（`usableTarget`）时按无目标处理，绝不在 x = 0 画搁板；脉冲 `pulse(phase:)` 的行程与
  不透明度、`travelPoint` 从底板出发到卡片结束。
- 引导动效：首次出现按序进行——窗口 0.18s 淡入 → +0.06s 底板从菜单栏带落下（`Motion.tourStep` 0.24）
  → +0.30s 连接线从底板向卡片描出（`Motion.guideDraw` 0.22）同时卡片文字按 `Motion.stagedReveal` +
  `stagedRevealStep` 逐行进入 → 几何静止后（`Motion.guideLoopDelay` = `tourStepDuration` + 0.04）脉冲才
  开始。换步时：离场文字只淡出不位移（`Motion.tourExit` 0.12）、底板换目标沿 `tourStep` 变形、无目标时
  沿 `Motion.tourRetract`（0.18）收回菜单栏带、目标回来时底板先无声移到新位置再落下并描出连接线、
  卡片沿 `tourStep` 移动、进场文字逐行进入、脉冲在 `guideLoopDelay` 后恢复且不重置相位；底板因岛自身
  展开/收起而变形时沿 `Motion.islandMorph(expanding:)`，与面板同曲线（v7.2.23 起为响应 0.6 秒的弹簧 / 0.4 秒）。其余单次动效 ≤ 0.30s，退场短于
  进场，键盘与点击相同。Reduce Motion 下：几何一律不位移，底板出现/消失为 0.14s 溶解，连接线直接画满，
  脉冲静止于卡片端、不透明度 1，文字只淡入。
- 菜单栏带内不绘制任何东西：收起的岛与状态栏按钮只由贴着菜单栏下缘的搁板从下方指示；只有面板
  延伸到菜单栏以下时底板才把它包住。指针悬停使收起的岛向菜单栏下方多出 hover boost（2pt）时，
  目标仍按带内处理（`WelcomeTutorialLayout.inBandTolerance`），搁板与卡片不得随悬停抖动。
  为让底板与面板同步变形，`IslandRootView` 自 `.expanding` 阶段起即上报面板轮廓（面板内控件仍到
  `.expanded` 才可点，提前落在该区域的点击被岛吞掉而不会误投递到下层 App）；收起时仍立即回报
  紧凑条。
- 岛收起时若有 Settings、Welcome 或 DEBUG sandbox 窗口可见，App 保持激活并把键盘交还该
  窗口，而不是把激活让回用户的编辑器（`IslandWindowKeyboardFocusPolicy.shouldReleaseActivation`）。

## Welcome 悬浮单轴几何（2026-09-22，取代 v6.36.0 编辑栏几何；自 2026-09-23 起描述全屏教程画布上的设置卡片）

- 设置卡片沿用 2026-09-20 选定的「悬浮」单轴构图：每步一个标题、一句说明、该步必要的
  选项和一个主操作。固定几何（2026-09-23 起高度随内容，不再固定 530pt）：
  教学卡片宽 `760pt`，中央单栏 `520pt`，页眉页脚左右内边距 `32pt`。所有文字、选项与主操作位于中央单栏
  （`OnboardingView` 只承载该栏，`WelcomeTutorialCanvas` 持有卡片页眉/页脚）；单栏加两侧内边距
  不得超过卡片宽度，不得依赖视图压缩。接入步最多同时显示两行连接，更多连接在单栏内滚动，
  主操作不得被挤出卡片。
- 岛标本已于 2026-09-23 退役：示例会话与示例请求由真实岛通过 `IslandCoordinator.tutorialDemo`
  显示（见上一节），不存在第二套岛的实现。提醒方式为三选一：需要我时 / 完成时也提醒 /
  只在岛上显示；选择"只在岛上显示"时完成引导不得请求系统通知权限。
- 已放弃的方向不得回归：左右分栏编辑栏、巨型步骤编号、海报式口号、悬浮小窗。
- 第 7 步 **Light up your island** 是 Tour 的最终决策页（设置卡第 3 页，主动作仍为唯一
  **Start Dev Island**）。其说明文字只根据 `TaskStore.localHookServiceStatus` 与接入步已读取的
  连接状态决定给用户看什么，真实岛此时只显示真实内容：listener 未达到 `listening` 时只显示
  “本地监听器正在启动…”且不给命令；Claude Code 已连接显示逐字命令 `claude -p "say hi"`；Codex 已连接显示
  `codex exec "say hi"`，Codex 仅 `configured` 时显示两段式 `codex` → `/hooks` 信任说明；
  Cursor 已连接提示在 Cursor 内开始对话；其余已连接 Agent 给出通用会话提示；无连接则指回上一步。
  命令为不本地化的 `Text(verbatim:)`，只写入剪贴板，Welcome 不执行任何 Agent、不写 Hook、
  不调用 installer/probe，也不订阅 `TaskStore.onTaskTransition`。
- 第 7 步的实时信号由纯值类型 `OnboardingLiveSignalState` 锁存：`waiting` → 任一选定来源
  出现会话即 `seen(source)` → 该来源会话报告 `.completed` 即 `completed(source)`；只前进不回退，
  会话被 `SessionEnd` 删除后仍保持已达状态。View 通过 `@State store = TaskStore.shared` 派生
  该值并用 `.onChange(of:)` 交叉淡入 `.idle` → `.running` → `.completed` 点阵，不得为此在
  Welcome 内新增 detached task 或第三条 `LocalAgentConfigurationExecutor.run(` 调用。
- 第 7 步提供「登录时打开 Dev Island」复选框，初始值读取 `SMAppService.mainApp.status`，
  只有用户勾选才注册登录项；Welcome 不得自行注册。
- `OnboardingLayoutTests` 必须用公开布局常量断言单栏与卡片边距的几何关系（退役标本的宽度
  常量为此保留）；CI 静态门禁同时固定常量值、实际布局用法和几何回归测试，防止仅改一处导致
  栏宽漂移。
- 离屏快照只能证明当前静态层级、换行和裁切边界；不得把它们解释为真实翻页动效、
  hover/press、键盘焦点、VoiceOver 朗读或 Reduce Motion 实机验收。

---

## 商业政策审批记录输入边界（v6.37.0）

- `scripts/commerce/commercial-policy.json` 是未来 Seller、Provider、价格、试用、设备、
  退款和法律决策的唯一机器记录。验证器不得在 `lstat` 后再按路径 `binread`；必须
  以 `O_NOFOLLOW|O_NONBLOCK` 打开并只解析同一 descriptor 中的有界字节。
- 最终文件必须是当前用户拥有、单硬链接、group/other 不可写、1–131,072 bytes 的
  普通文件。最终父目录必须是当前用户拥有、不可被 group/other 写入的真实目录，
  不得是 symlink。
- 读取前后必须精确复验 file descriptor 的 device/inode/owner/mode/link count/size/
  mtime/ctime；随后再将路径与父目录绑回同一 metadata snapshot。不完整读取、文件替换、
  目录替换或 metadata 漂移均须在 JSON 解析前失败。
- JSON 的每一层 object 都必须拒绝重复 key，不能依赖 Ruby 默认的 last-key-wins 语义。
  重复的 `decisionState`、价格或其他任意字段不得进入完整性/批准判断。
- 失败输出只允许固定低基数原因，不得回显政策内容、Seller/Provider 值、路径或原始系统
  错误。攻击夹具必须覆盖 symlink、hard link、不安全 mode、空/超限/目录冒充、父目录
  symlink、根/嵌套重复 key 与打开后替换。
- 该边界只证明记录输入可审计；当前 `decisionState: required` 仍必须保持，不能被解释为
  任何 Seller、Provider、价格、政策或法律批准，也不允许连接付款 UI 或生产 trust anchor。

---

## Codex App Server stdio 子进程边界（v6.19.0 加固）

- Codex Hook trust 继续只执行通过 Bundle ID、OpenAI Team ID 与全架构签名验证的官方 App
  内嵌 `codex app-server --stdio`；PATH、Homebrew/npm shim 和任意同名二进制不能进入自动探针。
- stdin 请求必须一次性限定在 1–64 KiB；stdout 总量限定 2 MiB，默认 3 秒且硬上限 10 秒。
  当前工作目录必须是绝对、真实存在的非链接目录；参数和最小环境的数量、单值字节数均有
  上限。stderr 固定到 `/dev/null`，原始 App Server 输出不记录、不持久化、不进入诊断。
- 子进程必须通过 `posix_spawn` 进入独立进程组；stdin/stdout 都使用 nonblocking descriptor，
  同一调用线程以 `poll` 同时写入请求、持续排空响应，并使用 monotonic deadline。直接子进程
  在没有目标 response ID 时退出，必须立即返回 `invalidResponse`，不得继续白等完整 3 秒。
  所有 pipe endpoint 在 file actions 前提升到标准 fd 以上并设 close-on-exec；parent 写端
  设置 Darwin `F_SETNOSIGPIPE`，对端抢先关闭 stdin 时只形成局部 `EPIPE`，不能终止 App。
- 收到目标响应、提前退出、I/O 失败、超量或超时的所有出口，都必须关闭 pipe、先向完整
  process group 发送 TERM、短宽限后 KILL、`waitpid` 回收直接子进程，并再次清理继承该组的
  后台 descendant。请求、分块缓冲、非目标行、最终响应在使用后尽力清零；任何失败只让
  Codex 保持 `configured`，不能误报 `connected`。

---

## 系统 sleep/wake 恢复顺序（v6.20.0 加固）

- `NSWorkspace.willSleepNotification` 必须先取消所有同步人工请求并把 Manus 状态降为
  `disconnected`。Tunnel suspend 可以异步执行，但其 `Task` 必须由 `TaskStore` 保留为下一次
  wake 的顺序 barrier；禁止恢复为无所有权的 `Task.detached` fire-and-forget。
- `didWakeNotification` 继续先幂等重启本地 Hook listener；Manus realtime 只有在对应 suspend
  完成后才能调用 `handleSleepWake()`，因此迟到的 suspend 不能在新 tunnel/webhook 建立后把它
  再次清除。没有 pending sleep 的重复 wake 不重启 public tunnel，也不消耗 restart budget。
- 每次 sleep、有效 wake 与 shutdown 都推进 power generation。Tunnel restart、失败降级、
  post-wake poll、401 与最终状态写入在各自 await 后必须同时复核 power generation 和 Manus
  service generation；新 sleep 或 Disconnect 可以让旧 wake 静默失效，不能把睡眠态误写成
  degraded/connected，也不能复活已断开的服务。
- `ManusTunnelLifecycleProtocol` 只暴露 TaskStore 所需的 start/stop/suspend/wake 表面；生产仍由
  `TunnelManager` actor 实现。阻塞 suspend、重复 wake、Disconnect 与新 sleep 竞态必须使用
  注入 actor 做确定性回归，并在 PR CI 对完整 TaskStore Manus 生命周期连续运行 20 轮。

---

## Tag Release checkout 凭据隔离（v6.21.0 加固）

- Release job 虽然为最终 GitHub Release 和 provenance 声明 `contents: write`、`id-token: write`
  与 `attestations: write`，但 checkout 必须固定 `persist-credentials: false`，也不得显式覆盖
  checkout 的 `token` input。这样 tagged revision 内的 `Package.swift`、构建脚本与仓库门禁运行时，
  本地 Git 配置中没有可复用的写权限凭据。
- checkout 必须是 job 的第一步且 action 固定完整 40 位 SHA。第一个仓库命令必须是独立安全
  YAML 验证器，在依赖解析、SwiftPM manifest 求值、测试或任何其他仓库代码之前，重新验证当前
  workflow 的 checkout、步骤顺序和 token 暴露边界。
- `GITHUB_TOKEN`/`GH_TOKEN` 及任何命名为 token/PAT 的 GitHub 凭据不得出现在 workflow、job
  或任何发布前 step 的环境、run/with 字段。
  唯一允许的显式 token 是最终 `Create GitHub Release` action 的 step-local
  `GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}`；该 action 必须位于完整资产校验与两个 provenance
  attestation 之后，并固定完整 action SHA。
- 结构化验证器还必须拒绝 workflow/job `env` 中任何 `${{ secrets.* }}`，并精确固定 App
  keychain setup → App 签名/公证/launch smoke → App keychain teardown → `Package DMG` → DMG
  keychain re-import → DMG 签名/公证 → DMG keychain teardown 的唯一性与顺序。`Package DMG`
  不得引用 Secret，其 `env` 必须逐项且只等于 `create_dmg_tool` 的 `root`、`executable`、
  `manifest` 三个 output。
- Prepare、两次 keychain setup、两次即时 teardown、`Package DMG`、`Sign + notarize DMG`
  与最终 `if: always()` cleanup 的完整 `run` body 必须绑定审核过的 SHA-256。负向夹具必须至少
  拒绝 workflow/job Apple Secret、Package Secret、将重新验证或 `/usr/bin/env -i` 注释掉、
  Package 提前到 App keychain teardown 之前、缺失 DMG keychain re-import/teardown，以及重复
  Package step；注释中的命令文本不能冒充实际边界。
- 验证器只接受 1 byte–1 MiB 的普通非链接 YAML，使用 safe YAML 解析而不是注释可欺骗的全局
  文本命中。缺失/启用 credential persistence、checkout token override、提前暴露 token、最终
  token/PAT 提前暴露、最终 token 缺失与 workflow symlink 都必须由独立攻击夹具拒绝。
- 该本地边界只限制 reviewed workflow 的凭据驻留，不会让任意人可推 tag 或可修改 workflow 的
  仓库自动安全。`main` review、required check、管理员执行、tag/release 权限与 Actions allowlist
  仍必须由 GitHub 远端控制单独验收；当前远端控制未通过前不得宣称商业发布链完整。

---

## Manus 真实账号验收证据边界（v6.22.0 加固）

- `scripts/qa/run-manus-live-acceptance.sh` 是唯一的一键留证入口。它必须先证明
  `/Volumes/T7 Shield` 是当前挂载点，再在固定 T7 根下随机创建 append-never、`0700` 的运行目录；
  SwiftPM scratch/cache/config/security、证据二进制与所有持久文件都不得回退到内置盘。
- 包装器不得读取参数、环境变量或管道中的 Manus Key。构建后执行 `IslandCoreCLI` 时使用
  `env -i` 的固定 PATH/TMPDIR/locale；Key 仍只由 CLI 内的
  `readpassphrase(..., RPP_REQUIRE_TTY)` 直接从交互终端读取。stdout 进入 transcript，stderr
  保持终端可见但不自动进入接受证据。
- 成功 transcript 必须精确包含四行固定前言、以下 11 个且各一次的 checkpoint：trust anchor、
  server、tunnel、registration started、signed registration probe、registration accepted、
  task created、finish、ask、webhook deleted、transports stopped，最后一行且唯一结果必须为
  `result=accepted`。finish/ask 的先后可互换，其余依赖顺序不可改变；signed probe 必须位于
  registration started 与 accepted 之间，远端删除必须早于本地 transport 停止。
- transcript 验证器只能通过 `O_NOFOLLOW` descriptor 读取 1 byte–64 KiB、当前用户所有、普通
  非链接、单硬链接且不可 group/other 写的 UTF-8/LF 文件。重复、缺失、乱序、未知行、URL、
  provider ID、raw error、CRLF、超限、符号链接、硬链接或可写权限全部失败，错误输出不得回显
  被拒绝的原文。
- 每次运行必须绑定产品版本、baseline commit、dirty/clean、开始/结束 UTC、CLI exit、构建结果、
  验证状态、CLI binary SHA-256，以及构建前后的完整本地输入/依赖闭包和工具链 manifest；
  任一输入或工具链在构建中变化必须失败。顶层 `SHA256SUMS` 覆盖包内每个普通文件。
- 只有 CLI exit 0、transcript 捕获成功且 `--require-accepted` 通过时才能创建 `ACCEPTED`。
  失败、取消、timeout、manual review、构建失败或包装器中断仍保留私有证据目录，但不得创建该
  marker；超出低基数 allowlist 的 transcript 必须移除并只留固定拒绝说明。自动化夹具或空凭据
  演练不能替代真实 Manus 账号与人工复核，也不能打开
  `ManusRealtimeTrust.liveV2AcceptanceComplete`。

---

## Codex 真实审批证据边界（v6.63.0 加固）

- `run-codex-live-approval-evidence.sh` 只能在已挂载的 `/Volumes/T7 Shield` 下随机创建
  append-never `0700` 运行目录；`--output` 由 wrapper 独占。每个持久文件最终为当前用户只读，
  顶层 `SHA256SUMS` 必须完整覆盖固定文件清单。
- 输入必须显式指定一个 Codex session JSONL、Dev Island SQLite、proof、被测签名 App、Codex CLI
  及 approval/running/completed 三张截图，并逐字确认
  `waiting,allow_once,running,completed`。该确认是有名称的人工作业门，不得描述成像素或
  VoiceOver 自动识别。
- session 只允许通过 no-follow descriptor 读取 1 byte–16 MiB、当前用户拥有、普通非链接、
  单硬链接且不可 group/other 写的稳定 UTF-8/LF JSONL；原始 session、developer/user message、
  reasoning、无关 tool output 均不得复制进证据。
- 提取器必须证明唯一 session metadata、精确外部 proof prompt、唯一 `require_escalated` 请求、
  固定 justification、先返回有界 pending cell、同 cell 的单一有界 wait、exit 0、精确
  `APPROVAL_ROUND_TRIP_COMPLETE` 与 task-complete 顺序；proof 必须位于 session workspace 外并
  严格等于 `dev-island-real-codex-approval\n`。
- 同一 session ID 必须在 descriptor 校验过且提取前后 SHA-256 不变的 Dev Island SQLite 中仅有
  一条 `source=codex,status=completed` 记录；created/updated 必须落在 session 时间边界附近。
  包内只保存该低基数脱敏行与数据库哈希，不复制数据库或其他会话。
- App 必须是 `app.devisland.Island`、版本等于仓库 `VERSION` 且通过 strict deep 签名验证；App
  executable、Codex CLI、session、SQLite、proof、截图分别绑定 SHA-256 与有界字节数；packager、
  validator 与 T7 wrapper 自身也必须进入 metadata/receipt 哈希，避免未审阅 producer 生成 accepted 包。
- 包内 transcript 只能是固定 11 行 checkpoint/result；metadata、task record、public receipt、
  proof、三张 JPEG、`ACCEPTED` 与 checksum manifest 组成精确 allowlist。链接、多硬链接、可写、
  超限、额外文件、CRLF、字段乱序、内容/哈希/版本漂移均失败关闭。
- 只有完整包通过独立 `--require-accepted` 校验时才允许生成 `ACCEPTED`。仓库只签入脱敏
  `docs/CODEX_LIVE_APPROVAL_RECEIPT.txt`，Security gate 以正向合成证据和 session symlink、错误
  final、proof/transcript/task/JPEG/checksum/权限/版本等攻击夹具验证 packager/validator，tag
  Release 通过既有 `verify-security-invariants.sh` 强制执行同一门禁。
- 该机制已经绑定一轮 v0.3.0 Codex `Allow once` 真实闭环，但只证明这一个 action/session；它不
  证明 Deny、timeout、native fallback、全部 Agent 或 VoiceOver，并且 `worktree_state=dirty` 会在
  receipt 中如实保留，不能冒充由 clean tag 可重现的正式 Release 证据。
- 该证据门禁的权威回归必须在同一孤立测试图上执行完整 XCTest 与
  20/10/20/5/20 轮版本探针、listener、tmux、Codex trust、sleep/wake。Codex immediate-exit
  进程 fixture 必须使用上述独立 5 秒调度预算，但 `CodexHookTrustProbe` 产品默认 3 秒边界不变。

---

## Codex 真实拒绝与超时分类证据边界（v6.65.0 加固）

- 新增 `run/package/validate-codex-live-decision-evidence` 独立链路，不修改既有 Allow Once
  receipt。wrapper 只能在已挂载 T7 Shield 的固定根下建立随机、append-never、`0700` 包，禁止
  调用 classification-only 模式伪造 accepted 输出；失败目录保留但不能出现 `ACCEPTED`。
- session 分类固定为且只能为四种：`explicit_island_deny`、`neutral_timeout_fallback`、
  `sandbox_rejection`、`interrupted_attempt`。`turn_aborted`、`<turn_aborted>` 或
  `aborted by user` 优先判为中断；非交互 `source=exec`、缺少 `require_escalated`、未进入 pending
  cell 或出现 sandbox/operation-not-permitted 只能判为 sandbox rejection；90 秒及以后才返回的正常
  拒绝只能判为 neutral timeout fallback。后三类永远不能进入 accepted packager。
- `explicit_island_deny` 必须来自 `Codex Desktop + source=cli + thread_source=user`，包含精确外部
  proof prompt、唯一精确 command、审核过的旧/当前 justification、`10,000 ms / 1,000 或 2,000
  token` 请求边界、同 cell 最多四次有界 wait、1–89 秒内明确 denial、唯一
  `DENIAL_ROUND_TRIP_COMPLETE` 与 task-complete，且全程不存在 turn abort、sandbox violation 或
  成功 proof。`workdir` 可省略并严格继承 session workspace；一旦显式提供就必须为非空绝对路径且
  realpath 与 workspace 相同。
- Codex 当前可能把 `exec_command` 参数留成严格 JSON，也可能留成 JavaScript object literal。验证器
  绝不 `eval`：fallback parser 只接受 `cmd/workdir/sandbox_permissions/justification/yield_time_ms/
  max_output_tokens` 六个无重复字段、两空格缩进、规范逗号，以及 JSON string 或十进制非负整数。
  表达式、函数调用、嵌套结构、未知/重复字段、畸形字符串一律拒绝且不能产生副作用。
- proof 路径必须绝对、规范、字符受限、父目录真实且稳定，并位于 session workspace 外。分类前、
  打包前以及写入 `ACCEPTED` 前都必须 `lstat` 得到 ENOENT；包内只保留路径 SHA-256、检查时间与
  `result=absent`，不保存路径本身。证明文件存在、父目录 device/inode 漂移或最终检查失败均拒绝。
- 同一 session 必须在稳定只读 SQLite 中只有一条 completed Codex row，时间落在 session 边界附近；
  App 版本/Bundle/signature、CLI、session、SQLite、两个脚本层与 wrapper 全部绑定哈希。视觉门固定为
  `waiting,deny,running`，只是一项有名称的人工复核，不冒充像素/AX 自动识别。
- accepted 包精确包含两张 JPEG、固定 11 行 transcript、一条脱敏 task record、
  `PROOF_ABSENCE.txt`、metadata、public receipt、`ACCEPTED` 与完整 `SHA256SUMS`。原始 JSONL、SQLite、
  prompt、reasoning、command/path 均不复制；链接、多硬链接、可写/额外/超限文件、字段顺序、哈希、
  版本或分类漂移均失败关闭。
- 拒绝回执只接受两种逐字审阅结构：旧客户端的完整 `Permission request denied by user` 终止输出，
  或当前客户端数组输出中逐字绑定同一 reviewed command、`/bin/zsh -lc` 与
  `CreateProcess { message: "Rejected(\"Denied in Dev Island.\")" }` 的失败正文。宽泛
  denied/rejected 文本、不同命令或缺失 wrapper 结构均不得作为显式岛内拒绝。
- Security gate 的合成正例和攻击夹具必须覆盖四类分类、strict JSON 与受限 JavaScript 两种真实格式、
  executable expression/duplicate field 零执行、已存在 proof、session symlink，以及包内链接、权限、
  extra file、classification/absence/JPEG/checksum/receipt 伪造。真实样本
  `01a0517c…` 固定为 `sandbox_rejection`，`01a0517d…` 与 `01a0517e…` 固定为
  `interrupted_attempt`；不得把 TUI 中曾出现 native prompt 当成 neutral-timeout accepted 证据。
- 已有一条解锁状态下的真实 Codex session 在岛内按下 **拒绝**，40 秒内正常恢复 Running 并完成；
  proof 始终不存在，DB/截图/App/CLI/session/脚本哈希一致，T7 wrapper 已产出 accepted 包。仓库只签入
  脱敏 `docs/CODEX_LIVE_DECISION_RECEIPT.txt`；该事实仍只证明此 action/session，不替代 timeout、
  native fallback、其他 Agent、clean tag、Developer ID、公证、Sparkle 或商业 owner 审批。
- 聚合 Security gate 必须直接要求并验证该 checked-in receipt，因此 CI 与 tag Release 共用相同
  真实证据门；缺失、链接/多硬链接、不安全权限、timeout/rejected 伪装、版本/哈希漂移、CRLF 或缺失
  末尾 LF 均由独立夹具拒绝。只验证合成 package 而不检查真实 receipt 不满足本契约。

---

## Manus 验收编译输入闭包（v6.23.0 加固）

- `generate-manus-live-build-inputs.rb` 必须递归枚举 `IslandCore/Sources/IslandCore` 与
  `IslandCoreCLI/Sources/IslandCoreCLI` 的全部文件，而不是维护容易漏项的手写列表。两个 target
  只允许普通非链接 `.swift`；新增 Swift 文件自动进入 manifest，未知扩展、symlink/device、
  错误 owner、多硬链接、group/other 可写、单文件超过 4 MiB 或遍历超过 1,024 项全部失败。
- 固定输入还必须覆盖 `Package.swift`、`Package.resolved`、`VERSION`、版本验证器、transcript
  验证器、build-input 生成器与 wrapper 自身。所有文件通过 `O_NOFOLLOW` descriptor 锚定
  device/inode/owner/mode/nlink/size，读取前后与路径最终复验一致后才计算 SHA-256。
- `Package.resolved` 只接受 schema 3、1–256 个唯一规范 identity、完整 40 位 revision 与有界
  version。SwiftPM `workspace-state.json` 的 source-control dependency 集合必须与 pins 精确相等，
  每个安全 subpath/revision 逐项匹配；checkout 必须位于 T7 scratch 的普通非链接私有目录。
- 每个 dependency checkout 使用固定系统 Git、`env -i`、关闭 fsmonitor 和 hooks 复核 HEAD；
  tracked/untracked change、任意 ignored local file、Git submodule 或 HEAD/revision 漂移全部拒绝。
  这使远端 commit SHA 成为依赖源码内容地址，同时防止 SwiftPM 复用被本机改写的 checkout。
- 首次运行允许先用 `--only-use-versions-from-resolved-file` 在 T7 materialize 依赖；只有 bootstrap
  成功后才生成 `BUILD_INPUTS_BEFORE_BUILD.json`，随后再次执行 reviewed build。构建结束必须重生
  `BUILD_INPUTS_AFTER_BUILD.json` 并逐字节相等；`Package.resolved` 不得被自动重写。
- `TOOLCHAIN_BEFORE/AFTER_BUILD.txt` 同时绑定机器架构、Swift/Xcode/macOS 版本、解析后的
  `swiftc` SHA-256、SDK path 与 `SDKSettings.json` SHA-256。工具链漂移与源码/依赖漂移同样禁止
  进入 CLI 执行或 `ACCEPTED`。
- 正向夹具必须证明新增本地 Swift 文件改变 manifest；负向夹具至少覆盖本地 symlink、可写源码、
  target 内未知文件、dirty checkout、ignored dependency file、revision mismatch、链接
  `Package.resolved` 与链接 workspace state。静态文本命中不得替代真实临时 Git checkout。

---

## GitHub Workflow 内嵌 Shell 语法边界（v6.24.0 加固）

- PR CI 与 tag Release 的每个 `run:` step 必须经过 safe YAML 解析后逐项验证，不能用全文正则、
  注释命中或一次手工 tag 运行代替。`run` 只接受 1 byte–256 KiB 的 UTF-8 非空字符串；当前
  macOS workflow 只允许默认 Bash 或显式 `bash`/`/bin/bash` shell，其他 shell 在建立对应
  parser/fixture 前保持失败关闭。
- Workflow 本身通过 `O_NOFOLLOW|O_NONBLOCK` descriptor 读取，只接受当前用户拥有、单硬链接、
  不可 group/other 写、1 byte–1 MiB 的普通文件。读取前后 device/inode/owner/mode/nlink/size
  必须稳定；symlink、hard link、可写权限、NUL、无效 UTF-8、YAML alias 或危险类型全部拒绝。
- 语法验证只把完整 `${{ ... }}` GitHub expression 替换为固定非敏感占位符，再使用最小环境的
  `/bin/bash -n` 从 stdin 解析；不得执行 step、展开命令替换、读取 Secret 或调用仓库命令。
  未闭合 GitHub expression、Bash `if`/引号/heredoc 等语法错误必须在真实 tag、依赖解析和
  Release 凭据加载前失败。
- PR CI 的第一个 repository `run` step 与 tag Release 的 `Repository release gates` 都必须
  同时验证 `ci.yml` 与 `release.yml`，且调用位于 `Package.resolved` 检查、SwiftPM manifest
  求值和测试之前；tag 路径还必须早于凭据预检。Release foundation 必须运行独立攻击夹具，
  至少覆盖重复未闭合 `if`、未闭合引号、非字符串 `run`、未知 shell、未闭合 expression、
  可写文件、hard link 与 symlink。
- 该边界只证明 reviewed YAML 中 Bash step 的静态语法和文件输入安全；它不验证 GitHub expression
  业务语义、命令运行成功、runner image、远端 Actions 策略、tag 权限或 branch protection。
  完整商业 Release 仍需真实远端 CI/tag、签名、公证、Gatekeeper、资产与 provenance 验收。

---

## GitHub Workflow YAML 结构歧义边界（v6.25.0 加固）

- 在 `YAML.safe_load` 生成可能已经折叠重复键的 Ruby Hash 之前，验证器必须先遍历 Psych AST。
  输入必须包含 exactly one YAML document；空文档、多文档、alias、非标量 mapping key 与显式
  tagged key 全部失败关闭。
- 每层 mapping 同时记录原始 scalar 值和与 Psych safe-load 一致的受限类型+值身份，
  因而既拒绝 plain `on` / quoted `"on"`、两个 `run`，也拒绝解析后会碰撞的 `on` 与 `true`。错误只报告
  line 坐标，不回显 key、脚本或 Secret。
- AST 遍历固定最多 20,000 个 AST node、128 层 nesting；workflow 与单 step 的既有 1 MiB /
  256 KiB 上限继续生效。descriptor 读取前后除 device/inode/owner/mode/nlink/size 外，还必须
  比较 `mtime` 与 `ctime`，同尺寸并发改写不再被视为稳定输入。
- 攻击夹具从 8 类扩展到 15 类，新增“损坏脚本藏在前一个重复 `run`”、plain/quoted 同名 key、
  `on`/`true` resolved collision、第二个 YAML document、非标量 key、过深 nesting 与 node 洪泛。
  Release foundation 同时固定 AST 资源上限、metadata 稳定字段与低基数拒绝原因。
- 该边界关闭的是本地 safe-YAML 解释歧义；它仍不替代 GitHub 自身的 workflow schema、
  expression 运行时、真实 runner、分支/标签权限和管理员仓库策略验收。

---

## GitHub Workflow 有效 Shell 解析边界（v6.26.0 加固）

- 每个 `run:` 的 shell 必须按 GitHub 的继承优先级解析：
  `step > job defaults > workflow defaults > macOS 默认 Bash`。只读取 step 上的 `shell` 会漏掉
  `defaults.run.shell`，不得作为发布门禁。
- workflow/job 的 `defaults` 与 `defaults.run` 若显式存在必须是 mapping；`shell` 若存在必须是
  string。畸形结构、null/list/number、expression 与未知 shell 都失败关闭，不能通过 `.to_s`
  或忽略 defaults 静默降级。
- 当前审核集合只包含精确 `bash` 或 `/bin/bash`。`bash -c ...`、`bash {0}`、前后空白、换行、
  参数和任意自定义 template 即使以前缀 `bash` 开头也不在集合内，因为 template 自身可能携带
  未出现在 `run:` 正文中的 runner 命令。
- 验证器必须在使用继承值前先校验所有显式 workflow/job default；step 显式 shell 再按相同
  allowlist 校验。正向夹具覆盖 workflow → job → step 三层审核值，负向夹具覆盖 Bash command
  template、workflow 非 Bash default、job template default、畸形 defaults 与非字符串 step shell。
- 攻击夹具因此从 15 类扩展到 20 类。该静态边界仍不执行命令，也不证明 Bash fail-fast 参数、
  GitHub expression 业务语义或 runner 命令最终成功。

---

## 仓库脚本无执行语法闭包（v6.27.0 加固）

- Bash 会按完整 compound command 分段读取；真实临时脚本证明文件后半段存在未闭合 `if` 时，
  前半段写 marker 的命令仍会先执行，随后才 exit 2。Release 因此不能把“最终执行时自然报
  syntax error”当作无副作用保护；Ruby 虽会先整体编译，也进入同一预检闭包。
- `verify-repository-script-syntax.rb` 必须递归覆盖 `scripts/` 下全部 `.sh` / `.rb`。当前闭包是
  55 个 Bash 与 28 个 Ruby（包含验证器和夹具自身）；新增同扩展脚本必须自动进入，不维护
  容易漏项的手写列表。脚本总数最多 256，树最多 4,096 项，单文件最多 1 MiB。
- `scripts/` 全目录树拒绝 symlink、特殊文件、错误 owner 与 group/other 可写目录；脚本使用
  `O_NOFOLLOW|O_NONBLOCK` descriptor，只接受当前用户、普通、单硬链接、不可 group/other 写、
  可执行、有效 UTF-8、无 NUL 的文件，并在读取前后比较 dev/ino/uid/mode/nlink/size/mtime/ctime。
  全部目录 metadata 在解析结束后再次复验。
- `.sh` shebang 必须精确 `#!/usr/bin/env bash`，内容仅通过最小环境 `/bin/bash -n` stdin；
  `.rb` shebang 必须精确 `#!/usr/bin/env ruby`，内容仅通过最小环境 `/usr/bin/ruby -c` stdin。
  不从路径再次读取，不执行脚本，不回显 parser stderr 或源码正文。
- CI 的首个 repository `run` 与 tag 的 `Repository release gates` 都必须先完成两个 workflow
  验证，再运行仓库脚本闭包，随后才允许 Package/SwiftPM 解析；tag 还必须早于发布凭据加载。
- 正向夹具包含会写 marker 的合法 Bash/Ruby 内容并证明 marker 均不存在。11 类负向夹具覆盖
  Bash/Ruby 后置语法错误、unreviewed shebang、无执行位、可写权限、hard link、file/directory
  symlink、超限、NUL 与无效 UTF-8；Bash 损坏夹具同时证明前置 marker 未执行。
- 该闭包只证明仓库 Bash/Ruby 文件在冻结输入下可完整解析且预检无副作用；不证明脚本命令、
  Swift 脚本、外部工具、网络、runner image、签名、公证或发布结果成功。

---

## Swift 脚本 stdin-only Parse 闭包（v6.28.0 加固）

- `scripts/` 全量闭包必须同时包含 `.swift`，当前总数为 55 Bash + 28 Ruby + 10 Swift。
  `scripts/release/generate-sbom.swift` 会在 CI/tag 真实执行，其他品牌、菜单图标、声音与显示
  会话脚本也不得留在发布前语法盲区。
- Swift 文件继续使用同一 descriptor owner/type/mode/nlink/size/UTF-8/NUL 与目录稳定性边界；
  因 workflow 通过 `swift file.swift` 调用，Swift 文件不强制 executable。若首行存在 shebang，
  必须精确 `#!/usr/bin/env swift`；无 shebang 的普通 Swift 源也允许 parse，其他 `#!` 拒绝。
- 冻结字节只通过最小环境 stdin 交给 `/usr/bin/swiftc -parse -`。该模式不 type-check、link 或
  执行顶层代码；真实带 `Data.write` 副作用的正向夹具 exit 0 且 marker 不存在。
- Swift 后置损坏 `func` 夹具必须以固定 syntax 类别失败，且前置 marker 不存在；错误 shebang
  也失败。仓库脚本负向夹具由 11 类扩展为 13 类，三语言正向副作用均保持零执行。
- CI/tag 调用位置不变，因此三语言闭包仍在 Package/SwiftPM 解析前，tag 仍在发布凭据加载前。
  该 parse-only 证据不证明 Swift 脚本可 type-check、导入模块、运行或产生正确业务输出；实际
  SBOM 生成仍由后续 Release foundation、确定性双生成与资产门禁验证。

---

## 固定 create-dmg 发布工具边界（v6.88.0 加固）

- Tag Release 不得在签名证书或任何发布 Secret 加载后执行可变的 `brew install create-dmg`。
  `Repository release gates` 全部通过后、`Validate release credentials` 之前，必须仅由
  `scripts/release/prepare-pinned-create-dmg.sh` 准备工具。
- 上游输入固定为 `create-dmg` 1.3.0 的精确 commit
  `a2b71d0fda6d0df2a86dc7f67082d4d73e84c59f`；codeload 归档必须同时匹配 48,371 bytes 与
  SHA-256 `36577b966f16c12dd78d5bb5107c2ae3d069b044226b6ebbffa6a434ce142d0a`。
  同一个 `RDONLY|NOFOLLOW|NONBLOCK` descriptor 必须先完成 SHA-256，再 rewind 给 gzip/tar；
  size/hash 通过前不得调用 gzip/tar 等归档 parser，读取前后与路径复验的
  device/inode/owner/mode/nlink/size/mtime/ctime 必须一致。
- 归档形状固定为 28 个 tar record：首个且唯一的 global PAX record 必须逐字节绑定上述 commit，
  随后恰好 27 个 filesystem entry（17 个普通文件、10 个目录）。完整路径/type/size/count、
  74,666 filesystem logical bytes、74,718 total logical bytes、尾部零 padding 与四个 runtime
  文件 SHA-256 都必须精确匹配；link、special type、额外 PAX、路径逃逸、重复项和尾随 compressed
  data 全部拒绝。该 archive validator 必须在 tar 解包前运行，并在解包后、unlink 前再次运行。
- 归档只允许向 owner-only runner 临时目录解出主脚本、`.this-is-the-create-dmg-repo` sentinel、
  `support/template.applescript` 与 `support/eula-resources-template.xml`。最终闭包只能包含这
  4 个文件与 `support` 目录；目录固定 `0500`、主脚本 `0500`、其余文件 `0400`，并验证
  owner、普通文件/目录类型、单 hard link、每文件 SHA-256 与 `--pure-version == 1.3.0`。
- 四个 runtime digest 必须写入与 tool root 相邻、精确 369 bytes 的只读
  `runtime.SHA256`，其 SHA-256 固定为
  `35565e6e5d1086014d94fdddd246b8daa4b33bf3d6b9b49a1a9dac2d3a57526f`。Prepare step 只通过
  `GITHUB_OUTPUT` 传递由 `mktemp` 生成的绝对 `root`、`executable` 与 `manifest`，不得映射
  任何 `${{ secrets.* }}`；Package 内 runner 必须用 no-follow descriptor 重新绑定 manifest、
  目录闭包、metadata 和四个文件字节，并直接消费 verifier 返回的完整 frozen byte closure，不能
  在验证返回后重新打开 `${CREATE_DMG_EXECUTABLE}` pathname。
- `run-pinned-create-dmg.rb` 只允许 `--executable == File.join(root, "create-dmg")`，该参数只绑定
  workflow output，不得用于 reopen。它必须对 exact upstream bytes 做唯一的 support-discovery、
  AppleScript template 与 EULA template 三处变换，并将派生脚本固定为 22,095 bytes、SHA-256
  `46644c8da0d7eb1258e3ef05dd72967ca270d698df28d2aa6abd9402205e5beb`。派生脚本与两份 support
  resource 必须在 unlink 后才写入 owner-only anonymous FD，复验 `nlink == 0`、mode/size/bytes/hash，
  关闭 close-on-exec 后才以 `/bin/bash /dev/fd/N` 启动；support 也只能从继承 FD 完整读取。
- execution-boundary 夹具必须在 verifier 返回瞬间原子替换整个旧 tool 目录，并同时证明 runner
  仍输出审核过的 `1.3.0`、旧 pathname 已执行恶意 marker、两个 support FD 在 Ruby exec 后可由
  Bash 完整读取且 hash 匹配；错误 executable output、残余 resource pathname 或变换脚本语法失败
  都必须 fail closed。
- App 签名 keychain 只覆盖 App build、Developer ID codesign、公证/staple/验证和 notarized
  Production launch smoke。smoke 成功后必须立即删除该 keychain，并以 `security find-identity`
  确认同一个 `SIGNING_IDENTITY` 已不可访问；在此之前不得进入第三方 DMG packaging。
- 第三方 `Package DMG` 必须是完全无 Secret 的独立 step，`env` 精确只有上述三个 create-dmg
  output。它通过 `/usr/bin/env -i`、固定系统 PATH、`LC_ALL=C` 与私有 HOME/TMPDIR 执行上述
  descriptor-bound runner；直接执行 `${CREATE_DMG_EXECUTABLE}` 必须由结构化负向夹具拒绝。
  该命令非零必须失败，既有普通文件或 dangling symlink 均不得
  作为输出；新 DMG 还需通过 owner/nlink/mode 与 `hdiutil verify`。unsigned DMG SHA-256 只经
  `unsigned_dmg` step output 传递，后续签名前必须重新匹配同一普通、单链接、`0600` 文件。
- `Package DMG` 成功后才可重新导入同一 P12；`Setup DMG signing keychain` 必须证明新发现的
  `DMG_IDENTITY == SIGNING_IDENTITY`，随后独立 `Sign + notarize DMG` 才可接收 Apple 公证凭据。
  DMG codesign、公证、staple 与验证全部成功后，必须在 ZIP、Sparkle、attestation 与 GitHub
  Release action 之前立即删除第二个 keychain，并再次证明该 identity 已不可访问。最终
  `if: always()` cleanup 只是失败路径兜底；可变 Homebrew formula 或 PATH fallback 不得重新
  进入工作流。
- 该边界约束的是 tag runner 的第三方打包工具字节与凭据时序。它不证明 Finder AppleScript、
  `hdiutil`、codesign、公证或生成 DMG 的内容正确，也不证明 GitHub 远端策略、Developer ID
  真实凭据或已发布资产已验收；这些仍由后续 Release 资产、签名、远端控制与人工发布验收闭合，
  不得据此宣称产品已经完整商业可发布。

---

## App 构建输出与原子发布边界(v6.18.0 加固)

- `BUILD_DIR` 是允许 QA 指向 T7 的外部输入，但不能因此成为递归删除入口。构建前必须经
  `app-build-output-boundary.rb prepare` 解析为当前用户拥有、非链接、不可 group/other 写的
  最终目录，同时验证直接父目录；禁止文件系统根、仓库/祖先、仓库内 `build/` 之外的位置、
  缺失多级父目录和不安全目录。相对路径固定以仓库根为基准，外部 T7 绝对路径继续支持空格。
- App 必须先在 `BUILD_DIR/.dev-island-build.*` 的 `0700` 私有 sibling 中完整组装、依赖闭包
  验证并签名；最终 `BUILD_DIR/Dev Island.app` 在此之前不得删除或出现半成品。发布 helper
  只接受精确 production/Performance QA Bundle ID、`APPL`、`IslandApp` executable、owner/mode/
  nlink 安全的 plist/可执行文件和完整有效签名。既有目标若是 symlink、普通文件、冒名 App、
  未签名/损坏 App 或错误 owner/mode，必须在任何 rename 前失败并保留原字节。
- 替换一个已验证的旧 Dev Island 时，旧代际先在同目录原子 rename 到随机私有 backup，
  新代际再同文件系统 rename 到最终名，并在每个边沿同步目录 metadata、复核 inode 与签名；
  中途失败优先恢复旧代际，无法证明恢复安全时保留两代路径供人工恢复，不做进一步删除。
  成功后才删除已验证 backup 和空 staging root。`build-app.sh` 禁止恢复对最终 `${APP}` 的
  直接 `rm -rf`。

---

## 决策响应回执与 Animation Hitches 分段证据（v6.74.0）

- Action Request 的生产 response 仍必须先同步到 `TaskStore`/Agent，UI 回执不得增加 Hook 延迟。
  但对应 session 的回执占位必须在同步移除 request 之前以无动画 transaction 建立，防止中间状态
  构造完整 `TaskCard`。response 返回 false 时必须无动画删除同一 receipt ID；成功时只允许保留
  既有 0.9 秒 UI cadence，新的同 session request 仍优先于回执。
- Performance fixture 的 decision marker 必须同时包含 monotonic `uptime=` 与 epoch `wallUnix=`。
  queued/resolved 各只允许一个，resolved 必须晚于 queued 且两者都必须落在 trace duration 内；
  `wallUnix` 对齐失败时只能使用声明更大 uncertainty 的旧日志 fallback，不能把估算写成精确对齐。
- `summarize-animation-hitches.rb` 必须分别读取 TOC、Animation Hitches、SwiftUI update 与
  Potential Hangs 导出，并分别报告 App-attributed frame、render/GPU-only frame、App update、
  root update row 与 hang。startup/resolved/steady/recording-tail 不得混算；trace 外数据必须显示
  excluded count。整段录制最大值不能替代 resolved interaction window 结论。
- XML 与日志输入拒绝 symlink、DTD/entity、缺失/循环 ref、负数或非有限 timing、重复/错序 marker；
  JSON 输出必须 exclusive create，拒绝预存在文件与链接。分析器自测和 Performance CI 静态门禁
  必须同时固定 marker 字段、回执预留顺序、stale rollback 与三类 response 共用路径。
- accepted 当前源码证据必须真实完成动作、精确命中本次 App、完整覆盖 resolved window，并保留
  raw trace、四份导出、App log、JSON 与 SHA-256。动作发生在 trace 外、命中 stale/idle 实例、
  锁屏未完成或只有旧源码的样本只能标为 rejected/incomplete/partial，不能升级为当前体验结论。
- 当前 Permission Deny accepted trace 证明 resolved App update 从 132.257 ms 降至 21.238 ms，
  `>33/50/100 ms` 从 `2/2/1` 降为 `0/0/0`，54.802 ms interaction delay 消失；仍保留一帧
  34.722 ms App-attributed lifetime，因此契约不允许宣称“零慢帧”。Question 与 Plan 必须各自补齐
  fixed-source unlocked trace 后才能完成整组决策面帧级验收。

---

## 变更记录

| 日期 | 版本 | 描述 | Commit |
|---|---|---|---|
| 2026-04-24 | v1.0.0 | 初始版本 | `[S][contract] feat(store): initial TaskStore API` |
| 2026-07-28 | v1.1.0 | Claude Code 本地连接器(TaskStore API 不变) | `[S] feat(claude-code): local hooks connector` |
| 2026-07-28 | v1.2.0 | Codex 本地连接器:`CodexHooksInstaller`(API 形态同 `ClaudeHooksInstaller`,写 `~/.codex/hooks.json`),tasks 新增 `source == "codex"`,其余约定同 claude-code | `[S] feat(codex): local hooks connector` |
| 2026-07-29 | v1.3.0 | Cursor 本地连接器:`CursorHooksInstaller`(写 `~/.cursor/hooks.json`,扁平 entry + 顶层 `version: 1`),tasks 新增 `source == "cursor"`;仅订阅 fire-and-forget 事件(sessionStart / beforeSubmitPrompt / stop / sessionEnd),无 waiting 态;`stop.status == "error"` 映射为 failed | `[S] feat(cursor): local hooks connector` |
| 2026-07-29 | v1.4.0 | **契约冻结(J1/J2)**:新增 `TaskTransition` 结构与 `TaskStore.onTaskTransition` 回调(状态跃迁事件,通知投递用);新增 `TaskStore.jumpToTask(id:)`(app 级激活,失败回退 openTaskInBrowser 行为)。`openTaskInBrowser` 保持不变 | `[S][contract] feat: task transitions + jump-to-task` |
| 2026-08-03 | v1.5.0 | **契约冻结(J3)**:声明式连接器框架 — 新增 `LocalAgentRegistry` / `LocalAgentDescriptor` / `LocalHooksInstaller`(表驱动:设置行、hook 安装、服务器路由、跳回目标全部由注册表生成);三个旧安装器 enum 降级为兼容壳;三个旧连接器 actor 删除,统一为 `LocalAgentConnector`。`TaskStore` 公开 API 不变 | `[S][contract] feat: declarative local-agent framework` |
| 2026-08-05 | v1.5.1 | Gemini CLI 连接器提案；当前注册表未包含该连接器，仍列为 Roadmap Wave 1 | `[S][contract] proposal(gemini): deferred connector` |
| 2026-08-09 | v1.6.0 | **跨 agent 任务身份**:新增 `TaskIdentity(source,id)`、`AgentTask.identity`、source-aware open/jump API 与直接接收 `AgentTask` 的入口;旧裸 id API 保留兼容,遇到歧义拒绝执行;通知/列表/跳回统一使用复合身份 | `[S][contract] fix: source-aware task routing` |
| 2026-08-26 | v1.7.0 | **Codex / Claude Code 岛内审批**:新增 `AgentActionRequest` 队列、`TaskStore.pendingActionRequests`、`respond(to:decision:)`；两者的 `PermissionRequest` 均按各自官方 Hook 协议双向返回 Allow/Deny，未验证的交互继续保持 observe-only 或 lifecycle-only | `[S][contract] feat: verified bidirectional local approvals` |
| 2026-08-26 | v1.8.0 | **Claude Code 岛内问答**:新增结构化问题/选项/答案模型与 `respond(to:answers:)`；`PreToolUse` 精确匹配 `AskUserQuestion`，支持 1–4 个单选/多选、原生界面回退、严格答案校验与官方 `updatedInput` 响应 | `[S][contract] feat: answer Claude questions in island` |
| 2026-08-26 | v1.9.0 | **Gemini CLI Preview**:注册表新增 `geminiCLI`；五个低频 Hook 映射 lifecycle 与 `ToolPermission` Waiting，能力固定 observe-only；用户级配置 merge/更新/卸载沿用保守编辑器，真实 v0.57.0 验收前不得升级为已支持 | `[S][contract] feat: Gemini CLI preview connector` |
| 2026-08-26 | v2.0.0 | **本地监听器健康契约**:新增 `LocalHookServiceStatus`、`TaskStore.localHookServiceStatus` 与 `retryLocalHookService()`；私有 token readiness route 证明端口确由当前进程持有，端口冲突进入有界重试并可在 Settings 手动恢复 | `[S][contract] feat: observable local-hook health` |
| 2026-08-26 | v2.1.0 | **本地历史删除控制**:新增 `clearStoredTaskHistory()`；同一 SQLite 事务清空任务与进度表但保留当前 Running/Waiting 内存会话，Settings 必须经破坏性确认后调用并呈现失败状态 | `[S][contract] feat: clear persisted task history` |
| 2026-08-26 | v2.2.0 | **只读 Session History**:新增独立历史状态与 `refreshStoredTaskHistory()`；SQLite 任务主键从 vendor-local `id` 原子迁移为 `(source,id)`，本地 Agent 快照进入持久化；历史读取严格禁止写回 `tasks`、触发通知或参与灵动岛优先级 | `[S][contract] feat: source-safe local session history` |
| 2026-08-26 | v2.3.0 | **全局本地 Hook 清理**:新增 `LocalAgentHookMaintenance` 与 Settings 破坏性确认；全部配置先准备再写，中途失败做不覆盖外部编辑的安全回滚；单个/批量卸载均支持混合 handler 的手术式移除，损坏受管配置失败关闭 | `[S][contract] feat: transactional managed-hook removal` |
| 2026-08-26 | v2.4.0 | **Claude Code 计划审阅**:新增 `AgentPlanReview`、`.planReview` 请求/响应与能力标记；`PreToolUse(ExitPlanMode)` 在岛内渲染 Markdown，批准时无损回传完整注入输入，拒绝或原生回退遵循官方响应格式；异常与超限载荷失败中立 | `[S][contract] feat: review Claude plans in island` |
| 2026-08-26 | v2.5.0 | **精确终端/tmux 跳回**:受管终端 Hook 附带经过双重校验的宿主、TTY 与 tmux pane 元数据；`AgentTask.jumpContext` 仅在活跃内存存在；点击任务优先激活真实终端，tmux 通过无 shell 参数调用选择原始 window/pane，失败保持旧回退行为 | `[S][contract] feat: precise local session jump context` |
| 2026-08-26 | v2.6.0 | **本地只读用量/额度基础**:新增内容隔离的 Codex 数字快照模型与有界 rollout reader；Settings 默认关闭、按需刷新、不联网、不读取 Keychain，不存在或过期数据明确显示且不推测额度 | `[S][contract] feat: opt-in local usage insights` |
| 2026-08-26 | v2.7.0 | **Qwen Code Preview**:固定 v0.22.0 官方 Hook 契约；新增七类低频状态、双向 PermissionRequest、毫秒级 Hook timeout、Preview UI 标签、官方 Logo、配置安全/回环测试与真实 CLI 验收门禁 | `[S][contract] feat: Qwen Code preview connector` |
| 2026-08-26 | v2.8.0 | **GitHub Copilot CLI Preview**:固定 v1.0.80 与官方 Hook reference；独立 version-1 用户 Hook 文件订阅六类低频状态，权限/输入提醒固定隐私文案且 observe-only；增加官方 Copilot mark、配置保全、真实 command→loopback 测试与验收门禁 | `[S][contract] feat: Copilot CLI preview connector` |
| 2026-08-26 | v2.9.0 | **Kimi Code CLI Preview**:固定当前 npm v0.38.0 默认 v2 Hook 契约；八类低频生命周期/权限注意力保持 observe-only；新增 parser 校验、字节保全的 TOML managed-block 编辑器，JSON+TOML Disconnect All 事务、官方 Logo、隐私/回环测试与真实 CLI 验收门禁 | `[S][contract] feat: Kimi Code preview connector` |
| 2026-08-26 | v3.0.0 | **商业 License 验证与断开式存储底座**:登记 `CommercialLicenseDocumentStore` 与错误模型；唯一公开导入路径强制 verify-before-save，共用 32 KiB 上限，保存到 `commercial_license_v1` 的 `WhenUnlockedThisDeviceOnly` 非同步 Keychain；App 仍零 trust anchor、零实例化、零收费路径 | `[S][contract] feat: fail-closed commercial license storage foundation` |
| 2026-08-26 | v3.1.0 | **休眠/唤醒监听恢复契约**:生产重试仍为 5 次与 5/10/15/20 秒；重试耗尽后系统唤醒可重新监听，健康监听器收到 wake health check 时保持幂等；加入毫秒级确定性恢复测试与 CI 防漂移门禁 | `[S][contract] test: prove local-hook wake recovery` |
| 2026-08-26 | v3.2.0 | **运行日志隐私与 Manus 传输崩溃加固**:Unified log 移除 key、ID、URL、路径、cloudflared 输出及原始 Error；Manus API 用低基数操作名记录状态，非 HTTP 响应失败关闭为 `invalidResponse`；设置页错误文案不再反射 provider 内容；CI 锁定以上边界 | `[S][contract] security: minimize runtime diagnostics` |
| 2026-08-26 | v3.3.0 | **Manus realtime 生命周期可靠性**:进程与已注册 webhook 组成原子健康状态；注册/URL/wake/heartbeat 失败清理 transport 并显式降级 polling-only；polling 成功不得伪装 realtime connected；生命周期代际删除晚到注册，加入确定性 actor 测试与 CI 防漂移门禁 | `[S][contract] fix: make Manus realtime recovery transactional` |
| 2026-08-26 | v3.4.0 | **Manus polling 生命周期可靠性**:`PollingFallback` 改为 actor + 代际取消；stop/restart 后抑制不响应取消的晚到 fetch，TaskStore 对 snapshot/status/webhook 做第二层 service-generation 校验；401 显式失效 key、断开连接并关闭 realtime；加入确定性回归与 CI 门禁 | `[S][contract] fix: suppress stale Manus polling callbacks` |
| 2026-08-26 | v3.5.0 | **Manus 账户配置事务**:Connect/Disconnect 独立 configuration generation，latest-operation-wins；换 key 先 detach/await 旧服务；Disconnect 改为 async throws，Keychain 删除失败仍停止网络但不谎报 credential 已移除；增加真实 TaskStore 并发、晚到快照、401 与删除失败测试 | `[S][contract] fix: serialize Manus account ownership` |
| 2026-08-26 | v3.6.0 | **Manus 官方 Webhook v2 协议**:按官方当前文档改为 `api.manus.ai/v2` 注册/删除/公钥、双 Header、时间戳+完整 URL+raw-body hash 验签、300 秒重放窗、event ID 去重与真实 `event_type/task_detail` 结构；旧猜测协议被测试拒绝，Release 仍由真实账号验收 gate 关闭 | `[S][contract] security: implement official Manus v2 webhook protocol fail closed` |
| 2026-08-26 | v3.7.0 | **注意力与审阅呈现语义**:Waiting/Failed 继续长期领先；Completed 在并发 Running 前只保留 15 秒结果窗口，之后回到活跃工作但不删除完成记录；Plan Review 保留标题、列表、段落与代码块结构；Action header 使用稳定本地 Session 指纹，不显示原始 vendor ID | `[S][contract] fix: preserve focus after transient results` |
| 2026-08-26 | v3.8.0 | **只读本地 Hook 健康诊断**:新增 registry-driven current/update-required/disconnected 快照；模型不含配置路径或内容，CLI、Welcome 与 Support 复用同一判断且不得产生配置写入 | `[S][contract] feat: expose privacy-safe local-hook health` |
| 2026-08-26 | v3.9.0 | **注意力队列与稳定排序**:人工请求按到达队列稳定置顶；Waiting/Running 心跳不得重排行，Completed 继续受短结果窗口约束；窗口级快捷键只归最早人工请求且 Escape 永远不作决策 | `[S][contract] fix: keep multi-session attention order stable` |
| 2026-08-26 | v4.0.0 | **Provider-neutral 商业激活核心**:新增脱敏有界激活码、无 endpoint transport 契约与 actor 激活服务；无 trust anchor 时 transport 零调用，latest-operation-wins/取消阻止晚到响应，所有文档只经 verify-before-save Keychain 边界，App 仍零实例化 | `[S][contract] feat: add fail-closed commercial activation core` |
| 2026-08-26 | v4.1.0 | **Manus 真实验收工具安全边界**:CLI 改为显式子命令与 TTY 隐藏输入；checklist 区分 signed registration probe 和同运行任务生命周期；取消/超时/失败统一进入不取消清理，无法证明删除时要求人工复核；cloudflared 使用最小子进程环境，Release gate 保持关闭 | `[S][contract] security: make Manus live acceptance transactional` |
| 2026-08-26 | v4.2.0 | **人工介入界面去重与会话语言统一**:审批、问题与 Plan Review 在待处理时用单一决策面替代重复 TaskCard，同时保留安全 Session 指纹和会话标题；展开面板总数统一为 session(s)；Settings 导航与更新状态收敛为单行低噪音布局 | `[S][contract] polish: focus action surfaces and settings` |
| 2026-08-26 | v4.3.0 | **商业激活码秘密内存生命周期**:激活码从可复制且不清零的 `Data` 改为值拷贝共享的专用不可变缓冲区；最后引用释放时使用 `memset_s` 防优化清零，外部仍只有非逃逸 scoped bytes，商业模式继续保持零 trust anchor、零 transport、零 UI | `[S][contract] security: erase activation code memory on release` |
| 2026-08-26 | v4.4.0 | **Codex Hook 信任感知状态**:注册表新增 vendor-owned 激活要求；精确配置存在但 trust 无法由文件证明时使用 `configured`，Welcome、Settings、CLI 与 Support 不再误报 Connected，并固定 `/hooks` 人工确认边界 | `[S][contract] fix: distinguish Codex config from Hook trust` |
| 2026-08-26 | v4.5.0 | **Codex 官方 App Server 只读信任探针**:只执行 OpenAI 签名 App 内嵌二进制并有界调用 `hooks/list`；所有精确 Dev Island Hook 均启用且 `trusted/managed` 才从 `configured` 提升为 `connected`，失败与 schema drift 保守降级；原始输出不落盘、不记录并尽力清零 | `[S][contract] feat: verify Codex Hook trust read-only` |
| 2026-08-27 | v4.6.0 | **真实本地链路准备度预检**:新增显式 `local-live-readiness`；精确固定 Claude/Codex 实测版本，检查 managed Hook、Codex trust 与 challenge-response listener，输出仅低基数状态且不写配置；真实 Agent 会话仍保留人工验收门 | `[S][contract] feat: add read-only local live-readiness preflight` |
| 2026-08-27 | v4.7.0 | **OpenCode Preview**:固定 `1.18.23` 插件/Event 契约；七类隐私最小事件观察、1 秒 fail-open loopback、observe-only 权限注意力；新增完整文件 ownership、`0600`、symlink/超限/碰撞拒绝及 Disconnect All 删除回滚边界，真实 CLI 目录未修改且验收前不得升级 Stable | `[S][contract] feat: OpenCode preview connector` |
| 2026-08-27 | v4.8.0 | **Manus 入站内容与任务目的地边界**:API/Webhook 在进入 UI/SQLite 前限制响应、列表与展示字段，task URL 必须精确绑定 `https://manus.im/app/<same-id>`；Launch Services 二次验证 Manus 官方页或真实普通本地目录，文件/App/custom scheme/跨源与歧义 ID 均零调用 | `[S][contract] security: validate remote content and task destinations` |
| 2026-08-27 | v4.9.0 | **多 Agent 复合身份合并**:StateReconciler 的 polling/Webhook/本地 snapshot 全部使用 `(source,id)`；同 ID 的不同 Agent 独立，snapshot 只接受声明 source，重复身份稳定合并最新值，不再存在裸 ID 误更新或重复键崩溃 | `[S][contract] fix: isolate task state by composite identity` |
| 2026-08-27 | v5.0.0 | **岛内动作队列资源边界**:同步请求默认 90 秒/绝对 120 秒，全局 32 项/单会话 4 项；溢出中立回退且不保留 continuation；标题、消息、详情、问题和选项采用字符+UTF-8 双重限界并覆盖恶意 combining-grapheme | `[S][contract] security: bound local action queue resources` |
| 2026-08-27 | v5.1.0 | **本地会话与历史资源边界**:所有 Local Hook 共用身份/路径/展示文字限界；每连接器最多 128 个实时会话并优先保留人工阻塞；SQLite 打开和写入时确定性保留最新 5,000 个任务/20,000 条进度并清理孤立内容，活跃岛不受历史修剪影响 | `[S][contract] security: bound local sessions and persisted history` |
| 2026-08-27 | v5.2.0 | **SQLite 历史行内容信任边界**:新任务/进度按字段拒绝超限并保持批量事务原子；打开旧库时 SQL 侧清理异常类型/字节，历史读取在 materialize 前复用谓词；正常写入避免重复全表内容扫描 | `[S][contract] security: validate persisted rows before materialization` |
| 2026-08-27 | v5.3.0 | **SQLite 文件生命周期边界**:App-owned 最终目录/主库/sidecar 固定 `0700/0600`；链接、非普通文件、错误 owner 与多硬链接在 SQLite 访问前拒绝；目录+主库双 no-follow descriptor、`openat/fstatat` sidecar 操作与 device+inode 复验保护 schema、修剪和 Clear History 不被路径替换重定向 | `[S][contract] security: anchor private SQLite file ownership` |
| 2026-08-27 | v5.4.0 | **SQLite 运行期文件边界**:目录/主库 descriptor 与 Connection 同寿命；所有读写、修剪与 Clear History 前后复验，提交前漂移触发事务回滚，读取后漂移不返回内容；首次运行期失败关闭 store 并让后续调用持续 unavailable | `[S][contract] security: retain and enforce SQLite anchors at runtime` |
| 2026-08-27 | v5.5.0 | **Settings 主路径与微交互**:本地 Agent 分组固定领先可选 Manus，readiness 操作回到首屏；八个连接器副标题补齐审阅简中；Welcome/决策/设置按钮统一 hover/press 与 Reduce Motion，禁用按钮不再显示可点击指针，Quit 回归中性命令 | `[S][contract] polish: make setup local-first and interactions coherent` |
| 2026-08-27 | v5.6.0 | **Managed Hook 配置文件事务边界**:JSON/TOML/standalone plugin 共用 descriptor-backed 4 MiB/256 KiB 有界读写；安全解析配置目录 symlink，拒绝目标 symlink/hard link、非普通文件、错误 owner、不安全父目录与并发字节漂移；同目录私有临时文件、权限保留、file+directory fsync、原子 rename 与 snapshot-aware Disconnect All 回滚由攻击回归和 CI 固定 | `[S][contract] security: anchor managed Hook configuration writes` |
| 2026-08-27 | v5.7.0 | **Managed Hook 最终竞态闭合**:缺失目标继续使用排他 rename；已有目标改为原子交换后验证 displaced snapshot，删除改为 quarantine 后验证再 unlink；最终窗口中的外部替换会被无覆盖恢复，无法证明恢复安全时保留字节并失败关闭，确定性攻击回归与 CI 固定该 lost-update 边界 | `[S][contract] security: close managed config final races` |
| 2026-08-27 | v5.8.0 | **Cloudflared 有界子进程边界**:Quick Tunnel 启动改为独立持续 stderr drain、1 MiB 输出上限和不依赖 run loop 的硬 timeout/cancel；分片 URL 精确验证，成功后继续零保留排空；PATH 不再执行 `which` 且拒绝不安全 executable，停止在短 SIGTERM 宽限后 SIGKILL；5 项进程边界回归（其中 3 项启动真实子进程）与 CI 固定 | `[S][contract] security: bound cloudflared startup and shutdown` |
| 2026-08-27 | v5.9.0 | **tmux 跳回有界子进程边界**:移除 `Process.waitUntilExit` 与退出后才读 stdout 的死锁路径；共用 POSIX runner 在运行中 nonblocking drain、4 KiB 限界、monotonic deadline、独立进程组 TERM→KILL，tmux executable 解析后校验 owner/mode，子进程使用不含 HOME 的最小环境；挂起、忽略 TERM、无限输出与可写 executable 攻击回归由 CI 固定 | `[S][contract] security: bound precise tmux navigation` |
| 2026-08-27 | v6.0.0 | **本地 Codex Usage 文件资源边界**:候选扫描固定 8,192 entry 上限并仅保留 top-N，不再先累计完整目录；rollout 使用 `O_NOFOLLOW` descriptor 校验 owner/type/mode，以首次 `fstat` 锁定的 offset/length 执行 exact `pread`，并发增长不能突破 4 KiB–2 MiB 配置上限；增长、枚举压力与可写文件攻击回归由 CI 固定 | `[S][contract] security: bound local usage file reads` |
| 2026-08-27 | v6.1.0 | **Manus WebhookServer 所有权与健康边界**:本地服务必须在 2 秒内通过随机 loopback challenge 后才能启动 tunnel/注册远端 webhook；共享探针禁止 redirect/代理/Cookie/缓存并按精确 Content-Length 流式读取最多 256 字节；注册前后和 heartbeat 重验服务，失效即删除 webhook、停止进程并降级 polling-only；端口占用、启动失败与运行中死亡回归由 CI 固定 | `[S][contract] reliability: prove local webhook readiness before registration` |
| 2026-08-27 | v6.2.0 | **PR CI 脱敏诊断文件边界**:品牌资产纳入 11 道稳定门禁与首失败定位；checkout 不持久化 token，artifact 使用随机私有根；原始 security/test 日志以 no-follow descriptor 校验 owner/type/mode/nlink、精确有界 `pread` 与前后 metadata 稳定性，symlink/hard-link/超限/变化输入只产生 schema-v2 低基数 `sourceStatus`，不让诊断包消失 | `[S][contract] security: harden failed-run CI diagnostics` |
| 2026-08-28 | v6.3.0 | **本地 Agent 双向 Hook 顺序闭环**:同一同步 payload 的 lifecycle snapshot 必须 await 提交后才能排队 action，消除 Allow/Deny 后旧 Waiting 晚到覆盖 Running 的竞态；路由逐字绑定 descriptor source，并在 lifecycle 可解码时绑定同一 session；真实 loopback→TaskStore→Codex allow JSON 回归与错源/错会话拒绝由 CI 固定 | `[S][contract] fix: serialize lifecycle before local action decisions` |
| 2026-08-28 | v6.4.0 | **本地 Agent lifecycle 跨请求顺序与容量**:每个 source 使用单一有界 drain，pending passive 同 session 合并、跨 source 独立；队列固定 256，洪泛丢弃 passive，action 优先淘汰 passive/全 action 时中立失败；真实 HTTP 跨请求 barrier、串行/并行与容量回归由 CI 固定 | `[S][contract] reliability: bound and serialize local lifecycle delivery` |
| 2026-08-28 | v6.5.0 | **自动更新运行期状态与失败关闭**:Sparkle 改为 `startingUpdater: false` + throwing start；五态低基数状态机、单次启动、手动检查去重、失败控件隔离与 generation 晚到抑制由注入 runtime 回归固定，keyless build 保持零构造 | `[S][contract] reliability: make authenticated updater lifecycle observable` |
| 2026-08-28 | v6.6.0 | **自动更新发布私钥进程边界**:tag workflow 只经仓库包装器调用 Sparkle；私钥转入非导出缓冲后清空全部已知发布凭据环境，`env -i` 子进程只从 stdin 接收 key；真实 fake-generator 证明 child/parent env、argv/log 零泄漏，并拒绝缺 key、危险 tag 与 symlink generator | `[S][contract] security: isolate Sparkle signing secret from child environment` |
| 2026-08-28 | v6.7.0 | **Settings 控件节奏与视觉证据**:五个 switch 行统一为全宽左文案/右控件双列布局，跨中英文不再漂移；DEBUG 快照显式使用产品版本，新增 English 四页与简中六页当前源码证据，且不把静态截图误作 VoiceOver/动效验收 | `[S][contract] polish: align settings controls across languages` |
| 2026-08-28 | v6.8.0 | **本地 CLI 版本探针调度稳定性**:复现并拆分“快速退出 stdout/waitpid 竞态”与测试机调度延迟；新增 `check-failed`，将 spawn/timeout/超限/非零退出与真实版本漂移分离，避免瞬时负载误报兼容性复核；生产 2 秒边界不变，挂起测试继续 50 ms，快速回归使用 5 秒隔离预算且总耗时受限；PR CI 同一二进制额外执行 20 轮/240 子进程并保持诊断全量计数权威 | `[S][contract] reliability: distinguish probe failure from version drift` |
| 2026-08-28 | v6.9.0 | **本地准备度重试语义与视觉层级**:`check-failed` 不再伪装成“剩余设置项”，唯一失败时使用独立双语标题、静态 cyan ring 与单一 Check again CTA；已知 listener/安装/版本/Hook/trust 阻塞优先于 transient retry；新增双语当前源码截图与优先级回归，oversized-output 测试移除调度敏感的 1.5 秒假设 | `[S][contract] polish: distinguish retry from setup attention` |
| 2026-08-28 | v6.10.0 | **tmux 后台子进程清理调度稳定性**:生产 2 秒回退边界不变并新增直接回归；descendant/无限输出测试使用 5 秒隔离预算，避免把临时 fixture 的首次调度误作产品清理失败；PR CI 同一二进制追加 20 轮 descendant 清理，日志保持私有且不污染权威 XCTest 总数 | `[S][contract] reliability: isolate tmux cleanup from scheduler delay` |
| 2026-08-28 | v6.11.0 | **解锁性能证据与显示会话判定**:独立 CoreGraphics 探针在 lock key 省略时要求 console+login 双证明；确定性 fixture 覆盖 locked/unlocked/omitted/unknown，sampler 在 warmup、每秒样本和结束时持续复核并记录初末状态；四场景解锁 CPU/RSS、3 分钟展开态、Time Profiler 与真实截图首次形成可审计基线 | `[S][contract] reliability: validate unlocked performance evidence continuously` |
| 2026-08-29 | v6.12.0 | **连续开合帧节奏与 Instruments 隔离**:新增 20 会话 800 ms 连续开合夹具与异步 marker；Animation Hitches 按 update/render/GPU/compositor 分层留证；macOS Power Profiler 不支持时改用 Activity Monitor CPU/唤醒增量且禁止冒充电池结论；Leaks 仅给隔离 QA 主 App 配置 get-task-allow，Sparkle helper/XPC 与生产全部反向拒绝；锁文件构建与 T7 空格路径纳入门禁 | `[S][contract] performance: prove transition pacing with isolated instrumentation` |
| 2026-08-29 | v6.13.0 | **真实决策窗口焦点与可访问结构**:borderless 岛保持自动展开不抢焦点，仅直接点击可见轮廓后成为 key，收起释放；AX 窗口名固定为 Dev Island；问答草稿抽成确定性状态模型并完整覆盖单选/多选/Back/Submit；Increase Contrast 与 Reduce Motion 分支补齐，且明确 AX/截图不等于 VoiceOver 合规 | `[S][contract] accessibility: make island decisions keyboard-reachable without stealing focus` |
| 2026-08-29 | v6.14.0 | **本地 Hook 浏览器请求边界**:全部 `/hooks/<source>` 路由要求无 Origin 且携带精确 `X-Dev-Island-Hook: v1`；curl 与 OpenCode 插件统一生成，旧配置显示需更新；缺失/错误 Header、Origin-bearing 请求与未授权 CORS preflight 均保持 `{}` 且不交付 lifecycle/action | `[S][contract] security: require a non-simple header on local hook writes` |
| 2026-08-29 | v6.15.0 | **本地 Hook 跨用户授权边界**:每个监听 epoch 轮换 256-bit 随机凭据并常量时间校验；凭据只存在于 owner-only `0600`/128-byte Header 文件与瞬时内存，curl 通过 `-H @file`、OpenCode 有界读取，配置/插件/argv 均不含值；文件或随机源失败时拒绝启动无授权 listener，旧 epoch 凭据立即失效 | `[S][contract] security: authenticate local hook writes across macOS users` |
| 2026-08-29 | v6.16.0 | **SwiftPM 锁文件产物边界**:CI/Release 先证明 `Package.resolved` 已跟踪且非链接；完整测试与 Universal 双架构构建全部强制只用锁定版本，构建前后绑定同一 SHA-256；缺失、链接、空/超限、过期或构建中漂移均失败，离线双 tag 夹具证明默认 resolve 会改锁而强制模式保持原字节拒绝 | `[S][contract] security: bind tests and App artifacts to Package.resolved` |
| 2026-08-29 | v6.17.0 | **产品版本到发布产物边界**:新增共享 descriptor-backed `VERSION` 验证器并接入 App、CI/tag、Cask、清单及下载者工具；移除缺失时 0.1.0 回退，固定单行 numeric triple/权限/owner/nlink/大小，拒绝链接、前导零、suffix、多行与 sed/path 注入；prerelease 在单独冻结 Apple/Sparkle build-number 策略前保持 fail closed | `[S][contract] release: validate one canonical product version before build` |
| 2026-08-29 | v6.18.0 | **App 构建输出与原子发布边界**:移除对最终 App 的直接递归删除；BUILD_DIR 先固定 owner/mode/location，完整 App 在私有 sibling 暂存中验证签名后才 rename 发布；既有 symlink/文件/冒名或损坏 App 在任何替换前失败，已验证旧代际使用同目录 backup/恢复协议 | `[S][contract] release: stage and atomically publish verified App bundles` |
| 2026-08-29 | v6.19.0 | **Codex App Server stdio 进程边界**:Hook trust 探针移除 `Process`、reader thread 与 semaphore；POSIX 独立进程组用 nonblocking stdin/stdout、poll、monotonic deadline 和运行中 2 MiB 限界完成单次请求，提前退出不再白等，response/超时/超量均 TERM→KILL 完整 descendant group 并回收直接子进程 | `[S][contract] reliability: bound Codex App Server stdio lifecycle` |
| 2026-08-29 | v6.20.0 | **系统 sleep/wake 顺序屏障**:TaskStore 保留 Manus suspend task 并在 wake 前 await；power/service 双代际拒绝新 sleep、Disconnect 与 shutdown 后的晚到恢复，重复 wake 不重启 tunnel；4 项确定性竞态回归与 20 轮 CI 稳定性固定 | `[S][contract] reliability: serialize sleep before wake recovery` |
| 2026-08-29 | v6.21.0 | **Tag Release checkout 凭据隔离**:release checkout 禁止持久化或覆盖 token；safe-YAML 验证器在依赖解析与仓库代码前重验步骤顺序，唯一显式 GITHUB_TOKEN 严格限于最终 pinned publication action；6 类 credential 漂移与 symlink 攻击夹具由 Release foundation 固定 | `[S][contract] security: isolate release checkout credentials` |
| 2026-08-29 | v6.22.0 | **Manus 真实账号验收证据边界**:固定低基数 transcript 的 checkpoint/顺序/末行 accepted；no-follow 64 KiB 验证器拒绝链接、权限、注入与动态内容；T7 包装器绑定源码/二进制哈希、退出状态与顶层校验和，只有真实 CLI exit 0 + accepted validator 才能生成 ACCEPTED | `[S][contract] security: make Manus live acceptance evidence auditable` |
| 2026-08-29 | v6.23.0 | **Manus 验收编译输入闭包**:从手写关键文件哈希升级为 83 个 IslandCore/CLI Swift 源的自动完整枚举；Package.resolved 与 SwiftPM workspace/checkouts 逐项绑定 27 个 clean commit，ignored/dirty/submodule/revision 漂移失败；构建前后输入与 Swift/Xcode/SDK manifest 必须逐字一致 | `[S][contract] security: bind Manus evidence to the complete build-input closure` |
| 2026-08-29 | v6.24.0 | **GitHub Workflow 内嵌 Shell 语法边界**:safe-YAML 逐项提取 CI/Release 的 Bash `run` step，完整 GitHub expression 用固定占位符替换后以最小环境 `/bin/bash -n` 静态解析；descriptor 文件边界与 8 类攻击夹具拒绝语法、类型、shell、expression、权限和链接漂移，并在 tag 依赖解析/凭据加载前执行 | `[S][contract] release: validate every workflow Bash step before tagged execution` |
| 2026-08-29 | v6.25.0 | **GitHub Workflow YAML 结构歧义边界**:safe-load 前遍历 20,000-node/128-level Psych AST，只接受单文档、无 tag 的标量 mapping key；拒绝 plain/quoted 同名 key、`on`/`true` resolved collision、多文档/非标量 key 与结构洪泛，descriptor 稳定性增加 mtime/ctime，攻击夹具扩展到 15 类 | `[S][contract] security: reject ambiguous workflow YAML before shell validation` |
| 2026-08-29 | v6.26.0 | **GitHub Workflow 有效 Shell 解析边界**:按 step > job defaults > workflow defaults > macOS Bash 解析每个 run 的有效 shell；只允许精确 bash/`/bin/bash`，拒绝 bash 参数/template、非 Bash default、畸形 defaults、非字符串 shell，攻击夹具扩展到 20 类 | `[S][contract] release: validate the effective shell for every workflow run step` |
| 2026-08-29 | v6.27.0 | **仓库脚本无执行语法闭包**:依赖/凭据前 descriptor-backed 枚举 41 Bash + 14 Ruby；最小环境 stdin-only `bash -n`/`ruby -c`，目录与文件 metadata 复验，11 类夹具证明后置语法错误、链接/权限/大小/编码失败且无前置副作用 | `[S][contract] release: parse every repository Bash and Ruby script before execution` |
| 2026-08-29 | v6.28.0 | **Swift 脚本 stdin-only Parse 闭包**:仓库脚本闭包扩展为 41 Bash + 14 Ruby + 5 Swift；冻结 Swift 字节以最小环境 `/usr/bin/swiftc -parse -` 无执行解析，允许无 shebang 或精确 env-swift，Swift 副作用/后置语法/shebang 夹具把总攻击类扩展到 13 | `[S][contract] release: parse every repository Swift script before execution` |
| 2026-08-29 | v6.29.0 | **Debug graph 隔离与解锁交互闭环**:Debug Universal App 改用独立 `.build/app-debug`，拒绝未知 CONFIG，修复 production → DEBUG 同 scratch 的 SwiftPM 停滞；T7 隔离 home 下真实完成 Codex Allow Once、Claude 两题单选/多选/Back/提交、Save Panel 四路径及 Settings Dock policy 往返，明确不替代真实 CLI/VoiceOver | `[S][contract] reliability: isolate debug bundles and prove unlocked action flows` |
| 2026-08-29 | v6.30.0 | **产品级 Reduce Motion 空间静止契约**:bar↔panel 轮廓在 Reduce Motion 下改为无动画几何切换、hover 不再扩大 capsule，通用任务/图标按钮与 Welcome 连接动作统一移除 press-scale，仅保留短 opacity/颜色反馈；3 项纯策略回归、645 项全量测试与 Universal Debug QA 构建通过，锁屏下不宣称系统开关目视或 VoiceOver 已验收 | `[S][contract] accessibility: remove spatial feedback under Reduce Motion` |
| 2026-08-29 | v6.31.0 | **状态菜单实时摘要与隐私边界**:菜单首行、tooltip 与 VoiceOver value 共用注意力优先快照并明确追加总会话数；TaskStore 变化使用 Observation 事件驱动，最近完成仅安排一次到期刷新；AX 只暴露低基数健康状态，不含标题、Session ID、路径、URL 或原始错误。648 项全量回归、完整门禁与 Universal Debug QA 构建通过，真实菜单/VoiceOver 仍待解锁验收 | `[S][contract] polish: make status-menu state live, clear, and private` |
| 2026-08-29 | v6.32.0 | **Dock 重试与进程夹具调度隔离**:Dock policy 测试改为注入式确定性 scheduler，精确固定 16/32/64 ms 生产退避并在期望状态已应用时废弃旧 generation；Codex descendant/PID 夹具使用独立 5 秒调度预算而 production 默认仍为 3 秒，PID 未发布不再伪装成网络错误。Dock 50 轮/650 次与 Codex 5 轮稳定性、648 项全量回归通过 | `[S][contract] reliability: isolate scheduler-sensitive process and Dock regressions` |
| 2026-08-29 | v6.33.0 | **GitHub 仓库审计失败分类与诊断隐私**:在线 GET-only 审计不再把 connection reset 误报为管理员权限问题；network、authentication、administration read、rate limit 与 unexpected 使用固定低基数结果，raw stderr 只在 owner-only 临时目录内有界检查且永不回显。fake-gh 覆盖 success、reset、401/403/404、rate limit 与未知失败，并以 sentinel 固定零泄漏；PR/tag 共用安全门禁 | `[S][contract] reliability: classify GitHub audit failures without exposing diagnostics` |
| 2026-08-29 | v6.34.0 | **权威测试 SwiftPM 构建图隔离**:PR/tag 与诊断复现统一通过 `run-authoritative-tests.sh` 使用 `.build/tests-authoritative`；全量 648 项与后续 20+20+5+20 轮 `--skip-build` 共享同一二进制，不再接触开发者默认或 App/Performance scratch。fake-swift 精确固定 66 次调用、filter 分布和路径，workflow 直接 `swift test` 由门禁拒绝 | `[S][contract] reliability: isolate the complete authoritative test graph` |
| 2026-08-29 | v6.35.0 | **权威测试图单写者边界**:零字节 `0600`/单硬链接 lockfile 与非等待 BSD descriptor lock 覆盖 full suite + 65 次复用；并发第二入口在 Swift 前以单一低基数错误失败。真实暂停 fake-swift 的夹具证明竞争运行不执行命令、首运行释放后仍精确 66 次 | `[S][contract] reliability: serialize authoritative test graph ownership` |
| 2026-08-29 | v6.36.0 | **Welcome 编辑栏节奏**:固定 `32 + 264 + 28 + 404 + 32 = 760pt` 的无隐式余量布局，让 English 连接页标题从三行回归稳定两行，其余中英文 Welcome 页与右侧功能标本保持无裁切；几何单测与 CI 静态门禁固定常量和实际用法 | `[S][contract] polish: stabilize welcome editorial rhythm` |
| 2026-08-29 | v6.37.0 | **商业政策审批记录输入边界**:`O_NOFOLLOW` descriptor 有界读取固定 owner/mode/nlink/size 与前后 metadata，路径/父目录再绑定阻止替换；自定义 JSON object 拒绝根层和嵌套重复 key，18 类完整性、文件、语义与竞态夹具固定，当前政策仍保持 `required` | `[S][contract] security: anchor commercial policy approval input` |
| 2026-08-29 | v6.38.0 | **产品级 Increase Contrast 角色系统**:统一读取 SwiftUI/AppKit 系统状态，将 secondary/tertiary text、hairline、展开岛边界与 idle 点阵升级为标准/增强双态；必需安静文字标准态保持至少 4.5:1，增强态边界至少 1pt；39 组同尺寸双态快照、4 项策略回归、652 项全量与完整门禁通过，系统开关和 VoiceOver 真实验收仍待解锁 | `[S][contract] accessibility: extend Increase Contrast across the product` |
| 2026-08-29 | v6.39.0 | **三种 App 构建风味产物隔离**:Production、Performance QA 与 Debug 使用共享可执行文件 marker 矩阵，lipo 后立即验证实际二进制；固定 3 个 Performance + 3 个 DEBUG-only 标记及 18 类逐标记泄漏/缺失夹具，Bundle ID/plist 双向绑定且所有 App 构建路径由静态门禁强制调用 | `[S][contract] release: verify build flavor boundaries in final executables` |
| 2026-08-29 | v6.40.0 | **离线法律文件与签名 App 字节绑定**:Privacy/Terms 双语原文先经 descriptor、日期/结构与 10 类攻击夹具验证，再原样打包并逐字节回绑；Settings 在 Support 动作前提供离线阅读，运行时重复大小/类型/结构检查且链接只允许已审阅 mailto 与产品 origin，文档继续明确为待 owner/legal 审阅草案 | `[C][contract] feat: bundle verified offline legal review copies` |
| 2026-08-29 | v6.41.0 | **Welcome 最终决策页出口收敛**:前两页保留 Skip，最终通知决策页移除重复出口，只保留窗口关闭、Back 与唯一 Start 主动作；纯导航策略拒绝负页码/单页/最终页，改前改后三页同尺寸对比证明前两页逐字节不变 | `[C][contract] polish: simplify the welcome completion decision` |
| 2026-08-29 | v6.42.0 | **App 内法律资源 descriptor 原子读取边界**:运行时移除 resourceValues→Data 的 TOCTOU 路径，固定 no-follow/nonblocking descriptor、普通单链接文件、安全 mode 与 1–512 KiB；读取后双重绑定 descriptor/path 全 metadata，六类正常/攻击回归与 CI 反回退门禁固定 | `[S][contract] security: atomically read bundled legal resources` |
| 2026-08-29 | v6.43.0 | **PR CI hermetic App 真实启动与正常退出**:Performance QA 构建后以私有 CFFIXED home 启动最终 App，等待 readiness 并连续存活采样 8 秒；精确 PID AppKit terminate、5 秒退出界限与 status 0 进入同一 gate，锁屏 override 明确禁止用于性能宣称 | `[S][contract] reliability: launch and terminate the hermetic app in PR CI` |
| 2026-08-29 | v6.44.0 | **Performance 证据文件 descriptor 所有权**:CSV/App log/summary 在启动前以 umask 077 + 单次 noclobber exec 固定三个 0600 单链接 descriptor；device/inode token 全程回绑，分析器只读同 token 的 no-follow bounded pread 私有快照；预存在、symlink、并发 winner 与替换攻击夹具固定 | `[S][contract] security: atomically own performance evidence files` |
| 2026-08-29 | v6.45.0 | **Performance readiness App-log 原子读取**:readiness 轮询移除公共 App-log 路径 `awk` 重开，改为绑定 writer token 的 no-follow/nonblocking 1 MiB `pread` 私有快照；严格拒绝 FIFO/替换、malformed/duplicate marker、反向与超 5.5 秒 uptime | `[S][contract] security: atomically snapshot readiness App logs` |
| 2026-08-29 | v6.46.0 | **Performance 输入 App 私有快照与执行身份**:所选 QA App 的 executable/plist 以 no-follow descriptor 稳定哈希并在 strict deep 校验下复制到随机私有 sampler root；只有私有 Bundle 可验证和启动，来源与副本在启动前/正常退出后重新绑定，来源替换即使副本成功也失败且不发布 summary | `[S][contract] security: launch only a frozen Performance QA App snapshot` |
| 2026-08-29 | v6.47.0 | **PR CI Performance summary 进程内交付**:workflow 以带引号 command substitution 捕获 sampler 已验证 stdout；全部 smoke/哈希断言只读 shell 变量，禁止 sampler 退出后以 grep/sed 等重开 runner-temporary summary 路径，残留子进程替换 public file 不能篡改 CI acceptance input | `[S][contract] security: keep launch-smoke acceptance in process memory` |
| 2026-08-29 | v6.48.0 | **本地 listener 无副作用真实 transport 夹具**:新增随机 loopback 端口、内存随机授权与零 Agent route 的显式 CLI harness；challenge-response 与 stop 后不可达共同验收，底层 framework stderr 完全关闭。10 轮权威 CLI 回归固定五行低基数输出，真实 Claude/Codex 只读预检前后授权、Hook、SQLite 与 Keychain 文件指纹不变 | `[S][contract] reliability: verify local listener without touching user state` |
| 2026-08-29 | v6.49.0 | **App SwiftPM 外置 scratch 边界**:`DEV_ISLAND_SWIFT_SCRATCH_ROOT` 允许把三种固定 flavor graph 放到 T7；共享 boundary helper 在 SwiftPM 前拒绝仓库/祖先、`.build` 根、源码、symlink、不安全权限和缺失父目录，安全父目录下只创建 `0700` 子目录。默认 CI/tag 仍使用仓库 `.build`，避免 File Provider dataless 缓存让本机构建永久等待 | `[S][contract] reliability: validate external SwiftPM App scratch roots` |
| 2026-08-29 | v6.50.0 | **Production App hermetic 真实启动门禁**:精确参数+环境双重 opt-in 让冻结私有副本中的真实 Production UI 以 inert TaskStore 启动；岛与状态栏 readiness、8 秒逐样本无 socket/产品状态、精确 PID AppKit 正常 status 0 共同验收。PR 在 Universal 构建后运行，tag Release 在 App 公证后、DMG 前重复，锁屏样本明确禁止作为性能宣称 | `[S][contract] reliability: launch the real Production App without product services` |
| 2026-08-29 | v6.51.0 | **Settings Agent Hook 配置 I/O 主线程隔离**:单 Agent 扫描、全局 managed-Hook 汇总与 Enable/Update/Disable 全部经可测试 detached executor；初次 checking、refresh latest-wins、mutation 独占、晚到结果/旧 Codex trust 失效及写后实际状态复验共同防止卡顿和假 Connected，中英文忙碌/AX 文案同步固定 | `[S][contract] performance: move Agent configuration I/O off the main actor` |
| 2026-08-29 | v6.52.0 | **Plan Review Markdown 单次后台渲染**:65,536 字符/262,144 UTF-8 bytes 双上限，块级与 inline Markdown 解析移出每秒 TimelineView 重绘；request+operation generation、512 块 SwiftUI 上限、加载/不完整时禁用决策及始终可回 Claude 共同防止主线程停顿、晚到覆盖和截断误批准 | `[S][contract] performance: render Plan Review Markdown once off-main` |
| 2026-08-29 | v6.53.0 | **展开面板叶子时钟隔离**:移除包住 ScrollViewReader/LazyVStack/全部决策面的面板级 TimelineView；Running/Waiting duration 下沉到 TaskCard，终态行静止，请求 countdown 仅刷新 header，并在非 live 时暂停。5 项格式/调度回归与静态门禁防止整棵面板秒级重建 | `[S][contract] performance: isolate panel clocks to changing leaves` |
| 2026-08-29 | v6.54.0 | **Welcome 连接配置操作所有权**:初始扫描与 Add/Update/Update all 统一进入共享后台 executor；latest-wins refresh、surface 级 mutation 独占、离开失效与完整写后 snapshot 复验共同阻止旧扫描回跳、重复写入和假 Connected，批量更新只提交一次最终 UI 状态 | `[S][contract] performance: serialize welcome Agent configuration operations` |
| 2026-08-29 | v6.55.0 | **商业 License 单调代际与提交时有效期**:签名 payload 增加正整数 generation；同 License ID 的旧代际、同代异字节及高代际倒退 issuedAt 全部拒绝，过期旧文档仍保留 authenticated revision 下界，Keychain 比较写入在进程内串行；激活响应改为 commit 时重新取时钟，7 项攻击/竞态回归阻止跨启动回滚与在途过期绕过，商业模式继续零 trust anchor/零实例化 | `[S][contract] security: reject signed license rollback at commit` |
| 2026-08-29 | v6.56.0 | **Support 诊断导出 I/O 主线程隔离**:Hook 诊断读取与 Save 后 descriptor write/fsync/rename 统一进入后台 executor；单 surface operation ID 覆盖报告、Save Panel 与写入完成，离开后拒绝晚到回写；独立 feedback ID 防止相同文案的旧延迟误清新提示，静态门禁禁止 Settings 回退为同步导出 | `[S][contract] performance: isolate support diagnostics I/O and delivery` |
| 2026-08-29 | v6.57.0 | **Settings Agent 配置全局操作所有权**:唯一 Settings 顶层状态跨 pane 保持单 Agent 与 Disconnect All 互斥；operation ID+kind 拒绝晚到/错类完成，completion generation 统一重扫；全局移除经共享后台 executor 且只返回低基数结果，按钮禁用不再因切页失忆 | `[S][contract] reliability: serialize settings agent mutations across panes` |
| 2026-08-29 | v6.58.0 | **Manus 签名窗口重放与终态单调性**:event ID 保留到真实认证签名 expiry、更新签名延长窗口；1,024 个 live ID 饱和返回 503 而不驱逐，重复仍幂等 200；Completed/Failed 不再被旧 stopped/ask 拉回 Waiting | `[S][contract] security: fail closed on Manus replay-window saturation` |
| 2026-08-29 | v6.59.0 | **Manus replay 真实 HTTP transport 回归**:真实 Hummingbird listener + RSA-signed loopback POST 证明首次 200/一次 delivery、duplicate 200/零新增 delivery、饱和新 ID 503、最早 ID 未被驱逐；Production capacity 仍固定 1,024 | `[T][contract] test: exercise Manus replay saturation through live HTTP` |
| 2026-08-30 | v6.63.0 | **Codex 真实审批机器可验证证据**:T7 append-never 包绑定 no-follow Codex session、同 session SQLite completed 行、外部 proof、App/CLI hash 与三张人工复核截图；固定 transcript/receipt/checksum 和攻击夹具拒绝链接、权限、内容、版本与 accepted 伪造，Security/tag Release 不再只依赖 Markdown 声明；权威图 724 项与 20/10/20/5/20 稳定性闭合，immediate-exit fixture 统一 5 秒调度预算而产品 3 秒默认不变 | `[S][contract] security: make real Codex approval evidence auditable` |
| 2026-08-30 | v6.65.0 | **Codex 拒绝/超时证据分类**:新增四类互斥 session 分类，只有 90 秒前正常完成的真实岛内 Deny 可生成 accepted 包；严格 JSON 与受限 JavaScript object 均经无执行解析，proof 三阶段保持不存在，T7 包绑定 App/CLI/session/SQLite/脚本与两张人工复核图。合成包及攻击夹具已进入 Security gate，三条真实失败样本保持 sandbox/interrupted，解锁真实 Deny 与 receipt 仍明确 pending | `[S][contract] security: distinguish island denial from timeout and rejected evidence` |
| 2026-08-30 | v6.67.0 | **Codex 真实岛内拒绝证据闭环**:真实 Codex Desktop CLI session 在岛内 Deny 后 40 秒内恢复 Running、完成且 proof 始终不存在；当前客户端省略 workdir、2,000 token 与数组型 CreateProcess 拒绝回执按精确命令绑定解析，空/错 workdir 和篡改命令夹具失败关闭；T7 accepted 包与脱敏 receipt 已复验并由聚合 Security/tag gate 强制验证 | `[S][contract] security: bind real Codex island denial to auditable evidence` |
| 2026-08-30 | v6.69.0 | **Sparkle Ed25519 密码学闭环**:发布凭证以 stdin-only 私钥对固定 payload 真签并由配置公钥验签；离线资产门从 ZIP 内交付 App 提取 `SUPublicEDKey`，用 descriptor-backed CryptoKit 对完整 archive 与精确 feed prefix 真验签，拒绝 unrelated 64-byte 签名、prefix 篡改、App key 错配与 credential keypair 错配 | `[S][contract] security: cryptographically verify the complete Sparkle release chain` |
| 2026-08-30 | v6.70.0 | **Sparkle disposable old-to-new 真实闭环**:离线编译 pinned `sparkle-cli`，以随机 loopback、RFC fixture key 和一次性 v1/v2 App 真正完成 signed feed/archive 下载、解压、code-sign validity 与 bundle 替换；错 feed/archive/key 与破坏 App 签名四链失败关闭，随机偏好/cache 精确清零；不冒充 Developer ID/公证生产更新 | `[S][contract] release: exercise the real Sparkle updater before credentials` |
| 2026-08-30 | v6.71.0 | **普通测试图 Keychain 零副作用边界**:商业 License 与 Manus API-key 存储抽为注入式 backend；shipping 仍固定 `WhenUnlockedThisDeviceOnly` + 非同步 Keychain，普通 `swift test` 全部改用进程内存并由 Security gate 拒绝测试侧 `SecItem*`/生产静态入口。真实 Keychain 只允许在隔离账户/VM 的显式门禁中验收 | `[S][contract] reliability: keep ordinary tests out of the login Keychain` |
| 2026-08-30 | v6.72.0 | **岛内决策面一体化与响应回执**:移除模板化内层卡和常驻次级按钮底色；Permission/Question/Plan 在 Agent response 后显示 0.9 秒双语低噪音回执并回到 Running，保留请求优先级、键盘路由与 VoiceOver 聚合标签 | `[S][contract] polish: integrate decisions and acknowledge responses` |
| 2026-08-31 | v6.73.0 | **Codex Hook 信任旁路与激活指引**:真实复现 Continue without trusting 让审批留在 Codex 且 Hook 不运行；Settings/Live readiness 明确要求用户在 `/hooks` 审阅 Dev Island，禁止 App 自动修改 trust/config，timeout 正常回退继续保持待验收 | `[S][contract] reliability: explain and preserve Codex hook trust` |
| 2026-08-31 | v6.74.0 | **决策响应帧级分段与回执预留**:Instruments 分开统计 resolved App update/frame/GPU/hang 并以 wallUnix 精确对齐；先预留 receipt 再同步 response，消除瞬态 TaskCard 构造。Permission update 132.257→21.238 ms、54.802 ms delay 消失；Question/Plan 固定源码 trace 仍待解锁 | `[S][contract] performance: remove transient decision-card reconstruction` |
| 2026-08-31 | v6.75.0 | **商业激活 pre-provider loopback sandbox**:测试 target 以合成 Ed25519 key、随机 numeric loopback、真实 Hummingbird HTTP 和内存存储贯通生产 activation/verifier/store；未签名响应失败关闭，严格拒绝非精确本地 endpoint。shipping App 仍零 server/transport/endpoint/trust anchor/实例化，不构成 provider 或商业验收 | `[S][contract] test: exercise commercial activation over real loopback HTTP` |
| 2026-08-31 | v6.76.0 | **商业激活 transport 失败关闭矩阵**:真实 loopback 覆盖 code rejection、rate limit、5xx、未知状态、redirect 与超限 body；重定向目标零请求、provider 私有 body 不外泄、所有非成功路径零存储。该测试 transport 不得作为 production HTTPS/streaming 实现模板 | `[S][contract] test: harden commercial transport failure matrix` |
| 2026-08-31 | v6.77.0 | **商业激活真实 HTTP operation ownership**:取消不敏感的 bounded detached 请求确保签名 response 在 Cancel/Supersede 后真实晚到；显式取消仍零存储，旧/新双响应完成时只有最新 operation 可验签保存。测试时序由 request/response 计数而非猜测 sleep 固定 | `[S][contract] test: prove late HTTP activation responses cannot commit` |
| 2026-08-31 | v6.78.0 | **商业激活 pre-cancelled zero ownership**:进入 actor 前已经取消的 caller 在可信预检后直接返回 cancelled，不得 supersede 现有 pending operation、创建 transport task 或消耗一次性 code；受控 transport 与真实 loopback 均证明 request count 不增加，原 operation 继续激活 | `[S][contract] fix: reject pre-cancelled activation before operation ownership` |
| 2026-08-31 | v6.81.0 | **默认关闭的商业激活 HTTPS 流式边界**:新增未配置、未实例化的 shipping transport；严格固定 public-DNS HTTPS `/v1/activate`、ephemeral 无 proxy/cookie/cache/ambient credential、十秒 timeout、零 redirect、body-only secret、final URL/status/media-type 与低基数错误；declared/unknown length 均在读取过程中固定 32 KiB，caller cancellation 保持取消语义。真实 provider/政策/key/UI 仍未批准 | `[S][contract] security: bound commercial activation HTTPS while streaming` |
| 2026-08-31 | v6.82.0 | **商业激活 endpoint capability seal 与底层取消证据**:HTTPS transport 移除 public initializer/factory，module-internal endpoint 仅供测试和未来源码固定 provider adapter；shipping IslandCore/App/AppLib 继续零构造。取消回归直接观察 URLProtocol `stopLoading`，证明 caller cancellation 到达底层 URLSession request，同时保留 actor late-response 拒绝 | `[S][contract] security: seal activation endpoints and prove request cancellation` |
| 2026-08-31 | v6.83.0 | **同 Bundle 单实例接管**:普通启动在任何产品窗口、服务与 LaunchHealth 写入前按同 Bundle ID 的最低 live PID 确定唯一 owner；新实例仅在 AppKit 成功激活旧实例后退出，竞态消失则 fail open。退出回调保持零副作用，精确双 opt-in 的 hermetic Production smoke 明确绕过，避免 QA 干扰已安装 App | `[S][contract] reliability: keep one live island per login session` |
| 2026-08-31 | v6.84.0 | **可信代码身份单实例与 authoritative v3 验收**:Bundle ID 只筛候选，动态签名要求 Apple-anchored 同 Team 或同运行 slice 的明确 ad-hoc CDHash；SwiftUI root Settings Scene 在 gate 前保持 inert。v2 因 pre-gate Scene 风险拒绝；corrected v3 的锁屏 arm64 LaunchServices 矩阵 20/20 保持单 owner、单 listener、无其他观察 socket、duplicate home 空且不同-CDHash impostor activation `0 → 0`。同 Team Developer ID、Rosetta 跨 slice、解锁焦点/VoiceOver 与 LaunchServices 真实退出码继续明确未证明 | `[S][contract] reliability: bind trusted single-instance arbitration to authoritative evidence` |
| 2026-08-31 | v6.85.0 | **Manus trust generation、credential-safe cleanup 与正常 Quit 屏障**:exact callback URL + canonical ≥2048-bit RSA identity 绑定 replay generation，旧代已认证请求交错返回 401；所有 accepted webhook ID 立即持久化为集合，replacement/late registration/heartbeat/stop 共享可重试删除，只有 2xx + `ok:true` 才清 ID。Disconnect 与换 key 都在远端 cleanup 成功前保留旧 Keychain credential；Quit 同步 detach ingress 并 single-flight join Disconnect/sleep/poller/tunnel/listener，AppKit owner 用 tokenized finish-once 的两秒 `.terminateLater` 屏障，失败/超时保留 credential + ledger；三种无 owner QA/yield 路径直接 `.terminateNow`。Release realtime gate 关闭且无真实账号验收 | `[S][contract] reliability: bound Quit without releasing Manus cleanup capability` |
| 2026-08-31 | v6.86.0 | **Manus unknown-registration 原子 reconciliation**:官方 `GET /v2/webhook.list` 严格接收最多 1,024 项账号 inventory；单一 `webhookRecoveryStateV1` envelope 将 ID ledger、token、callback digest、±300 秒时间身份与 discovered IDs 一起 flush/readback。只归属 active exact-digest 且唯一 marker 的 row，歧义/空 list/legacy/corrupt 全部失败关闭；bound ID 跨重启直接重试，严格 official 404 `not_found` 完成幂等删除。Release gate 仍关闭，真实 create→signed delivery→list/delete 与一致性证据待补 | `[S][contract] security: reconcile unknown Manus registrations without guessing ownership` |
| 2026-09-02 | v6.87.0 | **系统级决策快捷键**:`⌃⌥⌘Y` / `⌃⌥⌘N` 经 Carbon `RegisterEventHotKey` 注册，无需辅助功能授权，任何 App 前台时作用于 `pendingActionRequests.first`；仅 `.permission` 可被直接 Allow/Deny，`.question` 与 `.planReview` 只展开岛并高亮会话，空队列只展开岛。成功交付后发布 `islandGlobalDecisionApplied`，面板显示与岛内点击相同回执。开关 `island.shortcuts.globalDecisions` 默认开启，关闭即注销热键；`Esc` 语义不变 | `[C][contract] feat(app): decide the front permission request from any app` |
| 2026-09-02 | v6.88.0 | **今日活动汇总**:`TaskStore.todayActivity` / `refreshTodayActivity(now:)` 暴露当天会话数、总活跃秒数与 Allow 次数；SQLite 只投影 `created_at`/`updated_at` 两列并沿用 bounded-row 谓词与 verified-read；Allow 计数按本地日分桶存于偏好、上限 100,000，Clear History 一并重置；只在 bootstrap、面板展开与菜单打开时刷新，不轮询。展示为状态菜单一行与空闲岛一行，只含数字与固定文案 | `[S][contract] feat(core): summarize today's sessions, approvals and agent time` |
| 2026-09-05 | v6.91.0 | **本地 Agent Hook 心跳**:`LocalAgentActivityProbe` 只读 Codex/Claude Code 会话文件的类型与修改时间（≤8,192 项、跳过树内链接、根链接解析一次），`TaskStore` 记录每 source 最后 Hook 事件时间并按需（展开/菜单/Settings）在后台推导 reporting/not-reporting/idle/unknown；活动新鲜但无事件且无在岛会话即 not-reporting，空闲岛、状态菜单与 Settings 显示固定提示（Codex 指向 `/hooks`）；无定时器、无路径、无新枚举值 | `[S][contract] feat(core): notice when a connected Agent stops reporting` |
| 2026-09-05 | v6.90.0 | **托管本地 Hook 启动器**:所有命令式 Hook 行固定为 `"${HOME}/…/island-app/bin/dev-island-hook" --route /hooks/<source> --event <Event> --port 7824 \|\| true`；传输细节全部移入注册表渲染的静态 `sh` 启动器（`0700`、单链接、字节精确、unsafe 不替换），生产监听器在授权轮换后非致命自愈；`/hooks/<source>` 继续作为 marker，JSON 安装先清除全部事件下的管理条目；Codex 只需在 `/hooks` 重新信任一次，此后 Dev Island 升级不再改动定义 | `[S][contract] feat(core): point every Hook at a fixed managed launcher` |
| 2026-09-02 | v6.89.0 | **Welcome 第四步「点亮你的岛」**:四页共用同一固定几何；第四页先以 `localHookServiceStatus == .listening` 为门，再按已连接 Agent 给出 verbatim 命令（`claude -p "say hi"` / `codex exec "say hi"` / Codex `/hooks` 两段指引 / Cursor）与复制按钮；`OnboardingLiveSignalState` 只读 `TaskStore.tasks`、前向锁存 `.waiting → .seen → .completed` 且不因 SessionEnd 回退；不接管 `onTaskTransition`、无 `Task.detached`、`LocalAgentConfigurationExecutor.run(` 仍精确两处 | `[C][contract] feat(app): light up the island at the end of the Welcome Tour` |
| 2026-09-06 | v6.92.0 | **Codex 独立会话监控与显式授权**:只读 `sessions/YYYY/MM/DD/rollout-*.jsonl` 监控与 Hook 分离、默认开启；岛内审阅精确 Hook 定义后经签名 CLI App Server `hooks/list`/`config/read`/`config/batchWrite` 写 `trusted_hash` 并复查 | `[S][contract] Separate Codex monitoring from reviewed hook authorization` |
| 2026-09-11 | v6.93.0 | **Codex 会话监控事件驱动化**:`CodexSessionLogWatcher` 单条 FSEvents 目录级订阅（1 秒合并、不读路径、根缺失盯父目录）、`CodexSessionChangeSignal` 折叠唤醒、`CodexSessionMonitorSchedule` 仅按到期/补读设截止；TaskStore 移除 1 秒 / 3 秒轮询，Hook 快照可唤醒 `.notFound` 监控 | `[S][contract] perf(core): drive Codex session monitoring by filesystem events` |
| 2026-09-12 | v6.95.0 | **Codex 监控合并前评审修正**:`CodexSessionPhase` 稳定标记替代英文短语、岛条/通知本地化映射、用户中断不通知、快速扫描覆盖本地日期目录、历史写入去重、`.utility` 监控循环、`unsupportedHome` 错误、授权表单说明/Esc/后台定位 CLI、readiness 版本钉 `0.153.4`、`Package.resolved` 恢复 CI 解析 | `[S][contract] fix(codex): apply the pre-merge review to Codex monitoring` |
| 2026-09-23 | v6.96.0 | **被放弃的退出后再次可退**:`AppTerminationCoordinator` 在一个 flight 已 reply 而 AppKit 再次询问时释放旧 token 并重新起一轮 cleanup/timeout/reply（进行中的 flight 仍共享同一 pending reply，迟到回调继续被 token 拒绝）；此前被取消的 Apple event Quit 会让之后每次菜单退出永久无响应 | `[S][contract] reliability: answer a repeated Quit after an abandoned termination` |
| 2026-09-23 | v6.97.0 | **全屏分步 Welcome 教程**:`OnboardingWindow` 覆盖岛所在整块屏幕并置于菜单栏与岛之下（`.floating`），三个指向真实岛/面板/菜单栏图标的教学步骤先于原有四步，`WelcomeTutorialAnchors` 实时跟随岛轮廓，`WelcomeTutorialLayout` 纯函数放置聚光灯/卡片/连接线并有回归；岛收起时可见的 Settings/Welcome 窗口保留激活并取回键盘 | `[C][contract] feat(app): coach the real island in a full-screen Welcome` |
| 2026-09-23 | v6.98.0 | **示例进真实岛 + 浅色渐变舞台 + 单一教学卡片**:`IslandCoordinator.tutorialDemo` 在 `IslandRootView` 的 presentation 接缝替换可见内容并拦截示例请求的回答，真实岛用同一套 `NotchPanelView`/`ActionRequestSurface` 显示示例审批与带选项的提问，永不进入 `TaskStore`；760×530 设置小窗与岛标本退役，七步共用一张卡片；舞台改为 `stage`→`stageDeep` 浅渐变加 `stageBloom` 光晕，`guide` 呼吸环与行进点、`stagedReveal` 逐行进入 | `[C][contract] feat(app): show the Welcome example on the real island over a light stage` |
| 2026-09-24 | v6.99.0 | **Welcome 舞台改版：透视浅底 + 深色底板 + 说明卡**：教程窗口止于菜单栏下缘（`stageFrame`）、带内不绘制；`stage`→`stageDeep` 改为 s50 · 0.70 → s100 · 0.78 透视浅底（Reduce Transparency 为 1.0）；`stagePlate`（s800 · 0.97 / Increase Contrast s850）作为指向区域的深色底板，随岛变形、无目标时收回；2pt 同色连接线与 `stageSignal` 脉冲共用 `runningOrbitPeriod` 相位；`stageBloom`、`guide`、聚光环、`guideBreathPeriod`、`guideTravelPeriod` 退役；卡片去页眉页脚名、等大进度点、第 4 步「开始接入」 | `[C][contract] feat(app): stage the Welcome tour on a see-through wash with a dark plate` |
| 2026-09-24 | v7.0.0 | **岛上跳转与手形光标可靠性**：`TaskStore.jumpToTask(_:)` 返回是否已请求宿主 App 激活（`@discardableResult`），`SourceAppResolver` 改用协作式激活（`yieldActivation` + `activate(from:)`，失败回退 `activate()`）；行点击命中宿主后岛发出 `islandActivationHandedOff`，`IslandWindow.handOffActivation()` 让随后的收起不再把激活交还给点击前的 App；`PointingHandCursor` 经 `IslandCursorAffordance` 登记悬停中的控件，`IslandWindow` 轮询在悬停控件期间以 25Hz 重设手形并新增 `hoveringControl` 节律参数（`testExpandedPointerOverAControlKeepsTheHandAlive`），未悬停时仍为 1s 看门狗 | `[S][contract] fix(app): keep the pointing hand and the jump's activation on the island` |
| 2026-09-24 | v7.1.0 | **跳转到具体会话（深链接）**：`SessionDeepLinkPolicy` 在解析出的宿主为 Codex Desktop / Claude Desktop / Cursor 时拼装 `codex://threads/<id>`、`claude://claude.ai/epitaxy/<app 会话 id>`（`ClaudeDesktopSessionIndex` 只读 App 自己的会话索引中 `sessionId`/`cliSessionId` 两个键，≤ 512 个文件、每个 ≤ 256 KiB）、`cursor://file/<目录>`（目录须先通过 `TaskDestinationPolicy`）；`jumpToTask` 先经注入的 `openDestination` 打开链接再回退 App 级激活；id 必须是 UUID 形，`taskURL` 与厂商文本永不进入链接（`SessionDeepLinkPolicyTests`） | `[S][contract] feat(core): open the exact session through vendor deep links` |
| 2026-09-24 | v7.2.0 | **Hermes / OpenClaw Preview**：Hermes 六类被动 Hook、精确 Yams 校验与字节保全 YAML，状态保持 Configured；OpenClaw 六类 Gateway 事件、发送端字段白名单及多文件 Hook-pack 事务，到达仅证明通道活动而非代码版本，变更清除此前缓存证据。各自保留原生同意/重启流程；仅 fixture 验证、无岛内审批及真实会话验收声明 | `[S][contract] feat(core): complete Hermes and OpenClaw preview connectors` |
| 2026-09-25 | v7.2.2 | **Hermes 发送前过滤**：保留六条同意命令身份，共享启动器调用随 App 打包的原生辅助程序；32 MiB 内存输入与两秒辅助程序时限，只输出至多 16 KiB 的事件/会话/目录/严格布尔与 smart 标记；失败不请求、不回退原始正文，现有两秒 HTTP 与服务器 1 MiB 限界保持不变 | `[S][contract] reliability: filter Hermes payloads before loopback transit` |
| 2026-09-25 | v7.2.3 | **OpenClaw 原生观察与显式访问确认**：仅原生 user trigger 创建 run，匹配 run 的终态结束任务，模糊状态仅移除观察；普通 key heartbeat 排除，schema 1 只计到达。五文件受管包与 named plugin 配置共同事务；主机 prompt/history 访问需独立确认，默认不扩权，取消不写配置。每个 start 预留终态队列位，run/reset 与乱序保护有界。隔离测试不代替待批准的 schema-2 真机验收 | `[S][contract] fix: observe native OpenClaw runs with explicit access review` |

| 2026-09-26 | v7.2.4 | **Hermes 原生插件**：单 App 准备组件、明确官方 CLI 启用、旧 shell 迁移防双发、区分启用与事件到达、撤销后停止旧发送。默认 profile，保留原生桌面验收与上游缺失终态限制 | `[S][contract] feat: activate bundled Hermes plugin` |

| 2026-10-25 | v7.2.7 | **共享本地用量与独立额度提醒**：新增 TaskStore 无内容 Codex 活动回调与公开共享用量 controller；默认关闭的展示/提醒、50/80/90 阈值、真实事件时间、活动合并至少 60 秒读盘间隔、15 分钟新鲜度、静默基线和内存周期去重；新周期只由新供应商数据确认，通知只到用量设置，不扩大账号或恢复声明 | `[S][contract] feat: shared local usage and quota alerts` |
| 2026-10-25 | v7.2.8 | **一次性用量测试通知**：仅用户明确触发、独立权限动作、只声明交给 macOS、实际点击才标记打开；单 UUID 与独立测试标记限制通知数量，生命周期清理和旧回调精确移除避免恢复失效测试；无真实额度数据或偏好变更，无新增 Core/公开授权 API，验收证据另行记录 | `[S][contract] feat: explicit usage notification test` |
| 2026-11-01 | v7.2.11 | **Claude Code 当前工具活动**：`AgentTask.currentActivity` 仅内存（Codable/SQLite 不持久化）；`PostToolUse` 被动 Hook 与 `PreToolUse` catch-all 被动组（`PreToolUseActivity` 令牌，无 timeout）、同步决定组不变；启动器 `X-Dev-Island-Hook-Mode` 头让监听器跳过被动请求的决定解码；`PreToolUse`/`PostToolUse` 映射为携带 `toolActivity` 的 running，宽松解码 `tool_input`/`tool_response` 生成 `Read sidebar.tsx · 741 lines`；`isActivityRefresh` 回执与 `LocalActivityPublishThrottle` 250 ms 节流 | `[S][contract] feat: Claude Code tool activity pipeline` |
| 2026-11-06 | v7.2.12 | **终端判活与活动 Hook 时限**：`TerminalSessionLiveness` 以 `lstat` + `sysctl KERN_PROC_TTY` 只读进程短名判定会话终端是否只剩 shell；`TaskStore.sweepVacantTerminals` 每 30 秒、静默 45 秒、连续两次 vacant 才按 `.sessionEnd` 结束失联会话并撤回其待处理请求，任何不确定都保留（不含 Codex/Hermes/OpenClaw）；`LocalAgentDescriptor.activityHookEvents` 让每次工具调用的活动 Hook 走 0.5 秒启动器时限，冻结的 App 不再让每个工具调用多等 2 秒。 |
| 2026-11-06 | v7.2.13 | **审批请求的文件改动预览**：`AgentActionRequest.fileChange`（`AgentFileChange`，仅内存、只展示）由 `PermissionRequestHookCodec` 按 `tool_input` 形状构造（`old_string`/`new_string`、`edits[]`、`content`），不读磁盘文件、不新增数据流；至多 160 行、单行 240 字符；岛内审批卡以文件名 + 增删行数 + 带标记的改动行取代原始 JSON，其余请求不变。 |
| 2026-11-21 | v7.2.52 | **会话切换器改为 ⌃G**：照 Vibe Island 1.0.56 的按键，⌃G 前进、⌃⇧G 后退、⌃Esc 取消，松开 ⌃ 跳转（此前为 ⌥）。其余行为不变。开着时 ⌃G 不再传给前台应用，⌥G 重新能输入 ©；设置里的说明已改（中英文）。Vibe 轻按后用 ↑↓ 与回车选择的方式没有照做。真机上没有按过；本机同时开着 Vibe Island 时谁收到 ⌃G 没有测。`SessionSwitcherTests`。 |
| 2026-11-21 | v7.2.51 | **审批快捷键改为 ⌃Y / ⌃N，按钮在屏幕上时才生效**：照 Vibe Island 的按键，允许一次与批准计划 ⌃Y、拒绝与驳回 ⌃N、始终允许 ⌃A、说明理由 ⌃R、在 Claude 中继续与在 Codex 中查看 ⌃T、问题的下一步与提交 ⌃↩；旧的 ⌘↩、⌘D、⇧⌘↩、⌘R、⌘O 与 ⌃⌥⌘Y / ⌃⌥⌘N 不再绑定。⌃Y / ⌃N 在任何 App 里都能按，但只在拥有面板快捷键的卡显示它的两个决定按钮时才注册（`DecisionKeyClaims`、`DecisionKeyClaim`、`GlobalDecisionShortcutPolicy.registersKeys` / `target`），其余时间照常落到前台 App；按下时再核对岛已展开、没有在演示、认领的卡仍是队首。Codex 桌面版的原生审批卡第一次有了这两个键。其余按键仍需面板拿到键盘；文字编辑框里仍是 ⌘↩。岛收起时不能再用快捷键盲答。真机上没有用真实审批按过，Vibe 自己的按键何时生效也没有实测。`GlobalDecisionShortcutPolicyTests`、`ActionRequestKeyboardContractTests`。 |
| 2026-11-21 | v7.2.50 | **桌面 App 退出后结束它的会话**：住在桌面 App 里的会话没有终端可查，此前没有结束事件时卡片最长留 24 小时。现在 App 退出并保持关闭 20 秒后，Hook 报告以它为宿主且没有终端设备的会话，以及 Codex 记录写明由桌面版发起的会话，按缺失的结束事件那样结束；有请求在等的会话、终端里的会话不受影响。只读退出 App 的 bundle id。真机未验证。 | `[S][contract] feat: a desktop app's sessions end when the app quits` |
| 2026-11-21 | v7.2.49 | **有请求在等时面板不收起、智能抑制**：照本机 Vibe Island 1.0.56 实测，只要还有待处理的请求，面板不因指针离开而收起（此前只有专注模式）；新增“智能抑制”（默认开）：会话所在的 App 已在最前面时不自动展开岛，只读前台 App 的 bundle id，请求、橙色灯光与快捷键不变。真实屏幕未验证。 | `[S][contract] feat: a waiting request holds the panel open; smart suppression` |
| 2026-11-21 | v7.2.48 | **会话卡按 Vibe Island 的三行布局**：第一行粗体“项目 ⎇ 分支 · 标题”，第二行“你：最近一条提示的第一行”（新的只在内存的 `latestPrompt`，Claude Code 来自提示 Hook，Codex 来自会话记录），第三行是进行中的步骤或本轮阶段；右侧 Agent 标签与时间胶囊（“<1m”），未读时换绿点；悬停加描边。真实屏幕未验证。 | `[S][contract] feat: the session card in Vibe Island's three lines` |
| 2026-11-21 | v7.2.47 | **无刘海屏等待时岛中间显示待批准的命令**：照本机 Vibe Island 1.0.56 实测，无刘海屏等待时左侧保持橙色灯光与问号，中间显示“工具: 命令第一行”（密钥先遮盖）或要改的文件名；刘海屏仍是 Agent 图标与名字。真实屏幕未验证。 | `[S][contract] feat: without a notch, the waiting island centres the command to approve` |
| 2026-11-21 | v7.2.46 | **失败只领头一分钟，之后留一个圆点**：失败的会话行最长保留 2 小时，此前一直排在运行中的会话前面，收起的岛看不到正在工作的会话。现在失败领头 60 秒（完成仍 15 秒），之后让位给运行中的会话；让位后会话数前留一个圆点（失败红色、未读完成绿色），打开该会话或它开始下一轮时清除。 | `[S][contract] feat: a failure leads for a minute, then leaves a dot` |
| 2026-11-21 | v7.2.45 | **Codex 的实时工具行**：Codex 不经 Hook 报告工具调用，岛中间和卡片第三行改为显示 Codex 会话记录里当前这一步（命令第一行、读取的文件名、搜索词、文件夹、编辑的文件与行数、MCP 服务器与工具），只在内存中、随轮次结束丢弃；命令里明显的密钥先遮盖（Claude 的命令退回显示时同样遮盖）；设置 › Codex 新增“工具活动”开关，默认开。`PRIVACY.md` 同步更新。 | `[S][contract] feat: Codex's live tool line, from its own session log` |
| 2026-11-21 | v7.2.44 | **运行是蓝色，橙色只留给需要你**：按所有者要求，运行中的灯光、边缘闪光、卡片徽标、面板标题和历史窗口的状态符号与圆点用系统蓝（岛上 `#409CFF`），灯光不再按工具换成暖棕或琥珀；历史窗口里等待中的会话圆点为橙色；橙色只表示等待与需要用户答复，用户自己中断的“已中断”改为灰色。设置里的检查与服务、面板里的重连标记保持中性。 | `[S][contract] feat: running is blue; orange means the user is needed` |
| 2026-11-21 | v7.2.43 | **审批按钮的快捷键提示**：照本机 Vibe Island 1.0.56 实测，横跨整行的“拒绝 / 允许一次”标题居中、快捷键在按钮右端，平时淡显、悬停时完整。真实屏幕未验证。 | `[S][contract] feat: the decision keys sit at the buttons' far end, faint until hovered` |
| 2026-11-21 | v7.2.42 | **会话卡与岛中间的实时工具行**：照本机 Vibe Island 1.0.56 实测，运行中的会话卡多一行实时工具活动（蓝色等宽工具名、灰色对象）；无刘海屏收起的岛中间显示正在调用的工具，最宽 168pt 截断，工作期间岛保持一个宽度。真实屏幕未验证。 | `[S][contract] feat: the tool call in flight, on the card and in the island` |
| 2026-11-21 | v7.2.41 | **审批专注模式**：照本机 Vibe Island 1.0.56 实测，面板因等待用户的请求而从收起状态自己打开时，只显示最早的一个请求和一行“显示全部 N 个会话”；答完自动推进到下一个；专注期间指针离开不自动收起。用户自己打开的面板不变。真实屏幕未验证。 | `[S][contract] feat: an approval that opens the panel has it to itself` |
| 2026-11-21 | v7.2.40 | **完成的未读点与用户中断**：照本机 Vibe Island 1.0.56 实测，实时完成的会话卡右侧显示绿色未读点，从 Dev Island 打开或下一轮开始时清除；用户自己按 Esc 中断的回合不算失败：岛上按完成显示，不出现红色感叹号或红色闪光，立即排到运行之下，卡片是中性停止徽标与橙色“已中断”。只在 App 展示层与内存。真实屏幕未验证。 | `[S][contract] feat: finished turns stay unread; the user's own stop rests` |
| 2026-11-21 | v7.2.39 | **紧凑岛的状态字形与铃铛**：照本机 Vibe Island 1.0.56 实测，灯光旁加 3 × 5 像素状态字形（等待问号上跳、完成光标闪烁、失败感叹号明暗），等待时会话数前加橙色铃铛；合成器离散动画，跟墙上时钟同拍，布局刷新不重启，完成与失败约 30 秒后静止。真实屏幕未验证。 | `[S][contract] feat: the compact island says each state beside its light` |
| 2026-11-21 | v7.2.38 | **紧凑岛改用 SF Mono 等宽粗体**：照本机 Vibe Island 1.0.56 实测，数字、Agent 名字与中间状态都用 SF Mono 13 bold；测量字体同步。 | `[S][contract] fix: the compact island in SF Mono, as Vibe Island sets it` |
| 2026-11-20 | v7.2.37 | **紧凑岛按 Vibe Island 的布局**：去掉 logo、实时文字与刘海下的状态条；左侧灯光动画，只在等待用户时换成 Agent 图标与名字；右侧会话总数；SF Pro Rounded；等待时常亮等待色边缘光，会话开始、完成、失败时闪一次对应颜色的边缘光，光晕只在岛外。真实屏幕上的效果未验证。 | `[S][contract] feat: the compact island as Vibe Island lays it out` |
| 2026-11-20 | v7.2.36 | **放行 Codex 桌面版 26.1111.71704 / 29030**：打包重排后前后端 62 个区域逐项重读；`thread-stream-state-changed` 升到 v13，连接按精确构建记录状态版本（29030 为 13，旧构建 11），只读该版本；durable 模式或 aeon 线程里的异步问题只显示、不从岛上发送；`steerAcknowledged` 也算已回答。生产握手通过；真实问答/审批经岛发送未验收。 | `[S][contract] feat: admit Codex desktop 26.1111 and read its v13 state` |
| 2026-11-20 | v7.2.35 | **未审核的 Codex 桌面版先按版本拒绝**：问答通道连接前先读 `ChatGPT.app` 的 Info.plist，版本不在审核表里就直接拒绝，不再连接、询问对端或静态校验整个约 1.9 GB 的 App；此前每分钟一次的重试都会完整读取并哈希它，空闲时每分钟约 1–1.7 秒 CPU。预检只能拒绝；审核过的版本照旧完整校验。 | `[S][contract] perf: refuse an unreviewed Codex app before validating it` |
| 2026-11-20 | v7.2.34 | **Codex 会话行的输出速度**（对照 Vibe Island 1.0.56）：设置 › 通用 › 岛 › 显示输出速度（默认关闭）后，Codex 会话行在模型名后显示本轮的 tok/s；由已有任务监测从会话日志的用量记录（新版 `token_usage_record`，旧版 `token_count`）与记录时间计算，每次回复从输入算到最后一项，只看类型与时间；行窄时速度保留最久；只在内存中。同时修复 `TaskStore` 重建观察时丢掉模型标签、v7.2.31 的模型名从未显示的问题。未在运行中的 App 里看到真实会话行。 | `[S][contract] feat: Codex rows can show this turn's output speed` |
| 2026-11-20 | v7.2.33 | **可选的液态玻璃面板外观**（对照 Vibe Island 1.0.56）：macOS 26 及以上可在设置 › 通用 › 岛 把展开的面板换成液态玻璃，并选玻璃程度（淡/适中/通透）与可读性（标准/高）；默认黑色。岛条始终纯黑，面板保留 35%–85% 黑色，玻璃为深色变体；"降低透明度"时整个岛保持黑色；玻璃层只在面板展开期间绘制，阴影副本遮去内部。屏幕上的玻璃效果与帧开销未验证。 | `[S][contract] feat: an optional Liquid Glass panel` |
| 2026-11-20 | v7.2.32 | **离开时的用量提醒等你回来**（对照 Vibe Island 1.0.56）：显示器睡眠、锁屏、切换到其他用户或两分钟无输入时，通过检查的用量提醒在内存里等待（每个供应方每个窗口一条，较晚取代较早），回来并持续 1 秒后显示；显示前用同窗口最新读数更新，仍须 15 分钟内且窗口未重置，否则等待新读数或丢弃。关闭、改阈值、系统睡眠与停止时随已投递的一起清除。只读即时标志与闲置秒数，不监听输入、不需权限、不存储。未在真实锁屏或闲置中触发过真实提醒。 | `[S][contract] feat: usage alerts wait until you are back` |
| 2026-11-19 | v7.2.31 | **Codex 会话行显示模型与推理强度**（对照 Vibe Island 1.0.43）：已有的 Codex 任务监测从每轮的 `turn_context` 读取 `model` 与 `effort`，只接受简短的普通标识符；显示在说明行 Agent 名之后，行窄时最先让位；只在内存中，不入 SQLite、通知、日志或诊断。未在运行中的 App 里看到真实会话行。 |
| 2026-11-19 | v7.2.30 | **悬停打开**（对照 Vibe Island）：指针停在收起的岛上 0.4 秒（可选 0.2–0.8 秒或仅点击）即以点击的方式打开；经过不打开，只有新的一次进入才计时。取代 2026-09-30 审计中“悬停只加宽、点击展开”的决定。未在运行中的 App 里验证。 |
| 2026-11-19 | v7.2.29 | **会话切换器**（对照 Vibe Island）：⌥G 打开并高亮最需要处理的会话，按住 ⌥ 再按 G 前进、⌥⇧G 后退、⌥Esc 取消，松开 ⌥ 跳转（与点击会话行同一路径）；0.15 秒内松开不打开岛。切换器打开期间每秒 60 次读取修饰键状态，不装事件监听，无需辅助功能权限。默认开启，开启时 ⌥G 不再输入 ©。未在运行中的 App 里按过。 |
| 2026-11-19 | v7.2.28 | **岛上每个按钮都对按下有反应**（对照 Vibe Island 1.0.56）：9 个 `.buttonStyle(.plain)` 改为 `PressableButtonStyle`（行 0.997、图标 0.92，减弱动态效果时只变不透明度）；岛的视图里不再允许 `.plain`。未在运行中的 App 里验证。 |
| 2026-11-19 | v7.2.27 | **重启或更新后，仍在等待的决定回到岛上**（对照 Vibe Island 1.0.56）。App 退出时准入进入“离开”状态，等待中的决定 Hook 得到 `{"devIsland":"returning"}` 而非 `{}`；启动器把请求正文留在内存里，12 秒内每 0.25 秒重发，直到 Dev Island 回答；没有回来、或第一次就连不上，照常回到 Agent 自己的界面。重发时带剩余秒数，监听器据此缩短有效期。睡眠、崩溃与原生审批不变。用户主动退出时，等待中的 Agent 最多多等 12 秒。未用真实 Agent 或真实更新验证。 |
| 2026-11-19 | v7.2.26 | **岛的展开：阴影与节奏**（参照 boring.notch、NotchDrop、DynamicNotchKit 的做法，未复制代码）。(1) 窗口不再使用系统阴影（它只按被要求那一刻的形状算一次，面板长大后不跟随）；面板的阴影由表面背后同轮廓的形状投出，每帧与表面同尺寸，随进度淡入（0.42、半径 12、下移 5）。(2) 展开弹簧响应 0.6 → 0.5 秒（回弹 0.25 不变），静止 0.6 秒，可点击 0.38 秒；展开与收起带 0.125 秒混合。未重新采样主线程；未在运行中的 App 里观察。 |
| 2026-11-19 | v7.2.25 | **对照 Vibe Island 1.0.56**：(1) `RequestArrivalHold`：决定卡片到达后 0.75 秒内、以及前一张卡片自己离开后的 0.75 秒内，不接受点击、不绑定快捷键；用户在岛上回答掉前一张时后一张不受影响；系统级快捷键在最前请求到达后的 0.75 秒内只显示岛。覆盖注意力列表里的五种卡片。(2) Claude Code 压缩后的 `SessionStart`（`source == "compact"`）不再改变会话状态，空闲会话不再被显示为工作中。两者都没有真实场景的验证。 |
| 2026-11-17 | v7.2.24 | **岛的展开：降低每一帧的开销**（所有者在 160 Hz 显示器上反馈“没那么丝滑”）。用 `transition-running-20` 夹具与 `sample` 对主线程采样：(1) 面板标题的计数 `Text("\(n)")` 是本地化键，在 locale 覆盖下每次解析都重读整份 `Localizable.strings`，改为 `Text(verbatim:)`，并规定岛的视图不得用字面量键；(2) 内容逐帧缩放使 SwiftUI 每帧重建整个面板的显示列表，去掉缩放，内容停在静止位置由表面露出；(3) 淡入与模糊先 `compositingGroup()` 再施加。主线程工作占比 46.7% → 25.6%。bar 文字 0→0.3 消失、面板内容 0.3→0.85 出现、0.92 清晰；可点击时刻 0.35 → 0.455 秒（折返处）。未测实际呈现的帧与 WindowServer 一侧；仍未在运行中的 App 里观察。 |
| 2026-11-17 | v7.2.23 | **岛的展开**：(1) 修复点击展开时表面没有动画：root 上的 `.animation(收起 ? compactResize : nil, value: compact)` 在点击清除悬停加宽的那次更新里把 morph 整个关掉（自 2026-11-01 起），改为只加不关的 `islandCompactResize`；v7.2.22 的弹簧在点击时从未运行。(2) 面板内容在展开途中被居中、从上缘之上滑下，改为顶部对齐。(3) 展开改为一个整体长大（`IslandMorphSurface`、`IslandBloom`）：表面 `Spring(duration: 0.6, bounce: 0.25)`，越过终点 2.8% 后回落；面板内容按印在表面上的比例随表面缩放并由虚变实；bar 文字随表面放大着淡出；收起 0.4 秒无回弹；控件在 0.35 秒（首次到全尺寸）起可点击。删除 `IslandFocus`、`panelReveal`、`panelDismiss`、`barContentExit`、`barContentReturn`、`contentRevealDelay`。新增逐帧与实时点击测试 `IslandMorphFilmstripTests`。仍未在运行中的 App 里观察。 |
| 2026-11-17 | v7.2.22 | **体验修正**：(1) Hermes 标记不再反色：`AgentBrand.isPortrait` 标出人像标记，墨色在绘制处解析并按亮度判断，浅色墨色（深色表面）改画同墨色的圆角底板并把人像从中挖空（`portraitPlate(for:)`），深色墨色按原样画人像；绘制比例 70%；随包资源、哈希与来源记录不变。(2) 岛的展开改为系统弹簧节奏（`Motion.islandMorphSpring`，0.5 秒、阻尼 0.825，越过终点约 1%），收起 0.35 秒无回弹；面板内容与 bar 文字改为模糊、略缩、淡入淡出的对焦过渡（`IslandFocus`、`panelReveal` 0.36 秒、`panelDismiss` 0.12 秒、`barContentExit` 0.14 秒、`barContentReturn` 0.2 秒），`contentRevealDelay` 0.04 → 0.06 秒；展开期间控件不接受点击的时间由 0.32 秒变为 0.5 秒；Reduce Motion 行为不变。取代"300ms 无回弹 morph"与 Welcome 一节"所有单次动效 ≤ 0.30s"中关于岛自身变形的部分。动效未在运行中的 App 里观察。 |
| 2026-11-16 | v7.2.21 | **编辑器内置终端的精确跳转**：新增由用户安装的编辑器扩展 `devisland.terminal-jump`（`EditorTerminalExtension`，源码内嵌、纯 JavaScript、无依赖），每个编辑器窗口在 `~/Library/Application Support/island-app/editors/` 开一个仅当前用户可达的套接字，只应答"列出各终端的 shell 进程号"与"显示运行该进程的终端"；`EditorTerminalNavigator` 用内核核对对端进程属于即将激活的编辑器、并用内核判定哪个 shell 位于会话的终端设备上，再通过让编辑器打开该窗口已打开的文件夹（仅限真实路径，否则编辑器会另开一个窗口）来前置正确的窗口；对端还必须没有控制终端；`EditorExtensionInstaller` 只在用户按下按钮时、经编辑器自带的命令行工具（独立进程组，超时即整组终止）安装、更新或移除，以编辑器的 `extensions.json` 判断是否已安装，装入的是默认配置文件；`SourceAppResolver.mayBeEditor` 与 `selectTab` 的第三条分支；设置 › 通用 新增"编辑器终端"。安装包经 Cursor 与 Windsurf 的真实安装器验证，扩展未在真实编辑器窗口里运行过。 |
| 2026-11-16 | v7.2.20 | **稳定性修复**：(1) 被杀的 Agent 不再因终端仍在使用而滞留到 24 小时 TTL：`AgentProcessWitness.state(of:)` 区分存活、确已退出与未能查询，`isEstablished` 要求进程在被 Hook 上报时已运行至少 120 秒（长于任何一次 Hook），巡检看到进程存活满 120 秒也算确立（多数 Agent 在一轮任务中间不发 Hook）；`TaskStore.agentIsGone` 在终端为 `occupied` / `unknown` 时仅凭已确立且确已退出的见证进程计入，内核未回答一律不计入，计数绑定会话的 `updatedAt`、中间有事件即重计；`TerminalLivenessCandidate` 新增 `agentProcessIsEstablished`，`sweepVacantTerminals` 的注入点由 `agentIsAlive` 改为三态 `agentState`；没有上报终端的会话仍不参与。(2) 输入法组字时 Esc 归输入法：`IslandEscapeKeyPolicy` 在第一响应者有 marked text 时放行这次 Esc、不收起岛；别的 App 里组字时仍会收起。两项均未做真机验证。 |
| 2026-11-16 | v7.2.19 | **Claude Code 用量（经状态栏命令）**：默认关闭的开关 `devIsland.usage.claudeStatusLineEnabled`；`ClaudeStatusLineInstaller` 只在用户操作时改 `~/.claude/settings.json` 的 `statusLine.command`，已有状态栏被包装后照常运行、不等待 Dev Island、Dev Island 不在时仍运行，关闭即还原，绝不自动加回；启动器新增 `/usage/claude-code` 路由，应答只输出至多 120 字节的可打印 ASCII；监听端新增同名 POST 路由（与 Hook 相同的来源校验，256 KiB 上限，关闭时不保留不应答）；`ClaudeStatusLineReport` 只解码两个限额窗口、会话标识与 API 累计用时，`ClaudeUsageAccumulator` 把多会话上报合并为一份 `AgentUsageSnapshot(provider: .claudeCode)`，闲置会话的重复上报不能降低数字，未被新响应证实的变化不触发提醒；设置文件与连接 Hook 时一样整体重写；启动器参数循环不再因缺少取值而空转；`AgentUsageSnapshot.Provider` 新增 `claudeCode`；`UsageAlertPolicy.Alert` 新增 `provider`，提醒与通知槽位按供应方分开；新增 `ClaudeUsageController` 与设置页、岛摘要的 Claude Code 分组。不读取凭据、不联网、不写盘。已知限制：仅终端会话、仅 Pro/Max/Ultra、数字以最近一次响应为准、无账号身份；真实 Claude Code 会话未做真机验证。 |
| 2026-11-15 | v7.2.18 | **Terminal 与 Ghostty 的标签页精确跳转（用户开启的"自动化"）**：默认关闭的设置开关 `island.terminalTabAutomation`，关闭时不查询授权也不发送 Apple 事件（设置页亦然）；`TerminalAutomation`（授权查询从不弹窗、1 秒截止；打开开关时才让 macOS 询问，逐个终端并在每个之前重读开关）；`TerminalAutomationNavigator` 的两段常量脚本只读取各标签页的设备（Ghostty 另含 id 与文件夹）并选中会话的标签页，上报的值作为事件参数传入、不拼入脚本；每次询问 1 秒超时且超时即终止，脚本在主线程运行、无总时限；Terminal 只按设备匹配，Ghostty 报告设备时只按设备、否则仅当每个 terminal 都报告文件夹且恰有一个在会话文件夹时匹配；新增 `SessionJumpContext.isInsideMultiplexer`，复用器内不询问；`selectTab` 注入点改为接收 `AgentTask`；`Info.plist` 新增并本地化 `NSAppleEventsUsageDescription`，发布签名新增仅含 `com.apple.security.automation.apple-events` 的权利文件并在签名后校验。系统同意粒度粗（覆盖终端的整个脚本字典）。已知限制：TTY 复用、Ghostty 按文件夹只是推断、脚本期间主线程停顿。术语已对照两家终端的 sdef 核对，未做真机验证。独立复审发现的 8 处问题已在提交前修复。 |
| 2026-11-15 | v7.2.17 | **终端标签页精确跳转（无需系统权限的四家）**：`TerminalTabTarget` 与 `SessionJumpContext.terminalTab`；启动器新增 7 个可选请求头，只信宿主终端自己的标识，tmux 内不信；iTerm2（≥3.5）与 Warp 经各自的会话链接、WezTerm 与 kitty 经应用包内自带工具，均只面向正在运行且承载该会话的终端进程；`SourceAppResolver` 新增 `selectTab` 注入点，成败不影响 App 激活。启动器丢弃含控制字符的提示（防头注入）；GNU screen / Zellij 内不信标识；kitty 按 `TERM` 识别；多进程时选标识所指进程。已知限制：WezTerm 无法把所属窗口提到最前，kitty 需 unix 监听 socket 且不支持密码模式，OpenCode 与 Hermes 会话无标签页目标。四家终端未做真机验证。 |
| 2026-11-15 | v7.2.16 | **复审修复**（17 处，均有回归测试）：文件预览只在输入全部键可交代时出现并标明"全部替换"，不再静默丢弃第 32 项之后的编辑，CRLF 分行，长行在差异处取窗，行与路径加字节上限；阅读区按卡片其余部分让出高度；理由入口改 ⌘R、编辑框不绑定 Esc、聚焦即可发送；`RequestShortcutHold` 在请求自行离开时暂扣快捷键，系统级快捷键同样保护（`TaskStore.frontActionRequestLeftUnattendedAt`）；在另一张卡片的编辑框里按 ⌘↩ 不再处理最早的请求；`AgentDenialReason` 允许格式字符但要求有可见字符；只改行尾或无可见改动的编辑不再显示为"无变化"的预览；带标题的事件不被合并、提示词在字符边界截断；启动器上报 `X-Dev-Island-Agent-PID`，判活多一个只能保留会话的进程见证。 |
| 2026-11-07 | v7.2.15 | **拒绝附理由与会话标题**：`AgentDenialReason`（≤1,000 字符 / 4,000 字节，拒绝而不截断）经新响应 `permissionDeniedWithReason` / `planRejectedWithReason` 写入各家文档化的 `message` / `permissionDecisionReason`，`TaskStore.respond(to:denyingWith:)` 仅对权限与计划请求生效；`AgentSessionTitle` 取 Claude Code `session_title` 或首条提示词首行（≤80 字符，跳过粘贴块与 Agent 注入消息），仅存内存，不进入 SQLite/历史/通知。 |
| 2026-11-07 | v7.2.14 | **始终允许**：`AgentActionRequest.suggestedAllowRule` 仅取 Claude Code `permission_suggestions` 中第一条 `addRules`+`allow` 条目（从不提供 `setMode`/bypass、替换/删除规则或加目录）；`AgentActionResponse.permissionAllowingRule` 原样回传为 `updatedPermissions`，Codex/Qwen 降级为一次性允许；`TaskStore.respond(to:acceptingSuggestedRule:)` 只接受请求自身的规则；岛内卡片写明规则与保存位置。 |


## 2026-10-06 Native request actions

- The exact reviewed Codex Desktop 26.930.61225 / 13232 connection supports
  explicit blocking replies and ordinary command/file approval decisions.
- Request models retain typed identity, owner/epoch and complete bounded review
  details in memory. Complex permissions/network/connector forms stay native.
- The existing coordinator refreshes and compares the full request before one
  user-selected Allow once/Deny or blocking answer. No automatic retry or
  session policy expansion is introduced. Optimistic replies remain unconfirmed;
  disappearance is withdrawal, never an approval-success receipt.
- OpenClaw adapts the existing question editor/coordinator to the official
  question RPCs. Only an exact native resolution ID plus complete answer receipt
  confirms submission. Its independent host binding cannot confirm Codex requests.
- Hermes uses its official Desktop frontend plugin and explicit local/default
  owner route after a bounded ID-lineage read. Accepted navigation remains a
  requested handoff; it never proves that the destination was displayed.
- Evidence and remaining acceptance limits: `docs/codex-desktop-ipc-notes.md`
  and `build/native-completion/`.

### Hermes 插件外置存储（2026-10-05，App 已安装，真机迁移待验证）

- 设置行的“插件文件位置”单独呈现 local/external/unavailable/recoveryRequired，
  异步检查结果仅在对应 refresh ID 仍有效时提交。普通活动不能清除外置位置的重开说明。
- “移动插件文件…”打开仅选目录的系统面板；无默认用户目录、自动创建目录或硬编码磁盘名。
  “恢复文件操作…”也在 local 状态提供，因为迁移早期的外置日志不能从原配置反推。
- 取消面板、行消失或准备失败均不得开始文件写入。准备成功后，TaskStore 暂停 Hermes
  审批与活动恢复，再提交单次 plan。文件操作离开主线程；开始提交后完成或失败均释放
  原 lease。优雅退出在既有 2 秒 AppKit 窗口内等待活动 lease；超时或强退仍依赖磁盘日志恢复。
  父层 mutation owner 跨设置分组和页面切换保留互斥。
- 迁移保持配置字节、启用/禁用状态和审批开关；不调用普通 Connect/Repair 的厂商启用。
  原连接更新、卸载及 Disconnect All 通过同一位置解析器操作。卸载清理中断的恢复仅
  完成卸载，返回独立 removed 结果并显示移除完成文案，不重新安装归档中的旧插件。
  若原配置仍匹配卸载 intent 的指纹，可完成该次预定局部移除；已匹配预期结果则保留，
  其他变化拒绝。intent 仅记录指纹/摘要和权限，不记录配置正文。
- 磁盘不可用、忽略所有权或绑定改变时显示具体修复指引；不改磁盘所有权或回写内置磁盘。
  外置文件状态不宣称插件已热加载、进程已重启或已收到新位置的活动。
- 旧运行时投影静默撤回，不伪造完成/失败或历史。审批请求保存原始配置/源/位置指纹，
  新的有效安装也不能重新授权旧点击；已尝试请求的 tombstone 不因指纹更新失效。

### OpenClaw 外置插件与运行代次（2026-10-05，App 已安装，真机迁移待验证）

- Settings 移动/恢复在同一连接 mutation owner 下互斥，prepare 只读，commit 由
  TaskStore lease 隔离审批与活动。面板绑定其行真实 NSView.window，不借用任意 keyWindow。
  行消失前未开始的操作取消；已开始的提交仍等待并释放匹配 lease，退出遵守既有硬超时。
- 外置代码为 hooks/dev-island 下七个真实文件，内部仅余原 runtime/socket 壳。
  迁移会安装当前插件版本；原启用、allow/deny 和 conversation grant 不变；不调用重启。
  staging 可清理回 local；sourceRetirementStarted 后恢复单调完成已授权移动。更新/卸载
  使用各自 durable intent；原配置正文不归档，未知并发修改停止操作。
- loaded_storage / ready v2 绑定 module evaluation 时捕获的 build/profile/generation。
  接收与 actor 发布后均重新核对 live location，旧 lease、connector、publication、scope
  不得回写。旧代次的迟到事件不能撤销已验证的新代次，也不能获得其 receipt。
- 一条共享的一秒本地检查维护已接纳位置；失败在锁内撤销许可，再向 MainActor 静默撤回
  任务，不生成终态/历史。设置可显式触发重查；UI getter 不读盘。休眠、配置重置和退出
  撤销作用域。Swift-only noowners 恢复后允许完整重新验证，JS 可见源漂移永久退休。
- 实际审批写队列及 poll 等待后都验证原 storage/peer/request 许可。已发送决定无法撤回；
  Node 不独立检查 Darwin ownership。App 离线或检查间隙的短暂卷变化不作证明。
- 存储 local/external/unavailable/recoveryRequired 与 Gateway reachability/current-plugin
  activity 分开呈现。文件操作成功不代表 Gateway 已重启、真实任务已运行或人工审批验收。

### Codex 长任务连续展示（2026-10-06，已安装；真实静默长任务待验收）

- 已在正常时间窗口内完整观察、且现有 Desktop 订阅明确确认同一 turn 正在运行的主会话，
  可越过原 30 分钟日志静默期限。原 createdAt/updatedAt 不变；未取得证明仍使用原期限。
  该状态表示现有订阅中最近一次明确执行状态，不是定时验证进程仍存活。
- 资格仅含 identity/turn/owner/epoch 与语义 revision。结构变化立即撤资格，利用已有
  350ms/3s 刷新窗口暂留原订阅候选；候选不显示任务、不增加新 root 或扩大 16-root 上限。
  source candidate 缺失、刷新失败、owner 丢失或容量淘汰结束该额外订阅资格。
- 文件删除/替换/截断、跳过记录、未读或不完整尾部不得用旧源延寿；真实文件监听失败也
  同步撤过龄资格，并恢复普通截止时间计算，不增加定时轮询。睡眠和关闭监测不保留旧资格。
- 跨 actor 后仅剔除失效的过龄 running 行，保留独立终态和一次性最终回复。原生消息可能
  领先日志，旧 T1 日志不能退休新 T2；有明确日志终态时只退休其精确 turn。
- 无 turn 的 Hook 终态只建立原时间边界，不永久退休推测的 turn。失证的中性撤回同时
  拒绝更旧 Hook/rollout 终态回流；真实 pending 和同时间或更新的 Hook 仍保留优先级。
- 运行保留不延长任务清单/最终回复内容期限，不依赖提醒偏好，不创建新的完成或失败回执。
  尚未观察的过龄冷启动会话、重启恢复和真实长任务跨期限验收不由此自动视为完成。

- 多个来源的最大事件时间相同、但 turn、状态或主/子会话归属冲突时，撤销该会话的连续展示资格；原观察排序和期限不变。时间严格更新且无冲突的来源可重新取得资格。
