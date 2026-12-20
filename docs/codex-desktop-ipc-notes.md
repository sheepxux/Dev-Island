# Codex Desktop IPC：问答接入证据

## 当前状态 — 2026-11-25：安装版 26.1120.50957 / 30866 已没有这条通道

这台 Mac 上的 Codex 桌面版在 2026-11-24 23:03 更新到 **26.1120.50957 / 30866**（内置 codex-cli
0.171.0-alpha.13.2）。按上次的区域清单对前后端重新做了静态复核（只读、未连接、未落盘厂商源码），
两份复核的结论一致：**不兼容，而且不是改几行能适配的：这条本地 IPC 通道被整个拿掉了。**

- 后端 43 个模块、前端 9,610 个 JS 文件以及整个 `app.asar` 的原始字节里，`thread-stream-state-changed`、
  `thread-stream-following-changed`、`thread-owner-discovery`、所有 `thread-follower-*`、`handledByClientId`、
  `acceptedTextChanges` 的出现次数都是 0。IPC 路由、IPC 客户端、owner 发现、快照/补丁的发布与应用、
  follower 分发都已删除；会话管理移进了 Electron 的 utility 进程，走 MessagePort，`ipcBridge` 为 null。
- `~/.codex/ipc/ipc.sock` 还在，但日期是 11 月 19 日，早于这次更新：是旧版本留下的文件，没有进程在听。
  运行中的桌面版只持有 `/tmp/codex-app-tools/<uuid>.sock`、浏览器工具的管道和它的单例 socket，
  都不是替代品，也没有复核过。
- 载荷形状大多没变（异步问题 ID、回复信封与 `\n## My request:\n`、`answers[questionID].answers`、
  `accept` / `decline`、steer 参数），但没有任何外部入口可以送达。`conversationState.turnHistory`
  去掉了 `{kind:"canonical", history}` 这层包装：将来若有新的状态来源，`CodexNativeQuestions` 的解析
  也得跟着改。
- **因此不把 30866 加进审核表**（`CodexDesktopCompatibility`）。版本预检照旧在打开 socket 之前就拒绝，
  不产生连接尝试。`CodexDesktopConnectionTests.testTheBuildThatRemovedTheTransportIsNotAdmitted` 固定这一点。

对 Dev Island 的后果（只要安装的是这一版或之后同样结构的版本）：

- Codex 桌面版的原生审批卡、岛内回答提问、以及“这一回合仍在运行”的桌面证明都不再可用。
- Codex 桌面版的状态只剩两条路：读会话日志（开始、结束、当前步骤）和 Hook（`PermissionRequest` 的审批、
  会话生命周期）。提问没有对应的 Hook；合约 v7.2.81 起从日志里的 `request_user_input_async` 读出，
  会话显示为等你，在 Codex 里回答。
- 证据在 `build/codex-30866-compatibility/`（`backend-review.*`、`frontend-review.*`；该目录不进版本库）。
  ASAR 在读取前后一致（SHA-256 `c6488597…631f13`），模块哈希与完整性条目一致，签名严格校验通过
  （`com.openai.codex`，Team `2DC432GLL2`）。

没有确认的：运行时行为（没有连接任何东西，结论来自静态阅读、`lsof` 和文件日期）；随包的 Computer Use
辅助程序里还留着这套协议的客户端字符串，没有反汇编，不知道是否还在用；`/tmp/codex-app-tools` 管道能读到什么。

## 历史兼容范围 — 2026-11-20

已复核当前安装的 **26.1111.71704 / 29030**。厂商把打包方式整个换了（后端变为
`.vite/build/early-bootstrap*.js` 分块，前端变为 `webview/assets/async/*` 编号分块），
所以没有沿用旧哈希，而是按上次的区域清单逐项重读：后端 4 个模块、前端 9 个模块共 62 个区域，
模块哈希与 ASAR 完整性条目一致，ASAR 在读取前后未变。

- **唯一的破坏性变化**：`thread-stream-state-changed` 从 v11 升到 **v13**。连接现在按精确版本/build
  记录它发送的状态版本（`CodexDesktopCompatibility.stateStreamVersion`：29030 为 13，此前各版为 11），
  其他版本号的快照与补丁一律不读。Dev Island 读取的 conversationState 字段名称、位置、类型均未变。
- **不变**：套接字路径与权限、4 字节小端帧、initialize v0、owner discovery/follow v1、
  steer/submit/命令与文件决定 v1、hostId 版本加一规则、canonical 历史、精确 requestId、
  `answers[questionID].answers`、`accept`/`decline`、回复包络与 `\n## My request:\n` 分隔符。
