# Vibe Island 核心体验复核 · 2026-09-30

本轮范围仍是 Codex、Claude Code、Hermes、OpenClaw 的连接、待办、返回和恢复。只重新读取官方公开页面及发布 API；没有安装、启动或反编译竞品。本文是开始优化时的审计，不是新的实机验收证明。

## 最新基线没有变化

GitHub 官方发布 API 与 `releases/latest` 均返回 **v1.0.51，2026-09-26 01:52:51 UTC**。本次取得的前 100 条发布中没有更新的正式 App release。`hook-v1.10.0` 是独立预发布协议，不是较新的 App。

证据已保存到 `/Volumes/T7 Shield/MacMini/CodexFiles/DevIsland-Optimization/qa/vibe-experience-20260930/official-baseline/`，`manifest.json` 记录 URL、抓取时刻、HTTP 状态和 SHA-256，另有原始 HTML、提取文本及原始发布 JSON。

| 公开目标 | 精确来源 | 证据强度 |
| --- | --- | --- |
| 一次启动、自动配置、正常使用现有 Agent；无需额外 launcher | [官网 Zero Config / FAQ](https://vibeisland.app/) | 官方使用路径声明；未证明各厂商没有首次授权或重启要求。 |
| 多 Agent 状态和待办统一，回到对应会话 | [多 Agent 指南](https://vibeisland.app/guides/monitor-multiple-ai-coding-agents/) | 官方说明；不是四工具同开时的独立实测。 |
| Codex Desktop 审批/问答；Claude Desktop 精准返回 | [v1.0.44](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.44) | 有日期的具体能力声明；优先于仍把 Codex 描述成单向的旧指南。 |
| 自由回答与折叠保留草稿；默认关闭的一次后续提醒；父子会话；展开文字大小 | [v1.0.43](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.43) | 有日期的能力声明；没有公开完整实现或读状态契约。 |
| Codex 会话回顾 | [v1.0.45](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.45) | 有日期的能力声明。 |
| OpenClaw 活动/完成/审批/问题/跳回；完成卡 Markdown；提醒 1/2/3/5 分钟 | [v1.0.49](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.49) | 有日期的能力声明；未公开每种原生问题如何按 ID 回答。 |
| 返回原 viewer、正确 tmux 窗口、长任务/压缩不误变 Ready、Claude 重启恢复、OpenClaw 升级保留编辑 | [v1.0.51](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.51) | 具体修复声明；不能推论竞品所有恢复路径都已通过。 |

## 已经补齐的实现，不重复开工

依据当前源码及 [核心体验进展](vibe-core-experience.md)：单 App 内置连接、已准备/已启用/真实活动分开、Codex 问答独立连接状态、四种来源的统一待办投影、稳定顺序/计数、草稿保留、1.2 秒回执和跨来源收起保护、可选自动展开、项目分组、OpenClaw 只读连接检查与用户主动安全重启均已有实现。Hermes 官方 Python 启动方式兼容修复和 OpenClaw 本地原生审批桥也已包含在普通 universal App 中。

这些实现的自动化与隐藏原生视图检查已有记录，不能重新写成“还没做”，也不能仅凭这些检查宣布真实四工具体验已对齐。OpenClaw 的独立审批选项尚未由用户启用；这本身不是连接故障。

## 按用户影响排序的剩余差距

| 优先级 | 当前差距与本地证据 | 用户影响 | 可行验收 |
| --- | --- | --- | --- |
| P0 | **最新普通 App 的真实闭环仍未完整验收。** Hermes 只有新服务对真实 backend 返回 idle 的检查；OpenClaw 新审批路径尚待独立启用和真实决定；Codex 已答状态已证实，发送入口和实时回执尚未独立捕获。见 [核心体验进展](vibe-core-experience.md#remaining-real-world-acceptance)。 | 显示“连接好了”仍可能没有真正可处理的待办，用户需要反复来问。 | 每工具用用户已有的自然请求核对出现、原生/岛两边处理、回执、移除和下一轮；记录发送入口。没有自然请求时明确待验收，不制造对话或替用户批准。 |
| P1 | **已装连接的日常恢复和升级验证不完整。** 新受管 OpenClaw 文件仍需普通 App 更新/加载；Hermes 原生插件终态、重复轮次与遗漏 Hook 有边界。 | 每次升级/唤醒后重新检查，或者任务一直显示工作中。 | App 重开、厂商重开、睡眠/唤醒、配置更新、两轮连续任务：不重复待办、不丢已确认结果、不把 idle 当成功、不强停任务；用户配置保留。每种失败给一个明确下一步。 |
| P1 | **真正回到当前对话。** Codex/OpenClaw 有明确 URL 交接；Hermes 和普通终端可能仅激活应用。`AgentTask`/`SessionJumpContext` 没有统一 viewer/owner 模型。 | 点击岛后还要找 tab/对话，多开越明显。 | 两个同 Agent 会话、两个工作区、不同 Space、tmux 同 pane 序号不同窗口，观察实际落点；只打开应用时文案准确，不宣传精确返回。优先用户实际安装的容器。 |
| P1 | **没有“仍待处理时提醒一次”。** `TaskNotificationPreferences` 只有即时注意力、完成、声音、自动展开；没有延后提醒策略。 | 用户离开键盘或忽略一次通知后容易漏掉待办。 | 默认关闭，1/2/3/5 分钟，仅当前真实 pending 请求提醒一次；已答、发送中、未知结果、过期/旧轮次、停用、睡眠取消；多请求合并提醒，不复制命令或问题到通知。 |
| P2 | **正文大小不可调。** `Typography.swift` 的 islandBody/islandCode 等是固定大小。 | 长命令、长问题和高分屏阅读负担较大。 | 一个展开文字大小偏好；中英文长文、选项、脚注、代码均可读，操作栏不被推走，最小屏幕可滚动；辅助功能对比度和减少动态效果继续有效。 |
| P2 | **项目分组还不是父子会话。** `AgentTask` 没有 parent identity；`IslandProjectGroup` 只按工作目录分组，Codex/OpenClaw 部分后台活动被过滤。 | 多代理并行时不能从主任务看可靠的子任务关系。 | 只接入来源明确的 parent ID；孩子归于父会话且主任务数不膨胀；子请求仍能找到正确 owner；结束/重启不留下孤儿。没有关系证据不按标题或目录猜父子。 |
| P2 | **完成后缺少结果回顾。** 当前 `TaskCard` 显示标题/状态/阶段/时间；`AgentTask` 不含完成正文。 | 用户知道完成，却仍需切回查看结果。 | 先为已拥有合法、稳定内容来源的工具增加有限回顾；Markdown 长表/代码可滚动，来源/轮次准确，失败不显示旧答案。不为视觉一致扩大所有连接器的内容读取。 |
| 协议缺口 | **OpenClaw 通用结构化问题和 Hermes owner-bound 跳转。** 当前能力合同已注明缺乏可验证原生契约。 | 这两条路径仍需回原应用。 | 先取得版本化、按请求 ID 绑定的官方契约再开放按钮；普通 `chat.send`、窗口激活、模拟输入不能冒充原生回答或精准定位。 |

“悬停延迟”不直接列为待修复：当前 `IslandCoordinator` 的明确设计是悬停只加宽、点击展开，生产未使用 `scheduleExpand`。竞品提供 hover-delay 设置，不构成改掉当前交互语义的理由。完成提醒默认关闭、声音跟随 macOS 通知权限，以及点击通知先开岛，也已经是当前行为。

## 本轮收口标准

先完成 P0/P1 的可交付实现与真实验收，再补正文可读性。父子关系和结果回顾分别以来源契约推进，不把额外 Agent、SSH、手机通知、商业功能或所有终端适配放回本轮范围。

只有四工具的日常请求、并发、返回、重复轮次和恢复有对应证据，才能称“核心日常体验已对齐”。仅完成新代码、增加测试数量、或静态截图相似都不能替代这个结论；官方本身未公开的私有机制也不应成为靠猜测追赶的目标。

## 本轮实施更新

审计后已实现默认关闭的一次待办提醒及 1/2/3/5 分钟策略。候选只来自当前 Hook 请求、可见且已连接的 Codex 原生题，以及已启用且 ready 的 Hermes/OpenClaw 原生审批；普通旧 Waiting 卡、发送中、未知结果和已结束轮次不能触发。计时到点重新读取真实状态，响应/过期/禁用/睡眠取消；唤醒不补发过时提醒。通知仅含通用提示、不含命令或问题，点击只打开岛。逻辑/生命周期/各来源过滤测试已编写，集成测试和普通 App 验证由主任务统一完成；此更新不提前声称测试通过。

展开阅读字号也已加入 standard/larger 两档；larger 为正文增加 2pt，不改变收起岛和按钮。长命令、题干与选项可以滚动，操作栏固定，原生草稿/选区/中文输入组合状态继续保留。超高回执不会被误计为已读，用户仍可主动收岛清理。布局及编辑器回归已准备，整体测试与普通 App 验收尚未据此宣布完成。
