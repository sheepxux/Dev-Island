# Vibe Island 体验基线与 Dev Island 差距

核对日期：2026-09-29。范围：官方公开网页、GitHub 发布说明，以及本仓库现有代码和验收记录。未安装、运行、反编译竞品，也未复制竞品代码。**官方声明不等于本机实测**；本文描述行为目标，不推断竞品私有协议或绕过厂商授权的方法。

## 本轮开始时的结论与交付顺序

下列差距是本轮开始时的基线。独立 Codex 桌面问答状态、统一待处理队列、可选自动展开、项目分组及 OpenClaw App 内安全重启入口已实现；最新验证与仍待实测的部分见 [核心体验进展](vibe-core-experience.md)。不要把本节保留的起始状态当作当前未完成清单。

优先把“有问题时看得见、做完后知道成功、连接异常知道怎么办”打通。当前最明确的差距是：**桌面问答的连接状态没有独立反馈**，以及 **Codex 原生问题与 Hook 审批仍是两段展示队列**。随后补常用应用的精准返回、重启与升级恢复。增加支持工具数量放在这些基础体验之后。

建议顺序：

1. **P0 — Codex 桌面问答连接反馈。** 同一连接行明确区分“活动监测”和“岛内问答”，版本不兼容、App 未运行、正在恢复都有可理解的状态与下一步。已连接的 Hook 不能掩盖不可用的问答。
2. **P1 — 一个待处理入口。** 按首次到达顺序组织 Hook 审批、Hook 问题和原生问题，统一待办数、所属会话、键盘主操作和处理回执；原生问题不能仅因来源不同永久占在审批前面。
3. **P1 — 常用四个连接的恢复闭环。** 以 Claude、Codex、Hermes、OpenClaw 为矩阵，检查 App 重启、厂商重启、睡眠恢复、版本更新、配置保留；仅提供必要的一步动作。
4. **P1 — 返回原来的会话。** 先确保 Codex Desktop、Hermes Desktop、OpenClaw 与常用终端真实跳回目标。界面可以明确降级为打开应用，不能把它称为准确定位。
5. **P2 — 可控打扰与会话组织。** 问题可选择仅显示计数，子代理按父会话组织，可选待办清单与默认关闭的后续提醒。先验证不会丢待办，再增加偏好。

这些是可拆分的交付，不要求一次复制竞品全部设置。保持普通单 App 安装，集成所需文件由 App 管理，不给用户增加 launcher。

## 官方基线及其证据强度

目前公开最新 App release 为 **v1.0.51，2026-09-26 01:52:51 UTC**。发布说明中的 Hook protocol prerelease 单独版本化，不应误当成 App 版本。