- **原生关闭的场景**：26.1111 在 durable 模式的 aeon 线程里不提供异步问题的回答入口。Dev Island
  更保守：会话状态 `mode == "durable"`、`threadStartKind == "aeon"` 或 `threadSource == "aeon"`
  任一成立，异步问题照常显示但标为 `native-only-thread`，不从岛上发送。
- **已回答判定对齐原生**：引导消息 `status == "accepted"` 或 `steerAcknowledged == true` 都算已回答
  （后者是 durable 主机或线程上记录的确认）。
- **更稳的一处**：命令/文件决定现在由 owner 等待写入完成，写入失败会以 IPC 错误返回；
  写入成功仍不代表已生效，Dev Island 继续显示结果未确认。
- **未适配、只记录**：原生回复解析会剥掉 `[from: …]` 行或 `<codex_multi_user_message>` 包装，
  本构建的本地 composer 不会产生它们，Dev Island 不识别时只会漏判、不会误判；
  socket 路径超过 103 字节时厂商改用 `/tmp/codex-ipc-<uid>/…` 符号链接，Dev Island 对此失败关闭。

生产 Swift 握手（connect → initialize → close）对真实签名对端通过：两道版本门为真，
状态版本 13；未发现会话、未跟随对话、未读取对话内容、未提交任何回答或审批。
证据见 `build/codex-29030-compatibility/`（`backend-review.*`、`frontend-review.*`、
`production-handshake-probe.json`）。真实问题/审批经岛发送的验收仍待自然场景。

## 历史兼容范围 — 2026-10-25

已复核当前安装的 **26.1021.31345 / 21828**。前后端八个模块、47 个函数区域
的哈希独立复核一致；帧、方法版本、owner/follow、state v11、普通问答与命令/文件
审批契约保持兼容。仅新增这一精确版本/build 组合，签名、peer 身份、owner/epoch、
新鲜快照、单次发送与未知结果不重发的规则不变。

新版原生 composer 的回答可以包含上下文前缀及多段 text。解析器现在只对最多
128 段纯 text 作换行拼接，先限制完整输入不超过 1 MiB，再按最后一个精确
`\n## My request:\n` 分隔取请求正文；之后仍要求完整回答 envelope、精确题目 ID、
原题干、原 turn/targetTurnId，以及 steering 的 accepted 状态。附件、未知输入和
特殊 comment 组合保持保守回退；后续 turn 的原生回答不宣称完整同步。容量限制
是 Dev Island 的边界，并非厂商上限。

155 项受影响测试通过。生产 transport 的真实签名 peer connect → initialize → close
通过，未订阅会话、提交答案或审批。普通 blocking/审批仍没有权威下游接收回执，
请求消失不等于成功；async 的已答状态与真实用户从岛发送的验收继续分开。
证据及安装结果见 `build/codex-21828-compatibility/verification.md`。

## 历史兼容范围 — 2026-10-07

已复核当前安装的 **26.1002.52244 / 13536**。八个相关前后端模块的名称和
哈希已重新记录，42 个函数范围独立核验通过；当前使用的帧、方法版本、路由、
题目/答案结构和审批选项保持兼容。因此只增加这一精确版本与 build 配对，
不修改 parser、发送协议、peer 身份、owner/epoch 或新鲜快照检查。

该版本与 26.930.61225 / 13232 均支持用户主动单次异步回答、普通 blocking
回答，以及完整命令/文件变更的本次允许或拒绝。异步回答仍以原生 accepted echo
确认；blocking 和审批的 wrapper success、请求消失和 resolved 仍不能确认
下游生效，继续显示结果未确认并保留草稿。复杂表单仍回原生，结果未知不自动重发。
没有新增 caller expectedTurnId 或服务端原子校验，既有跨端竞态限制仍适用。

改动前的生产探针返回 unsupportedDesktopVersion；改动后真实签名 peer 的
connect → initialize → close 通过。150 项相关回归通过，包括两个版本门槛、
相邻/混用配对拒绝和 fixture 不获得能力。探针没有订阅会话、发送答案或审批。
证据：`build/codex-13536-compatibility/`。静态合同、测试和握手不代表真实用户
决定已完成验收。以下内容保留历次复核时间和当时的能力范围。

## 历史研究与验证

研究日期：2026-09-26。范围是当前安装的 ChatGPT/Codex Desktop 自身可读资源与 ASAR JavaScript；不是 Vibe Island 的实现。

