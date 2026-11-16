# Vibe Island 对照审计 — 2026-10-25

本轮优先 **Codex / Claude Code**，整体核心范围仍是 Codex、Claude、Hermes、OpenClaw。SSH、手机、商业功能及新 vendor 不在本轮。排序依据是当前日常使用价值，不要求照搬竞品。

## 基线与证据边界

- 官方对照：[Vibe Island 1.0.55](https://github.com/edwluo/vibe-island-updates/releases/tag/v1.0.55)，发布于 **2026-10-23 13:23:46 UTC**；抓取记录为 `build/pending-request-validity-20261025/official-vibe-latest.json`（2026-10-25 17:50:01 UTC）。这些是官方声明，未安装、检查或独立实测竞品。
- 本地基线：[vibe-core-experience.md](vibe-core-experience.md) 的 **October 25 current checkpoint**；9 月及后续历史小节不作为新的缺失清单。
- 初始审计只读核对相关源码与已有验收记录，没有运行 build、test、UI 或 vendor 操作。以下最新状态由主代理在修复、测试和普通 App 验收完成后补入；初始审计本身不构成这些执行证据。
- 上一轮已验收安装为 **17:59:33 UTC 的 pending-request validity**：138 项相关测试通过，通用包及普通启动已验收，详细记录见 `build/pending-request-validity-20261025/verification.md`。过期响应拒绝由确定性 fixture 证明，未制造真实 vendor 请求或决定。
- 后续 **Claude MCP 工具名显示**已于 **18:12:55 UTC** 安装，成为当前版本；33 项相关测试、通用包和普通启动验收通过。详见 `build/claude-mcp-names-20261025/verification.md`。工具名与协议行为仍属于 fixture 证据，未制造真实 MCP 请求。

## 当前差距

| 对照能力 | 当前判断 | 实际剩余工作 |
| --- | --- | --- |
| 用量百分比、阈值、耗尽及周期提醒 | **已实现并安装**：本地 Codex 用量摘要、50/80/90% 阈值（默认 80%）、耗尽及供应方数据确认的新周期通知；独立 opt-in。`UsageAlertPolicy` 禁止凭定时器、旧数据及启动补报推断重置。 | **验收缺口**：真实自动阈值/耗尽/周期通知尚无实景回执。不能把“未真实触发”写为“未实现”。当前自动提醒仍 OFF。 |
| 通知可见及点击路由 | **已完成手动通知自检验收**：16:39:19 UTC 普通 App 显示“已收到测试通知的点击。”且选中 Usage & Limits。 | 此证据不替代真实配额事件，不证明声音或长时间稳定性。无需重复做同一项通知点击修复。 |
| Codex 岛内问答及审批 | **已实现**：已审查版本的原生问答、阻塞回答、命令/文件变更 allow once/deny，保留原生 fallback。真实问题出现、回答到达及原生 answered 状态已记录。 | **验收/协议边界**：岛内发送表面的独立证据仍缺；跨客户端竞争、重连需真实场景。阻塞回答与命令/文件决定缺权威下游接受回执，发送或卡片消失不能等同成功。旧 0.3.0 安全验收记录不能冒充 0.4.0。 |
| Claude 审批、问答、计划审阅与多请求 | **已实现**：官方 Hook 路径、请求身份、结构化选择、计划审阅、队列及原生 fallback 已存在。**本轮过期边界修复已安装**：提交时同步检查有效期，过期决定返回失败并中立清理，不计批准、不恢复 running；138 项相关测试通过。 | **实景验收缺口**：真实审批/问答/计划、过期点击、拒绝或中断后的清理、并发请求与配置重载验收仍开放。fixture 与普通启动不替代真实 vendor 验收。 |
| Codex / Claude 重启恢复 | **已实现并验收普通 App 重启**：2/4/8 秒有界 owner 重试、安全 fallback、Hook 排序、睡眠/监听代际 admission；最新记录为 292 项受影响测试通过。 | **验收缺口**：物理睡眠、真实 vendor 升级及活跃 Claude 问题恢复未验收。**协议限制**：Claude Desktop 冷启动恢复已开始回合仍缺可靠契约，不能以磁盘记录或内部 running 字段猜测。 |
| 审批说明先于完整命令 | **已有基础实现**：`PermissionRequestHookCodec` 提供工具标题、供应方 description 与完整 command/detail；`ActionRequestSurface` 先显示标题/说明，再显示详情。 | 不应列为全新缺失功能。优先检查真实复杂请求是否易读；不能自行编造“为什么需要批准”。 |
| Claude MCP 名称 `server: tool` | **已实现并安装**：仅 Claude 的 permission 标题、默认说明与被动 waiting 文案启用格式化。已识别的 `mcp__server__tool` 显示为 `server: tool`；歧义或不识别名称保留原文。33 项相关测试通过。 | **实景验收缺口**：待自然产生的真实 MCP 请求确认显示。原始工具标识、供应方说明、完整详情、协议响应和既有长度界限保留；Codex/Qwen 不受影响。 |
| Claude Hook 管理保护 | **已有管理边界**：共享 installer 通过受管 endpoint/marker 定位安装与卸载项，Claude facade 复用该实现。 | 不能仅凭竞品修复说明推断本地也有同一 bug。“手动删除后不自动加回”及用户 status line/settings 保留的完整当前场景，本次未独立验收。 |
| 官方 Codex 重置公告、重置卡到账/过期提醒 | **未实现对应能力**：现有模型只有本地 quota windows；`resetConfirmed` 是周期变化，不是官方公告或账户重置卡。 | 不是当前可靠性修复的前置条件。若以后做，先确认公开、受支持且已授权的数据源；不猜私有协议，也不把提醒扩展成兑换重置。 |
| Claude 用量、Codex 月度金额/余额语义 | **未实现完整对应能力**：`AgentUsageSnapshot.Provider` 仅有 Codex；window 仅有 primary/secondary 百分比、时长与重置时间，无金额、余额或供应方显示名。 | 当前时长模型可容纳较长窗口，但不能据此声称已对齐所有月度/Enterprise 金额展示。Claude 用量是独立扩展，先取得明确数据契约。 **2026-11-16 更新**：Claude Code 的 5 小时与每周限额已按公开的状态栏数据契约实现（契约 v7.2.19，默认关闭，未做真机验证）；Codex 月度金额/余额语义与 Claude 的 `spend_limit` 仍未实现。 |

官方后台命令/端口管理、macOS 跨桌面跳转优化、外观调节等是候选差异，不是本轮必须完成的清单；本次没有对它们做足以宣布完整实现或缺失的专项核对。Hermes/OpenClaw 维持既有 Preview 与独立授权边界，真实决定回执及重连验收仍开放，不抢占当前 Codex/Claude 优先级。

## 本轮完成与后续验收

1. **已完成：过期请求修复。** 有效期检查已放在实际响应提交边界，覆盖 permission、question、plan review；过期返回失败并清理，不能记录批准成功或恢复错误会话。通用构建、签名、安装和普通 App 验收均已完成；真实过期 vendor 请求仍待自然场景补验。
2. **已完成：Claude MCP 工具名可读性改进。** 展示边界把已识别名称呈现为 `server: tool`，保留未知或歧义格式；共享权限 codec 只为 Claude 启用，并同步处理被动 waiting 文案。通用构建、签名、安装和普通 App 验收已完成；真实 MCP 请求仍待自然场景补验。
3. **随自然任务补一个最小 Codex / Claude 真实请求闭环。** 使用用户自然产生的请求，记录岛内发送表面、原生接收、请求消失/结束状态，并检查一个中断或跨客户端移除场景。先补 Codex 已出现真实问题的发送来源证据，再补 Claude 当前真实请求；没有适合场景就保留待验收，不自动制造 vendor 工作或作决定。缺权威回执的路径继续显示未确认。

真实自动用量提醒和物理睡眠验收可随自然事件补证，不重复开发已安装能力；长时间稳定性、四工具完整对等和公开发布准备度仍不能由短启动检查推导。