| 场景 | 官方公开声明 | 来源与限制 |
| --- | --- | --- |
| 第一次启动 | 支持工具自动配置，不需要手工编辑配置、API key 或云账号；安装、启动、继续正常使用 Agent。 | [官网 Zero Config / FAQ](https://vibeisland.app/) 与 [Codex 页面](https://vibeisland.app/codex/)。这是营销层的使用路径，未公开所有工具原生授权或重启细节。不能据此声称 Hermes 没有首次同意。 |
| 一个地方看多会话 | 多个 Agent 的工作中、等输入、完成状态统一在岛上；每张卡标明 Agent 和会话。 | [多 Agent 指南](https://vibeisland.app/guides/monitor-multiple-ai-coding-agents/)。 |
| 统一待办 | 多个审批在面板排队，按 Agent/会话区分；选项、问题和计划在岛内处理，不能处理的回到原应用。 | [审批指南](https://vibeisland.app/guides/approve-ai-agent-permissions-from-notch/)。该指南的 Agent 能力列表明显旧于新版 release，见后文冲突说明。 |
| Codex Desktop 原生问答 | 岛内处理 connector/background-task approvals，回答 Codex Desktop 问题；不必切换 App。 | [v1.0.44](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.44)，2026-08-05。公开声明未给第三方稳定协议、原子提交或版本兼容承诺。 |
| 自由回答与草稿 | 支持自定义、多行、粘贴答案；收起面板后草稿仍在。 | [v1.0.43](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.43)，2026-07-28。 |
| 控制打扰 | 问题可关闭自动展开；待办/未读完成可选后续提醒，默认关闭；提醒间隔新增 1/2/3/5 分钟。 | [v1.0.48](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.48)、[v1.0.43](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.43)、[v1.0.49](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.49)。 |
| 会话组织 | 子代理显示在所属父会话；避免把子代理算成额外主会话；任务清单可隐藏。 | [v1.0.43](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.43)。 |
| 正确返回 | 支持的终端可定位窗口、tab、pane/tmux；其他终端仅 App 激活和 best-effort；共享后端的 App 回到原先 viewer。 | [官网 FAQ](https://vibeisland.app/)、[v1.0.51](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.51)。不能将“20+ terminals”解读成所有终端均有相同精准度。 |
| 重启与运行准确性 | Claude Desktop Code 重启岛后恢复；长 Claude/Codex 任务不会因为旧时间戳变为 Ready；压缩持续显示工作态。 | [v1.0.51](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.51)。这是具体修复声明，不是所有 Agent 断线恢复都已完善的证明。 |
| OpenClaw | 从 v1.0.49 声称支持活动、完成、审批、问题和会话跳转；v1.0.51 修复升级时保留用户编辑、使用 Gateway 自己的重启命令、排除心跳/内部运行。 | [v1.0.49](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.49)、[v1.0.51](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.51)。未核对竞品实际插件协议。 |
| 插件和远程维护 | dsh 插件自动安装，两侧回答同步；SSH 连接时自动更新远程 Hook，支持自动重连。 | [v1.0.45](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.45)、[v1.0.44](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.44)、[官网](https://vibeisland.app/)。不能泛化为所有厂商插件均无需启动或授权。 |

公开 [Docs](https://vibeisland.app/docs/) 当前主要为 Overview、iPhone 通知与 Custom Jump Rules，缺少完整的各厂商初装操作手册。本次取得的网页与发布说明足以定行为基线，不能还原每个连接的点击步骤。

**来源冲突：** 两篇旧指南仍写 Codex 等仅单向观测，而有日期的 v1.0.44 已声明 Codex Desktop 岛内问答。涉及当前能力以较新且具体的 release 为基线，旧指南仅用于一般交互描述。v1.0.51 的“修复许可证识别”与本轮连接/问答体验无关，不列为必须追赶的功能。

## 与当前仓库的具体对照

以下对照记录本轮开始时的状态，“已实现”来自静态代码及仓库验收记录，未在本次重新做所有真实厂商会话测试。

| 交付 | 本地已实现 | 具体差距与验收点 |
| --- | --- | --- |
| P0 连接可理解 | Quick setup 一页；Settings 按需处理/已连接/添加分组；受管配置、Preview 标识、真实活动回执；Hermes 连接并官方启用；Codex 授权审阅。 | **桌面问答服务出错目前只在后台 2–60 秒重试。** Hook connected 与 Desktop IPC available 不是一回事。增加独立问答连接状态，并让不支持版本清楚回原生；正常重连保留草稿、恢复后自动去除错误，不要求重装 Hook。代码：[连接行](../IslandAppLib/Presentation/LocalAgentConnectionRowsPresentation.swift)、[问答服务](../IslandCore/Sources/IslandCore/Connectors/Codex/CodexDesktopQuestionService.swift)。 |
| P1 一个待办队列 | Hook 有稳定到达队列；Codex 原生问题独立 coordinator、计数、内存草稿、显式提交、已回答回执；本轮回执显示 1.2 秒后移出/收起。 | `NotchPanelView` 将 native rows 放在 tasks 之前，Hook 与 native attention 独立。需定义一个展示投影和统一优先级，避免跳动或一个 Agent 长期占据前排，保持各自 transport/timeout 独立。验收：Claude 审批→Codex 问题→Claude 问题顺序可预测，解决一个不隐藏其他两个，不抢正在输入的焦点。代码：[面板](../IslandAppLib/Views/NotchPanel/NotchPanelView.swift)、[排序](../IslandAppLib/Presentation/TaskPresentationPolicy.swift)。 |
| P1 重启/升级恢复 | Codex 日志监测与问答重连；配置事务保留用户内容；OpenClaw 过滤非用户 run/心跳；Hermes 插件启用/活动区分。 | 准备好/启用/收到真实活动不能合为一个成功勾。Hermes 默认 profile 与标准布局之外、厂商 failure Hook 缺口、native Desktop reload 仍有验收限制。OpenClaw Gateway 重启仍是用户复制命令；后续若做 App 内重启，应是用户主动操作并先识别正在进行的任务，不能按“自动”宣传直接中断会话。验收矩阵记录旧版本、睡眠、连接中断、原生重启后的状态/去重/恢复，不制造测试会话。详见 [能力矩阵](AGENT_CAPABILITY_MATRIX.md)、[合同](INTERFACE_CONTRACT.md)。 |
| P1 精准返回 | `TaskIdentity(source,id)` 避免跨来源串会话；`SessionJumpContext` 保存临时 terminal/TTY/tmux 元数据；Codex 原生题深链打开 UUID 对应 chat。 | AgentTask 只有 source、taskURL 和终端上下文，没有统一 viewer/backend/execution owner 模型。OpenClaw 能力文档明确尚无 exact-session jump；Hermes fallback 能否回到原对话需单独验收。先逐项定义“准确会话/打开应用”的能力，不把激活窗口写成精确跳转。验收含两个同 Agent 会话、tmux 不同窗口同 pane 序号、Spaces。代码：[AgentTask](../IslandCore/Sources/IslandCore/Models/AgentTask.swift)、[JumpContext](../IslandCore/Sources/IslandCore/Models/SessionJumpContext.swift)。 |
| P2 控制打扰 | 去重 attention、原生提交/确认/回执期间暂停 hover 收起；完成态短暂优先；演示可自愿进入。 | 当前原生题和 Hook 请求均直接触发 expand，未发现统一“仅徽标/自动展开”的用户设置。先对问题独立加偏好，保留审批可见性和不丢失待办；默认无需新增复杂设置页。代码：[IslandRootView](../IslandAppLib/Views/Island/IslandRootView.swift)。 |
| P2 多会话组织 | 当前任务列表稳定排序，后台 Codex sessions 与 OpenClaw subagent/heartbeat 有过滤，避免幽灵卡。 | 过滤不等于有父子分组。AgentTask 未包含 parent identity、任务清单或 viewer 身份；应先增加来源可靠的 parent metadata 与折叠分组，再谈子代理展示开关。不能把所有后台记录直接放入会话计数。 |
| 后续扩大双向能力 | Claude Code 已支持审批/问答/计划；Codex Hook 审批和 Desktop 异步题 preview；Qwen preview 决策；其他多为 observer。 | 竞品声明 OpenClaw/OpenCode 双向，与我们能力矩阵差距明确，但需要逐厂商协议与真实回传验收。不要为视觉一致把 observer 画成可发送按钮，或靠模拟成功隐藏缺口。 |

## 能力和证据边界

- 当前 Codex Desktop 开发预览仅审阅 `26.924.20706 / 11431`、`26.924.22138 / 11645`。未知版本继续回原生；不能为追赶竞品删除精确版本与签名检查。
- 已观察本轮用户答案出现在 Codex 原生已答状态；其发送入口仍需区分。自动化逻辑测试、静态回执截图、只读 IPC 验证均不能替代“用户从岛上发送→原生接受→可见回执→移出待办”的完整实测。
- 一键连接应压缩产品自己的重复步骤，不跳过 Codex/Hermes/OpenClaw 原生要求用户作出的授权；不要求单独下载 QA launcher。
- 本文是产品差距清单，不是已承诺所有厂商能力的支持表。实际对外支持以 [AGENT_CAPABILITY_MATRIX.md](AGENT_CAPABILITY_MATRIX.md) 中逐连接器的验证级别为准。

## 本轮推进记录

基线完成后，已经补入 `CodexQuestionCoordinator.desktopConnectionState` 与服务端更新：
未运行、连接中、已连接、恢复中、版本暂不支持、暂不可用、停止，独立于 Hook 状态。
自动重试不清空版本诊断；停止/重启后旧回调不能覆盖新状态；该展示状态不能授予题目
提交能力。针对性测试已新增，统一构建和 Settings 实机观察由主任务继续验收。

OpenClaw 同轮新增用户主动的 `gateway restart --safe --json` 请求封装，限定默认
local 非 TLS profile；保留固定参数、原生忙碌延后、无强制/无自动重试、超时结果未知
边界。独立静态审查未见阻断问题，CLI fixture 不等于已重启真实 Gateway。上述差距表
保留基线，不能据此误读为这些交付尚未开始。