初次静态研究没有启动新 App、修改 App 或真实配置、读取凭据、连接 socket 或提交会话答案。后续只读连接和本地 Dev Island App 验证见下文。该 IPC 是桌面端内部协调接口，目前没有查得第三方兼容性承诺。

以上描述最初静态研究阶段。2026-09-26 后续已完成**只读 live 验证**：独立
`dev-island` 握手、已签名的当前用户 Desktop peer、owner discovery、定向 follow、
取消订阅与关闭全部成功。生产 Swift transport/parser 再次验证 authoritative snapshot，
最初识别 6 个原生问题与 1 个已答题，随后识别当前回合新产生的第 7 题。
普通 Dev Island App 已实际显示这道题的选项和自由输入；未代替用户发送任何答案。证据（不含正文）保存在
T7 的 `CodexFiles/DevIsland-Optimization/qa/codex-native-ipc-20260926/`。

当前 snapshot 的 `turns` 为空，真实历史位于 `turnHistory.kind=canonical`，
`history.entitiesByKey` 保存 turn，`islands[].entries[].value` 提供有序索引；最后
island 的 `newerBoundary.status=exhausted` 才能确定最新 turn。异步题实际形状为
`agentMessage.questions:[{title,options?}]`，原生标准化器将缺省/null options转空数组。
已观测快照约 14 MiB；实现限制单帧 32 MiB，初始 follow 串行获取快照，题目投影
在后台执行，不保留完整历史。已观测 reasoning summary append 与普通文字增量不应
触发整个快照反复读取；结构、题目、回合与回答变化重新获取权威快照。

回传实现保留 typed request ID 与原生异步 envelope，`restoreMessage` 保留明确用户
答案和必要空附件上下文，不伪造权限、工具输出或原生客户端身份。当前开发版为上述
精确桌面版本开放用户主动异步提交；阻塞写入仍关闭。没有 `expectedTurnId` 的限制
不能由客户端完全消除：不承诺跨端原子去重，接受回执必须来自后续原生已答状态。

## 版本与证据位置

- App：`/Applications/ChatGPT.app`
- Bundle ID：`com.openai.codex`
- ASAR：`/Applications/ChatGPT.app/Contents/Resources/app.asar`

开发预览只允许以下经过核对的精确版本与 build 组合；每次连接仍核验当前用户的
peer、固定 App 路径、`com.openai.codex` 与 OpenAI Team `2DC432GLL2` 的有效签名。
连接准入与异步回复能力共用同一白名单，不能混用版本和 build，也不自动接受更新版本。

| 核对日期 | `CFBundleShortVersionString` | `CFBundleVersion` | 范围 |
| --- | --- | --- | --- |
| 2026-09-26 | `26.924.20706` | `11431` | 原始静态研究与只读 live 验证 |
| 2026-09-29 | `26.924.22138` | `11645` | 静态合同及生产 Swift 只读探针复核通过 |
| 2026-09-30 | `26.928.21956` | `12404` | 签名、静态合同及生产 Swift 只读探针复核通过 |
| 2026-10-02 | `26.930.21537` | `12776` | 签名、静态合同及生产 Swift 只读探针复核通过 |
| 2026-10-05 | `26.930.51102` | `13100` | 签名、静态合同及生产 Swift 握手/关闭通过；未订阅会话 |
| 2026-10-06 | `26.930.61225` | `13232` | 当时安装版，签名、静态合同及生产 Swift 握手/关闭通过；未订阅会话 |
| 2026-10-07 | `26.1002.52244` | `13536` | 当时安装版，前后端合同、相关回归及生产 Swift 握手/关闭通过 |
| 2026-10-25 | `26.1021.31345` | `21828` | 当时安装版；前后端合同、composer 回答识别适配、155 项回归及生产 Swift 握手/关闭通过 |
| 2026-11-20 | `26.1111.71704` | `29030` | 当前安装版；打包重排后前后端 62 个区域逐项重读，状态版本 v13 按版本适配，durable/aeon 线程不代答，生产 Swift 握手/关闭通过 |

原始六版的以下总结保留历史边界；后两次适配以本文顶部的当前/历史兼容范围为准。
以上原始六版使用相同帧格式、方法版本、本地 follower 路由、题目 ID 与答案包络，以及
accepted steering/userMessage 确认规则。`restoreMessage` 仍为必需上下文；没有新增
调用方 `expectedTurnId` 约束。仅允许用户主动单次异步回复，阻塞写入继续关闭，
这次兼容复核没有提交任何答案或开启模型回合。

2026-09-29 的生产探针获取了 authoritative canonical snapshot，识别五组问题、两个已答题，
其中用户本轮的回执偏好答案已由原生状态确认；不能据此判定答案来自岛上还是 Codex
原生卡片。快照约 3.9 MB，取消订阅与关闭成功。证据、模块哈希及锚点位置保存在
T7 的 `CodexFiles/DevIsland-Optimization/qa/codex-question-receipt-20260929/`，
未保存完整会话正文或复制第三方实现进入项目。

下表使用初次审阅版 `26.924.20706 / 11431` 的 ASAR 内部文件名及检索锚点定位，
不复制第三方实现代码。

| 标识 | ASAR 内部模块 | 静态证据锚点 |
| --- | --- | --- |
| A | `.vite/build/application-network-startup-CY4ZWOz-.js` | `resolveCodexHome`、`ipc.sock`、`Invalid frame length`、`readUInt32LE`、`writeUInt32LE` |
| B | `.vite/build/src-Z8EKS_tU.js` | `IpcRouter`、`IpcClient`、`registerClient`、`thread-owner-discovery`、`thread-follower-steer-turn` |
| C | `.vite/build/src-B5IOaahd.js` | IPC 方法版本表：`thread-stream-state-changed`、`thread-follower-submit-user-input` 等 |
| D | `.vite/build/main-BefHSPFJ.js` | `handleThreadFollowerRequest`、`replyWithUserInputResponse`、`steerTurn`、`serverRequest/resolved`、`handleThreadStreamFollowingChanged` |
| E | `webview/assets/app-shared-588591d226f4.js` | `request_user_input_async`、`questionItemId`、`send_user_message_question_reply`、`answersByQuestionItemId` |
| F | `webview/assets/app-primary-620c47f764fe.js` | `send_user_message_async_question`、`Couldn’t send response`、当前回合与题目草稿的检查 |

2026-09-29 核对版 `26.924.22138 / 11645` 的 A/C 模块名称不变，其余对应模块为：

| 标识 | 当前 ASAR 内部模块 |
| --- | --- |
| B | `.vite/build/src-BSSLXJxP.js` |
| D | `.vite/build/main-C5425b_s.js` |
| E | `webview/assets/app-shared-36eae88777f2.js` |
| F | `webview/assets/app-primary-cca0c1a58f0f.js` |

2026-09-30 核对版 `26.928.21956 / 12404` 将 router、owner handler 和 steering
实现整合进新的 bootstrap 模块。复核锚点与模块哈希保存在
T7 的 `CodexFiles/DevIsland-Optimization/qa/codex-version-compatibility-20260930/`：

| 范围 | 当前 ASAR 内部模块 |
| --- | --- |
| 帧与 socket | `.vite/build/application-network-startup-D74LEWDz.js` |
| 方法版本 | `.vite/build/src-ghAWefM3.js` |
| Router、owner handler、steer | `.vite/build/bootstrap-B7ariqxX.js` |
| Desktop 身份与 manager 连接 | `.vite/build/main-BbeJ4AAR.js` |
| 题目 ID 与已答投影 | `webview/assets/app-shared-eececb2d2eb0.js` |
| 原生异步题提交 UI | `webview/assets/app-primary-83ab2f0c1a5c.js` |

本次核对的真实 peer 是当前用户的已签名 Desktop。只读 initialize、owner discovery、
定向 follow、v11 canonical snapshot、unfollow 和关闭全部通过，最大帧约 3.55 MB。
当前生产 Swift transport/parser 配合仅加入精确版本对的 QA 副本，识别五组问题、
两个已有答案、零个不支持的题组；当前回合运行中且没有当前题。新增的
`supportsUntrustedAppInput` 元数据用于带 `responseItems` 的 start-turn 路径，
本接入不走该路径。没有创建会话、开启模型回合、发送答案或改变真实配置。

**升级体验验收边界：** 新版准入与真实只读解析已验证；打包后设置页重新显示问答就绪、
用户从岛上提交新答案及其可见回执仍需独立验收。旧答案的存在不证明本轮发生过回传。
原有双端竞态限制保留，阻塞式写入仍关闭。

### 2026-10-02 安装版复核

`26.930.21537 / 12776` 的严格 deep 签名验证通过，当前用户 IPC peer 为 PID 48511，
路径及 OpenAI Team 身份不变。以下 ASAR 模块已重新核对；只记录模块哈希与锚点位置，
未将第三方实现保存进项目或 QA 目录。

| 范围 | 当前 ASAR 内部模块 |
| --- | --- |
| 帧与 socket | `.vite/build/application-network-startup-DN7Ktmlk.js` |
| 方法版本 | `.vite/build/src-CiqPSNHo.js` |
| Router、owner handler、steer | `.vite/build/bootstrap-yYZ8rgHq.js` |
| Desktop manager 连接 | `.vite/build/main-C3nRcJ3D.js` |
| 题目 ID 与已答投影 | `webview/assets/app-shared-59042e7300f7.js` |
| 原生异步题提交 UI | `webview/assets/app-primary-c9f7ac16cee9.js` |

相关契约保持不变：little-endian JSON 帧、initialize v0、独立客户端身份、owner/follow v1、
state v11、本地 follower steer v1 及必需的 restoreMessage。题目稳定 ID 与 accepted
steering/userMessage 确认规则不变。owner 的 steer 仍读取其当前 turn 并可能在不匹配时
重试，没有新增 follower 调用方 expectedTurnId；现有预检、owner/epoch 绑定和结果未知
不自动重发的边界必须保留。

只读 initialize → owner discovery → 定向 follow → canonical snapshot → unfollow/close
成功，最大帧 1,080,084 bytes。当前生产 Swift transport/parser 配合仅增加精确版本对的
QA 副本识别 1 组、1 题、0 个已答题、0 个不支持的题组；authoritative=true，当前回合
运行中且无当前题。没有创建会话、开启回合、发送答案或改用户配置。题目计数只描述这次
实际返回的快照，不是历史问题数量或本轮答题验收。

证据位于 T7 `CodexFiles/DevIsland-Optimization/qa/codex-version-compatibility-20261002/`。
准入仍只增加这一精确 pair；邻近版本/build 及混用旧版本/build 继续拒绝。打包后的就绪状态
和真实用户提交回执由实机验收单独确认。

### 2026-10-05 安装版复核

当前安装版已更新至 `26.930.51102 / 13100`。此前精确版本白名单拒绝该组合，
会使原生问答暂不可用。本次仅加入这个经过复核的版本与 build；不放宽相邻版本、
混用 build、peer 身份或签名检查。严格 deep 签名验证通过，Bundle ID 和 OpenAI
Team 保持不变，签名时间为 2026-10-04。

以下六个模块已按前次合同逐项复核，QA 仅保存名称、SHA-256 和定位锚点，未保存
第三方实现：

| 范围 | 当前 ASAR 内部模块 |
| --- | --- |
| 帧与 socket | `.vite/build/application-network-startup-BEAX-hka.js` |
| 方法版本 | `.vite/build/src-C1dW0Du8.js` |
| Router、owner handler、steer | `.vite/build/bootstrap-CXJAEjVI.js` |
| Desktop manager 连接 | `.vite/build/main-C7cfj__D.js` |
| 题目 ID 与已答投影 | `webview/assets/app-shared-9d148924be0b.js` |
| 原生异步题提交 UI | `webview/assets/app-primary-c0280d43ce72.js` |

帧、initialize、owner/follow、state v11、steer/submit v1、restoreMessage、
稳定题目 ID 及 accepted steering/userMessage 回执规则均未变。原生 UI 仍在发送前
检查题目所属回合与 inProgress 状态。follower steer 仍不接受调用方 expectedTurnId，
owner 仍可在回合不匹配后重试；现有跨端竞态限制、预检、结果未知不重发策略必须保留。

使用当前生产 Swift transport 直接编译的只读探针通过 connect → initialize → close，
包括真实当前用户 peer、固定路径、签名和精确版本检查。本次探针没有 owner discovery、
follow 或会话快照读取，也没有提交答案、开启回合或改变真实配置。静态合同与握手
通过不等于这版已经完成真实问答回传验收；阻塞式写入继续关闭。

证据位于 T7 `CodexFiles/DevIsland-Optimization/qa/codex-version-compatibility-20261005/`。
版本回归继续覆盖新旧 pair 混用、相邻版本和相邻 build 拒绝；root 统一执行相关测试
与打包后的设置页验证。

### 2026-10-06 安装版复核

真实 Settings 显示当前版本问答不受支持；安装版已更新为 `26.930.61225 / 13232`。
旧生产 transport 的只读探针返回 `unsupportedDesktopVersion`，新增精确配对断言也
在修改前失败。此次只增加这一配对，混用旧新 build、相邻版本和相邻 build 仍拒绝。

严格 deep 签名验证通过，`com.openai.codex` / OpenAI Team `2DC432GLL2` 保持不变。
四个后端模块的名称、字节数和 SHA-256 与 10 月 5 日已复核版完全一致；两个 webview
模块名称及全文件 SHA 改变，但题目 ID、accepted / echo 关联、原 turn / inProgress
预检和 restoration 相关函数复核无不兼容变化。原生附加的 `messageThreadId` 与
`responsesapiClientMetadata.source` 不构成 follower 必需字段，不伪造原生来源元数据。
没有新增 parser 或发送逻辑；blocking 写入仍关闭，缺少 caller expectedTurnId 与
owner mismatch 重试的已有跨端竞态限制保持不变。

仅保存模块/函数范围哈希、定位锚点和分析，未保存第三方实现源码。证据位于 T7
`CodexFiles/DevIsland-Optimization/qa/codex-version-compatibility-20261006/`。
root 以当前生产 transport 编译的探针通过真实 connect → initialize → close，未发现
owner、未订阅、未读取会话，也未发送答案。54 Core + 59 AppLib 共 113 项相关回归通过；
独立精确 diff 审查通过。普通 App 构建安装结果见 `docs/vibe-core-experience.md` 最新记录；
静态与握手通过不等于真实回答回传。

## 最小协议证据表

### 2026-10-06 精确请求主动操作

当前开发实现为精确 `26.930.61225 / 13232` 增加用户主动单次 blocking 回答、
普通命令和完整文件变更审批。发送前复用现有 full snapshot 刷新，核对 owner、epoch、
revision、typed request ID 和完整请求指纹；文件审批还绑定原 turn/item 的全部
path/kind/diff/move、工作目录和 grantRoot。命令/文件只提供 `accept`（本次）和
`decline`，不生成会话级允许或策略修改；权限表单、连接器表单、复杂网络请求和
无法完整展示的文件变更继续回原生处理。

再次核对 owner 后确认：wrapper 在缺少请求时仍返回 `{ok:true}`；主进程注入的
`sendAppServerResponse` 调用底层异步 `sendResponse` 后，只记录 rejection，不向
follower 返回该 Promise。原生请求移除、blocking item `completed` 和
`serverRequest/resolved` 都不能证明本次选择已生效。因此 blocking 和审批发送后只
显示结果未确认；blocking 消失变为 unavailable/withdrawn 并保留草稿，不显示已回答。
只有已核对的 async accepted echo 能生成 Codex 已答回执。独立 OpenClaw 表单适配器
的 resolutionId + exact answers 回执不受这一 Codex 限制影响。

native follower 方法只有 request ID，没有 expected revision/content fingerprint。
刷新后的发送仍存在跨端竞态，不能承诺服务端原子绑定或去重。超时、断线、owner 变化
不自动重发，不代替用户做任何审批。本次仅静态核对并实现合成回归；没有发送真实答案
或真实审批，不能把 wrapper success 当成实机闭环验收。

证据：`build/codex-exact-request-actions/contract-evidence.json`，仅含已安装模块和
函数范围的 SHA-256、字节定位及结论，没有保存第三方实现源码。

| 项目 | 已确认的安装版行为 | 设计含义 / 待实测边界 |
| --- | --- | --- |
| 连接位置 | A：优先 `$CODEX_HOME/ipc/ipc.sock`；未设置时使用 `~/.codex/ipc/ipc.sock`。兼容位置为系统 `tmpdir()/codex-ipc/ipc-<uid>.sock`。 | 实际只读连接已验证 `~/.codex/ipc/ipc.sock`。只连接已存在、当前用户拥有的 socket；不启动路由器或修改 Desktop IPC 路径。 |
| 文件权限 | A：新目录使用 `0700`，socket 使用 `0600`；检查目录/socket 为当前用户拥有。兼容目录不得组可写或其他用户可写。 | 复用相同身份与路径检查；不放宽权限、不读取认证材料。 |
| 帧格式 | A：4 字节无符号 little-endian 长度，随后是对应字节数的 UTF-8 JSON；长度为 0 或大于 268435456 时断开。 | 这不是 app-server 的 WebSocket 或 JSONL。客户端应设置更小且合理的自身资源上限。 |
| 握手 | B：`type=request`、UUID `requestId`、初始 `sourceClientId=initializing-client`、`method=initialize`、`version=0`、`params.clientType`。成功响应含 `resultType=success`、`method=initialize`、`handledByClientId`、`result.clientId`。 | 后续使用服务端分配的 clientId。握手、断线和版本不匹配须单独处理。 |
| 客户端身份 | B：`registerClient` 将 `params.clientType` 存储并广播；该入口未见枚举白名单或依据 clientType 的授权分支。D 中官方客户端使用 `desktop`。 | 独立 `dev-island` 身份已通过当前版只读握手，不冒充 `desktop` 或其他客户端。当前版接受不等于未来兼容性承诺。 |
| Owner 发现 | B：`thread-owner-discovery`，版本 1，参数为 `hostId` 与 `conversationId`；返回处理方 `handledByClientId`。没有可处理客户端时返回 `no-client-found`。 | 将题目绑定至 host、conversation、owner；发现不能证明随后写入仍由同一 owner 处理。 |
| 路由选择 | B：每次请求会向目标客户端发 `client-discovery-request`，目标按方法版本、handler 和 owner 状态回答 `canHandle`，之后才转发。 | 已实测第三方连接、owner discovery 和定向 follow；真实用户答案的接受仍待验证。 |
| 请求响应 | B：请求包含 `requestId/sourceClientId/version/method/params`，可带 `targetClientId/hostId/timeoutMs`。成功响应带原 `requestId`、`method`、`handledByClientId`、`result`；失败为 `resultType=error` 与 `error`。 | 关联请求 ID、方法与 owner，不能只检查 socket 写成功。超时或断线可能是结果未知，不能自动重发答案。 |
| 方法版本 | C：本地 `thread-follower-steer-turn`、`thread-follower-submit-user-input` 都是版本 1。顶层 hostId 非空时，`thread-follower-*` 版本加 1。官方本地调用省略顶层 hostId。 | discovery/follow 参数内部仍包含 `hostId=local`。不要把参数内部 hostId 与请求顶层 hostId 混淆。 |
| 订阅状态 | B/D：广播 `thread-stream-following-changed`，版本 1；参数 `hostId/conversationId/following`，可定向 `targetClientIds=[owner]`。owner 收到 `following=true` 后发送 snapshot；重复 follow 也能请求当前 snapshot。 | 定向订阅和取消订阅已实测。订阅会影响 owner 的订阅/保活状态；退出时取消订阅，不提交用户消息或假冒线程 owner。 |
| 状态推送 | C/D：`thread-stream-state-changed` 版本 11；`params` 含 `hostId/conversationId/change`。change 为 snapshot：`revision/conversationState`；或 patches：`baseRevision/revision/patches/acceptedTextChanges`。 | 只接受绑定 owner 的推送。补丁必须匹配当前 baseRevision；缺帧、换 owner、断线后重新取 snapshot，不继续套用旧补丁。 |

## 两种问题必须分开

| 项目 | 阻塞式结构化问题 | 异步问题 |
| --- | --- | --- |
| 来源 | `conversationState.requests` 中 `item/tool/requestUserInput`，包含独立 request ID、turn ID、问题列表。 | turn 的 `agentMessage.questions`，通常 `delivery=async`。不是待回复的 server request。 |
| 标识 | 原请求 ID，以及其问题列表里的 question ID。 | `JSON.stringify(["request_user_input_async", sourceItemId, questionIndex])`。另保留 host、conversation、原始 turn 和 sourceItemId。 |
| 回复路由 | `thread-follower-submit-user-input`。参数 `conversationId/requestId/response`；response 为 `answers` 映射，每题对应 `answers: string[]`。 | `thread-follower-steer-turn`。不得把 questionItemId 当成 submit-user-input 的 requestId。 |
| 分组 | 原生 response 属于整个请求；按组确认并提交。 | XML 包络可以容纳一个或多个回答；Dev Island 可以单题明确确认后提交一个元素。 |
| 完成信息 | `serverRequest/resolved` 移除请求并更新问题项目；原生窗口先答也会反映在状态中。 | E 从 `userMessage` 或 **status 为 accepted** 的 `steeringUserMessage` 中解析包络，并按 questionItemId 建立已答映射；没有专属 serverRequest/resolved。 |
| 成功边界 | D 的 handler 找不到 request 时会直接返回，外层仍可能响应 `{ok:true}`。因此 ok 不能独立证明答案送达。 | 需要观察接受的 steering 项目或用户消息，并确认包络、题目 ID、目标会话/回合。IPC 写成功或仅进入 submitting 状态不算已答。 |

异步答案使用普通用户输入中的文本包络，字段形状为：

```text
<send_user_message_question_reply>
[{"questionItemId":"<稳定题目ID>","question":"<原题文本>","answer":"<用户明确提交的答案>"}]
</send_user_message_question_reply>
```

E 的解析器接受单个对象或非空数组。识别已答信息时，它要求消息只有一个 text 项目；忽略尚未 accepted 的 steering 项目，并关联 steering 与随后用户消息的回声，避免重复计算。仅看到同样的自然语言答案不应认定特定题目已答。

D 中异步 follower 路由传入的字段包括 `conversationId`、`input`、`restoreMessage`、`serviceTier`、`attachments`、`clientUserMessageId`、`additionalContext`、`toolOutput`。已确认调用形状，**尚未完成第三方所需最小合法 restoreMessage/context 的实测**。不得为通过调用而伪造权限、工具输出或来源。`clientUserMessageId` 可用于关联，但本次研究未证明其具有端到端幂等保证。

## 当前回合边界与竞态

F 中原生异步问答 UI 先检查题目所属 turn 仍等于当前 turn，且状态为 `inProgress`；随后才 steer。D 中 owner 的 steer 同样要求当前存在运行中的回合，底层使用 `turn/steer`。

然而 **follower IPC 的 steer 参数没有 expectedTurnId**。owner 会读取调用时最新的运行回合，并且对某些回合不匹配错误存在改用新回合重试的逻辑。外部客户端“先读取状态、再提交”之间仍有 TOCTOU：读取时题目属于回合 A，调用时可能已经进入回合 B。客户端再次预检只能缩短窗口，不能声称提供服务端原子绑定。

设计必须保留以下边界：

- completed、interrupted、owner 变化、断线、状态缺帧时禁用提交，保存草稿并提供“回到 Codex”。
- 不把过期异步问题自动改成 `thread-follower-start-turn`；没有发现完成后仍可原地答旧题的专用 IPC 方法。
- 不因超时、连接关闭或结果未知自动重发；先重新观察原生状态。不能因收到成功包就提前丢弃草稿。
- 后续写入验证必须检查跨回合竞态。如果仍不能获得可靠的原子回合约束，该限制必须明确呈现；需要严格保证时回原生处理，而不是承诺不会投递到新回合。

## live 验证状态

1. 已完成独立 `dev-island` 身份的只读握手、owner discovery、定向订阅、取消订阅与关闭；本地连接测试覆盖断线/重连边界。
2. 已确认真实 snapshot/patch 格式、异步问题和已答投影，并在普通 App 展示真实问题。只获取任务需要的线程；阻塞请求仍缺真实验收。
3. 待用户在岛上主动回答，确认异步单题回传被原生接受；阻塞式整组写入尚未开放。
4. 两侧同时答、题目已失效、owner 更换、回合结束、IPC 超时后的确认与草稿保留。
5. 异步发送参数的最小合法范围及服务端原子回合约束。未完成前不将静态路由注册描述为“已实现可靠双向回复”。

本文只记录接口形状与行为证据；没有复制或移植桌面端实现。


## 2026-10-05：原生审批提示与精确会话交接

`CodexNativeApprovalParser` 只从已有 root snapshot 的 `requests` 白名单投影 command、
file-change、permissions、MCP elicitation 四类请求。MCP 模态保持原生处理，不将授权、
验证码、任意表单或跨请求授权组变成通用 Allow 按钮。命令/文件/权限要求 thread/turn/item；
MCP 可以缺少 turn/item，但任何给定 thread 必须与 local snapshot 一致。

类型化 request ID 跨全部方法查重；投影前限制数量、编码大小上界、节点和深度。
展示身份哈希绑定本地会话、owner、epoch 与完整有界请求；独立请求指纹仅用于跨重连的
一次提醒/展开去重，不是写入租约。UI 仅保留类别、会话、指纹、绑定与刷新状态。

`CodexQuestionSnapshot.nativeApprovals` 和 coordinator 的内存 `nativeApprovals` 与已有
question projection 并行。缺帧先显示刷新中，保持卡片位置/数量但暂停提醒；较新权威
snapshot 才恢复当前状态或移除。旧 revision/owner/epoch 不能恢复过时请求，断开/停用/
取消订阅清除。移除不产生成功回执。四类卡片共用待办排序、计数、字号与可选自动展开；
首卡支持 Command-O，由用户打开已验证 UUID 的 Codex 对话。缺普通 task 时用短会话
指纹区分归属。没有增加会话枚举、订阅数量、审批写方法或 blocking capability。

这是原生审批的发现与交接能力，不是岛内决定；真实发现、返回落点和原生处理闭环仍需
用户自然请求验收。现有 Hook 审批与异步问题的发送合同不变。
