# 期汇 Futures 开发记录（持续更新）

## 2026-12-28 18:50 交易网关部署完成（最新）
- 用户在腾讯云自行执行已交付的精确源部署命令，首次因登录会话尚活跃安全退出；退出账户后重跑，两个文件校验成功、已备份、服务健康检查成功，其他服务PID不变（`QH_PREOPEN_DEPLOY_OK` / `TRADE_ACTIVE; OTHER_SERVICES_UNCHANGED`）。未变更行情、Nginx、SDK版本或其他服务；本次实际生效交易文件 blob `3dad94ac6d7c002f13e09afa8082bbd11cd632da` / `80b31acee03576ca60218b360d464e7024007a48`。
- 期汇 3.662.1 已交付，部署后须重新登录。当前未观测真实银河登录、订单回报或20:30首次定时重登；不得以服务active等同于交易前置登录成功。不执行真实交易测试。此记录仅文档，不触发构建。


## 2026-12-28 18:37 期汇 3.662.1 直构建交付（最新）
- 用户 18:14 明确授权直接构建，不再运行模拟器 UI；只涉及已授权交易连接、交易日开盘前 SDK 重登、原生通知和账户详情状态。准确范围未扩大，服务端32项离线回归、Swift wire 自测与前次 test-build 通过；此前 UI 验收未到达状态区，真机显示/真实银河登录与报撤单均未验证。不将编译成功冒充模拟器或实盘通过。
- 分支 `delivery/20261227-classic-refinement`，精确构建源码 `35be024a3dfcbc1678622c4b4802363f31ccc360`，触发 `7ec544664970a496dbbeb4d64d4a29941cf12ddc`，Actions [52273825353](https://github.com/huangenxu-prog/Futures/actions/runs/52273825353) job 161657063897 全部成功；复用上版图表资源，未重验不相关功能。
- 原包 `Futures-35be024a-4-1.ipa`，CFBundleIdentifier `com.huangenxu.futures`，3.662.1 / 662.1，5739415 bytes，SHA-256 `54b06a410804f7c44693313adbbaa406ec43555a9f909756f2112fdc9ce36f1b`。Artifact 18040144637，外层 ZIP SHA-256 `863638d5a59b96c646e902fd06cf654eadabd6426773ec75bcbca2407262b779`，外内 ZIP CRC、源码指纹、验收限制与包标识均核验成功；已在私聊交付原始未签名 IPA。
- 两个服务器文件已由用户缓存、校验；18:29 已给出绑定本次成功 CI 的独立更新命令，尚无部署成功结果。未代为重启服务器、真实登录、报撤单；部署/真机登录验证独立记录。仅文档更新，不触发新构建。


> **2026-12-13：当前开发分支及规则以第66节为准；此前规则仅为历史。**

> **2026-12-02 更新：本文第59节及 [CURRENT_DEVELOPMENT.md](CURRENT_DEVELOPMENT.md) 优先于旧规则。** 现行唯一开发分支为 `rebuild/pinets-pilot`；main/test 等旧分支不得用于新的开发。原第1至58节是历史，不再作为现行分支指令。

> 唯一开发记录入口。北京时间（UTC+8）。本文件记录实际提交、构建、验收、发布、服务器部署及未完成事项，不能将旧分支、构建成功或本地测试等同于生产部署。历史补录以 GitHub 证据和已有生产核验记录为准；未经重新核验的生产信息标记为历史记录。

## 1. 开发纪律（所有后续维护必须执行）

- 唯一活动分支：`main`（正式）、`test`（开发测试）。其余 17 个历史分支保留但冻结；不在旧分支提交、构建发布或重新作为开发基准。
- 先读本文件、分支迁移清单及当前代码；每次开发前记录基准 SHA，逐项核对既有修复，禁止用旧分支整体覆盖新代码。
- 每项改动先在 test 提交、测试，成功后经 test → main 合并；合并后同步 test。测试或生产部署未执行则写明，不得提前宣称通过。
- 一次开发至少新增一条记录；修正错误时追加说明而非抹去历史。记录开始/完成时间、活动分支、完整提交 SHA、App 版本号/内部构建号、调整内容、未改动边界、测试范围及 Actions ID、遗留问题、合并与生产部署状态、回滚基准。
- 正式发布要绑定具体 main 提交与 IPA 构建记录；服务器部署另记实际文件 SHA256、配置变化、健康检查和回滚位置。禁止因仓库分支更新自动覆盖腾讯云现行文件。
- 所有业务修改必须遵循：数据真实、计算准确、加载迅速、运行稳定；交易客户端及网关只传递用户确认指令及 SDK 回报，不能自行新增交易规则或推断结果。

## 2. 不得回退的架构与历史修复

| 项目 | 要求 | 验证 / 风险 |
|---|---|---|
| 合约详情页原生纵向分页 | 冻结已验收的 UIKit UIPageViewController 方案，准确进入、首次对齐、连续 20 次切换无错位 | PR #2 已合入并经所有者真机验收；禁止重新合入 PR #1 旧方案 |
| K 线突然跳变 | 冻结生产已采用的新统一 SDK 数据架构，保持历史/实时同源和连续性；禁止恢复旧历史与实时拼接、延时掩盖或随意重构绘图引擎 | 历史 `af5def8` 与 `3fa15c2` 有各自独立改动，不能简单覆盖；生产实际源码必须重新核验并归档 |
| 行情时序 | 保持真实交易所时间、HTTP/SSE 顺序和相同时间 SSE 优先；不以旧数据覆盖新数据，不伪造时间 | PR #4 已合入 |
| 交易指令 | 原样传递合约、方向、开平、确认价、手数；身份验证/格式检查/同一请求去重可保留；不自行决定交易规则 | PR #4 已撤销快照时效、数量、价格步长、本地持仓拒单等限制；仍有历史委托锁待审计 |
| 指标/回测 | 保留已完成的有效公式语义、指标数值及历史数据一致性；未经核对不得引入旧代码 | 两个历史指标分支尚未统一迁移 |

## 3. 截至本次补录的版本基准

| 项目 | 已确认状态 |
|---|---|
| 正式 main | `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`，2026-11-29 11:53 CST，PR #4 合并 |
| 测试 test（本日志提交前） | `0f06d9da369e15d76208c29b83eb14afd94d2110`，2026-11-29 11:57 CST，PR #5 待合并 |
| 正式 App 版本号 / CFBundleShortVersionString | 当前 project.yml 无显式 MARKETING_VERSION；IPA 实际值未读取，不猜测 |
| 正式内部构建号 / CFBundleVersion | 当前 project.yml 无显式 CURRENT_PROJECT_VERSION；IPA 实际值未读取，不猜测 |
| 正式 IPA | [46222382293](https://github.com/huangenxu-prog/Futures/actions/runs/46222382293)，成功；对应 main 精确 SHA 如上 |
| 正式 iOS Build | [46222382290](https://github.com/huangenxu-prog/Futures/actions/runs/46222382290)，成功 |
| 正式 Gateway Streaming Tests | [46222382341](https://github.com/huangenxu-prog/Futures/actions/runs/46222382341)，成功 |
| 当前安装的 iOS 版本 | 未读取手机实际版本；不等同于最新构建 |
| 腾讯云实际服务器 | 已知使用统一 SDK 行情架构；本轮合并未部署，实际源码不等同 main |
| 生产交易网关（此前实测） | SHA256 `6105c5bd36449cc4892ccb2021f11b16031f04d71d553394637323c892815051`，Git blob `81841f2ca99c04934a1e0003ced4f2f3ff7639e1`；本次未重新读取服务器 |
| 生产行情网关 | 当前完整文件指纹待重新采集；禁止用旧候选或旧生产指纹代替现状 |
| 服务器候选 split-close 补丁 | 此前仅暂存，未部署；已不作为最新部署基准 |

说明：版本号与 Git SHA、Actions run ID 是不同概念。后续发布应在项目版本配置中明确 App 版本和内部构建号，并对 IPA 读取实际 Info.plist 验证；本次日志任务不擅自更改版本号。

## 4. 2026-11-28 至 2026-11-29 历史开发补录

以下 Git 提交时间为北京时间。合并状态以当前 main 祖先关系为准；历史分支独有成果不等于已验收或已发布。

### 4.1 已进入 main 的提交（按时间倒序）

| 时间（UTC+8） | 提交 | 分支/去向 | 调整（原提交说明） |
|---|---|---|---|
| 2026-11-29 11:53 | [`0205ce0`](https://github.com/huangenxu-prog/Futures/commit/0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb) | main 合并 PR #4 | Merge verified SDK relay and trade data integrity fixes |
| 2026-11-29 11:39 | [`9a1a923`](https://github.com/huangenxu-prog/Futures/commit/9a1a923ad387bacbb3a9269914a190acc0fc0a11) | 旧交易整改分支 → main | Keep SDK position information advisory and preserve exact confirmed close price |
| 2026-11-29 11:39 | [`098bcc9`](https://github.com/huangenxu-prog/Futures/commit/098bcc962074c10c068953f4d878458747b2b73e) | 旧交易整改分支 → main | Restore SDK authority: relay orders unchanged and make snapshot age advisory |
| 2026-11-29 11:33 | [`0600d4b`](https://github.com/huangenxu-prog/Futures/commit/0600d4b53c519680506ffba01758829e9eee94c7) | 旧交易整改分支 → main | Align order certainty with deployed SDK terminal flags and conservative cancellation states |
| 2026-11-29 11:28 | [`16c5485`](https://github.com/huangenxu-prog/Futures/commit/16c548591a67cb2c3a1950a1e126fea3567ec7c4) | 旧交易整改分支 → main | Require verified order acknowledgment and bounded account snapshot age |
| 2026-11-29 11:14 | [`2e13def`](https://github.com/huangenxu-prog/Futures/commit/2e13deff753041e93d73e2f3ad142a19c6b6eb8f) | 旧交易整改分支 → main | Bound shared trade polling and suspend holding warmup outside foreground |
| 2026-11-29 11:12 | [`f7a8c3d`](https://github.com/huangenxu-prog/Futures/commit/f7a8c3d761578efe92e81a4d3f309f04c8c5ced7) | 旧交易整改分支 → main | Distinguish estimated and incomplete closed profits; correct warm-cache regression fixtures |
| 2026-11-29 11:10 | [`0f52a59`](https://github.com/huangenxu-prog/Futures/commit/0f52a590341cb6f6a5c294055fc53107c5b0f0fd) | 旧交易整改分支 → main | Expose exact split close capacity and prevent stale account refresh responses |
| 2026-11-29 11:07 | [`9eca08b`](https://github.com/huangenxu-prog/Futures/commit/9eca08b0c555317ef0dc95e10b35c6c1297bb2fe) | 旧交易整改分支 → main | Keep confirmed quote provenance and calculate direction-specific option premiums |
| 2026-11-29 11:04 | [`8205e36`](https://github.com/huangenxu-prog/Futures/commit/8205e369293028136c71faec7c5ae94add7fc3c6) | 旧交易整改分支 → main | Preserve exchange quote chronology and confirmed limit orders |
| 2026-11-28 00:23 | [`5857a6b`](https://github.com/huangenxu-prog/Futures/commit/5857a6b9a66740cc930f20135b701514b67f1ca6) | main | Switch Qihui market and simulation gateway to Tencent Cloud |

**最终有效结果（不能仅根据中间提交判断）：** 16c5485 曾新增的 5 秒快照拦截及额外委托确认限制，已在 098bcc9、9a1a923 纠偏；不允许将这些中间保护规则恢复。账户轮询间隔 1 秒、交易合约 HTTP 轮询间隔 2 秒，仍非真正实时推送。PR #4 最新 iOS Build 46221379034、IPA 46221375610 和服务端测试 46221336086 已通过；合并后 main 全量构建记录见第 3 节。

### 4.2 仍分散于历史分支的成果（冻结，只可提取至 test）

| 历史分支 | 完整 SHA | 已知调整 | 验证 / 遗留 |
|---|---|---|---|
| experiment/unified-sdk-kline | `af5def82a05b3eb7991b477f4a28f3d902d2be9b` | 统一权威 SDK K线序列，预取、订阅容量和内存守卫 | 46098798610 通过；生产文件及参数需核对，不能直接覆盖 |
| fix/kline-first-frame-final | `3fa15c230831e3a165facdfb2889130300b3d5f4` | 首帧连续性、同步元数据、追加恢复、独立业务探针 | 46094889810 通过；与统一 SDK 分支分叉，严禁回退新架构 |
| fix/server-kline-first-frame | `806964c5113031f341c5094f469204d3db4154b0` | 早期首帧补丁 | 两个后继分支均已包含；只保留历史 |
| server/cache-4g-archive | `b8832715f7b205a60983e7a3f324c1d9ff52c0dc` | 4GiB 缓存设置、历史预取、期权目录、独立 SQLite 历史采集 | 46049020265 失败；不是当前生产完整快照 |
| experiment/trade-sdk-first | `fadbc28b0bff10a5dd4c11be59020a5e15548f86` | SDK 终态、可选 SDK 主导重连、离线测试 | 46100682402 通过，46100682286 全量失败；状态部分已在 PR #4 实现，重启策略待核对 |
| fix/ios-trade-sdk-compat | `092b58fdc13a78d926934df13bbe5c19454cbde9` | 委托状态及 SDK 回报字段 | 46102552362 IPA 成功；已包含在后续指标分支，禁止覆盖最新交易逻辑 |
| feature/indicator-compatibility | `6a2f22f2a285575472202386ed99d5161fb901b5` | 指标编辑器、公式语义、动态窗口、递归、SAR、导航、回测、历史加载 | 46217560166 IPA 成功；32 个独立提交，跨交易/分页/K线，不可整体合并 |
| feature/formula-platform-compatibility | `69fd67c5b706b8b619044827692b621bd0d8bffe` | 通达信、同花顺期货通、文华公式子集及公开样本 | 45856477579、45856464736 成功；PR #3 已归档未合并，与上一个指标分支逐项整合 |
| quality/performance-audit | `43d6a192d2d869ba79ef62adb284c9b1ca46c4ac` | 独立公式、行情、缓存性能基准 | 已迁入 test，46222663846 当前基准测试成功 |
| experiment/pinets-integration | `81bb0fb0f2a6ddd1ee1575b9daea84d636ea1362` | PineTS 实验 | 超出当前正式指标范围，冻结，不合入 |
| fix/verified-contract-paging | `601349ee7cca58f9be539af1806f952fc541e0e8` | 旧分页替代实现 | PR #1 已关闭；禁止合入冻结的分页架构 |

完整 19 个分支指纹及处置见 [BRANCH_CONSOLIDATION.md](BRANCH_CONSOLIDATION.md)。

### 4.3 分支收敛过程

| 时间（UTC+8） | 分支 | 提交/操作 | 结果与遗留 |
|---|---|---|---|
| 2026-11-29（时间精确至提交见链接） | test | [b9ea5c8](https://github.com/huangenxu-prog/Futures/commit/b9ea5c8a2ad5cd5caffdda5ce7771a146b4226af) | 建立唯一 test，收敛工作流并记录历史分支 |
| 2026-11-29 11:53 | main | [0205ce0](https://github.com/huangenxu-prog/Futures/commit/0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb) | PR #4 合并；树与已验证 9a1a923 完全一致 |
| 2026-11-29（时间精确至提交见链接） | test | [d0d82a3](https://github.com/huangenxu-prog/Futures/commit/d0d82a33566a8e8ce2f0b6a7303fb7006d9fdadd) | 同步 main，业务源码保持一致 |
| 2026-11-29 11:57 | test | [0f06d9d](https://github.com/huangenxu-prog/Futures/commit/0f06d9da369e15d76208c29b83eb14afd94d2110) | 历史分支永久冻结，性能基准迁入；PR #3 关闭归档；PR #5 尚未合并 |
| 2026-11-29 本次 | test | 本文件的新增提交（以 Git 记录为准） | 建立永久开发记录；仅文档，无业务代码、配置或生产改动 |

## 5. 遗留问题及优先级

| 优先级 | 问题 | 验收条件 |
|---|---|---|
| P0 | 生产新 K线架构与仓库未完全对齐 | 取得真实生产源码/配置指纹；保护统一 SDK 架构；仅针对当前生产增量验证；确认首帧与实时连续性 |
| P0 | 11/28、11/29 的有效成果未完全整合 | 对比历史分支和 main/test；逐文件迁移，保留旧修复，回归通过再合并 |
| P0 | 交易历史全局待确认锁及网关本地状态推断仍需审计 | SDK 决定交易结果；独立用户指令不得因人为交易限制拦截；同一请求去重保留 |
| P1 | 账户/交易报价还使用轮询 | 验证 SDK 更新到 App 的实际延迟与资源占用，不能宣称实时推送已完成 |
| P1 | 指标/回测两条历史实现尚未统一 | 以当前 test 为基准，保留公式精度、编辑和回测成果，禁止回退分页/K线/交易 |
| P1 | PR #5 待合并 | 性能基准已通过，等待当前提交完整 iOS 构建与相关回归 |
| P1 | App 版本号与内部构建号缺少可追踪的明确配置 | 核实已发布 IPA 的 Info.plist；后续正式发布明确版本及构建号、SHA、Actions ID |
| P1 | 腾讯云生产与最新 main 交易网关不一致 | 比对实际生产文件，测试和备份后最小增量部署；本轮不部署 |
| P2 | 真机安装版本尚未核实 | 记录手机安装版本、构建号及对应提交 |

## 6. 每次开发填写模板（追加新条目）

```text
记录编号：
开始时间 / 完成时间（北京时间）：
任务 / 用户授权范围：
分支（test / main）：
开发基准完整 SHA：
完成提交完整 SHA（本条如与代码同提交，则填提交链接或由 Git 历史取得）：
App 版本号 / 内部构建号：
本次调整（按模块、文件、功能）：
保留的已有修复 / 不变范围：
测试（内容、通过/失败/未执行、Actions ID、真机或生产证据）：
合并（PR、正式 main SHA、test 同步）：
发布（IPA 链接、实际 Info.plist 版本、对应 SHA）：
服务器（部署/未部署、文件 SHA256、配置、健康检查）：
遗留问题 / 风险 / 下次任务：
回滚基准：
```

开发记录是版本管理的一部分，而非事后可选说明。每次改动、修复、回滚、合并或部署都应追加实际结果。

## 7. 2026-11-29 整合后源码专项复核

- 分支：test；基准 `fc4b87d147059d37f7829c48223abed648dc34b3`；正式 main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。本次提交以 Git 时间及完整 SHA 为准。App 版本/内部构建号仍未从 IPA 核实。
- main/test 对比：本次审计前仅 9 个文件存在差异（6 个工作流、独立性能基准、2 个文档）；App、Vendor、server 和既有测试源码完全一致。PR #5 未合并。
- **P0 部署阻断：仓库行情网关尚未纳入生产统一 SDK K线架构。** server/market_gateway.py 当前 SharedKlineHub（约 1025 行）明确使用独立历史和实时 TqApi；run_history（1337 行）单独请求历史，run（1445 行附近）另行订阅 2 根实时 K线。当前 hub 初始化及容量：`862: KLINE_MAX_SERIES = 8`；`863: KLINE_DATA_LENGTH = 2`；`864: KLINE_HISTORY_LENGTH = 1200  # prefetch recent history once per symbol/period`；`866: KLINE_MAX_MEMORY_SERIES = 24   # soft LRU bound; active readers take precedence`；`1508: KLINE_HUB = SharedKlineHub(store=KlineFileCache())`。历史 `af5def82a05b3eb7991b477f4a28f3d902d2be9b` 存在 UnifiedKlineHub，不能证明与现行生产文件完全一致。禁止将当前 main/test 的 market_gateway.py 部署到腾讯云；必须先重新获取实际生产源码及有效配置、核对统一模式和文件 SHA，再做迁移及离线/实测回归。不直接复制历史分支，不修改运行服务器。
- 分页：当前 InstrumentDetailView.swift 仍为 UIKit UIPageViewController 垂直分页（55-59 行）。[46222355101](https://github.com/huangenxu-prog/Futures/actions/runs/46222355101) 的 testChartInputAndPaging 通过（32 次切换、缩放等）；testHomeEntriesAndImmediateSheet 在第 57 行失败，日志显示找不到“快捷开仓”系统 NavigationBar。源码 CloudTradingAccountView.swift 540-543、705-716 行使用 custom quickHeader 且明确隐藏系统导航栏。修正测试定位为可见 staticTexts 标题并检查可点击/可见状态，保留关闭按钮、进入合约、对齐及所有循环验收，不修改业务 UI/分页。新回归尚未执行完成，不宣布通过。
- 交易：已核实 submit_order 直接调用 api.insert_order，撤单调用 api.cancel_order；快照时效及本地持仓拒单已撤。仍有客户端全局 pendingOrder 锁（canTrade 第 251 行）、撤单 eligibility 本地判断和服务端同一时刻仅一个命令的限制（handle_request 第 690 行附近）；以及 display_state 从 SDK 原始字段/消息映射。应独立审查网络去重与业务拦截的界线，并先建立独立指令与结果未明场景测试；本次不贸然重写交易架构。
- 指标：两个历史指标分支尚未迁移；本次不能称已完成全部成果整合。当前 KlineStartupMerge.swift 仍含 ChartHistoryBudget 历史上限，需对比已完成的指标历史加载改动，避免将旧上限误当最新设计。
- 已确认测试：正式 main IPA 46222382293、iOS Build 46222382290、Gateway Streaming Tests 46222382341 成功；test 性能基准 46222663846 成功；分页回归如上存在失败。PR #5 尚未合并。
- 本次修改仅 UI 自动化测试和开发日志；保留全部 App、Vendor、server 业务文件，未部署，未触发真实交易；回滚基准 `fc4b87d147059d37f7829c48223abed648dc34b3`。下一步以新分页测试实际结果确认，并核对生产统一 SDK 行情源码后再进行整合。

## 8. 2026-11-29 生产 K线基准专项取证

- test 基准 `c8347121dbf795547160c307e117e3a95fbfc133`；本次提交时间及完整 SHA 以 Git 记录为准。App 版本/构建号未读取；无产品业务代码改动。
- 三套行情网关文件指纹（Git blob）：当前仓库旧架构 `c4c4f65d7e469a536a302df4e4250da533ba9c48`，历史统一候选 af5def8 `7c441664c4c3a33a789ada857c16d3dc993659cd`，历史首帧候选 3fa15c2 `56d3431326867bc942b445481a14e6174b9897d9`。历史统一候选源码 1845-1846 行仍以 QIHUI_UNIFIED_KLINES=1 启用 UnifiedKlineHub，缺少环境变量会选择旧 SharedKlineHub。历史首帧候选没有 UnifiedKlineHub；严禁替换现行统一架构。
- 旧部署入口风险：upgrade_gateway.py 锁定 e7a0cde，且验收仍要求实时2根/历史200根；bootstrap_ubuntu2404.sh 锁定 eb2ffb7；update_gateway_systemd.sh 锁定 cff7897。均为历史脚本，不可用于当前腾讯云。未改动、未执行这些脚本；任何旧入口必须重新审查后方可使用。
- 新增只读取证脚本 server/inspect_market_baseline.py 及离线测试。记录实际 systemd MainPID、磁盘源文件 SHA256/Git blob、白名单进程配置和本机 /health 关键字段，确认取证前后 PID、磁盘文件一致；不读取输出凭证、不修改文件、不重启、不调用交易接口。磁盘指纹不等于进程加载字节的完整证明。生产执行尚未取得授权环境访问，需用户在 myssh 提供只读输出；如与三种指纹均不匹配，须进一步获取实际源文件，不凭历史猜测。
- CI：仅在 test 新增只读取证测试步骤；完整 Gateway Streaming Tests 待结果。上一轮分页测试 46223804295 仍在运行；本次未修改 App、Vendor、行情及交易运行时，未触发部署；PR #5 仍待合并。回滚基准 `c8347121dbf795547160c307e117e3a95fbfc133`。

## 9. 2026-11-29 腾讯云生产指纹实测（所有者通过 myssh 提供）

- 分支：test，基准 `361d5e51e7fa2dea9044d93dc0d3f89d388db422`；正式 main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。本次仅更新开发记录，提交时间以 Git 记录为准；App 版本/内部构建号未变更且仍待核验。
- 实测文件：/root/tq_test/server/market_gateway.py；SHA256 `9e2dda765e4bb515bf75f4d927adb284ec50be0e860ee86115729cd5e9675908`；Git blob `6540f8b0a17df9669bd2ff22e4026731fd896a85`；MainPID 491195；实际进程环境 QIHUI_UNIFIED_KLINES=1、QIHUI_UNIFIED_MAX_SERIES=128。
- 生产磁盘文件与当前仓库旧架构、af5def8 统一候选、3fa15c2 首帧候选均不同；尝试通过 GitHub Git blob API 读取 6540f8b 返回 404，未能取得精确源码。不能以任一历史版本替代生产实际文件。以上磁盘指纹与进程环境不单独证明进程载入字节，但足以确认当前迁移不可盲目覆盖。
- 下一步：取得与已核实 SHA256 一致的生产 market_gateway.py 完整文件或相对已校验候选的完整差异，重建后再验 SHA256/Git blob；仅审查行情源文件，不获取认证文件、账户密码、完整进程环境。冻结统一 SDK 架构及128容量；先在 test 归档核实的生产代码并核对回归，不部署、不重启。
- 本轮 CI：只读取证工具所在提交的 Gateway Streaming Tests 46224238181 已成功；分页回归 46223804295 截至查询仍运行。PR #5 未合并。回滚基准 `361d5e51e7fa2dea9044d93dc0d3f89d388db422`。

## 10. 2026-11-29 最新客户端基准整合

- test 基准 `eef07bb5e85a2f87ccf3b0dc6eb6e87012ca19ec`；客户端最新有效历史基准 `6a2f22f2a285575472202386ed99d5161fb901b5`（IPA 46217560166 已通过）；共同基准 `5857a6b9a66740cc930f20135b701514b67f1ca6`。用户确认以最新客户端、腾讯云实际运行源码为基准，不把连续开发历史误当并行独立项目。只在 test 整合，未部署；App 版本/内部构建号尚待核实。
- 从最新客户端逐文件迁入公式、指标设置、SAR、回测、历史分页、导航和回归脚本；保留最新分支原始 blob。共同基准三方差异显示重叠文件只有 CloudTradingAccountView.swift 和 IPA 工作流。交易页面以当前 test 为底，迁入最新导航差异，保留 PR #4 的 SDK 原样转发、报价时序、确认价格及现行委托状态逻辑，不恢复旧确认拦截。CloudOrderState 及其离线测试随历史实现保留，当前交易会话不切换回旧归一化逻辑。IPA / iOS Build 保留已有测试和双分支触发，同时补入历史委托状态测试。
- 分页原生控制器代码未改变；最新客户端已有并行 local-only 历史预览及历史分页改动随基准迁入，须验证 SSE 首帧权威性、禁止跳变；不得以 CI 代替生产真机验证。生产 market_gateway.py 和 local_history.py 尚未取得完整文件，未修改 server 运行时代码，生产架构及环境保持不动；生产归档读取/取消150ms节流的改动仍待完整指纹归档。当前仓库行情网关禁止部署。
- 本次保留新旧提交祖先关系但以审查后的文件树为准，不新增开发分支；PR #5 仍未合并，等本次整合后的完整 IPA、指标、分页、渲染和服务端回归结果。旧公式 PR #3 的独有平台函数及样本仍需比对最新公式引擎，不能声称已经全部覆盖。回滚基准 `eef07bb5e85a2f87ccf3b0dc6eb6e87012ca19ec`。

## 11. 2026-11-29 整合后交易安全专项复核

- test 基准 `67acf22d95e81632fe18100befe9bd56b1c7eaa3`；正式 main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。最新整合 IPA 46227038270 成功，整合后的 iOS Build/分页回归查询时仍运行；上一轮分页 46223804295 已成功。版本/内部构建号未核实，未擅自修改。
- 核查整合差异：交易页面 17 增/12 删均为导航，SDK 请求、开/平仓、报价排序、委托回报及账户刷新核心未被旧分支覆盖；server/trade_gateway.py、server/market_gateway.py 未被整合改写。核查合约精确 HTTP 代码校验、SSE 交易报价时间、确认价格与方向、订单 ID 去重、实盘只读；生产网关未同步仓库，不能据此证明生产端已经具备这些修改。
- 发现平仓确认依赖可变 selected，而开仓已绑定 OpeningDraft.symbol；虽然现有界面禁止确认期间普通操作，不能证明所有异步状态切换均安全。仅补平仓确认合约身份绑定：记录用户选择的持仓精确 symbol，显示该合约，确认时要求当前合约一致，提交使用已绑定 symbol；取消/退出/提交时清理。无新增行情时效、价格、手数、持仓或策略交易限制。
- 在既有 TradeQuotePolicy 自测增加精确合约匹配（跨月份、期货/期权、空值）；服务端既有离线 Mock SDK 回归加入双向开平、平今、期权、精确数量/价格和同 ID 重试去重的七组指令矩阵；不连接真实经纪或发送真实委托。新增测试及构建尚待运行结果。
- K线审查：原生分页控制器未改变；最新分支新增 local-only 预览，在 SSE 已收到后禁止写入，仍需生产端接口契约及连续行情实测。现行生产 market_gateway.py 指纹已确认，但完整源码和 local_history.py 未取得，仓库旧服务端严禁覆盖生产；未变更 K线架构/绘图。已发现的全局 pendingOrder/网关并发锁仍独立待审；未经模拟端到端验收不视为可实盘使用。
- 本次仅修改上述平仓身份保护、离线测试及开发记录，不部署、不重启、不合并 main，不启用实盘下单。回滚基准 `67acf22d95e81632fe18100befe9bd56b1c7eaa3`；测试通过仍须真机模拟交易验收、生产源码同步、行情连续性验证。

## 12. 2026-11-29 体验防回退与公式兼容复核

- test 基准 `e3d90d82d7db4e4437db5168e9d6f943f695a3d1`；体验基准 `6a2f22f2a285575472202386ed99d5161fb901b5`。逐文件 Git blob 核验：原 App/Vendor 151 个文件，150 字节一致，唯一变化 CloudTradingAccountView.swift（已审查交易/导航/平仓身份），仅新增 TradeQuotePolicy.swift；当前总152。新增 docs/client-baseline.json 和 scripts/check-client-baseline.py，完整 iOS Build 与 IPA 均先检查所有追踪的 App/Vendor 文件。后续合法改动必须逐项记录及审核，仅更新批准的指纹，不自动回退源码，不因基准检查擅自更改界面。此机制检查源码身份，不替代真机体验。
- 67acf22 iOS Build 46227038261 成功；另一同提交运行 46227041386 失败于模拟器 hollow 回放未生成 chart-replay.json，日志另有无效 batteryState unplugged；不认定产品缺陷或测试环境原因已彻底证明。修正模拟器状态参数为 discharging，等待上限25→60秒，缺文件仍失败并采集应用日志，保留视频、25条样本、成交量、价格变动及计算耗时全部断言；不改绘图/产品代码。新测试待结果。
- 最新 e3d90d8 IPA 46227426102、Gateway Streaming Tests 46227426217 成功。完整 iOS Build 和分页回归仍待最终核验，不提前发布。
- 公式兼容重大遗留：69fd67c 的 FormulaPlatform、每平台参数与持久化、白名单、IFN/STD/文华预热及颜色 BGR 区分等未整体进入最新体验基准。现引擎只接受 FormulaProgram(source)，全局 IFN 反转；旧分支的原生/各平台语义并不相同。旧报告和 94 个文华例题是历史验证，不是现行验证。未合并旧公式 UI/引擎，避免破坏最新编辑器及现有计算；后续须独立语义测试、保留现有原生公式行为、确定四平台导入路径，再做增量整合。
- 本次只修改测试/工作流/开发记录，不改任何 App/Vendor/server 运行时文件；不部署、不重启、不启用实盘、不合并 main。App 版本号未核实。回滚基准 `e3d90d82d7db4e4437db5168e9d6f943f695a3d1`。

## 13. 2026-11-29 指标数值准确性专项复核

- test 基准 `64e38ba891faffbdb433cf02d6d39b6decb3a628`；正式 main 仍为 0205ce0；最新整合 e3d90d8 的完整 iOS Build 46227431028 已成功，IPA 46227426102、Gateway Streaming Tests 46227426217 成功；64e38ba 构建和整合分页测试仍待结果。版本/内部构建号未核实。
- 核查现行与历史公式：现行原生 IFN 反转分支、STD 总体分母、EMA 首个有效值初始化、固定窗口满窗；69fd67c 历史导入语义存在差异。禁止全局修改现行公式语义来冒充多平台兼容；平台独立导入仍待整合。
- 确认原生 STD 数值缺陷：旧 E[x²]−E[x]² 在高基数小波动产生消减误差。独立双精度复现 100000000/100000001/100000002，旧结果约1.41421356，中心化总体标准差约0.81649658；100000/100000.01/100000.02，旧约0.00805294，参考约0.00816497。该问题是数值精度而非平台语义差异。
- 仅修正 FormulaEngine.swift 中 STD 路径：双栈滑动中心矩聚合，避免大数平方相减和移除样本时大数相减，每样本最多迁移一次，O(n) 时间、O(min(n,p)) 空间。保留总体分母、固定正整数周期、满窗/缺失值规则，不改公式编辑器、图表界面、交易或服务器。新增独立中心化两遍参考、极值跳变、常数、单根、超长周期、缺值与历史前缀回归。合法数值修复已逐文件更新 client-baseline 指纹，其他客户端文件不变。新测试尚待 CI，不能宣称通过。
- 本次未部署、未合并 main，不触碰生产行情新架构；生产源码/本地历史模块仍需实际文件同步。回滚基准 `64e38ba891faffbdb433cf02d6d39b6decb3a628`。

## 14. 2026-11-29 STD 测试构建失败修复及独立数值核验

- test 基准 `0ebddffcd4d96c3517017ff9364cf3bedd25f2e7`。其三次 CI 46228387906/46228384542/46228384650 均失败；IPA 日志明确为新增 FormulaEngineSelfTest.swift 局部变量 prices 与原有测试重名（第98行），新增数值测试尚未执行。上一基准 64e38ba 的两个完整 iOS Build 46228058339、46228053735 和 IPA 46228053702 全部成功；整合分页 46227038266 成功。
- 仅修正新增测试局部变量名 deviationPrices 和诊断字符串插值，保留全部原有/新增断言，未修改公式引擎、界面、交易或服务器。另在本地 Swift 编译器运行从当前引擎人工逐行提取的双栈中心矩计算，使用独立中心化两遍参考：四组输入（高基数/跳变/常数/缺值/2万根序列）×10种窗口，共254294个完整窗口通过误差阈值，同时验证缺值与前缀一致。该独立测试不是仓库整体构建或真实终端对拍。
- 本次不更新客户端指纹，因为 App/Vendor 源码未变。新的完整构建与仓库内公式测试尚待 CI；不合并 main、不部署、不重启、不实盘下单。App版本/内部构建号未核实。回滚基准 `64e38ba891faffbdb433cf02d6d39b6decb3a628`（已通过完整构建，未纳入STD修复）。

## 15. 2026-11-29 行情 HTTP 响应身份校验

- test 基准 `46d208d7ea29937647b41020e13a36050cc3a6a3`；正式 main 仍为 0205ce0；修正测试重名后的 IPA 46229316676 已成功，逐步骤核实源码指纹、公式引擎（包括新增 STD 独立中心化参考断言）、交易报价、K线合并及无签名打包均成功；完整 iOS Build 尚在运行。关于第14节独立 Swift 254294窗口的记录，本轮没有可复查的独立运行日志，不将该数字作为发布证据；以实际 Actions 中仓库内自测通过为准。版本/内部构建号尚未核实。
- 实际读取当前仓库与历史统一SDK候选 af5def8 的 Handler：/v1/history 和 /v1/klines 都返回 symbol、period、bars；历史分页客户端已严格校验合约与周期，普通 HTTP 快照原只校验 symbol，显式错误周期可能被合并到请求周期的缓存。统一两条响应身份检查：普通 HTTP 拒绝明确不匹配的 period，保留缺字段旧网关兼容；历史分页仍要求 period 存在且一致。只改 HTTP 响应验证，不改缓存合并、绘图、分页、SSE、交易或服务器。增加错月份、错周期、期货/期权、缺字段、合法响应离线测试；更新两份批准变更文件指纹。
- 历史统一候选 SSE 帧仅有 symbol/bars 或 bar，未确认生产发送 period；不强制添加该字段或更改生产协议。生产 /v1/klines 是否支持 local=1 的真实语义仍未验证；历史候选和当前仓库都未处理该参数，不能据此断言生产端同样缺失。生产 market_gateway.py、local_history.py、交易网关完整源码仍待取得，不部署旧版本。
- 本次新 CI 待结果；不合并 main、不部署、不重启、不启用实盘交易。回滚基准 `46d208d7ea29937647b41020e13a36050cc3a6a3`。

## 16. 2026-11-29 SDK委托回报专项复核

- test 基准 `be63ea4fe26f4502a2c82d8fd0858f47cfa93b9e`。本轮开始的46d208d在写入前已推进至be63ea4，分支保护拒绝旧基准操作。重新读取该提交、完整指纹及开发记录，确认其HTTP K线合约/周期检查与本轮交易回报文件无重叠，保留全部改动。46d208d IPA 46229316676已通过，逐项查证公式、交易报价、K线合并、基准及IPA测试成功；be63ea4新CI待结果。正式main仍0205ce0，版本/内部构建号未核实。
- 天勤官方业务对象及交易文档：https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.objs.html 与 https://doc.shinnytech.com/tqsdk/latest/usage/trade.html 。insert_order仅进入发送队列，wait_update推进；ALIVE仅有效，is_online=true才明确报入交易所；false/缺失均不证明未报入。现行客户端原无条件将ALIVE显示已挂单，反馈去重也未区分该确认变化。只修正ALIVE展示：有SDK在线证据且状态/数量无冲突才显示挂单，其余待确认，原始字段保留；展示状态进入反馈去重键。其他回报语义维持现状，11条离线断言覆盖未确认、在线、冲突和其他状态。不改变任何交易指令、开平/撤单可用条件、提交/去重/锁定机制、界面布局或生产服务。
- 旧部署工具仍固定历史提交：upgrade_gateway.py、bootstrap_ubuntu2404.sh、update_gateway_systemd.sh、upgrade_trade_gateway.py；禁止用于当前腾讯云生产环境。完整生产源码及local_history仍未取得；不声称仓库和生产一致。未修改部署脚本或生产环境；全局pendingOrder与网关inflight、模拟端到端验收仍待独立验证。
- 本次仅交易状态展示、纯函数、测试及对应源码指纹/开发记录；不合并main、不部署、不重启、不发送实际委托。新CI待验证；回滚基准 `be63ea4fe26f4502a2c82d8fd0858f47cfa93b9e`。

## 17. 2026-11-29 历史部署入口冻结

- test 基准 `2b2ab6462d7f2d5539354627774d3093b0c93a0f`，main仍0205ce0。46d208d两次完整iOS Build 46229319893/46229316648、IPA 46229316676均成功；be63ea4完整Build 46229696056与IPA 46229692111成功，另一Build尚运行；2b2ab64新CI尚运行。App版本/内部构建号未核实。
- 核实15个历史bootstrap/update/upgrade入口，多个固定早期commit与blob、旧阿里云地址或旧systemd流程，可能覆盖生产统一SDK架构或交易代码。按用户的历史冻结原则，14个历史CLI入口执行即明确退出78，保留原实现和文件模式；upgrade_audit_offline.py保留check/self-test，仅禁止apply-market/apply-trade。防护限当前test脚本入口，不是生产环境全局权限控制，也不保护旧分支、已复制到服务器的历史脚本或其他安装工具。不能把它当作完整部署系统。
- 增加离线防回退测试：验证源码阻断前缀并仅执行该前缀，不执行历史安装/下载/重启逻辑；审计apply分支验证在root检查/锁及deploy之前拒绝。原有测试及源码保留，未运行任何部署脚本；新Gateway CI待验证。
- 此次不改App/Vendor、market_gateway.py、trade_gateway.py或运行时配置，不部署、不重启、不合并main、不发送委托。生产市场/交易完整源码与local_history仍未取得，不批准任何生产覆盖。后续必须以真实生产源码、配置与明确指纹作为发布基准，独立验证回滚和模拟端到端。回滚基准 `2b2ab6462d7f2d5539354627774d3093b0c93a0f`（恢复历史脚本不代表授权运行）。

## 18. 2026-11-29 接管复核与遗漏历史入口冻结

- test 开发及回滚基准 `0847cb7971bfeae3e1b69c590c9d322bceb33e8e`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；体验基准 `6a2f22f2a285575472202386ed99d5161fb901b5`。本次完成提交及时间以 Git 记录为准，App 版本/内部构建号仍未从 IPA 验证。
- 独立比对当前 Git 树、体验基准与 client-baseline.json：152/152 文件指纹一致，无未登记变更；相对体验基准 147 个旧文件字节不变，4 个修改、1 个新增，均在例外清单。当前提交完整 iOS Build 46230385659 与 Gateway Streaming Tests 46230381548 通过；同 SHA 的 push Build 46230381648 编译及纯函数测试通过但绘图回放步骤超时8分钟，不能认定全部回归通过。未改绘图或降低验收断言。当前提交未见新 IPA 运行。
- 发现历史入口冻结尚遗漏 11 个直接执行安装/补丁脚本，含旧阿里云固定地址、网关替换、systemd 重启、Nginx 配置。沿用上一条相同 CLI 退出78防护，保留原始内容与文件模式，并扩展既有离线防护测试清单至25个直接入口：add_kline_interest.py、add_option_metadata.py、add_quote_sizes.py、install_aliyun_main_prefetch.py、install_trade_gateway.py、patch_market_columns.py、patch_market_opening.py、patch_market_periods.py、patch_market_resources.py、patch_market_resources_offline.py、setup_ip_https_ubuntu2404.sh。只做仓库入口保护，不执行部署脚本，不限制读取历史代码；不声称覆盖已在生产复制的旧脚本、import 后直接调用函数或其他部署方式。新测试等待 CI；本轮尚未执行完整生产/模拟端到端回归。
- 重新读取现行行情和交易源码：仓库 market_gateway.py 仍为 SharedKlineHub，内存上限24，历史/实时分别请求；与已记录生产统一模式不同，继续禁止部署。交易 pendingOrder 全局锁及服务端 inflight 限制仍存在，未擅自移除。旧平台公式引擎有 FormulaPlatform 及参数，当前 FormulaProgram 仅 source；四平台导入未完成。生产 market_gateway.py、local_history.py、trade_gateway.py 的完整实际源码仍未取得，不能归档猜测文件。
- 本次仅历史 CLI 防护、相应离线测试和本记录；不改 App/Vendor、公式、交易、K线运行时、生产配置或 main，不部署、不重启、不启用实盘、不发送真实委托。PR #5 不合并。

## 19. 2026-11-29 交易未明回报与请求格式专项修复

- test 开发/回滚基准 `8537fa1f72e313ac8b860e6d18455c74bd6919cc`，main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。本次提交及时间以 Git 记录为准，App 版本/内部构建号仍未核实。8537fa1 的 iOS PR Build 46232113803 和 Gateway 46232110705 已成功；push Build 46232110712 查询时运行中。
- 现行 submit_order 在同一会话中 SDK insert_order 抛出异常后的同 ID 重试，仅凭 oid in orders 返回200；旧测试甚至以 object() 代替 SDK 订单也断言200。重启后的路径却有完整身份与确认检查。提取两路径共同的 reconcile_order，核对原合约、方向、开平、手数、确认价，冲突409，未确认503，维持已有交易所ID/终态确认标准。已成功进入 SDK 本地队列的同ID重试仍只返回网关接收结果，不重发、不宣称成交。未修改新委托参数、全局锁、实盘只读、SDK 调用或账户逻辑。
- 登录接口原直接对任意 JSON 根值调用 .get()，非对象会出现未捕获 AttributeError；交易/撤单入口也统一显式对象格式检查。仅协议格式修复，不添加业务交易限制。新增离线 Mock SDK 同会话未明、错合约/方向/开平/手数/价格、终态确认断言及非对象登录/委托/撤单请求测试；替换原不正确的 object() 成功断言。真实经纪、账户与网络均不参与；新 CI 尚待验证。
- 本次仅仓库 test 的 trade_gateway.py、两个离线测试及本记录，不改 App/Vendor、行情网关或客户端指纹、不合并 main、不部署、不重启、不启用实盘、不发送真实委托。生产源码归档、并发和四平台兼容仍未完成。

## 20. 2026-11-29 资金持仓数据真实性及估算平盈基准复核

- test 开发/回滚基准 `3ad466ee649992118d0a6af51bf69c36778b2537`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；完成提交和时间以 Git 记录为准。App 版本/内部构建号仍待核实。上一提交 Gateway 46232973274 已通过，完整 iOS Build 46232977238/46232973286 查询时仍运行。
- 确认 snapshot 原先 int(number(getattr(pos, ... ,0)) or 0) 把缺失、NaN 等无效持仓转换为零，且截断小数；可能丢失持仓并污染平盈基准。客户端 Position.long/short 是必需 Int；冻结数量为可选 Int。新增共用 position_count：保留非负整数，拒绝非有限值、负数、分数和布尔；必须持仓数量无效时返回不可用快照，绝不伪装为空仓；可选冻结数量无效时保留 null。既有 close_capacity 仅作为信息计算，共用数量格式检查。不改 SDK 指令、交易提交条件、全局锁、任何 App/Vendor、UI 或行情架构。
- 已核对客户端 refresh 失败会清空不可用快照；ClosedProfitTracker 遇 None 清空前次基准和未完成推算；成交表已标识“估算平盈”，缺失成本不输出完整合计，账户平盈仍用 SDK close_profit。新增持仓缺失/NaN/Inf/分数/负数/布尔、真实零、双向持仓、冻结数量及断档后不推算平盈离线测试。新 CI 待结果；不把离线测试当真实账户对拍。
- 生产源码尚未取得；本次仅 test 交易网关、离线测试和日志，不合并 main、不部署、不重启、不启用实盘、不发送真实委托。四平台、生产归档、并发和端到端对拍仍待完成。

## 21. 2026-11-29 模拟网关独立命令并发与超时专项修复

- test 开发/回滚基准 `0025a4074cec2a07abd6110949cb0b01b842ea10`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；本次提交/时间以 Git 记录为准；App 版本及内部构建号仍未核实。上一提交 Gateway 46233274224 已通过，iOS Build 查询时尚运行。
- 确认既有队列 maxsize=16，但 HTTP order/cancel 入口以任意 inflight 拒绝所有后续请求；独立用户指令被全局门槛拦截。只移除模拟交易命令入口的单命令限制，保留既有有界队列、单一 SDK owner、原始指令、同 ID 持久化去重、登录/退出/维护 drain 条件及实盘只读。队列满仍返回429，不并行调用 SDK。
- 为防扩大排队后出现调用者已超时但命令尚未开始仍被延迟执行，HTTP 超时与 worker claim 在同一 LOCK 下仲裁：未被领取标记 abandoned，后续队列取出时不调用 SDK；已领取只返回结果未明，绝不自动重发。仍不能证明已领取等于已报交易所。保持原12秒HTTP等待；超时返回明确 JSON 原因，不改变客户端。保留SDK每轮 wait_update 和既有恢复。新增离线线程/Mock SDK 回归：独立两单、同ID重试、撤单、队列满、未领取超时不发送、已领取超时不重复发送。待新 CI 核验。
- 本次仅 test 交易网关、离线测试及日志；客户端全局 pendingOrder 仍未改，不能称客户端支持并行委托或完整端到端验收。生产实际源码仍未取得；不合并 main、不部署、不重启、不启用实盘、不发送真实委托。

## 22. 2026-11-29 客户端委托保护记录身份与恢复核查

- test 开发/回滚基准 `cc9e48fade2a42f241d480aaa6b21d20eb39e6b1`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；本次提交和时间以 Git 记录为准，App 版本/内部构建号尚未核实。cc9e48f Gateway 46233601053 已成功，iOS Build 查询时尚运行。
- 确认旧客户端 Keychain 只持久化 endpoint 下的单一委托 ID，恢复时同 ID 的任意 SDK 记录即删除保护，且读失败和确实无记录均返回空串。新增 Codable PendingIntent 持久化用户确认 ID、所属账户、精确合约、开平、方向、手数、价；使用同一旧存储槽，先安全保存再发送原指令，绝不读取记录后自动发送。自动解除现有锁须账户和完整身份一致，并有 SDK 交易所ID/在线或明确终态证据及有效数量。旧纯 ID 记录保留现有人工核对入口，不自动删除；不同账户的新版保护不可由当前账户解除，旧 endpoint 单槽仍存在，不声称已支持客户端多笔并发。Keychain 读取错误不当作无记录，提示重登录核对。现有登录凭证存储和交易 UI 布局、导航、分页、行情绘图不改，原有提交和撤单指令传递不改。
- 更新两份批准变更的客户端 blob 指纹，增加现有 TradeQuotePolicySelfTest 的 Codable 恢复、旧记录、账户/ID/合约/开平/数量/价格错配、SDK 未确认/在线/终态/非法数量断言；新 CI 待验证。Keychain 实际 iOS 写读、旧数据升级与真机模拟端到端尚待验收；客户端全局 pendingOrder 仍保留，后续须独立评估多记录原子存储。未改变生产服务、不合并 main、不部署、不启用实盘、不发送真实委托。

## 23. 2026-11-29 客户端多委托持久化及逐笔恢复

- test 开发/回滚基准 `421144ef9d3f1e1ab7f69f7b087a6e2a6d27f753`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；本次提交/时间以 Git 为准，App 版本及内部构建号未核实。421144e iOS Build 46233908390 已通过所有 Swift 自测及 simulator 编译，渲染对比仍运行，IPA 尚未完成。
- 采用 endpoint 单 Keychain 原子值 PendingBook v1，保存多条账户+完整委托身份。兼容上一版单个 PendingIntent JSON；旧32位纯ID仍阻止新增直到用户人工核对；无法识别/损坏/未知版本不当作空记录。每次新增/解除先持久化成功才更新内存；自动核对逐笔进行，匹配身份且有 SDK 确认依据后才删除该笔。账户隔离，手动确认绑定弹窗打开时的具体 ID，不能误解除后续其他记录。未明的新版记录不阻止下一笔用户主动确认的独立命令；相同经济参数但不同新 ID 仍可能是不同真实指令，不能保证识别用户重复意图，必须避免重复确认。保持 busy/mutating 串行 HTTP 提交、现有 SDK 参数及实盘禁令、快速下单最新委托反馈跟踪；不宣称客户端真正同时发多条 HTTP 请求，不改布局，仅补现有解除确认弹窗的委托编号。无自动重放。
- 更新两份获准客户端指纹与 TradeQuotePolicySelfTest：旧 ID/单 JSON 迁移，多条恢复，账户隔离，重复 ID，后到先解除，过期弹窗 ID，未知版本/损坏数据；新增 CI 待核验。真机 Keychain 原子写入和升级仍待验证。注意回滚旧 IPA 前先核对并保全全部未明委托：旧版本不识别多记录 JSON，不应人工清除整个新记录簿；代码回滚基准不代表数据格式可无损降级。生产源码仍未取得；不合并 main、不部署、不重启、不启用实盘、不发送真实委托。

## 24. 2026-11-29 行情样本真实性与时间戳重叠审计

- test 开发/回滚基准 `d94b91b099b84499f011aded62e43300cb024cbd`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。提交及时间以 Git 记录为准；App 版本/内部构建号未核实。d94b91b iOS Build 46234334096 的指纹、Swift 交易策略自测和 simulator 编译已通过，渲染对比、IPA 查询时未完成。
- 生产市场源仍仅有先前采集 SHA256 9e2dda765e4bb515bf75f4d927adb284ec50be0e860ee86115729cd5e9675908 / blob 6540f8b0a17df9669bd2ff22e4026731fd896a85 与统一模式配置128；仓库仍是旧 split hub/内存配置24（配置语义不同）。不修改 market_gateway.py 或部署任何历史分支。local_history/真实生产源码缺失仍是阻断。
- 发现旧 diagnose_kline.py differences 零重叠也打印 OHLCV 无差异，修正为明确已比较/未匹配数量及无法比较。旧诊断仍会开独立 SDK 连接，不用于本次生产检查。新增独立纯离线 audit_kline_samples.py，读取已经采集、带明确 symbol/period/bars 的 JSON 样本，拒绝错合约/周期/缺标识、重复/倒序/非法时间、无效 OHLCV/持仓量；仅比较共有覆盖区间内、早于两份样本最后一根的已完成 K线；列出时间戳差集与字段差异、可选持仓量比较覆盖；默认最少20根重叠，无重叠/少量重叠不能通过，不将交易休市时间当作缺K。不改变原始样本、不合成K线、不连接 SDK 或网络。退出码0仅代表指定样本完成重叠一致，1差异/证据不足，2输入异常；不验证样本来源，不等同生产连续性或实时首帧验收。
- 新增合成样本离线回归并接入 Gateway Streaming Tests（新 CI 待核验），包括无重叠/空/仅尾、休市间隔、缺失时间戳、OHLCV/持仓量差异、错误身份、非法数量、覆盖窗口不同。仅诊断、测试、工作流和日志，App/Vendor 与运行时网关未修改，不部署、不重启、不合并 main、不发送委托。实际三方数据对拍待可信生产与 SDK 样本；不可将合成样本当真实数据。

## 25. 2026-11-29 四平台公式兼容增量迁移阶段1

- test 开发/回滚基准 `037018a6b89167f017b7b12be4062c5cfc45de7d`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；本次提交和时间以 Git 记录为准，App 版本及内部构建号未核实。上一提交 Gateway 46234846451 全部通过，iOS Build 查询时尚运行；d94b91b IPA 46234334036 成功。
- 对照历史兼容 69fd67c 与当前 FormulaEngine：旧引擎缺少当前递归、暖机估算、错误 range、点线、legendOnly、稳定总体 STD 等，禁止整文件覆盖。仅增量补齐 12 个纯数学函数和 BETWEEN；保留原生 RANGE、IFN、STD、EMA 等既有实现。明确无效定义域、缺值、溢出输出 nil；复用现有参数数量校验与安全 AST。不引入未来函数、交易命令或外部执行。
- 重新核对通达信官方函数表（链接见 docs/FORMULA_MIGRATION.md），新增独立期望、负数取整、反向区间、RANGE 回归、数学定义域、历史前缀与拒绝项自测，更新 FormulaEngine.swift 指纹；新 CI 待验证。未移植平台选择、参数表、平台窗口/绘图差异、终端样本，不声称四平台兼容完成。当前数学函数新增可调用，不改变既有成功公式的数学语义。未修改编辑器布局、渲染、交易或生产行情；不部署、不合并 main、不启用实盘、不发送委托。

## 26. 2026-11-29 公式阶段2：修复构建测试与平台统计语义

- test 开发/回滚基准 `020699369f7cd5407b11bd71c7c7b04322f38ab3`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；提交时间以 Git 为准。上一提交 iOS Build 46235094606/46235091653 与 IPA 46235091663 均失败，实际 job 141259243248 错误为变量重复定义 H。修复自编测试两处 H 别名冲突，保留引擎安全检查。
- 显式 FormulaPlatform 四枚举；仅编译器入口支持受限子集，默认原生，未接入保存/预览/UI/运行路径。TDX 固定窗口 STD/VAR 样本，STDP/VARP 总体，共用原稳定中心矩双栈算法，原生 STD 不变；WH 固定 EMA 使用手册可用根数预热（6,7,8,9 的四周期结果8）；期货通与文华统计未获充分规范暂拒绝，其他未核实函数不放行；变量周期、文华 SMA、绘图及全链路留后续。新增固定窗、N=1、缺值、原生回归、官方例题、前缀及拒绝项测试，更新指纹。CI 待验证，不能声称四平台兼容完成。未修改布局/交易/行情、不部署、不合并main、不发送委托。

## 27. 2026-11-29 公式阶段3：文华动态窗口与序列语义

- test 开发/回滚基准 `81fdb2e5fe41fc322648b529fd33c2fdbfcb98eb`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。上一提交 IPA 46235431533 的 Verify sandboxed formula engine 已成功，完整构建查询时仍运行，阶段1测试命名问题已消除。App 版本/构建号未核实。
- 按 WH8 官方手册独立迁移 HHV/LLV/HV/LV/SUM/COUNT/MA/EVERY/EXIST、BARSLASTCOUNT/BARSSINCE 与部分已有逻辑函数映射；动态 N、0周期、短窗与满窗、前一根排除、前缀因果性分开处理。内部缺值采用保守 nil，仍待真实文华终端对拍；不声称缺值语义完全一致。原生窗口路径不改，使用既有稀疏表及有界前缀计算；0周期暖机上限20,000，不代表全市场历史。暂缓 SMA/动态EMA/有冲突的 HHVBARS/LLVBARS 及统计、绘图、编辑入口。新增数值与原生回归测试，更新指纹及迁移文档；新 CI 待确认。未修改UI、交易、生产行情，未部署/合并main/发送委托。

## 28. 2026-11-29 公式阶段4：绘图颜色与柱线 AST 映射

- test 开发/回滚基准 `9e3533300f549087fcc4cc7f082d346ae903f562`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；Git记录为准。上一 IPA 46235669338 / Build 46235669363 失败，job 141261025477 显示新增测试 gaps 重复声明；修复变量名保留断言。App版本/构建号未核实。
- 复核 TDX 官方函数表及 WH8 绘图文档，增量实现平台命名色、BGR 与文华常量RGB、TDX及WH柱线参数规范化，期货通沿用历史暂定映射（未获得完整规范）。拒绝不支持的宽度、特殊样式、动态颜色、外部图标/未来绘图。原生配色/窗口/渲染器/布局不变，WH STICK >3 暂不支持，映射像素宽非终端等价。新增色值/柱起止/宽度/空心/文字/拒绝项测试及文档，更新单客户端指纹。CI 待确认；未接入编辑器/保存/图表、未完成真实终端验证。不改生产、不部署、不合并main、不发送委托。

## 29. 2026-11-29 公式阶段5：来源、参数和统一运行入口

- test 开发/回滚基准 `00cfdfd441034b616e3fd6175784da5915216fb6`；main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`；上一 IPA 46235976488 已成功（包括公式自测）；本次版本及构建号未核实。新增模型可选平台/参数字段、独立有限数值常量环境、编译身份，兼容旧JSON；编辑器最小改动：来源 Picker、参数输入、正确平台颜色插入、预览失效、按平台检查/保存；图表与策略映射调用保存指标的同一编译入口。组合指标保持原生。新增通达信及期货通常用MA/EMA/SMA等及基本逻辑函数，仍为兼容子集，未验证原终端语义不得视为完整兼容。现有其他布局、渲染、分页、行情和交易不改。新增参数、旧JSON、MACD及错误定位测试；更新七个客户端文件批准指纹。最新 CI 待核实；未部署/合并main/启用实盘/发送委托。

## 30. 2026-11-29 生产磁盘源码完整保全

- test 基准/回滚点 `2f906aa9d675e38cea00414f8f80f02795f8fb64`；所有者 myssh 只读提取，三个文件均与生产磁盘 SHA256、字节数及行数完全一致。相对 `af5def82a05b3eb7991b477f4a28f3d902d2be9b` 重建行情、交易网关；local_history.py 原文恢复。归档至 `docs/production-baseline/2026-11-29/`，不替换 server 运行时代码，不触发部署、不重启、不修改客户端/界面/架构/功能、不合并 main。历史分支不变。最新应用版本与构建号未修改。归档不证明进程加载字节相同，也不代表生产、真机、真实交易验收；尚需实际行情及交易数据一致性证据、差异审计及所有者验收。无新增产品功能。三个 SHA256：market_gateway.py 9e2dda765e4bb515bf75f4d927adb284ec50be0e860ee86115729cd5e9675908；local_history.py bca5ee50088f45b290f592cdf243429e0cdb216baef34151c163ef7d97bedeee；trade_gateway.py 6105c5bd36449cc4892ccb2021f11b16031f04d71d553394637323c892815051。

## 31. 2026-11-29 生产源码差异专项审计（只读）

- test 基准 `5c3f01eb8e4b995f510c5b331979b0f88e867b1c`；main 不变。生产三文件已归档，核对原始 Git blob；逐项核查行情统一 SDK/容量/预热/150ms节流/local=1/归档分页与客户端响应标识及SSE合并，交易 SDK 参数、持仓缺值、同ID确认、超时、队列准入、撤单、HTTP语义、计划重启。见 `docs/production-baseline/2026-11-29/AUDIT.md`。确认仓库旧行情运行路径不得覆盖生产；生产持仓伪零、未知委托过早返回200、未执行命令HTTP超时后可能执行均为静态风险（未复现于生产）。并发准入、客户端保护交互是行为差异，未擅自批准迁移。现有 CI 为 test，不代表生产快照或实际数据已验收。仅文档新增/更新，无产品源码、界面、架构、功能、配置修改，无生产操作、真实委托、main合并。版本及构建号未变更。

## 32. 2026-11-29 生产缓存首轮只读对拍

- test 基准 `8d291bf2c6d2b867c770d8a1155eb2a8ea802f41`；所有者 myssh 提供实际终端输出，exit=0，磁盘目录714个JSON文件。7个周期（60/300/900/1800/3600/7200/86400秒），14组样本，3647根重叠K线，7字段报告差异均0，持仓量缺失0；逐组结果见 `docs/production-baseline/2026-11-29/CACHE_SAMPLE_01.json`。全部样本来自CFFEX；仅比较时间戳交集并排除较早尾部，未核对重复时间戳、完整覆盖及必需字段缺失，不能证明独立SDK、HTTP、手机或其他交易所数据一致。下一轮分交易所抽样并核查覆盖/结构。未访问服务器、未改源码或运行配置、未发起SDK会话或委托、未部署、未改界面/架构/功能、未合并main。版本构建号不变。

## 33. 2026-11-29 六交易所生产缓存第二轮只读对拍

- test 基准 `f9dd00d956423e11101ccec671bb67270d4ba411`；所有者 myssh 输出 exit=0。六交易所七周期42组全部有样本，共12142…39651 tokens truncated…9077128691) completed/success；Four layout modes acceptance [49077128692](https://github.com/huangenxu-prog/Futures/actions/runs/49077128692) in_progress/未完成；Vela numerical contract [49077128719](https://github.com/huangenxu-prog/Futures/actions/runs/49077128719) in_progress/未完成；Detail pager UI regression [49077128610](https://github.com/huangenxu-prog/Futures/actions/runs/49077128610) pending/未完成。
- 累计保留取消16/48/512、900秒、365/366天、4/2排队上限的决定；小Q24/200、SDK原生10000边界与已有1200设计不改；第93节按需首载165项回归通过。第94节VOL官方配置已经提交，验收以实际CI为准。剩余5000/10000完整按需方案、缓存容量/期限、其他技术债和全仓授权审计继续核查；A01–A06交互整改仍暂缓。未构建IPA、未部署、未真实交易，未修改客户端、界面、十字线、SDK版本、验收规则或工作流。

## 96. 2026-12-13 SDK就绪状态重复读取清理及旧浏览器测试依赖修复

- 用户继续授权底层精简，唯一分支 `rebuild/ipad-adaptive`；业务源码及专项回归 `5da62e30cd8e5a2274bc8d7e4e29b9fb417176c1`，提交UTC 2026-12-13T06:41:05Z；回滚点 `59b083620aa382e63f4302c72086f092249f9a4d`。
- market.py watch_once：核实锁定TqSdk 3.10.6 [is_serial_ready](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2371-L2397) 直接读取SDK序列init标志。原正常更新路径在通知循环判断一次、refresh再读一次；两者间没有await。现每次通知只读取一次并传给同步refresh，不增加期汇就绪状态、缓存、计算或额外门槛。保留SDK原生is_changing、未就绪清空、初始加载、归档及原错误恢复语义；不改变行情值，不宣称可测性能提升。依据就地注释。
- 第95节实际 [Gateway Streaming Tests 49077433271](https://github.com/huangenxu-prog/Futures/actions/runs/49077433271) completed/success，job150964552288 日志165 passed,1 warning；[Architecture boundaries 49077433276](https://github.com/huangenxu-prog/Futures/actions/runs/49077433276) completed/success。第94节 [Vela numerical contract 49077128719](https://github.com/huangenxu-prog/Futures/actions/runs/49077128719) completed/failure，WebKit job150963589482、Chromium job150963589824均在首个pane probe调用已被用户及架构规则禁止恢复的qihuiNativeSwipe时TypeError；未执行至VOL新增回归，不能宣称VOL通过或失败。第94节架构49077128691通过；四布局49077128692最近in_progress、详情49077128610最近pending。
- scripts/vela-numerical-test.cjs 将3处过期的私有手势仲裁API调用改成禁止该API恢复的断言，以及真实数据区拖动不改变分隔线权重、不产生已退役的合约翻页消息、不切换市场/图表实例的断言。保留原真实分隔线拖动、反向拖动、尺寸保存、切换及其他数值回归断言；未改动架构检查器、工作流、App设备UI测试或验收门槛。旧自研数据区仲裁返回true/一次性消费的语义已随用户授权删除，不能用新浏览器断言代替独立原生导航验收。此次是过期测试依赖修复，不恢复自研手势；新增/调整断言及当前网关尚待实际CI。
- 累计保留取消16/48/512、900秒、365/366天、4/2排队上限；第93节按需历史首载通过165项网关回归，第94节VOL接管已提交但浏览器待重新验收，第95节精确报价直传通过。固定5000/10000完整按需方案、缓存128/32及45/300/3600秒期限、其余技术债和全仓授权审计仍待处理；A01–A06原生交互修复继续暂缓。未修改客户端运行界面、十字线、交易、上游库；未构建IPA、未部署、未真实交易。

## 97. 2026-12-13 希腊值标的与期权报价合并为SDK官方批量请求

- 用户继续授权底层精简，唯一分支 `rebuild/ipad-adaptive`；业务源码 `17c9e445ccc42bd775b67360f58d9d1e60985c29`，提交UTC 2026-12-13T06:43:39Z；回滚点 `cff1e8a916e28256af17eaca3f658702a1316342`。
- option_greeks.py worker：将依次调用get_quote(underlying)及get_quote_list(codes)改为一次get_quote_list([underlying,*codes])并按输入位置解包。锁定TqSdk 3.10.6 [api.py L492-L543](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L492-L543) 官方实现按输入顺序构建报价引用、在同步调用中等待批量task。保留标的有效报价、合约身份/方向、到期及价格验证、SDK query_option_greeks、现有利率和单位转换、隔离进程及会话锁。减少一次显式SDK报价调用，不声称底层仅发一个网络包、不保证延迟下降，也不保证原生Greek内部没有报价调用。依据就地注释。
- test_option_greeks.py 新增标的有效及无效两项参数化worker回归，验证唯一显式批量调用、输入顺序、排除错误标的及已过期期权、有效结果单位转换、无效标的不调用Greek计算及会话关闭。本轮新增测试尚未实际执行。第96节实际CI：Four layout modes acceptance [49077931711](https://github.com/huangenxu-prog/Futures/actions/runs/49077931711) queued/未完成；Architecture boundaries [49077931681](https://github.com/huangenxu-prog/Futures/actions/runs/49077931681) completed/success；Vela numerical contract [49077931680](https://github.com/huangenxu-prog/Futures/actions/runs/49077931680) in_progress/未完成；Gateway Streaming Tests [49077931689](https://github.com/huangenxu-prog/Futures/actions/runs/49077931689) completed/success。
- 审查辅助缓存：当前成功结果复用已有测试契约，历史文档支持有界缓存设计，但128/32和45/300/3600秒具体数值尚未证实。直接取消缓存会令顺序重复请求新建SDK会话；直接取消容量会导致增长无界。未取得等价SDK替代证据，暂保留，不以换数值假装整改。累计已取消16/48/512、900秒、365/366天、4/2排队上限；第93节历史按需首载及第95节报价直传已通过165项网关回归。第94节VOL验收曾被旧手势测试阻塞，第96节修正待实际CI；固定5000/10000完整按需替代、缓存、其余订阅/交易技术债与全仓授权审计仍待处理。A01–A06交互修复继续暂缓。未修改客户端、界面、十字线、交易、上游库、检查器及工作流；未构建IPA、未部署、未真实交易。

## 98. 2026-12-13 旧历史小深度按需首载

- 用户继续授权；唯一分支 rebuild/ipad-adaptive；源码 15bcd991be07049626f780f010c2e31df17f5124，UTC 2026-12-13T06:45:47Z；回滚点 c1b12938c6b68ea4bfd7b3bea37d913ccff21e0a。
- market.py 对低于5000的旧深度请求复用第93节真实实时边界计算。1200根常驻窗口请求前300根时，首次SDK请求1500而非5000；该次请求数量减少70%，非延迟实测。不足仍扩至原完整深度，未知边界及显式5000至9999保持原路径；10000原生上限保留。serial_history.py 更新就地依据，5000尚未整体删除。保留身份验证及真实归档。
- test_serial_history.py 保留原10000同步/滞后回归，新增1100深度同步/落后50根两项。当前未运行。第97节网关49078139438、架构49078139436均已通过；第96节网关49077931689及架构49077931681通过，Vela浏览器最后核实进行中。缓存128/32及45/300/3600秒仍待等价替代，5000/10000完整按需策略、剩余技术债与交互验收未完成。保留已取消16/48/512、900秒、365/366天及4/2限制，不新增功能，不改界面、十字线、交易、工作流、检查器；未构建IPA、未部署、未真实交易。

## 99. 2026-12-13 主力预热复用已验证SDK合约集合

- 用户继续授权底层精简；唯一分支 rebuild/ipad-adaptive；源码 af75ea4ae80b2d1767e2f8be16f75353c1d3e0e5，UTC 2026-12-13T06:49:48Z；回滚点 cd448803e7a94b6258ad869942078251373c0eee。
- market.py 将主力合约与SDK目录交集提取为verified_main_codes，结构变化判断与实际预热共用同一frozenset，删除实际预热中第二次完整行情板遍历与目录查找；保留排序、30分钟优先、原五周期、已订阅去重、生产无额外容量限制与测试专用容量行为。未新增缓存、业务限制或专业算法。test_market.py 原89品种/440新增订阅、重复100次、未验证合约排除断言保留，增加集合精确性断言。本轮尚未执行CI。
- 第98节实际网关49078387409（job150967578745：169 passed,1 warning）及架构49078387366通过。第96节Vela numerical contract 49077931680 Chromium job150966136525、WebKit job150966136679均通过，日志包含原生分隔线、首屏、方向蜡烛、BRT、主副图、5300根历史分页、画线缩放及REAL_VELA_NATIVE_INTEGRATION_OK count14（含第94节VOL选择回归）。四布局49077931711最后核实仍进行中；不能替代真机与App原生导航验收。
- 累计保留取消16/48/512、900秒、365/366天、4/2排队上限；第93/98节按需首载、第94节VOL、第95节报价直传、第96节就绪读取与测试依赖、第97节批量报价均已通过相关离线CI。缓存128/32及45/300/3600秒、固定5000/10000完整按需替代、其余技术债及交互验收尚待处理。未改界面、十字线、交易、SDK版本、检查器或工作流；未构建IPA、未部署、未真实交易。

## 100. 2026-12-13 交易委托快照重复投影清理

- 用户继续授权底层精简；唯一分支 rebuild/ipad-adaptive；源码 de2837a87af127d5b5e0960d9573577a855bd336，UTC 2026-12-13T06:52:12Z；回滚点 a00b37c634d98d822a5f05c2531622b97f2bfcb7。
- live_cutover/trade_gateway.py：snapshot 默认参数使用未投影哨兵，区别未进行委托投影与本次SDK委托投影无效(None)。复用SDK所有者线程同次更新的投影结果，无效时不再立即重复解析；仍返回不可用快照，下次SDK更新可恢复，空列表仍是有效结果。未修改SDK下单、撤单、委托状态、风控、会话或行情业务规则。test_live_cutover.py 新增一次投影计数及有效空列表/无效结果回归，保留原有委托数量、时间、成交及账户校验；本轮测试尚未运行。
- 第99节网关49078663831 job150968448254通过，架构49078663849通过；第98节169项回归及第96节双浏览器验收通过（含VOL、14项原生指标、5300根分页）。累计保留取消16/48/512、900秒、365/366天、4/2排队上限；5000/10000完整按需替代、缓存128/32及45/300/3600秒、其他技术债、全仓授权审计及App原生交互仍未完成。没有改变用户认可界面、十字线、上游SDK、检查器或工作流；未构建IPA、未部署、未真实交易。

## 101. 2026-12-13 账户与报价变化判断交给SDK原生批量接口

- 用户继续授权底层精简；唯一分支 rebuild/ipad-adaptive；源码 cca2ac6fa036f6a85f3da203a7ebc26b50bcfa96，UTC 2026-12-13T06:53:47Z；回滚点 87173f7ef2ac9cecadf44c709b3b1ace7c42cdb1。
- live_cutover/trade_gateway.py：以 TqSdk 3.10.6 原生 is_changing(list) 替换账户/持仓/成交和报价集合的宿主逐对象 any 循环。官方实现 [api.py L2293-L2304](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2293-L2304) 在SDK内部逐项判断并短路，保留独立优先委托反馈、原更新条件、空集合行为、账户有效性及交易指令。不新增业务规则，不宣称显著性能改善。test_live_cutover.py 保留原集成断言，SDK替身支持list；新增真实锁定SDK方法的批量及短路语义测试（对象差异判定替身，无网络）。本轮未运行CI。
- 第100节 Galaxy live trade contract 49078872736 job150969097057 实际24 passed,1 warning；架构49078872744通过；网关49078872702最后核实运行中。第99节完整网关169项及第96节双浏览器验收通过。审查 margin_preview.py 仍存在既有SDK私有 _send_pack/内部数据读取，免费公共接口等价能力未证实，依既有授权边界暂不修改；不得自行扩展私有协议。完整历史深度、缓存参数、订阅生命周期、其余技术债与原生交互验收尚未结束。未改界面、十字线、交易规则、上游SDK、检查器或工作流；未构建IPA、未部署、未真实交易。

## 102. 2026-12-13 TqScenario 保证金替代边界及独立交易CI测试依赖修复

- 用户要求继续核查天勤原生保证金接管；唯一分支 rebuild/ipad-adaptive；专项测试源码 766607377a604f49bf8b75df0798ea0be565fdc9，UTC 2026-12-13T06:58:17Z；回滚点 78719475319cfa550840748a4ec07b6d18d16a6f。
- 锁定TqSdk 3.10.6 [TqScenario源码 L17-L58](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/scenario/tqscenario.py#L17-L58) 明确仅期货、同步、单账户、实盘查询失败回退Quote.margin；[L373-L379](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/scenario/tqscenario.py#L373-L379) 固定以BUY方向取得保证金率并复用于试算；[api.py L1673-L1750](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L1673-L1750) 实盘保证金率四舍五入至两位小数、最长5秒内部同步等待、失败回退模拟保证金。公开场景接口结果只含margin/risk_ratio，不能从返回结果判断柜台或模拟来源。对现有分别查询BUY/SELL、保留未舍入值、失败不回退模拟且非阻塞的展示功能不是等价替代；期权卖方也不支持。免费账户真实可用性未核实。依据AGENTS 5/12，本轮不擅自改生产保证金逻辑，不新增私有协议或额外账户。待用户选择是否接受官方估算的差异。
- 第101节完整网关49079013250实际171 passed,1 warning；架构49079013200通过；独立交易契约49079013257 job150969534925为1 failed,24 passed,1 warning，原因新增真实SDK测试在不安装tqsdk的替身测试环境ImportError。将完整批量变化语义测试原样迁移至已安装锁定SDK的test_market.py，仅替换SimpleNamespace别名；保留所有断言及原独立交易测试。不改工作流、不跳过测试。新增两项使用真实TqScenario与真实SimTrade、仅行情及保证金率查询采用离线替身的方向差异试验：BUY/SELL不同的预设利率，分别试算验证均查询BUY且保证金相同，禁止调用真实insert_order。尚未实际执行新增试验，不冒称通过。此测试仅验证组件路径，不代表实际银河保证金或账户权限。无生产运行源码修改。
- 累计第98/99节网关169项、第101节171项、第96节双浏览器通过；本轮待CI。完整历史深度、缓存参数、订阅及交易技术债、全仓授权审计、原生交互尚未完成。未改界面、十字线、交易规则、检查器、SDK或工作流，未构建IPA、未部署、未真实交易。

## 103. 2026-12-13 期货保证金由天勤公开TqScenario接管

- 用户明确回复“同意”接受第102节列明的官方保证金参考估算差异；仅授权期货试算替代，保留原期权卖方参考。唯一分支 rebuild/ipad-adaptive；源码 ac86f5480d9bfef4ce7b7241b12071e2dd614d79，UTC 2026-12-13T07:02:38Z；回滚点 d39c8cd0ca90fa80f4a1cdc73f2c56a9310c4187。
- margin_preview.py：期货不再自行构造OTG保证金查询包，不分别请求BUY/SELL；在现有SDK所有者线程的同步边界调用公开TqScenario(api,account=account)，空仓独立场景、结算参考价一手BUY试算，读取官方scenario_get_account().margin。只接收完成的正数试算，复用原会话上下文缓存及身份/日期失效规则；保留原期权SELL路径，不新增私有接口、账户或登录。官方源码 https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/scenario/tqscenario.py#L17-L58 与 L373-L379 就地注明；官方同一BUY率用于两方向，保证金率舍入和模拟fallback由用户接受，结果不能证明柜台来源。
- client_v1.py：从SDK一手参考金额按价格比例与手数转换现有显示协议，保留约数文案与原粗略可开手数展示，不将其作为交易限制；删除期货分别使用私有BUY/SELL值的路径。不宣称已实现完整组合保证金或真实最大可开手数。期权权利金及卖方参考、App界面及协议字段不变。
- trade_gateway.py：先处理官方委托回报及账户快照，再在SDK同步边界调用试算；试算期间禁止旧期权查询与同一预插单ID冲突，完成后立即重投影当前SDK数据，避免内部等待消费变化后遗漏快照。不另开会话，不在协程中调用同步TqScenario。首次未缓存率查询可能同步等待SDK内部最多5秒（另有行情就绪等待），期间SDK本身推进任务，但期汇外层反馈可能延迟；不得宣称完全非阻塞，真实性能/免费银河账户权限及重连、并发回报尚待验证。未部署。
- test_live_cutover.py：将原期货双向私有协议回归替换为用户授权的官方场景调用/无私有发包/一手参考/会话复用/重入保护验证；保留期权私有SELL参考、错误身份、超时清理、失效结果、报价日期及交割身份回归；调整已授权的期货参考金额断言，新增失效/未成交场景不得缓存回归。本轮实际CI待确认，不能把测试提交当测试通过。
- 第102节完整网关49079393155 job150970733529实际173 passed,1 warning（含真实SDK场景方向试验）；独立交易49079393199 job150970733795实际24 passed,1 warning；架构49079393174通过。累计第96节Vela双浏览器、第98/99节网关及第101节SDK变化判断通过。历史固定深度、缓存参数、剩余期权私有查询及其他技术债、全仓授权审计和原生交互未完成。未构建IPA、未部署、未真实交易，未改检查器或工作流。

## 104. 2026-12-13 保证金接管验收与旧期权停用队列清理

- 用户继续授权，沿用第103节官方期货试算决定；唯一分支 rebuild/ipad-adaptive；源码 621280b4ad18346cae47f5bcf3e2c91f42d6d605，UTC 2026-12-13T07:08:58Z；回滚点 6ab92fff9f3902bbc6ba59bd1a3a1bb1b18375f1。
- 第103节完整网关49079794411 job150971974700实际175 passed,1 warning；独立银河交易契约49079794371 job150971974455实际26 passed,1 warning；架构49079794367通过。官方TqScenario试算及期权原参考路径离线回归通过，未验证真实银河免费权限及等待延迟。
- margin_preview.py：现有期权试算异常停用后，其排队项目不会再执行，若位于队首则会阻塞官方期货场景；在已有step停用分支清除无法执行的期权请求，保留期货场景、原会话及正在处理的清理路径。不新增容量、等待期限、优先级或交易限制。期货与期权现在均为单一试算键，删除单元素方向循环，直接读取同一键。未改现有期权参考金额或私有协议实现。
- test_live_cutover.py新增两项：停用旧期权能力后官方期货场景仍执行；隔离SDK替身+真实网关所有者线程与HTTP路由，验证同步试算期间合并的实盘账户及委托记录在无后续diff时仍立即重新投影、既有委托反馈与试算金额可读、只一个SDK会话。仅模拟业务状态，无真实下单或账户连接。新增回归待CI。
- 累计第103节期货私有OTG构造取消；期权卖方旧私有接口、真实账户权限及同步延迟、历史固定深度、缓存与剩余技术债、全仓功能授权审计及原生交互验收仍未完成。未改界面、十字线、交易规则、上游SDK、检查器、工作流；未构建IPA、未部署、未真实交易。

## 105. 2026-12-13 期权链订阅前重复排序精简及卖方保证金公共接口审计

- 用户继续授权底层精简；唯一分支 rebuild/ipad-adaptive；源码 4e372b0d546e9c32c491d32fbd951b37fb458354，UTC 2026-12-13T07:12:07Z；回滚点 7158774e3817d45d5bdcaff934e66de9977e0087。
- options.py：SDK query_options 返回的代码仍去重，但保留服务端原顺序，不再在批量报价前按代码排序。锁定TqSdk 3.10.6 [api.py L492-L536](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L492-L536) get_quote_list 按输入顺序构造报价列表，已就地注明。SDK输入与quote逐一对应，原身份/数量/到期/行权价检查、最终按行权价/方向/代码排序、原有600合约无截断回归保留。不改变页面顺序、不新增订阅约束。test_market.py 新增乱序及重复合约输入与实际行映射回归，待CI；不宣称显著性能改善。
- 期权卖方审计：复核锁定版 api.py 公开方法、risk_rule.py、tafunc.py、objs.py、doc/usage/option_trade.rst 与 TqScenario 源码；未发现可等价取得期权卖方柜台预占用保证金的公共接口。Account/Position 是实际占用；TqScenario仅支持期货；[sim/utils.py](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/tradeable/sim/utils.py) 内部模拟期权公式不是柜台保证金。保留现有期权SELL参考路径，不新增私有协议，不用模拟值冒充柜台值；后续若用户决定删除该参考字段再按授权执行。发现 query_options 官方另有 has_A/has_MS 参数，但本轮不扩展期权合约支持范围。
- 第104节完整网关49080324108 job150973643988实际177 passed,1 warning；独立银河交易契约49080324115 job150973643611实际28 passed,1 warning；架构49080324131通过，包括停用期权不阻塞期货及同步场景后账户/委托重投影回归。真实银河权限及延迟、期权私有接口、历史固定深度、缓存与其他技术债、全仓功能授权审计及原生交互尚未完成。未改界面、十字线、交易规则、上游SDK、检查器或工作流；未构建IPA、未部署、未真实交易。

## 106. 2026-12-13 历史缓存无效页解码精简

- 用户继续授权底层精简；唯一分支 rebuild/ipad-adaptive；源码 591de7eb44ed8fa18aa27b8f8ff0c6d6edefdea6，UTC 2026-12-13T07:14:18Z；回滚点 d989056db644faffd38e2aa9cface6e8f6bf7395。
- serial_history.py VerifiedWindows.read：依据SQLite返回行数及既有验证窗口元数据先判断page/source_window_start/rolling_window_limit或缓存未命中，仅对实际返回的行JSON解码。浅层缓存不足且仍须更深SDK数据时不再解码被舍弃的行。例如1500根窗口、请求300根、仅299根可读且目标5000时省去299次解码；非实际性能测量。保留原SQL快照、身份、顺序、边界、归档、缓存、5000兼容深度及10000 SDK原生最大深度，不新增限制；废弃页JSON损坏也不会提前阻断后续官方重载，返回页仍须正常解码。test_serial_history.py新增3个参数化回归，覆盖浅层未命中零解码、滚动边界与实际源边界部分页完整解码，并逐一验证完整页；待CI。
- 第105节架构49080599492通过；网关49080599537 job150974504615 实际 2026-12-13T07:14:02.0014923Z 178 passed, 1 warning in 62.24s (0:01:02)。 第104节网关177项、独立交易28项及架构通过，含官方期货试算与交易刷新回归。第105节已取消期权订阅前重复排序；期权卖方公共接口缺失仍保留原有参考路径。历史固定深度、缓存策略、其余技术债、全仓授权审计与原生交互尚未完成。提交过程首次遇到GitHub树对象422错误，重新创建树后成功建立源码提交。未改界面、十字线、交易规则、SDK、检查器或工作流；未构建IPA、未部署、未真实交易。

## 107. 2026-12-13 剩余事项收口审计

- 用户要求继续并说明剩余问题；唯一分支 rebuild/ipad-adaptive；审计运行源码基准及回滚点 9b339e0fe525198a1d8410633da0e382dfbefcc1（本轮无运行源码改动，不冒充业务提交）。新增 docs/REMAINING_WORK_2026-12-13.md，按交付优先级登记7类事项、实际源码及结案条件，避免把已采用成熟组件的必要衔接当作自研引擎。保留原架构政策和用户决定，未改检查器或工作流。
- 第106节网关49080786953 job150975112353 实际 2026-12-13T07:16:22.8245194Z 181 passed, 1 warning in 63.47s (0:01:03)；架构49080787005通过。第96节四布局49077931711已核实 iPad job150966136319成功，iPhone job150966136672失败；实际日志原生对照hiddenRoot=false/true均returned=false/parent=false，应用推入页物理返回失败，不能宣称真机失败或豁免。A01–A06仍按用户决定暂缓。第104节独立交易28项及第96节Vela双浏览器通过，不代表完整最终验收。
- 核查DirectChartFeed已用Combine，SSELineBuffer已用LaunchDarkly原生解析器及JSONDecoder，close_capacity仍被快照展示实际调用，非取消的下单门槛；不盲删。期货官方保证金已接管，期权SELL及只读银行能力诊断仍有私有依赖，真实免费账户/延迟待验；历史5000/客户端10000、缓存128/32与TTL、订阅生命周期、SSE及全仓授权仍有待办。没有实测性能量化、未修改界面/十字线、未构建IPA、未部署、未真实交易。

## 108. 2026-12-13 用户授权恢复原生交互整改，独立UIKit对照

- 用户明确：“原生交互验收失败，现在可以修复了”。A01–A06不再暂缓；唯一分支 rebuild/ipad-adaptive；诊断源码 8a2fccb519adbe3efcb12910cf536758e2f5eb3d，UTC 2026-12-13T07:21:58Z；回滚点 f96961daa168779588612c2ff4cd0fcb3ed91bc6。保留AGENTS原生职责/禁止恢复手势/不改检查器工作流与不构建IPA约束。
- 复查实际四布局49077931711：iPad成功，iPhone job150966136672 Xcode26.6/iOS Simulator26.5 iPhone17 Pro失败，SwiftUI纯原生对照hiddenRoot=false/true均失败，应用交易设置边缘返回失败。现有原生NavigationStack/Form对照无期汇手势、Vela或交易逻辑，不能认定故障仅由期汇导致；也不能认定模拟器是唯一原因。Apple NavigationStack原生返回与UINavigationController原生前缘返回接口文档：https://developer.apple.com/documentation/swiftui/navigationstack ；https://developer.apple.com/documentation/uikit/uinavigationcontroller/interactivepopgesturerecognizer 。不得通过修改系统手势代理或重新安装边缘识别器修复。
- 旧详情job150940667567实际日志：scale=0.5时420分钟范围不变；前次触点trace两指CANVAS，后次单指SPAN（仅已收到的事件，未证明根因）。49077128610 最新旧详情仍运行中。不能据此修改Vela输入、OHLC或缩放算法；入口、排序、分页、日历的实际失败仍分别验收。
- App/DetailPagerFixture.swift仅DEBUG新增独立UINavigationController、UIViewController、UIButton原生push的对照，无手势识别器/代理/导航栏隐藏、无市场交易，无生产路由。通过现有native control启动参数选择；只记录viewDidAppear的栈深度。Tests/DetailPagerUITests/AdaptiveLayoutUITests.swift新增testUIKitNativeNavigationControl，沿用原真实物理边缘拖动起止、时长、速度及严格返回断言；失败只采集截图/原生按钮诊断，不以按钮成功替代手势成功。原有SwiftUI及实际App测试完全保留。更新唯一DEBUG文件的实际Git blob 11baeb29450de5c83840635a1e1e2b65b11ce42e与授权原因；没有改检查器、工作流或原生业务逻辑。新增对照待Xcode/模拟器CI，不宣称已经修复故障。
- 最新底层基准第106节网关181项/架构通过，第104节独立交易28项，第96节Vela双浏览器通过；其余剩余事项见第107节。当前优先定位A01–A06实际失败并最小修复。不修改认可界面/十字线，不构建IPA、不部署、不真实交易。

## 109. 2026-12-13 原生捏合触点证据补全

- 用户继续授权A01–A06原生交互修复；唯一分支 rebuild/ipad-adaptive；诊断源码 82a2bf846d870cc9bfe62f3fd2dbe3a505abdd54，UTC 2026-12-13T07:26:42Z；回滚点 760e08f3a276df3ec15bf5a78d5de1f0992b206b。第108节实查CI：Trade client compile-only 49081465986 completed/success；Architecture boundaries 49081463713 completed/success；Four layout modes acceptance 49081463694 in_progress/未出结果；Detail pager UI regression 49081463705 pending/未出结果。旧详情49077128610最后核查仍运行中，运行中的job日志下载404 BlobNotFound，不能将无日志等同于通过或失败。
- 复核锁定Vela 0.11.2 [InputController L267-L300](https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/renderers/native/core/InputController.ts#L267-L300) 原生触点处理及 touch-action:none，[L390-L456](https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/renderers/native/core/InputController.ts#L390-L456) 两触点仅在data/crosshair状态升级pinch；绘图/轴等原生区域不会无条件升级。旧失败日志只有tagName CANVAS/SPAN和已结束触点统计，不能分辨两次手势、具体DOM目标、原始WebKit TouchEvent与PointerEvent丢失。
- VelaChartHost.swift 既有opt-in DEBUG脚本增加被动TouchEvent开始/结束/取消记录与触点数，PointerEvent每组序号、时间、坐标、目标元素class/id/pane/边界及viewport；最近8条原始触点事件仅诊断存储，不是输入限制，原pointer最近3组保留。无preventDefault、手势代理、合成输入、渲染修改；监听均passive capture。DetailPagerUITests每次原物理pinch记录前后诊断是否变化及完整trace，不改四次捏合、方向、真实范围、后续导航或任何断言。唯一App文件实际Git blob 30d0260268260725960368209390547bbd3b66d6更新manifest并记录授权。新增诊断待CI，尚未证明生产根因或修复。
- 第106节网关181项，第104节独立交易28项，第96节Vela双浏览器通过；iPhone原生返回和详情交互仍阻塞正式交付。当前优先观察第108节独立UIKit对照及本节实测触点，按证据最小修复，不恢复自研手势或调整Vela上游。未修改发布版交互、认可界面/十字线、交易、检查器或工作流；未构建IPA、未部署、未真实交易。

## 110. 2026-12-13 连续双指缩放独立浏览器回归及交付剩余事项

- 用户要求继续并重新核对剩余问题；唯一分支 rebuild/ipad-adaptive；测试源码 897668e3bcbb12954f6c005a74c276e597e7a7aa，UTC 2026-12-13T07:36:34Z；回滚点 339c387a4e0e6a3ecf83dd12df27b1dfc754fa7d。第109节实查CI：Detail pager UI regression 49081861793 pending/未出结果；Architecture boundaries 49081861766 completed/success；Trade client compile-only 49081861773 completed/success；Four layout modes acceptance 49081861774 in_progress/未出结果。第108节详情49081463705已取消，不视为通过或失败；旧详情49077128610及第108节四布局49081463694最后核查仍运行中。
- 追溯期汇ed5f0283（北京时间12月13日00:19）升级Vela 0.11.2锁定3f2e31d42d96a87a064eacecf33cca4c881669ad，30a3bec8删除本地历史缩放补丁，a02a798d删除输入仲裁，未回退官方锁定版本。上游#476修复于11月30日合入，已在0.11.2祖先链；官方修复触点残留，不等于历史prepend/trim锚点或iPhone XCTest触摸传递均修复。#523（12月9日dev合并）Canvas资源优化与#530（12月13日尚未合并）价格轴持久化均不在锁定版本；本轮不擅自升级未发布版本或恢复补丁。
- scripts/vela-numerical-test.cjs 在原绘图单次pinch回归之后追加四次交替放大/缩小。通过真正打包的Vela input controller、相同图表实例、实际命中Canvas及原生getVisibleRange检查每次方向，保持合约与图表身份。不覆盖物理UIKit/WebKit触点传递，浏览器合成PointerEvent仅用于独立引擎回归，不代替原有XCTest真实触摸；保留全部旧验收和工作流。新增浏览器回归待CI，未修改生产运行逻辑。
- 剩余交付阻塞：iPhone原生边缘返回（独立UIKit对照待结果）、详情/龙虎榜/财经日历返回、连续双指缩放。排序/上下切换最新复验未完成，不称已修复或已证实再次失败。其余历史按需深度、相邻页及SDK订阅资源、期权卖方私有查询、辅助缓存/授权审计与真实账号、设备验证见第107节清单；第106节网关181项、第104节交易28项、第96节双浏览器通过仅为对应历史候选证据。未构建IPA、未部署、未真实交易，未改认可界面/十字线、检查器、上游锁定版本或工作流。

## 111. 2026-12-13 原生手势明确边界及连续缩放实际验收

- 用户明确：“我只需要原生iphone手势，不要自研的。”继续使用SwiftUI/UIKit系统导航、原生List排序、UIKit上下合约切换、Vela图表交互；不安装替代边缘返回、恢复已删除仲裁或缩放补丁。既有iPhone物理手势失败证据保留，最终仍须真机验收，不能以按钮返回或合成浏览器输入替代。唯一分支 rebuild/ipad-adaptive；运行及测试源码基准 2e97eb1cfbd8e6d5155a51af793e939655aa2a09。本轮仅审计记录，不冒充业务源码修改。上一轮交叉滑动诊断候选89e7431f及文档候选b17b6f59因update_ref反复失败未合入；本轮复查远程仍为第110节，不将未合入候选视为已交付。
- 第110节双浏览器49082759783：WebKit job150981268686、Chromium job150981268976实际均success，REAL_VELA_REPEATED_PINCH_OK四次方向in/out/in/out，可视时间跨度89100000→43200000→89100000→43200000→89100000毫秒，两端一致；REAL_VELA_NATIVE_INTEGRATION_OK count14。锁定正式Vela0.11.2含#476触点修复。该证据证明合成PointerEvent下原生图表缩放，不证明iPhone物理触点传递。
- 第109节四布局49081861774：iPad job150978468593实际5项0失败，iPhone job150978468874实际5项7条失败断言，独立UIKit对照边缘返回仍失败；第110节iPhone job150981269335同样5项7条失败断言。第108节独立UIKit系统按钮返回通过，原生SwiftUI和UIKit均物理边缘失败；不可证明单一模拟器或App根因。按用户原生手势决定，不反复修改导航实现。
- 旧详情49077128610 job150971581851实际完成/failure：testImmersiveFullBottomChart高度相差约4.33pt、testImmersiveSharedEntries、testImmersiveNativeReturnAndBadge第二次pinch、testImmersiveFavoriteReorder顺序未改变、testDeliberateVerticalPagingOnly最终边缘返回、FinancialCalendarUITests边缘返回失败；testImmersiveNativeVerticalPaging、testDrawingScrollUnderRefresh、testIndicatorScrollUnderRefresh、testRankingEntryIndependentOfMarketData、testImmersiveDrawingPinch、testChartInputAndPaging实际通过。以上仅该旧候选结果，最新详情49081861793最后核查运行中，不宣称全部已通过。沉浸式List已用原生onMove，经典List仍另有Apple onDrag/onDrop与数据映射衔接；尚未证实删除后长按等价，不擅自删除已认可交互、不增加识别器。
- 历史按需深度、订阅生命周期审计复核：market.py watch_once 已使用SDK原生register_update_notify，应用保留按key注册及会话级wanted集合；SerialHistory同一key合并任务并保留已开始SDK调用的所有者线程，已确认实时边界先按实际需求加载。未取得完全等价释放/缩短历史边界证据，本轮不盲删。其余P1/P2见第107节，真实银河/真机/最终源码全量验收仍待完成。第106节网关181项、第104节交易28项、第109节编译架构通过。未改生产源码、检查器、工作流，未构建IPA、部署或真实交易。

## 112. 2026-12-13 合约目录交割身份单次扫描

- 用户继续授权底层精简、只用原生手势；唯一分支 rebuild/ipad-adaptive；源码 c911ee6b824b60f1fe8e5cd1a3d8a7d51e4a801f，UTC 2026-12-13T08:15:10Z；回滚点 e394d157de0b2db13de4b022e605d21d66e50703。catalog.py Catalog.replace原先遍历报价两次比较交割月（清理readiness及筛选有效报价）；合并为一次扫描，保留changed旧身份、已见None的语义、未发现目录前的报价、旧交割月失效、等待者唤醒及SSE事件。SDK查询、订阅、行情原值和更新顺序不变；不新增限制。test_market.py新增回归覆盖初次发现同/不同身份、None、移除/滚动月份、稳定与失效等待事件及SSE事件清理。待CI，未实测性能提升。
- 第110节四布局49082759761已完成，iPad job150981269129实际5项0失败，iPhone job150981269335实际5项7条失败断言；纯UIKit/SwiftUI与App边缘返回失败仍保留，用户明确不恢复自研手势。第110节Chromium/WebKit连续缩放通过，最新详情49081861793最后核查仍在运行。图表底部旧失败864.33与860pt约4.33pt差异，源码使用UIPageViewController和SwiftUI overlay、DEBUG viewport文本；尚未得到真实生产布局根因，不改变界面。自选排序已为原生List.onMove，仍需最新复验。不恢复额外拖拽识别器。其余深度/订阅/缓存审计继续保留结案条件。未改客户端、认可界面/十字线、交易、检查器或工作流；未构建IPA、未部署、未真实交易。

## 113. 2026-12-13 已验证浅层历史窗口按下一页需求扩展

- 用户继续B01—B04；唯一分支 rebuild/ipad-adaptive；源码 2f2701114c89c9929fb14d940ce88beb03574a9c，UTC 2026-12-13T08:20:47Z；回滚点 dd90ef28972db2b2fc84b87e1d82fb613884b995。第112节完整网关49086152428 job150991937429实际182 passed,1 warning，架构49086152441 success；新增目录身份及事件测试通过。
- serial_history.py VerifiedWindows.extension_depth：仅同一完整交割身份和周期、准确命中已验证窗口最早边界、observed_end=0、缓存requested小于原请求合同时，计算min(原完整合同深度,已验证requested+本页count)。SDK完整未耗尽窗口包含实际requested根（含最后潜在形成K线），故此为首次扩展需求，不是保证新SDK时点仍相同。已有live初始深度优先；缓存读失败且无live提示才读取一行SQLite元数据。SDK市场推进、边界不明、窗口不能满足时仍走原完整深度兜底；不跨窗拼接、不虚构history_end、不改已验证身份/SQL原子性/SDK线程所有权或10000原生上限。例1500+300=1800而不是直接5000/10000；这只是请求规模下降，若持续深翻可能多开SDK会话，另需性能/延迟实测，不宣称总体更快。旧5000合同与客户端10000请求暂保留，未完全结案B01/B02。
- test_serial_history.py更新既有4组实际请求深度断言，保留全部K线值、顺序、源末端及滚动边界断言；新增2项测试覆盖精确边界/周期/实际源末端等hint条件，及SDK推进50根后1800不足转10000回退、会话成对关闭。第113节待CI；不改检查器或工作流。
- 第110节Chromium/WebKit连续缩放实际通过；iPad五项通过，iPhone独立原生边缘及应用物理返回失败保留，用户明确仅原生手势。最新详情49081861793最后核查运行中。B03/B04相邻页/订阅生命周期及其他交付验收待完成。未改客户端/界面/手势、未构建IPA、部署或真实交易。

## 114. 2026-12-13 WebView历史请求随原生页面生命周期取消

- 用户继续B01—B04，明确原生手势不自研；唯一分支 rebuild/ipad-adaptive；源码 b96d4e8e8b14b5207e8041e66abee6ae3d3bae41，UTC 2026-12-13T08:26:32Z；回滚点 ba34b37cc61f98736cd200e68e884e571e71fb88。第113节网关49086604481 job150993359650实际184 passed,1 warning，架构49086604479 success；已验证浅层历史窗口按需扩展及SDK推进兜底通过。
- 发现VelaSurface history消息启动未持有的Swift Task，切换页面/周期、进入子页面、后台及WebView释放/恢复时不会主动取消，旧响应仅检查symbol/timeframe，缺交割sourceKey/document epoch。MarketDataService.historyPage使用原生URLSession.data(for:)，服务端已有HTTP disconnect取消waiter回归；新增Task所有权与取消沿用系统机制。参见Apple公开API https://developer.apple.com/documentation/foundation/urlsession/data(for:delegate:) 及 https://developer.apple.com/documentation/swift/task/cancel() 。仅实际在途Task，不加资源上限或自研调度器。
- InstrumentDetailView将既有networkActive传至ProfessionalChartHost/VelaChartHost.historyActive，历史许可与图表交互分离，隐藏子页暂停历史请求，现有图表/图形及手势状态保留。VelaSurface.Coordinator按JS请求ID持有Task；原生父状态变更时依据symbol/timeframe/sourceKey、空窗、historyLimit或interactive失效取消；dismantle/reload/content process terminate取消。捕获原请求闭包、document epoch及完整身份，前后检查取消；同一文档的取消返回失败而非空成功/源耗尽，旧文档不再回写。JS requestOlder携带symbol/timeframe/sourceKey，原生入口验证，防止旧页面的消息错投。Vela仍负责历史缓存/分页，不改深度、SDK、绘图、手势或页面几何。client-baseline仅更新三文件实际Git blob及本轮授权依据。
- scripts/vela-numerical-test.cjs现有5300根分页回归新增每次请求的完整身份断言，保留旧边界、源终止、数据和全部原生交互测试；本轮编译/浏览器/架构CI待完成。尚未直接实测iOS取消HTTP时序、SDK会话实际退出或量化资源改善；已开始的服务端SDK调用仍按原所有者线程完成。SDK3.10.6公开api.py未找到等价单独取消K线/报价订阅接口，不冒称关闭通知就是取消底层订阅，不用私有协议；B03/B04仍需相邻host与长期SDK资源测量。第110节双浏览器连续缩放通过，iPad五项通过，iPhone边缘待真机，最新详情49081861793此前仍运行中。未构建IPA、部署或真实交易。

## 115. 2026-12-13 相邻原生页面先淘汰再刷新

- 用户继续周末收尾，B03资源优化；唯一分支 rebuild/ipad-adaptive；源码 48495c9d036affc6229b7959ad78a93a0b48a8bb，UTC 2026-12-13T08:38:19Z；回滚点 34ba0a30eb1e214649d53ad5fc2723c86284ae69。第114节架构49087121178、编译49087121222 job150995083268 BUILD SUCCEEDED、Vela数值49087121190 Chromium150995083267/WebKit150995083472均成功，锁定Vela上游42项测试及实际5300根分页6页、完整请求身份断言、四次连续pinch通过。未证明真实iOS取消时序；第114节四布局及详情最后核查仍运行中。
- InstrumentDetailView.DetailPager.Coordinator.finishTransition原先refresh全部旧host再keepNeighbors筛除远端host并创建新邻居。正常内部相邻切换会对即将淘汰的旧非活跃邻居额外赋值SwiftUI rootView并更新其WebView。改keepNeighbors(refreshRetained:true)先筛除不再相邻的缓存条目，再仅刷新保留host，最后创建缺失邻居。初次挂载默认false不变；中心不在现有pages时保留原refresh行为；保留当前±1缓存、原生动画、激活状态、访问性、数据订阅、所有手势及视觉。通常内部切换少一次无效root赋值，不宣称实际释放时间/内存/性能提升。实际blob 7bd7a5048ac064562662de788a6d3e852ad2c0db，manifest仅更新对应授权。既有32次切换及原生分页回归保留，当前候选待CI，未新增自研手势或改工作流。
- 第109节详情49081861793 job150982641772实际failure：底部4.33pt、概览边缘、第二次缩小、排序、最终边缘及财历失败。实际PINCH_INPUT_TRACE首个触摸开始active=2，两CANVAS，范围1485→420分钟；第二次scale=.5原始WebKit TouchEvent active=1，唯一触点(56,9)命中price pane的SPAN，PointerEvent同样1个，范围420分钟不变。证明该次未向Vela交付正常双指图表输入，不证明真机或模拟器根因；不修改Vela算法、原生导航或放宽断言。用户要求只原生手势，保留真机验收。B01/B02按需路径部分完成，B03/B04任务生命周期部分整改，长期SDK订阅公开取消等价接口尚无证据；第113节网关184项通过。未构建IPA、未部署、未真实交易。

## 116. 2026-12-13 辅助查询复用HTTP断开取消

- 用户同意收尾B04/B06/B07；唯一分支 rebuild/ipad-adaptive；源码 ccbe08280835cc49949ebe5e3164392a1ca29b97，UTC 2026-12-13T08:45:45Z；回滚点 955ddb96e4dd069d250f021e29ad6954cae1d994。第115节实际架构49088201484与客户端编译49088201452 success；四布局及详情尚未完成。
- market.py的龙虎榜及希腊值HTTP入口原来直接wait_for，断开连接不触发已实现的共享等待者取消。两入口复用现有until_disconnect，内部保留原40秒查询等待及503错误映射，断开沿用既有499；最后一个已断开等待者可触发RankingService/OptionGreeksService现有队列取消，不终止其他共享读者或已启动的SDK/子进程调用，不提前释放共享锁。保留SDK数据、身份检查、缓存参数、权限和业务接口格式，不新增上限、队列或私有协议。test_market.py新增两个参数化ASGI断开回归，持有共享锁验证实际服务排队后取消、pending/waiters/running清空及不执行loader；待CI，不称已量化性能收益。
- B06复核docs/ops/ranking-integration.md明确有限缓存设计、docs/ops/option-greeks-integration.md明确按需隔离计算；具体45/300/3600秒及32/128容量仍无证实依据，不因缺依据盲删缓存，暂保留现有语义。B04锁定SDK3.10.6仍无已证实等价单订阅释放公共接口，停止尝试私有协议；原生通知关闭不等于SDK取消订阅。B07仅清理已确认的重复衔接，不全局重构，历史深度兜底保留。第113节网关184项、第104节交易28项、第114节官方Vela42项及双浏览器5300根/连续缩放通过；第109节iPhone详情失败保留，第114/115节原生验收未结案。用户明确仅原生手势。未改客户端/界面/检查器/工作流，未构建IPA、部署或真实交易。

## 117. 2026-12-13 辅助缓存交割身份隔离及收口

- 用户继续已批准B04/B06/B07收尾；唯一分支 rebuild/ipad-adaptive；源码 d734db75e8eeb3c1db56c1459e39d211200abd64，UTC 2026-12-13T08:50:53Z；回滚点 9f26f268465e79ea5899a3a7c4985d7f41d3dd33。第116节实际网关49088889345 job151000633242 186 passed,1 warning，架构49088889387 success。第114节四布局49087121286已完成，iPad job150995083714 5项0失败，iPhone job150995083387 5项7条失败断言（独立UIKit/SwiftUI以及App物理边缘返回）；保留真实失败，不恢复自研手势。第115节架构/编译通过，其四布局及详情最新尚未结束。
- B06源码复核：RankingService/OptionGreeksService共享等待/缓存原只含canonical短代码、查询类型/日期或期权列表，未纳入目录交割月份；HTTP请求开始验证目录，返回时未复验。郑商所短代码存在重复交割身份可能，目录移除或更新时异步旧响应不应冒充当前合约。ranking.py/option_greeks.py在原有key末尾加入调用方目录delivery（SDK loader仍接收原三参数）；market.py两个HTTP入口传递已核实month，查询结束再复核当前目录，失效返回现有503 contract_delivery_changed；Greeks入口要求真实month，不增加业务限制。现有TTL/容量、共享锁、SDK参数、结果值、排序、断开取消不变。只是目录代际隔离，并非已独立确认SDK返回的所有历史排行/期权合约交割年份，真实权限与数据仍需验证。
- 新增6个回归用例（两服务相同短码不同交割月不合并/复用、两个HTTP入口在目录移除/换月时拒绝返回）；更新旧fixture适配delivery参数而不放宽断言。待CI。未改生产客户端、原生手势、SDK交易接口、检查器及工作流。
- 收尾决定：B01/B02保留原5000/10000回溯合同兜底，已证实按需扩展；B03相邻缓存淘汰与原生请求取消已精简，真实资源/时序待验；B04共享等待及HTTP取消已整改，锁定SDK3.10.6没有已证实等价公共单订阅释放，不使用私有协议，不盲目重连；B05期权卖方参考接口待官方等价及真实权限证据；B06现有45/300/3600 TTL、32/128容量保留原语义，具体数值依据仍不足，不随意换值；B07保留原生SSE/Combine/Vela必要转换和已授权OHLC显示，不凭行数删除运行/部署历史路径。主动优化应收口，待当前CI核验后冻结候选，原生交互、排序、底部布局、真实交易与设备性能仍未结案。未经另行授权不构建IPA、不部署、不真实交易。

## 118. 2026-12-13 底层收口离线验收

- 唯一分支 rebuild/ipad-adaptive；业务源码仍为 d734db75e8eeb3c1db56c1459e39d211200abd64，回滚点 9f26f268465e79ea5899a3a7c4985d7f41d3dd33。上轮源码及配套日志已经进入分支（验收提交 39791736b10ea4f9d0dce7fe2168b849f69cafa6），不需要再次合入。
- 直接复核 GitHub Actions 原始日志：网关 run 49089620925 / job 151002934163，192 passed, 1 warning in 64.56s；比第116节186项增加6项。架构 run 49089620881 / job 151002934039，ARCHITECTURE_BOUNDARY_OK 39791736b10ea4f9d0dce7fe2168b849f69cafa6; 2 commit(s); 79 grandfathered references remain。保留既有豁免说明，不将此结果解读为全库没有遗留中间层。
- 复核四布局 run 49087121286：iPad job 150995083714 通过；iPhone job 150995083387 执行5项、7条失败断言，其中独立 SwiftUI、独立 UIKit 和 App 物理边缘返回均失败；App 与 UIKit 的返回按钮探针成功。独立对照失败提示模拟器/手势注入因素可能存在，尚不能确认根因或宣称真机通过。不修改测试判定，不重新引入自研手势。
- B01–B07 按第117节保留必要兜底、官方 SDK、缓存语义及现有架构，冻结主动底层改造。真实行情、SDK权限/交易数据核验、原生交互、设备性能及排序/布局仍待验收。本轮仅补录已核验事实，不更改生产源码、客户端、CI或部署配置，不构建IPA，不部署，不真实交易。

## 119. 2026-12-13 历史页定位与分时查找微基准验证

- 用户继续授权整改，唯一分支 rebuild/ipad-adaptive；当前运行源码 d734db75e8eeb3c1db56c1459e39d211200abd64，开始/回滚点 6b8f97865c3faeea864531d12000d666ebf9d3fe。本轮无运行源码变更。实际读取 a2b3e0ed 与 f8be4b71 的 market.py 源码差异及现行实现。在隔离 Linux x86_64 Python 3.13.5 复现新旧历史页候选选择片段，排除共同 payload/JSON、真实SDK、数据库、HTTP与渲染。合成递增60秒OHLCV窗口，查询倒数第一根时间之前300根；7轮各2000次计时中位数：1200根 148.84→1.76 μs；5000根 518.62→1.75 μs；10000根 928.90→1.63 μs。每规模1000次随机有效/无效边界与1/10/100/300/1000页长对照，固定随机种子20261213，合计3000次结果一致。非生产Python3.11、非真实行情和端到端测试，不外推性能百分比。
- 分时查找使用合成非递减交易日映射，只计数映射调用（不冒充实际TqSdk函数耗时）：窗口1200/末日300根 301→11次；10000/300根 301→15次；10000/1000根 1001→14次；末日仅1根时1200与10000窗口分别2→11和2→14次，说明二分法对很短末日窗口并非必然更快，暂不增加分支策略。所有测试比较边界一致。实际SDK映射测试仍以既有CI为准。
- 重新读取原生详情 job150982641772：行情首页入口、图表输入分页、龙虎榜入口、画线/指标滚动、交易反馈通过；边缘返回、日历及其级联断言等仍失败。独立UIKit/SwiftUI对照也失败，不能确认期汇业务根因，不调整原生手势或测试断言。上一文档提交架构49090279082通过。保留当前候选，不构建IPA、不部署、不真实交易；真机和真实SDK性能仍待同条件测量。

## 120. 2026-12-13 K线网关可复现性能基准扩展

- 用户继续授权性能整改，唯一分支 rebuild/ipad-adaptive；开始/回滚点 035fd7658f800208a79f758885e53060fc847c50，基准工具提交 c66d7e1a991b9733a76c29c78de5d1bc30c82866，运行源码仍为 d734db75e8eeb3c1db56c1459e39d211200abd64。不修改生产业务源码、界面、手势、检查器、工作流、SDK或部署配置。
- benchmarks/kline_gateway.py 保留原十周期热态HTTP测试，增加300根实时窗口历史页、200/1200根SSE首帧及尾部更新的全量/增量对照；复用真实create_app(start_feed=False)与test_native_sse_wire_format有限ASGI重放方法，每次验证实际响应内容，分开记录首帧与更新耗时、帧字节数、P50/P95、进程CPU及峰值RSS。测试超时和样本数只用于离线工具，非生产参数；CPU包含fixture/校验，RSS是进程累计峰值，ASGI不含真实TCP/TLS/反代/SDK网络/设备渲染。新增 --lookup-only 标准库模式可独立重跑第119节算法对照。
- 本轮在Linux x86_64 Python3.13.5实际执行了7轮×2000次的独立复现：1200根107.35→2.21μs、5000根383.65→2.13μs、10000根911.86→2.27μs；3000次随机对照一致。正式提交工具改为5轮×1000次，实际 --lookup-only 输出1200根136.97→3.71μs、5000根417.51→2.19μs、10000根862.78→2.37μs，另3000次对照一致。不同测试负载下具体倍率波动，不把第119节单次数字当固定性能。最终提交脚本本地 py_compile 成功，Git blob 10620d9a9375ea526a506bd6c5abd78e5ee8cee0 与本地一致。
- 本环境FastAPI 0.128.2不含fastapi.sse，TqSdk未安装，网络DNS无法直接clone仓库；正式锁定FastAPI0.135.1/TqSdk3.10.6的网关测量模式本轮未执行。待在具备原项目依赖的隔离环境运行，不能报告HTTP/SSE实际时延、网络收益或真机资源改善。未构建IPA、不部署、不连接真实账户、不真实交易。无证据证明需改业务源码，不新增缓存或参数限制。

## 121. 2026-12-13 热态K线SSE启动等待精简

- 用户继续授权优化；唯一分支 rebuild/ipad-adaptive；开始/回滚点 d844a245dfe4a7a57f12638138f17a424f19c649；运行源码 4e4ef951d082710dd6269b9b8c6976c3e79a1b78，回归测试 6fe941c2e01a3449df6ec8911f3aed999b87289e。前轮文档与基准工具的架构 CI 49091168703、49091121105 实查通过；完整基准未运行。
- market.py stream_ready：对已经存在的有效SDK快照，沿用普通HTTP热态直接读取思路，跳过不必要的until_disconnect/require_live启动等待；冷态仍走原订阅、身份校验、SDK错误及断开取消，原生EventSourceResponse负责流连接阶段的取消。保留认证、周期校验、分时均价请求、首帧数据、增量及重连语义，不新增缓存、限制或手势。
- 实际隔离Linux Python3.13.5复现原until_disconnect函数和已就绪require_live空等待路径，使用模拟request.receive，每轮10000次、5轮中位数50.395→0.221微秒；热态省去两个显式asyncio任务，非真实ASGI/SDK/网络/设备测量，不能外推整体首帧速度。当前容器仍缺锁定fastapi.sse和TqSdk，未运行实际网关回归。
- test_market.py增加warm/cold两种实际ASGI有限流测试，验证热态不调用启动等待、冷态调用一次且收到完整正确首帧；不弱化既有断线和流协议回归。源码提交架构49091292379已成功，网关49091292413查询时运行中；测试提交查询时尚无workflow记录，不宣称新增测试已通过。未构建IPA、未部署、不真实交易。

## 122. 2026-12-13 Vela高频末根K线比较精简

- 用户继续授权性能整改；唯一分支 rebuild/ipad-adaptive；开始/回滚点 f7589746cae0b8f40dcbb873e1a0323c55794ef7；实际客户端源码 907241e823886d6c0eb1e84c618df4981b056b7f；批准文件登记 903b658014210e4d755565fca2c972c6188d53af。上一轮网关运行49091305359/job151008216657实际194 passed,1 warning in 62.19s，新增冷热SSE入口回归随完整套件通过；49091292413/job151008175146旧测试组192 passed,1 warning in 61.62s。两轮架构49091305381/49091292379均通过。
- VelaChartHost.swift VelaPayload.matches：live sourceRevision非nil时，原先先比较去掉bars的完整配置再比较末根K线；实际行情末根变化后flush仍会进入tailUpdate并比较配置。调换两个无副作用的布尔条件，末根不等直接短路；末根相同仍完整比较配置及sourceRevision，nil revision预览/回放分支不变。不改tailUpdate、完整帧/尾部数据、WebKit调用、Vela/PineTS、界面、原生手势或交易。仅减少符合条件的增量更新中一次配置比较，未测iOS实际性能。
- 本地Linux Swift编译并执行隔离等价性检查，使用相同before/after谓词、模拟MarketBar/Study及配置值，覆盖180个组合payload（正常、修改末根、空、删首/末行、版本存在/变化/nil、身份和配置变化）的全部32400组有序比较，结果一致（MATCH_EQUIVALENCE_OK）。不是实际SwiftUI/WebKit或完整生产类型测试。client-baseline只登记App/Views/VelaChartHost.swift实际blob 4990fe88e0a5c69285ee440d93419cefa9cfc4c3和本轮授权依据；未修改检查器、工作流、其他文件hash或verified_client_tree。当前客户端编译49091484709、四布局49091484675、架构49091484749已触发，查询时queued，未宣称通过。真实iPhone手势和端到端性能仍待验收；未构建IPA、未部署、不真实交易。

## 123. 2026-12-13 Vela指标配置比较去除重复序列化

- 用户继续授权性能整改；唯一分支 rebuild/ipad-adaptive；开始/回滚点 87f9434b28900568ac694555c2e6dc4ccaeb3da9；实际桥接源码 15e7e5e79a5a4e1c6fc7d22347fa39ebb0ec8f77，浏览器回归 126446dbfaa0f00d72c84a72b7abe1ea03b31005。核查App/Models/VelaStudy.swift实际类型为四个必需String、两个可选String。bridge.js仅一处studyListKey比较，原为JSON.stringify(list.map(studyKey))；改为同长度、同顺序、逐字段短路比较，可选字段统一null，保留个别handle的原studyKey、设置变化、指标初始化、绘图及Vela/PineTS执行逻辑。无新增缓存、调度或中间层，不改认可界面。
- 本地Node.js v22.16.0执行独立谓词验证，8个合成原生/自定义指标（含约60行模拟脚本）、166种配置列表，覆盖字段改变、顺序、空列表、缺失/null可选值，全部27556组有序组合一致。等值配置比较每轮20000次、5轮中位数80.2522001→0.1165977微秒，含旧序列化和新直接比较，Node/V8非iOS WebKit实测，不外推图表帧率或总体性能。新增浏览器回归直接调用生产bridge谓词并和旧序列化比较，保留原有真实handle和指标测试，不修改检查器/工作流。当前架构49091660352通过，126446db相关架构49091676225运行中，Vela数值49091676187及四布局49091676208排队；上一轮客户端架构49091484749通过，编译49091484709及四布局49091484675运行中。此前网关194项通过不代替当前图表验收。未构建IPA、未部署、不真实交易。WebView初始化及端到端性能仍缺实际测量，不盲改原生引擎。

## 124. 2026-12-13 集中性能验收与剩余工作收口

- 用户要求整批推进、统一汇报，不再逐项微优化逐条汇报。唯一分支 rebuild/ipad-adaptive；开始/回滚点 a59f9924360185f6f6c7c41b2b1ba852a4c20e8a；本轮诊断源码 edc66b1c7ab0a87869d457e879f4c2f444d88827，登记 1a4c0fe102429119aa86d7c9ad22a1f00ecd391c；集中验收清单 80f132e74ff500145145d43d9e5422282d4166fb。核查真实Vela/SwiftUI初始化、指标延后加载及行情更新源码：现有原生能力保留，未发现足以证明应改写初始化/引擎的证据，停止无实际依据的零散微优化。
- 复用现有 DevicePerformanceCapture opt-in 采样，在VelaChartHost.swift记录vela_webview_create、vela_initial_document_load、vela_first_nonempty_apply三段耗时。创建包含配置和初始化；初始文档从loadFileURL前至didFinish；首次非空提交从编码前至现有成功JS回调，沿用document epoch及source身份检查。非GPU呈现、非所有重载、非指标完全就绪；失败不记成功耗时。无新轮询、渲染策略、手势、网络或缓存；关闭采集时新增计时不采样时钟、不格式化详情。App进程资源统计不代表完整WebKit子进程占用。实际源码blob 8291bf3768c80e4b66ac726da2021f3079464c98，manifest只登记该文件与授权说明。尚未经真实iOS编译/设备验收，不称已通过。
- 更新 docs/REMAINING_WORK_2026-12-13.md 第124节，按行情、历史、图表、客户端资源、交易、辅助查询、原生交互和发布八类明确已完成、真实阻塞及结案条件，集中保留历史结果。最新已核实架构49091676225及49091719556成功；第121节网关194项/1 warning实际通过。编译49091484709、四布局49091484675运行中，浏览器49091676187及布局49091676208排队；最新诊断编译49091904223、四布局49091905627排队，架构49091904241运行中。当前环境实际复核仍无fastapi.sse与TqSdk，完整网关基准不可在此运行。禁止用异步排队当完成，禁止用历史候选通过替代最终候选验收。未构建IPA、未部署、不真实交易。当前工作以批量验收、真实性能测量及具体失败修复为主，不再主动堆微优化。

## 125. 2026-12-13 集中验收结果复核

- 唯一分支 rebuild/ipad-adaptive，开始基准 d50c55c0dabdd87ffdd4f66083b66abc86d515cf。本轮仅验收证据记录，不改运行源码、测试、工作流或检查器。直接读取49091484709/job151008789549原始日志，2026-12-13T09:18:44Z BUILD SUCCEEDED；该结果对应此前Vela末根比较候选，不覆盖后续桥接/诊断源码。日志仍有Swift 6迁移警告及异步API建议，不将编译成功解释为零警告。
- 四布局49091484675/job151008789689失败，实际Xcode 26.6于09:20:37Z报告 Unable to find a device matching the provided destination specifier，指定iPad模拟器ID 766C11E0-B3A0-4752-A89C-13EB6F38825C 未出现在scheme可用目的地，仅通用占位符；exit 70。未执行实际UI断言，归类CI环境阻塞而非App功能回归。该次iPhone仍运行中。已存在更新候选四布局，不重复排队旧候选、不改测试或工作流。
- 最新诊断源码登记1a4c0fe102429119aa86d7c9ad22a1f00ecd391c的架构49091904241/job151010100408已成功，编译49091904223、四布局49091905627排队；指标桥接双浏览器49091676187的Chromium运行中、WebKit排队，四布局49091676208运行中。第122节网关194项/1 warning已通过。实际本地Python3.13.5 FastAPI0.128.2、httpx0.28.1、uvicorn0.48.0，缺fastapi.sse及TqSdk，完整离线网关基准仍不可执行。未取得真机/真实行情/交易结果；不将排队视作完成，不用旧候选结果替代最终验收。未构建IPA、未部署、不真实交易。继续保持第124节集中验收范围。

## 126. 2026-12-13 双浏览器验收通过及完整网关基准接入现有测试

- 用户要求继续解决问题，按集中验收执行；唯一分支 rebuild/ipad-adaptive；回滚点 b0238eac6df6ed2b687739969d246ccb9f322fe2。直接读取49091676187的Chromium job151009384309及WebKit job151009384736实际日志，两套均通过：各42项Vela上游测试、52900组实际桥接指标配置等价对照、14种原生指标集成、5300根历史6页、连续4次缩放、画线/主副图/首帧/BRT/坐标轴等。非iOS真机证据，不覆盖后续原生诊断源码编译。最新诊断架构49091904241实际ARCHITECTURE_BOUNDARY_OK，79条既有豁免仍在。
- 本地再次核实fastapi.sse及TqSdk不存在，尝试下载锁定FastAPI0.135.1/TqSdk3.10.6未获得分发包，完整基准无法本地执行。为解决可复现验收的环境依赖问题，在现有server/rebuild/test_market.py增加test_offline_gateway_benchmark_contract，提交 be5f584073b0b9c14e420282029529c8bea8698d；复用既有网关pytest环境及独立benchmark脚本，20样本/场景、28组报告，核实输出范围、覆盖、数据、有效统计并将实测结果输出CI日志，不以耗时阈值作为断言。测试样本与90秒超时仅用于离线验收，不改变生产参数。不新增工作流、不修改原断言、不启动SDK账户或服务端。尚未取得新增测试结果，不宣称完整基准通过。
- 最新原生编译49091904223运行中、四布局49091905627排队，桥接候选四布局49091676208运行中；既往iPad环境失败及iPhone真实原生交互失败仍需分开判定。未修改运行源码、界面、交易或手势；未构建IPA、未部署、未真实交易。完整ASGI基准不含网络、真实SDK及设备渲染；后续仅按实际失败处理。

## 127. 2026-12-13 完整网关基准、最新客户端编译及原生交互复核

- 唯一分支 rebuild/ipad-adaptive；开始基准 262542ab2d4c9e0ea7f35555b35a59cd31852ded，本轮只核验并记录证据，不改运行源码、测试断言、工作流或架构检查器。实际读取49092883233/job151013186480原始日志：195 passed, 1 warning in 67.39s；第126节加入的完整离线网关基准通过，28组场景每组20样本、全部响应内容断言通过。
- 实测十周期200根热态HTTP P50 3.18–3.23ms、P95 3.26–3.72ms；300根实时历史页P50 4.52–4.57ms、P95 4.59–5.60ms。900秒SSE首帧200根约3.30–3.34ms、1200根约15.29–15.39ms（P50）。同一基准中200根尾部全量/增量P50 2.48245/0.13011ms、帧18056/143字节；1200根14.28855/0.14750ms、106946/143字节。峰值RSS269768KiB包含测试进程、依赖和夹具。仅合成OHLCV、锁定依赖的ASGI内测；不含TCP/TLS、真实SDK等待、生产代理、真机呈现，不是新旧版本同环境对照，也不是生产服务器资源占用。不能将增量相对全量的差异全部归因于最近整改。
- 49091904223/job151010100285实际日志BUILD SUCCEEDED（09:30:17Z），覆盖最新诊断源码登记1a4c0fe102429119aa86d7c9ad22a1f00ecd391c；同候选架构49091904241此前通过。49091484675/job151008789469真实iPhone回归5项、7条失败断言，独立SwiftUI可见/隐藏根导航及UIKit原生对照均边缘滑动失败，应用交易设置同样失败；原生返回按钮探针成功。该证据不能证明App特有根因，也不能证明模拟器必然有故障；不恢复自研手势或降低断言。该轮iPad为此前目的地缺失，未执行测试。更新候选49091676208与最新49091905627的iPhone/iPad仍运行中。
- 生产升级准备复核：server/rebuild/ops/deploy.sh 明确仅隔离staging，锁定rebuild/mature-stack且拒绝活跃unit/override，start-market固定18765隔离端口；不能当作当前授权分支的生产升级命令。production_preflight.py提供只读unit/入口/blob/health/代理配置清点；本轮只审阅源码，未在真实服务器执行，不能据此确认生产版本或权限。后续部署须以当前候选完整依赖及真实生产清点为依据，另行授权；不能直接复用旧清单、跨分支或重装。未构建IPA、未部署、不真实交易。

## 128. 2026-12-13 未结案原生交互专项整改

- 用户明确授权修复五项未结案问题，唯一分支 rebuild/ipad-adaptive；开始/回滚点 825c0fa0bce5a8a6a2bf12d2bb4e86269e6a5b6a。复核原始详情日志150982641772：testImmersiveFullBottomChart在菜单打开前后maxY 860/864.3333，排序预期三行移动但实际无变化。检查实际 VelaChartHost.swift，DEBUG viewportProbe Text 初始为空、随真实range更新，直接参与VStack高度分配。源码072e1c110e2588ea9fd9683707ce8caa8c76c747（blob 3f5b75200e5e33d886caca3014ae912640e1225a）将DEBUG探针单行固定12pt，仍满足既有底部16pt上限；正式版不编译该探针，发布界面不变。登记612fccf3685937d4f608b6a87b5f0647cd396fb8。测试76251cb317699a988961df7923487fff8a6dcbc6保留所有原断言，新增等待实际range及首次前后高度/底部位置一致断言，排除探针自身尺寸干扰。12pt为测试诊断区域尺寸，不是生产参数。尚未实际证明旧4.33pt偏差由探针引起或已修复，待原生回归。
- 自选排序实际Favorites.move连续原地remove/insert，对带didSet的ids产生中间缺行状态及两次写入；源码 e78b3bfca8a703f6f6b32391b23e639fe536a52e 改为局部数组移动后一次赋值（blob 22d73ecf4fd40daf98994e5b3366810e1e838716），保留原索引/顺序/持久化语义和SwiftUI List原生onMove。登记 cc43d94586be9d523ab815b7ab0b70df86409901。Linux Swift隔离复现原/新move和普通didSet计数：长度0–64，含非法索引/ID/原位移动，98020组结果一致，87360有效移动旧2次属性写入、新1次，无效0次。非iOS Combine实际订阅或真机拖动测试，不宣称原生排序故障根因已确定；现有精确顺序、反向移动、重启持久化测试不放宽。
- 其余边缘返回/财经日历/连续双指缩放保留原生实现；独立UIKit/SwiftUI边缘同样失败且按钮探针成功，旧第二次pinch仅收到一个触点，双浏览器连续四次缩放通过；证据不足以证明生产手势需要修改。未恢复自研手势、未修改Vela引擎、未放宽测试。当前49091905627及49091676208均运行中；新增详情49093421947 pending、四布局49093421963 queued；最终登记架构49093492745运行中、编译49093492792/四布局49093492743排队。既有195项网关及双浏览器通过不替代本次新客户端验收。未构建IPA、未部署、不真实交易。

## 129. 2026-12-13 Futures 3.0 五项原生交互专项接管

- 用户授权 Codex 只在 rebuild/ipad-adaptive 修复与验收 A01–A05。接管与源码回滚点 afe5297308e497d256cf7b5ad4125b8524b2436d，候选 7b76e4ba2564712f4cba131dcd268d7de2e78912。实际修改 App/Views/VelaChartHost.swift（仅 DEBUG）、Tests/DetailPagerUITests 下 AdaptiveLayoutUITests.swift、DetailPagerUITests.swift、FinancialCalendarUITests.swift 及 docs/client-baseline.json。未调整 Release 交互、架构门禁或工作流，未构建 IPA、部署或交易。
- 原始日志 150982641772 中第二次缩小只收到 (56,9) 的 SPAN 单触点，排序未移动，首个日历返回失败后下一轮仍尝试点首页。A02 给 XCTest 标记不接管触摸的中央区域，仍由真实 WKWebView 接收四次捏合，增加触点及变化检查。A03 从 List 行内边距发起长按，保留实际顺序、重启、反向及点击断言。A04 继承第128节固定探针和首帧断言。A05 每个标签独立记录，返回失败保留断言并重启夹具隔离下一次。A01 统一使用窗内1pt起点、慢速到65%再松手，未注入返回命令。
- [架构](https://github.com/huangenxu-prog/Futures/actions/runs/49093999355) 自测与边界通过，既有79处未增加。[编译](https://github.com/huangenxu-prog/Futures/actions/runs/49093999298) 56文件基线及 BUILD SUCCEEDED。本地 check-trade-client-v1、check-vela-only、架构自测、边界与基线均通过。历史 49093356753 和 49093466699 分别因 VelaChartHost 和 Favorites 登记晚于源码而停止，并未执行 UI。
- [四布局](https://github.com/huangenxu-prog/Futures/actions/runs/49093999317) iPad 151016679263 首轮5/5，iPhone 151016678907 首轮4/5（独立 SwiftUI、UIKit 均过，交易设置边缘失败，按钮探针成功），同 SHA 151027816992 重跑5/5，涵盖左右横屏、恢复竖屏、交易与设置逐层返回。历史 151015081302 同套旧输入有7条失败断言。单次复测成功不能排除间歇性问题，未证明归因于生产代码或模拟器。
- [详情首轮](https://github.com/huangenxu-prog/Futures/actions/runs/49093999286) 151017685270 完成9/16。A02 四次触点与方向均通过（1485→330→660→135分钟后再次扩大），用例最终滑返失败。三个详情最终返回和日历三标签均失败，子页返回可行。A04 首次有效范围等待超时，A03 行命中查询报 activation point invalid，另一次菜单选择后重开查询失败。继续隔离隐藏目标页和 UI 测试时序。

## 130. 2026-12-13 原生导航可见性对照、日历系统栏与详情布局冻结

- Codex 仅在 rebuild/ipad-adaptive 继续五项验收。上轮候选 7b76e4ba2564712f4cba131dcd268d7de2e78912。本轮测试 530391f445b6d0ee6f775bdeea1538843a369b27 增加 App/DetailPagerFixture.swift 隐藏目标页对照、行快照及底部观测；架构 49100943712、编译 49100943715 通过。四布局 [49100943749](https://github.com/huangenxu-prog/Futures/actions/runs/49100943749) iPhone 151038678976、iPad 151038679227 均为5/6。相同起点、速度、距离，隐藏根页而显示目标栏正常，仅隐藏目标栏时 HIDDEN_DESTINATION returned=false parent=false。实际交易及设置、原生 SwiftUI 两种根栏、UIKit、横竖屏检查均通过。单独 Form 即可复现，无图表或交易依赖。仅证明该模拟器配置有此差异。
- 用户先允许两页系统导航，9eda24390100e1cd73b192e240e429c58f0c5ba7 增加系统栏，随后明确冻结详情顶部控件、布局和 K 线面积。新增详情系统栏会占用纵向空间，故该中间版本撤回，禁止作为候选。e6cfb9a0d47cef0b41ccbc324d17eae5ff252a81 恢复 App/Views/InstrumentDetailView.swift 和对应登记，blob 7bd7a5048ac064562662de788a6d3e852ad2c0db 与 afe5297 完全一致。恢复隐藏目标对照及原断言并增加无可点击系统栏和几何记录。日历保留用户授权的原生系统标题、返回和右侧筛选刷新。正式版累计变化仅 App/Views/FinancialCalendarView.swift；其余为 DEBUG、测试与登记。未改工作流、检查器、服务器、图表引擎或交易。无 IPA、部署及真实交易。
- 详情决策：维持点击合约名返回，A01 不放行。可另行隔离验证系统栏复用原页头高度，须四布局、原控件命中、图表边界逐项相同及真机滑返成功才考虑接入。未获进一步授权不得叠加栏、接管手势或改布局。整体回滚至 afe5297308e497d256cf7b5ad4125b8524b2436d 的对应文件；仅撤日历可从 530391f 恢复日历、配套测试与该文件基线，勿直接回退到 9eda243。

## 131. 2026-12-13 用户授权真机验收 IPA 构建

- 用户明确指令「那就构建吧！服务器需要怎么更新」。唯一分支 rebuild/ipad-adaptive；开始基准 6935e97c6b90408e5b3d7ff7b36d81d2a7dff62f，对应编译/架构已通过源码 e6cfb9a0d47cef0b41ccbc324d17eae5ff252a81（两者仅总日志及当前基准文档变化）。最新iPad布局49103555366/job151046915959实际5项原测试通过、新增隐藏目标导航栏对照2条断言失败；iPhone及详情未全部完成。按用户要求构建真机验收版而非正式验收通过版。
- 原有构建流程只允许历史固定预览或通过全部验收的正式构建。本轮单独增加精确授权预览入口，工作流提交37d34920f3198851a5979c6bbcdccbd46685af85，构建请求1415329cf74890c94b58e46eee94d3e3203de518，CI 49105396492 已排队，架构49105396482已排队。原正式验收门槛、自测、签名方式、版本号规则、应用标识、网关地址保持不变。预览精确核对两层提交差异、源码及状态，产物记录device-preview-not-final-acceptance。尚无IPA产物、实际版本号或校验值，不宣称构建成功。无App/服务端/测试源码改动。回滚点6935e97（不得误将文档提交当作产物源码）。
- 生产升级需先只读清点实际行情/交易进程、运行路径、源码blob及SDK依赖，确认新旧客户端/网关契约；旧deploy.sh仅隔离staging不得生产使用。本轮未连接生产主机、未部署、未真实交易；用户问升级方式而非直接授权覆盖服务器。保持历史SQLite、配置及账户凭据；明确现网差异后备份、离线验证、分阶段切换、健康检查和可逆回滚。

## 132. 2026-12-13 真机回归：恢复详情页和盈亏日历侧滑

- 用户实机3.570.1明确指出详情页、盈亏日历必须保留右滑返回，同时报告账户连接慢。撤销A01可暂缓的交付判断。唯一分支rebuild/ipad-adaptive，回滚点40a2afd957cabf7887f99ea7043c11e8dbf1cb51。两页面均隐藏目标导航栏，独立原生对照已复现。最小接入官方UIKit UIScreenEdgePanGestureRecognizer及SwiftUI UIGestureRecognizerRepresentable，单指左边缘，识别结束调用已有dismiss，不修改导航代理、Vela、布局、点击返回或业务规则。不是系统交互式转场进度复刻。原生声明三行限定例外检查器de370605791d097743214505e644eefb3e3d4654；详情3a1020e81b0a8939900b7d5356f6644c99b87abe；盈亏日历7cef904f116a22650d875e4a7b4bf59124a75f31；基线登记9c4b8e70f1bdf361dab12df305a2677531d7d67d；盈亏日历实际UI回归c91ea2d366d2ca73598a98385ba0452d6834cc62，保留原有详情、近边缘及缩放断言；最新CI49108762687/49108762660/49108762679尚未完成。未构建新IPA，未验证真机，不宣称已恢复运行效果。
- 3.570.1真机预览49105396492/job151052743170归档及打包成功，artifact16672413709，实际打包提交1415329cf74890c94b58e46eee94d3e3203de518，最低iOS18.0、设备族1/2；用户手动升级两生产网关至e6cfb9a0d47cef0b41ccbc324d17eae5ff252a81，行情原zz-market-release.conf备份1797163922，交易新增zzz-futures3-trade.conf；用户回传MARKET_DEPLOY_OK/TRADE_DEPLOY_OK，两个服务active、NRestarts=0，实际内存1179402240/34725888字节，非全天比较。服务器启动路径覆盖问题已纠正。行情冷启动就绪3/39非最终预热，开盘验收尚未完成。
- 登录慢：当前客户端HTTP请求80s/资源85s，服务端login等待SDK Session.ready，已有login_phase/elapsed_ms和session_exception审计。上述等待机制在旧源码亦存在；尚无用户实机本次实际阶段耗时，不能确认升级导致。先读现网live-trade-audit.jsonl中阶段日志；不改超时、不伪造成功、不重放登录、不再部署，待证据定位。截图盈亏日历606.70暂记交易日非已结算，未改计算。

## 133. 2026-12-13 用户授权两页右滑返回真机预览构建

- 用户明确要求不处理登录耗时，并授权构建。三次实网日志总耗时16.398/17.556/16.313秒，SDK初始化及配置区间15.897/15.967/15.811秒；首次发生在生产升级前，第二次多约1秒为冷导入。未证实升级导致退化，不修改登录或服务器。
- 源码基准5133ee7bf93e880f7066de186be3e6761d1b1412，架构49108847038通过，编译49108737299及UI回归尚未完成。发布工作流b2e5019664725306f9153823791a3df2a9422ee2仅增加本次精确授权预览入口，原正式验收门槛不变。构建请求7a050676f79731de6124dface1b80851ab8afd18，iOS Device IPA 49109095083已排队。未取得实际产物、版本号或真机验证，不宣称构建成功。无新增业务代码或生产部署，旧3.570.1可保留回滚。

## 134. 2026-12-13 两页右滑返回编译修复及授权重构建

- 上次 IPA 49109095083 job151064472529 实际 archive 失败，两处 highPriorityGesture 要求 Gesture 协议，UIGestureRecognizerRepresentable 不符合。用户明确要求重新构建。依据 Apple 官方 UIGestureRecognizerRepresentable 文档（https://developer.apple.com/documentation/swiftui/uigesturerecognizerrepresentable），仅将两页的挂载改为 .gesture()，保留原生 UIScreenEdgePanGestureRecognizer、启用条件及 dismiss 回调，不增加仲裁、改变布局或服务器。
- 回滚点 c044afe2bf0785a8a6b51352f9ec059eaedc5baf；两处运行源码 cad1eb130fc174a7add22ca89d1e194a519f7204、cb26e98431cdeb13b3c2f723de4c3f1a68bde03d；基准清单 c6a58ae832482d1a24bc11cbe3b72df59424de81，架构49111541627通过；编译49111541596、四布局49111541622尚未完成。授权一次性预览入口0ba5f14e2223bf4a2e7c39c4f3a6e767c2c895d0，构建请求e4d8f1992ea933e004bca390a1de79ab0b29f97a，IPA 49111581829已排队。原正式验收门槛未变，未生成产物、未验证手势，未部署；三引擎讨论未实施。

## 135. 2026-12-13 Vela + CandleKit 双引擎授权及官方能力验证

- 用户明确授权两套引擎（不集成 TradingChart），默认 Vela、设置可选并记忆；已有 Pine 源码/参数/位置/启用状态不丢失，内置指标与手势画线由所选官方引擎负责。基于最新3.0最短 TqSdk 行情链路，不移植旧窗口/缓存/TradingChart时间轴/手势仲裁。不改服务器、交易及未授权界面。
- 原 test 与3.0分歧6个独立历史提交（旧交易实现）；不覆盖、不强推，不新增第25个分支。现有 rebuild/native-chart-dual 从 bc61f7e283707ce8241fc11a6289304fcdd74cd4 无损快进至3.0基准72698ce5e49a4874f7d1ba640730b863668372cf（比较ahead667/behind0）。仅此分支试验，main/test/rebuild/ipad-adaptive不改。正式3.572.1 IPA 49111581829 成功，产物16675710458，真机右滑未确认。
- 官方 CandleKit 固定834f5618578757da9095c6ed11bb91e20476cb4e，Core Candle/Viewport/Indicator/IndicatorOutput公开接口：保留真实时间戳并按序号绘制；原生线/柱/点/水平线/隐藏plot/普通填充；复杂动态颜色、渐变、label、plotcandle、attached autoscale需验证或最小扩展。无官方PineTS插件，不将普通plot适配冒充BRT完成。
- 已创建 Experiments/CandleKitIntegration 独立SwiftPM试验：直接转换当前 MarketBar，复用现有PineFormulaRuntime/PineChartSnapshot/PinePlotFrame/FormulaDefinition，不重新计算指标；CandleKitPinePlotAdapter 通过公开 Indicator 输出静态序列，明确列出不支持的绘制，不接入正式App或显示错误的BRT。测试直接时间戳/休市等间距、原生MACD/ROC、数据窗口不入价轴、真实PineTS LINE1及已有BRT测试公式输出。固定官方依赖与既有PineTS校验脚本，CI提交8fcfc1e199d4ba6a450e14557831300be60e5552；测试结果待核验。无真实行情或用户手机全部保存公式样本，未宣称完整兼容、原生绘制或性能通过。
- 现阶段仅独立实验源文件与工作流，无App、项目包依赖、生产架构门禁、Vela、设置入口、服务器修改；不触发IPA。后续门槛：真实Pine输出分类及BRT最小绘制扩展、原生实时尾根与历史追加、当前DirectChartFeed、用户配置与选择切换、完整iPhone/iPad验证。原正式版架构及构建规则保持不变。

## 136. 2026-12-13 CandleKit 原生窗口衔接与复杂 Pine 输出适配

- 上轮真实 CI 49113017924 job151076911345 成功，3项测试0失败（3.708s）。真实 PineTS LINE1/BRT 执行与直接 CandleKitCore 输出验证通过，非实际绘制验收。BRT 明确缺口：__labels__、__tables__、candle、dynamic plot color、fill、shape。
- 官方 CandleKit 834f5618 SeriesChange.swift：SDK 固定长度滚动窗口直接赋值且旧首根不再存在时，返回 replaced，Viewport.apply 会回到 latest；这是源码证实的机制，不是对旧版实际跳K成因的确认。新 SDKChartSeries 仅维护选中图表的一份展示数组：完整权威快照精确重叠时保留范围之前的已显示前缀，覆盖重叠区含修正值；无重叠直接替换，显式同时间戳尾根更新，已验证历史页按排他边界前插。原生 SeriesChange 和 Viewport.apply 接管坐标与视口；无自研时间映射、缓存权威、计算或额外固定窗口限制。真实宿主尚未接入，源身份及异步取消须由当前宿主提供，独立数组资源增长需设备验证。提交 be77bddd、165dcd16。
- 官方 IndicatorCache 按 descriptor.id 与 candle array 缓存：自定义公式 UUID + 完成帧 revision 作为原生描述符身份，避免同时启用两个公式或同一行情收到新异步输出时误用缓存；不改变用户公式 UUID 或持久化。新增真实官方缓存测试，提交292db7e1、72d86d3b。
- 新增 PineComplexDrawing 只解析当前 PinePlotFrame 已有真实字段：动态 plot、渐变锚点与颜色、plotcandle OHLC、label 的 bar_index/真实时间、绝对价 shape、table 原始对象。复用 SDK 时间戳，不另算 BRT 或生成价格。提交 a1914113；真实1200根BRT回归 f421dd6f，核对原始 OHLC、渐变锚点、标签与时间。此为数据边界，不是 Canvas 绘制完成，非绝对标记/其他对象/attached autoscale/表格渲染仍需实现和验证。
- CI 49113529588 / 49113657382 最近核验 in_progress；新增测试尚无通过结论。正式App、Vela、服务器、交易、设置、架构门禁不变，无 IPA 构建。仅 rebuild/native-chart-dual。当前回滚点45234025cd1487ac3cb1956c083776d9f34a2ba3。正式3.0分支不动。

## 137. 2026-12-13 CandleKit 原版淘汰式验收与停止集成

- 用户明确调整研发边界：只使用官方原版 CandleKit；允许必要格式转换，不允许为其底层缺口编写补偿、打补丁、fork 或长期维护绘制功能。Vela 已可用，用户反馈缩小异常，原因尚未独立复现或定位；该问题不构成必须采用第二引擎的理由。
- 已核验上一轮 CI 49113529588 和 49113657382 均成功、各6项测试0失败。后者真实BRT测试输出：1200个着色K线样本、1183个渐变样本、13个标签、62个形状、1组动态绘图、1张表。上述结果证明Pine计算和输出数据可解析，不证明官方 CandleKit 能渲染，也不证明真机实时或手势通过。
- 再次核验官方主分支仍为834f5618578757da9095c6ed11bb91e20476cb4e。IndicatorOutput.swift 原生模型只有固定颜色角色的线/点/柱/隐藏序列、普通填充及参考线；CandlestickChart.swift 公共接口无完整 Pine 绘图能力，不能表达 BRT 所需完整渐变及动态着色等组合。不能把静态线、普通填充或事件标记冒充完整BRT。SeriesChange.swift 原生在固定长度SDK窗口移除旧首根时判定 replaced，Viewport.apply 回到最新位置；上一轮通过的视口保持测试依赖期汇新增衔接，而非原版能力。该限制不等于已证明过去真机跳K的历史根因。
- 按新授权撤销尚未用于App的两项补偿试验：删除 SDKChartSeries.swift（892affe2）、PineComplexDrawing.swift（93cd2ef8）；保留历史提交和实际CI证据，不回写或删除历史。测试调整为原版滚动窗口重置和原生追加前插诊断（32cf5d9f），保留真实Pine/BRT能力缺口测试（e21cd444）。诊断测试成功表示复现已知限制，不表示候选引擎验收成功。
- 结论：当前锁定版本 CandleKit 不满足双引擎准入条件，停止集成；正式App仍为Vela单引擎，不新增设置切换，不改任何生产架构门禁、App、交易或服务器，不构建IPA。实验分支保留为证据，不合并。若上游未来正式实现所需接口再评估，不自行维护底层。Vela缩小问题另行以官方原版与现有接入对照复现，未经具体证据不修改。
- 当前诊断源码93cd2ef8107d2a66e224e212488afb34446ced3b，原始3.0基准72698ce5e49a4874f7d1ba640730b863668372cf；仅 rebuild/native-chart-dual 分支。最新原版诊断 CI 已触发，待核验。

## 138. 2026-12-13 纠正候选结论：恢复正常接口集成及原生 iOS 验证

- 用户纠正上一轮过早淘汰决定：实时数据属于成熟金融图表的基本能力；期汇须解决自身必要接入问题，不因不同数据契约拒绝候选。仅官方原版，不维护 CandleKit 本体、不复制旧宿主、不增加服务器或交易改动。第137节停止集成结论被本轮用户决定取代，历史证据保留。
- 官方固定834f5618578757da9095c6ed11bb91e20476cb4e README Live data 明确由调用方更新有序唯一时间戳数组、追加新K线、前插历史；CandleKit 自身计算 SeriesChange 和 Viewport。直接把SDK固定窗口整批替换不是其官方推荐的append契约。49114181863 job151080571717 6项0失败，只证明直接整批替换会重置，不能视为实时能力不合格。
- 新增 SDKNativeFeed（e1cd7081ebfcc5494d08a71e90daaee2df99f501）：复用现有 App/Models/DirectChartFeed.swift 原始Combine发布契约（CI直接复制当前源文件而非另写发布总线），独立一份官方图表所需显示数组，真实时间/OHLCV，权威完整快照覆盖重叠范围，同时间戳末根替换，官方历史前插，源key/订阅owner生命周期；无自研坐标/手势/指标算法/第二行情缓存，不增加数值限制。源换入时重置；异步历史源身份与排他边界验证。实际服务器链路未改；历史规模与长时间资源占用待验证。测试781b665e7939254b0dc1cd902dc06539e124520c覆盖真实发布类的尾根、滚动、修正、历史、源切换、旧订阅释放。
- 新增隔离的原生iOS模拟器应用 CandleKitPilot（d183410b、5c6d812e、e80f7d96），官方 CandlestickChart、CandleChartState、EMA/MACD、红涨绿跌空心、原生drawings与drawingTool、onReachOldestCandle。UI测试读取官方visibleDateRange/visibleCandleCount，验证历史定位、末根、滚动、新根和前插保持位置，调用官方setVisibleCandleCount验证缩小。确定性合成测试行情，非真实天勤交易时段，也非真实捏合手势验收。未接入正式App界面或设置，未实现复杂BRT绘图，不修改官方CandleKit或生产架构门禁，不构建IPA。
- 完整试验CI源码831329cb45093227b26ed2bd98c370932b8d79bd，Actions 49114934891 in_progress；最新测试尚未核验。中间提交可能因尚未更新CI复制列表失败，最终以完整提交为准。仅rebuild/native-chart-dual；回滚点15610a83619e76713adf23cc536965b9559298e1。main/test/rebuild/ipad-adaptive不变，不合并、不部署。

## 139. 2026-12-13 双引擎共用指标配置与官方原生构造

- 用户明确：SDK、Vela、CandleKit、PineTS由各上游负责专业能力，期汇负责翻译、接口及生命周期；只有确认上游缺陷、长期未解决并严重影响实际使用时才评估最小临时补丁，写明版本、原因、撤销条件。没有为本轮批准修改上游或绕过现有架构门禁。
- 原生iOS试验49114934891 job151082943890：现有生产门禁、PineTS准备及DirectChartFeed/Core测试步骤通过；iOS模拟器编译与UI测试步骤仍in_progress。尚无真机或完整原生UI通过结论。
- 新增 NativeStudySelection（25d76022）：直接读取现有 ChartDisplaySettings、MovingAverageConfiguration、IndicatorAppearance、ThemeAppearancePreferences 及现有主题颜色助手，使用官方 MovingAverageIndicator、MACDIndicator、BollingerBandsIndicator、RSIIndicator、ATRIndicator、ParabolicSARIndicator、ROCIndicator、ADXIndicator，按原有启用及工具栏配置筛选；不通过Vela运行时、不重写指标数学、不新增独立公式库、不改变用户公式UUID/源码/参数/启用状态。iOS试验页将原硬编码EMA/MACD替换为共用配置映射（8da97d48）；官方原生成交量与 VolumeProfileStyle（f0fb0578、4d8990da）映射VPVR桶数/宽度比例/价值区/POC。60%最大宽度是锁定上游自身约束，参见 Sources/CandleKit/VolumeProfileLayer.swift，不修改用户原有参数。
- 明确差异：原生MA仅SMA/EMA/WMA；HMA/DEMA/TEMA/RMA无等价官方构造，ADX只支持单周期且无独立阈值/DI配色，MACD柱颜色依赖图表涨跌色，Pivot日历日与中国期货夜盘交易日需核实，VPVR无独立多空颜色；不将近似值当作完整兼容。原始自定义公式保留，但BRT复杂输出及真实绘制尚未接入正式图表。禁止因试验不支持而删除现有偏好。
- 新增 NativeStudySelectionTests（02e72d1f、625cac49）：真实现有设置模型无损读取、参数对应、EMA20/50、MACD8/21/5、ROC9、VPVR32/45%/65%/关闭POC、LINE1/BRT UUID与原源码参数不变、不同ADX周期和HMA明确缺口。CI复制当前App模型原文件（25e010bb）而非另建偏好模型；完整试验源码625cac4919ea44cc8bd22b8dfc77c18f2e306c07，CI49115979917 queued，待结果。中间提交可能缺少复制依赖，不作为验收对象。
- 仅rebuild/native-chart-dual，回滚点7b5be9f0bebf6be5439bcf41344bd3e1355c7bc7。不改生产App、默认Vela、服务器、交易及原架构门禁；无IPA构建。正式设置切换、用户自定义Pine实际绘制、完整iOS/真机行情验收待完成。

## 140. 2026-12-13 统一交付基准：Vela实证修复与CandleKit原生回归

- 用户明确要求最终同一IPA集成CandleKit并修复Vela；Vela仍默认，保留当前3.0界面、配置、交易、行情服务。统一交付分支rebuild/native-chart-dual，不重写或合并历史分支，不改main/test。
- Vela专项锁定原版3f2e31d42d96a87a064eacecf33cca4c881669ad / 0.11.2。rebuild/ipad-adaptive上源码fd44ca914a557eeaa684283ad43e959525854509，CI49116792283 job151088783216已成功：原版正常对照通过；400根历史前插后原生双指锚点预期400px、实测2000px，偏差1600px，准确复现；仅同步原生active pinch锚点后7个测试文件72项全部通过，原生构建成功。专项架构49116792266通过。该确定性复现符合用户偶发反馈，但不能证明所有真机跳转均已解决。
- 将已验收补丁精确Git blob ea350f88517fb6a140e7fea453b11bc3c4a7ce5c纳入scripts/patch-vela-touch-series-anchor.py及prepare-vela.sh生产构建，保留原回归测试和修改声明，提交806482ad3b8d8596995eb2dd607d55c84b84a1d1。根据用户对该缺陷的明确授权，架构检查器仅批准这一个精确路径及内容摘要；篡改、其它新增/变更补丁和原退役手势/历史补丁仍拒绝。未恢复手势仲裁或修改历史策略。上游修复该缺陷时删除脚本、构建调用和对应精确例外。原现网版本未修改。
- CandleKit前轮49114934891 Core7项、49115979917 Core8项均0失败，实际DirectChartFeed与共用指标偏好测试通过，原生iOS应用已成功编译及运行UI用例，但两次均在第20行末根价格文本断言失败。SwiftUI本地化插值可能显示3,227而非3227（未取得旧实际label，仍是待验证假设）；改用Text(verbatim:)并将断言强化为完整count=200 last=3227及实际label诊断，保持所有原视口断言不变。提交65bf83ac11a1033343dd67617a5cbcb71bbc2141同时将原Vela双浏览器回归及全架构门禁适用范围扩展至用户授权的统一分支，不删除任何测试。
- 当前完整源码65bf83ac11a1033343dd67617a5cbcb71bbc2141。架构49118309358已成功；生产Vela数值回归49118309355、CandleKit原生重测49118309373运行中。未核验完成，不宣称已交付。剩余：CandleKit正式App宿主与设置切换、Pine复杂BRT输出、绘图交互和真机验收。未构建最终IPA、不部署服务器；回滚点e64afa9cfb37a48140d5270275ec21f0476a0348。

## 141. 2026-12-13 双图表引擎最终接管

- 接管方 Codex。用户授权在唯一分支 `rebuild/native-chart-dual` 内修复、验证、提交并构建最终 IPA。接管源及回滚点 `4c7a669d3b09aa84fa58e95a48863082dadd6951`。当前轮未操作生产服务器、天勤 SDK、行情接入和交易。
- 正式接入源码 `1ae773ebc514327713a774bb17da8e137b8b2414`。分支架构检查 49130389781 通过。原有 CandleKit 的数据接入、内置指标、坐标、手势和官方画线能力保留，原版缺少的 Pine 可视化表达通过此前批准的三文件绘制钩子和 App 视觉适配接入。固定官方版本及原补丁摘要。Release 设置可切换，Vela 默认。两引擎读写同一指标配置，画线文档使用各自格式。
- BRT 渲染读取 Pine 输出中的线、颜色、渐变、标签、蜡烛、TP 和表格。分支扩展对普通填充、MACD 字符标记与趋势止损样式的验证。实际输出显示隐藏锚点在未选中的 BRT 模式可为空，视觉层据此拦截不该绘制的渐变。原 PineTS 版本与计算算法保持。
- Vela 使用与 WebKit 同时识别的 UIKit 单指分页观察，明确竖向才分页。CandleKit 使用同一方向判定并保持原生交互。增加实际 App 的 BRT 截图和 CandleKit 捏合、竖翻、斜拖、实体边缘返回验收。
- 基准 49129564656 架构通过，49129564653 核心/Pine 输出步骤通过。第一份集成的 49130389775、49130389808 和 49130389785 进入 Actions 队列。Linux 本地架构、源码基线、双图表检查和原版视觉钩子摘要验证通过，无法代替 macOS iOS 编译与验收。
- 正式 IPA 尚未构建。真机签名安装、真实手势及开盘同合约同周期行情/信号对照仍需核验。

## 142. 2026-12-14 修正双图表源码及提交正式构建请求

- 接管方 Codex。范围和授权延续第 141 节。送验源码 `ba8c756fbe133ac91a1dbcfecf1c23a637eb7a8c`。首轮源码模拟器编译 49130389789 因 SwiftUI 表达式类型检查超时失败，核心 49130389775 和 49130582763 因断线型曲线跨过缺失 K 线失败。拆开 SwiftUI 类型检查，将 UIKit 识别器挂接到 SwiftUI 支持的入口，并区分 Pine 连线与断线的语义。
- 送验源码的 架构 49131148302、App 模拟器编译 49131148282 成功。官方 CandleKit 试验 49131148311 的 14 项核心测试 0 失败，原生图表模拟器步骤通过。实际 App 详情及 BRT 截图 49131148336 运行中，经典版交互 49131148306 排队。早期两次经典回归排队被更新源码替代。
- 本地校验锁定 PineTS 0.14.0，LINE1 与 ROC 逐点对照独立数值，MACD、趋势止损、填充、BRT 和 Pine 末根更新样本都通过。尚待实际 App 视觉和真实交互证据。
- 用户授权正式 IPA。开始请求 49132726610，对应请求提交 `7b05d82f9898360e4e8fc2c66e681cbf6041a82b`，与送验源码之间只有 Release 工作流和打包请求文件。Linux 验收门禁只接受同一源码的架构、CandleKit 核心及原生图表、实际 App 详情、经典图表回归全部通过，然后调用现有 macOS 无签名设备归档。此记录时尚无 IPA、版本号和 SHA-256。回滚点仍为 `4c7a669d3b09aa84fa58e95a48863082dadd6951`。未部署生产。

## 143. 2026-12-14 用户强制业务边界门禁

- 用户明确“你给我写到仓库的门禁里！”；禁止未经授权擅改业务、重复实现成熟组件、恢复前两次删除的机制。基准及回滚点 5c6e1dd8ba64e6214177f991b5bc026c4917268d，仅 rebuild/native-chart-dual。新增逐提交的运行代码范围核验；没有精确本次授权记录和变更摘要则拒绝。原架构门禁保持，不改变任何 App/服务端运行代码。
- Vela 实时直送源码 41701691161439fbf8324616c56ca6a93f3499de，架构 49303157931 成功；用户授权设备预览构建 49303443625（请求提交 5c6e1dd8ba64e6214177f991b5bc026c4917268d），此记录时未验收 IPA。新门禁提交只改规则、CI 与研发记录，不重新触发该 IPA、不部署。新增门禁的 CI 结果待核验；其他分支未迁移、未设置 GitHub 分支保护。

## 144. 2026-12-14 交易 SDK 直通清理

- 用户明确要求“删除删除！”；基准/回滚点 2c40515c44f2a07b34191c01c5562ed51a63803f，第一阶段源码 54264a0b61bcc8b8ceb20d908f1e00b8224f3951。删除客户端快照/全局 busy/mutating/撤单状态拦截、网关快照二次准入检查；第二阶段删除期权私有查询。保留鉴权、SDK owner thread、明确确认参数、公开 TqScenario、交易回报及已授权改价事务语义；期权卖保证金无公开来源时不可用。不增加新业务功能、不部署、不自行构建 IPA。授权记录与实际文件摘要同步。回归验证快照不可用时已确认委托/撤单仍交给 SDK，以及期权不发私有查询；CI 尚未确认通过。

## 2026-12-14 行情传递业务规则清理（服务端第一批）

- 用户明确授权删除行情传递自研业务逻辑。基准/回滚点 688b495a367b2cf799f1dbdd34ba91e19972c728，仅 rebuild/native-chart-dual。删除时间回退时丢弃 SDK 窗口、历史末根时间状态及配置周期额外白名单；新增回退快照 SSE 回归。保留真实合约身份、数字编码、SSE 初始/增量帧及现有历史归档。没有修改交易、部署或生成 IPA。测试待 CI。后续仍需清理客户端及其余传输适配。

## 2026-12-14 行情传递业务规则清理（客户端）

- 服务端源码 e13a460adadf108fd3199e0a392ffb79f5c5923c，架构 49308705204 已通过；客户端源码 8de9e9d038f506b4fed9b481fe1dd8c618939406 移除详情时间回退限制、收盘价兜底、跨来源报价选择；此提交清理已无调用的选择函数及实时SSE重复OHLC校验。保留正确消息身份及必要协议结构；缺失报价不再替换。用户授权原话已写入逐提交门禁账本。仍需核查交易界面行情接收中的时间比较（只限行情显示路径）、现有SDK增量编码、历史合约身份及 Vela 自身官方机制。未改交易提交、未部署、未构建 IPA；客户端编译、服务端功能回归及实盘待验。

- 行情传递客户端追加：基准 25e48e2a97d7823622629c96493e478ebf61ed5c，删除交易页面主力板替代报价、额外持仓行情缓存与预订阅及时间戳比较；当前选择合约只接收其原有官方SDK SSE。保留委托执行、手动改价、用户确认及价格模式。无真实报价时不以缓存代替。待编译及真机，不部署、不构建。

## 2026-12-14 Vela 实时行情串行队列清理

基准 0de8e52a0d2134a498806513996e0116fc67c221。用户真机截图沪铜2701 15分钟顶部90440、图表90470，差异来源尚无分层实盘证据。删除通用 submit()/application Promise 队列：已建立订阅的全量及末根更新同步调用官方 callback，不等待下一微任务或原生确认；仅官方 ready()/setMarket() 正在切换市场时等待其完成，避免向尚不存在的订阅或错误合约传递数据。新增稳定市场同步回归断言，保持原有初始化及错合约测试。没有修改价格、服务端、交易或 Vela 内核。全量帧到官方单根回调的字段/差分适配仍存在，不声称全部行情中间逻辑已消失。CI/真机待验。

## 2026-12-14 SDK 行情源清理（服务端）

基准 bb06cef32bea1ea7c6f012170c06a65e336904a1。删除 ValidatedSerialWindow 及 SDK 线程上重复滚动窗口、末根 ID 和实时 OHLC 业务验证。官方 is_changing 决定新根/普通形成根；仅将 SDK 字段编码为既有 HTTP/SSE 数据，归档另保留已确认的 CZCE 不同年代身份保护。历史严格校验仍独立存在。保留协议基准与传输快照，非新增业务缓存；SSE 最新快照语义仍存在，不能声称逐 tick 无损。用户授权记录已写入门禁，待服务端回归；未部署或实盘操作。

- 平仓准入清理：基准 532b313867bdb4d2fc6cfc86531d2f2231964a72，取消本地持仓快照作为允许平仓条件；持仓信息仅作方向建议。无法确定方向则用户明确选平多/平空，SDK/柜台决定可平数量，原有用户确认和分平今/平昨、价格模式不变。待编译及实际验收；未操作实盘或部署。

- Vela 全帧清理：基准 9ac36f312dcc41429c075d5324bb5bddb7e56ed4，删除 equal/oldTail/previous 重叠比较和本地筛选；完整帧仅按官方 onBar 形状逐根转发，形成根继续单根直通。SDK 权威时间回退使用官方 setMarket(force) 更新源，不伪造价格。增加完整帧逐值、修正及回退回归。尚未验证真实双浏览器、真机及性能，未部署。

- 客户端旧交易路径清理：基准 c947372726c80bc2b5286acd2f96b68e98539434，删除 prepare/confirm 运行分支、准备状态和无调用方法，开平只走已有 submit_open/submit_close。保留明确用户确认、平今平昨、交易账户身份及回报，旧服务端不再由客户端自动兼容降级。服务器旧接口与旧协议模型暂留兼容；改价需要真实撤单后剩余量，不删除必要语义。未实盘操作或部署，编译待验。

- 传输回归追加：基准 0824ad1a5170d8cdb69b90623342467486d3966b，仅保留实际上一完整帧时间作为增量协议基准，不做早晚时间 veto；不匹配时发送权威全帧。新增原始字段、回退及单根传输断言。将现有 Gateway Streaming Tests 扩展至授权分支，额外执行原生桥模拟与交易源码合同检查，不降低任何原有测试。待 CI。

- 交付准备：锁定 fbe3abc5e3a8e053722fc318a3f2ff811c772295；架构 49320020190 成功；Gateway Streaming Tests 49320020035 原生桥模拟、交易源码合同通过，服务端全量待结果。新增用户执行的精确源码更新命令，按运行中的市场/交易 unit、原应用目录、SDK 版本和源码 CI 确认；备份、健康核对、失败恢复；不修改账户、归档、配置、证书或数据库。脚本未在生产运行，交易更新要求用户先退出账户并核对挂单。未保证实际实盘同步或零缺陷。回滚基准为当前服务器现场备份。

## 三图表引擎同App候选（用户明确授权）

- 用户原话：哈哈哈，2套都很赞啊！你都集成进去先。这样感觉不出来。基准 799468623a0273d578abf47d117ddedfc2b61bba。默认Vela；旧TradingChart仅保留DEBUG回归。KLineChart、Lightweight使用同一Swift行情、历史、公式参数与主题载荷。候选计算采用官方原生内置/锁定PineTS，已验收的Pine输出映射按原blob复用。增加精确候选资源白名单，保留退役资源禁令。首批集成尚未验收：KLineChart部分内置指标、BRT蜡烛/表格；Lightweight交互画线；两候选日周月自定义指标、画线持久化、实时性能、联动十字线。Vela核心资源、生产服务端、交易不变。不宣称构建或实盘通过。

- 集成候选首次源码审查：基线只更新上述三个获准Swift文件；包检查仅新增准确入口路径，旧引擎退役约束保留。候选空行情清屏，价格精度按最小变动价位的小数位，删除未使用的TEMA替代映射。未运行真机，不视为最终验收。

- 用户明确仅保留 Vela + Lightweight，KLineChart 独立分支保留并停止出包。Lightweight 取消纵向网格，横网格 dark 白7% / light 黑6%，官方 Normal 十字线及 OnTouchEnd 移动追踪退出；无主图K线数据时回传空选中。用户尚未确认具体触控行为，作为首轮修改；真实设备验收待定。Vela核心资源、行情和交易服务端未改。

- 截图指定Lightweight视觉细节：右轴11px/去尾零，隐藏时间轴、指标名与价格标签、图角Logo（TradingView链接迁入常规设置，许可证不删），保留原生crosshair选中标记；按真实时间戳显示OHLC、上海日期时间及可见主图指标值，BRT只显示有效基线。复制Vela现有信息框CSS，Vela资源/公式/交易不修改。待编译及真机验收。

- 用户明确个人自用，撤销新增的图表技术来源设置项，恢复原设置布局；Lightweight图角Logo仍隐藏，上游源码署名及LICENSE/NOTICE保留。对外分发前需遵循上游署名要求。其余代码不变。

- Lightweight用户反馈：官方双击事件按paneIndex放大主/副图，再次双击恢复原比例；非选中pane保留引擎原生最小高度。关闭候选原生纵向拖动，既有UIKit合约翻页仅在垂直速度占优且非左缘/十字线跟踪时开始，保留现有页面边缘返回，不新增识别器。最后K线C>O红/C<O绿/C=O灰的官方priceLineColor，初始/完整更新/tail更新保持一致。无Vela核心、行情或交易改动；需真机验收。

- 用户取消主副图双击放大，仅撤销Lightweight面板比例调整及双击订阅，保留上下滑、左缘返回、价格标签变色、信息框和此前所有视觉优化。

- 用户确认左手握持的详情页左下角25×150pt透明返回区域；移除详情页整条左缘返回，仅局部右滑返回（底部16pt间隔、右移≥35pt且横向占优1.6倍），原顶部按钮与其他页面不变。Lightweight不再整条左缘排除垂直翻页，官方kineticScroll关闭。保留原生长按十字线/横拖/双指缩放，无双击附加功能。Vela渲染核心、指标、交易与服务器不动。待真机验收。

- 用户决定研发重心恢复Vela，Lightweight冻结作为储备；Vela原生Cursor图层新增可见曲线彩点及主图同时间指标读数，现有OHLC信息框追加真实指标值，平盘蜡烛最后价灰色，涨跌保持原主题色。锁定0.11.2，官方数据/计算/手势保持不变。源码锚点核查完成，待构建及真机验收。

- 按用户要求撤销Vela平盘最新价灰色补丁，原有价格标签着色规则不变；保留十字线彩色选中点与指标数值信息框。

- 用户确认Vela为唯一正式图表引擎；移除Lightweight生产资源及设置切换、统一Vela加载，旧偏好自动回落Vela。保留原生十字线彩点、OHLC指标值和详情页左下角25×150pt返回区，价格标签原逻辑不变。历史DEBUG TradingChart回归代码保留，不开放正式切换；服务端及交易不变。待构建验证。

- Vela单引擎构建 49427383118：官方浏览器资源编译成功，bridge 测试模拟 DOM 缺少 replaceChildren。补齐 mock，新增指标值、颜色、去重、清空断言；不修改生产指标计算、绘制或行情路径。采用正常前进提交，不再重写历史。

- 2026-12-15：用户授权原生均线类型+周期、默认1px、线宽可调、仅 moving-average Canvas2D 连续圆角描边。保持全部均线算法、Pine/MACD 绘制和行情不变；新增七类均线样式及路径断点、色段、坐标测试；既有十字线与均线补丁采用精确摘要例外，不放宽其他架构检查。

- 2026-12-15：用户批准 BOLL 简称、连续圆角描边，RSI 全平盘返回50，SAR反转点边界修复，Pivot opt-in 复用 SDK 18点换日和周末映射、前一个实际有行情周期。最早加载周期视为可能不完整，保守不用于下一周期。该映射非逐根交易所交易日字段；节假日无行情跳过空周期，未验证缺失行情。保留 MACD/ATR/ROC/VOL/VPVR/ADX 算法、Pine、行情和服务端。新增原生测试；待 CI/真机验证。

- 2026-12-15：用户要求将详情页左下返回区改为左侧竖条。透明全高15pt左缘，原右移≥35pt及横向占优1.6倍不变，移除底部16pt间隔。保留其他布局、图表和行情交易逻辑。601既有构建不变，CI和真机待验。

- 2026-12-15：用户反馈合约上下滑动要求过垂直；ContractPageSwipe纵横比2→1.6，最小纵向100pt不变，保持UIKit与Vela原生手势、左缘返回及页面布局；补充1.8:1上下斜滑回归，不删原有断言。CI和真机待验。

- 2026-12-15：602外观与配色未提供主副图高度调节入口；恢复开关并复用既有ChartDisplaySettings.paneResizeEnabled，不改Vela分隔线拖动或权重保存逻辑及手势。CI及真机待验。

- 2026-12-15：用户确认主副图手势职责分离及原生分隔线长按调节。主图有副图时不切合约；副图60pt/1.2:1，无遮副图回退100pt/1.6:1；原生分隔线触摸命中±12px、350ms长按，视觉不改。去除并行UIKit分页观察，原生InputController单路径发出意图；保留左缘返回、图表计算、行情及交易。新增专项回归与实际UI用例，CI/真机待验。

- 2026-12-15：用户明确取消主图上下切合约，包括无副图时的回退。仅原生study pane可触发合约分页，60pt/1.2:1不变；保留分隔线长按、边缘返回及原生图表操作。增加无副图双方向禁止分页测试，CI/真机待验。

- 2026-12-15：用户确认副图取消单指横向平移，专用于上下切换合约；纵向40px、纵横比0.8，纯横滑无动作。保持主图、长按十字线、双指缩放、分隔线长按及左缘返回；副图捏合余指不平移。回归新增边界和视口不变断言，CI/真机待验。

- 2026-12-15：用户要求顶部当日盈亏改显示平仓盈亏，直接使用已就绪账户快照close_profit（不扣手续费、不计持仓）；维持持仓盈亏、手续费、日历点击及交易接口、服务端不变。编译待验。

- 2026-12-15：用户明确删除行情SSE应用层队列。删除AsyncThrowingStream FIFO、路由器、接收器、显式OperationQueue及MainActor.run；改用URLSession原生AsyncBytes消费，原SSE解析及必需UI回调保留，不丢增量。原生读取时间不等于网络回调抵达时间，诊断口径随之调整。保留身份、取消、重定向防护和两个原生连接池。新增原生字节边界及源码回归；未改服务端、Vela及交易业务，CI/真机待验。

- 2026-12-15：用户确立最短链路删除原则。删除详情页rawBars独立存储、VelaHost sourceRows/sourceRowsKey/sourceFrame、live sent完整窗口；直接读取现有Combine单一原生源快照，沿用完整帧revision及末根记录。服务端删除完整窗口相等比较、tail_base及每个SSE订阅的last_snapshot，改为必要标量wire revision和tail标识，保持增量失配发送全帧。原始SDK值、历史/HTTP/SSE协议、交易、Vela官方接口不改；JS提供者源窗口、市场初始化和官方逐根回调暂保留。新增回归，CI/实盘待验，未部署或构建。

- 2026-12-15：用户明确授权Vela 0.11.3迁入正式分支（“你就大胆点，搞到正式分支上去。”）。接管方ChatGPT，基准/回滚点 c49307031f7004cccae10e0a0c6a825861df1360，上游 8368a670215bd1f1f6d3f86c24803d9c5af63456，候选 0e54574a817c643e3ad371a1c571a77f48729d81，CI 49457912973：七个补丁完整组合全部应用成功；3899/3945测试通过，45项因期汇自适应轴DOM探测假设报错、1项因官方UI包生成物缺失。正式迁移仅重新锁定7个既有补丁、DOM探测可选链、先官方build后完整test及精确摘要门禁更新（不放宽规则）；完整回归待验。App、服务端、交易、PineTS版本及界面设计均不改；未构建IPA、未部署。见 docs/VELA_0113_UPGRADE.md。


## 2026-12-15 — 交易会话前台恢复（用户授权）
- 用户原话：那就改，构建。基准及回滚点 `c39a360e919befa532413e80eedff365e82afa68`；本条所在提交为源码版本，实际 SHA 以 Git 为准。
- 仅改 `App/Views/CloudTradingAccountView.swift`（blob 3f1b604caf07a741c4cebb597348b767cc0292ac），复用现有登录及保存凭据；后台/网络断线保留现有SSE重连，明确被替换、拒绝和主动退出禁止自动恢复；正常过期/冷启动交易页自动恢复。既有凭据安全存储、订单代际隔离及无自动重发保持；更新对应静态回归和批准基线。未改变服务器、行情、图表、订单接口。
- 待验：正式分支架构门禁、交易客户端编译及真机登录生命周期；IPA按用户授权另行触发。未部署生产。离线期间其他终端会话状态不能由本机确认。


## 2026-12-15 — 删除期权链本地代码格式限制
- 用户原话：不用测试了，删除你这个多余的限制………………；接管方ChatGPT，基准及回滚点 `1d21ba9132045f19b46540b2d54c5ea45edc8e19`，本条所在提交为源码版本。
- 用户生产实测RM703 503、RM705 200，独立SDK RM703 100个、0字段异常；部署的异步采集独立复现RuntimeError，具体异常信息未确认。只删除collect_chain的unsupported_chain本地正则拒绝，保留SDK字段和返回数量验证、其他入口原解析。新增合成标识回归。options.py blob 1af51d6b65ee7823ef65a4d75781803d8a635d59。
- 不再要求用户现场诊断。既有自动化门禁及回归仍执行，尚未验收；生产未部署，需仅更新市场服务options.py；606 IPA不需要重新构建。交易服务、账户、数据库不改。


## 2026-12-15 — 用户授权清理行情附加限制（服务端）
- 用户原话：统统删除；基准及回滚点 `b5bce0f8453f9543f4f6bd45ad1c85c9d4d5c67c`；接管方ChatGPT，本条所在提交为源码版本。
- 删除单条期权及合约目录部分缺失的整批拒绝、期权详情本地格式与时间戳准入；生产K线未知期权格式交给SDK，旧郑商所显示别名转换保留。增加复用既有SDK通知与原生SSE的期权链读取入口，客户端20秒轮询尚待接入。删除希腊值、排名完成结果缓存及40秒网关截止、35秒子进程、30秒摘要附加截止。保留在途隔离、SDK原生等待及必要通信边界；不改交易、图表、页面布局。
- 目录3600秒兜底暂保留：尚无已证实等价的新上市发现通知，直接删除损害目录功能。全部无效记录不能伪装为空市场。自动回归调整为验证已授权行为，CI/生产待验；未部署、未构建IPA。


## 2026-12-15 — 用户授权清理行情附加限制（客户端）
- 用户原话：统统删除；基准及回滚点 `22bb0bbbc4289c934bc77947f460eae17b7723f8`；接管方ChatGPT，本条所在提交为源码版本。
- 期权链使用原生SSE，删除正式20秒轮询；标的报价直接使用现有精确合约SSE。仅断线恢复或手动刷新沿用现有HTTP。保留页面布局、希腊值展示、选月和交易入口。排名及希腊值取消额外45秒请求截止，使用现有HTTP通信超时，不改变其他接口。
- CI/Swift编译与生产联调待验；服务端须先更新以支持期权链SSE。未部署生产、未构建IPA。目录每小时新上市补查保留，不擅删必要业务。


## 2026-12-15 — 截图授权清理（期权服务端）
- 用户原话：我x的全部删除，或者修改。打勾的，不变。请严格执行！基准/回滚点 242e595aedb178ac8431cc6f66f3a9593f83aa63，接管方ChatGPT。
- 生产期权链交SDK发现，不依赖本地目录；希腊值使用SDK默认参数，单条身份不匹配跳过，保留真实身份；错误期权返回400恢复既有契约。新增无目录期权回归。三项勾选保持不变。CI待验，未部署或构建。


## 2026-12-15 — 截图授权清理（期权客户端）
- 用户原话：我x的全部删除，或者修改。打勾的，不变。请严格执行！基准/回滚点 ed193ac609be4bb219827cbbe6f4b64d5c8b5d08，接管方ChatGPT。
- 取消详情报价5秒、K线15秒轮询，复用现有SSE；删除52点截断，保持原200初始窗口及双图联动；希腊值按需/手动刷新、SDK默认利率标注。删除上一轮期权页新增的TradeReconnectBackoff调用，失败恢复沿用详情页现有3秒间隔。门禁未修改。保持页面、交易和三个勾选项。CI待验、未部署或构建。


## 2026-12-15 — 截图授权清理（行情窗口）
- 用户原话：我x的全部删除，或者修改。打勾的，不变。请严格执行！基准/回滚点 2bbef942ec16a416e0f194b29efd9012e0bd6a97，接管方ChatGPT。
- 删除1200常驻及5000强制历史最低值，200为既有小Q初始需求、按真实请求扩展，保留SDK10000；单条历史异常只过滤该条，不把被过滤记录当历史耗尽。保留交割身份。三个勾选项不变。CI待验，未部署/构建。


## 2026-12-15 — 截图授权清理（交易服务端）
- 用户原话：我x的全部删除，或者修改。打勾的，不变。请严格执行！基准/回滚点 8cbd7af96425cbce8aad9a3aced3b7a0371ff55b，接管方ChatGPT。
- 删除64KB自设报文限制及60秒本地报价年龄提示，取消ticket期权正则猜测，账户快照记录附官方Quote类别、标的、方向及行权价，客户端待接入；不改实际委托执行、撤单与账户隔离。单一SDK会话尚未完成替换，多会话需要独立账户回报/盈亏及免费权限验收。CI待验，未部署/构建。


## 2026-12-15 — 截图授权清理（交易客户端及行情HTTP）
- 用户原话：我x的全部删除，或者修改。打勾的，不变。请严格执行！基准/回滚点 8293376296380f35b586c2f10d7e1de66711c7e5，接管方ChatGPT。
- 持仓、委托、成交仅用SDK instrument_metadata识别；未知记录不隐藏，不猜期权类别，暂不误路由行情。取消改价10秒等待，仍仅明确撤单终态重报原剩余量，前台或账户快照失效停止。行情HTTP取消12/25/35秒专属业务截止，使用系统原生默认通信超时。三项勾选不改。
- 单一SDK交易会话尚未替换：需要多账户隔离和免费SDK权限验证。SDK元数据需服务端联动更新，旧服务端未返回时不能按真实类别筛选，记录保留。CI/实盘待验，未部署或构建。

## 2026-12-15 — SDK 元数据独立编译修复（待 CI）
- 用户本轮授权“那你继续”；接管方 ChatGPT；基准/回滚点 5a83b709cc1a1a1c6cd67784e970f63dcdd83921，仅 rebuild/native-chart-dual。
- CI 49474403507 的独立 Swift 协议检查失败（PaperOptionDetails 未定义）；将原转换原样移入 CloudTradingAccountView.swift 文件私有适配扩展，TradeWireV1 保持独立。新增元数据期货/普通期权/期货期权/缺失字段/旧网关回归。保持委托、撤单、改价、界面及旧检查不变。运行源码提交以本次 Git 记录为准。
- Linux Swift 6.2.1 独立元数据解码样本实测通过，非完整 App 或完整协议自测。完整 CI 待验。服务端 49474281072 仍为 172 passed / 25 failed / 1 warning；单一 SDK 会话尚未替换。本次未构建 IPA、未部署、未执行实盘。

## 2026-12-15 — 希腊值回归测试与 SDK 默认值对齐（待 CI）
- 用户本轮授权“那你继续”；接管 ChatGPT；基准/回滚点 c5a683deebcc8fc1cac8d7fca729ae5c1580bba2；仅 rebuild/native-chart-dual。
- CI 49474281072 的12组数值回归均因导入已删除 RATE 常量失败。测试改为读取并核对官方 query_option_greeks 的原生默认 r=0.025，实际调用不传 r；保留12组独立有限差分和原精度断言。生产代码不变，不恢复自设利率。官方文档 https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.api.html 。
- 本地无锁定 TqSdk，完整数值验收待新 CI；其余13项失败待逐项核对，不能宣称已通过。未构建IPA、未部署、未真实交易。

## 2026-12-15 — 门禁登记纠偏候选（未推送分支）
- 原提交 c5a683deebcc8fc1cac8d7fca729ae5c1580bba2 的 CI 49476909563 报 OWNER_SCOPE_FAILED：scripts/TradeWireV1SelfTest.swift 不属于检查器 protected() 路径，误纳入运行代码授权 changes。纠偏候选仅在对应提交中精确记录两个 App 文件，测试源码不变，历史基准 5a83b709cc1a1a1c6cd67784e970f63dcdd83921 及此前授权记录不变；不修改门禁或工作流。
- 原第二提交 f5e1d29ca42ff576251abfaaf5504958d1639a67 的希腊值测试及其授权记录完整保留。本纠偏链未移动正式分支；需用户明确同意后才可对本轮两个提交执行带租约的历史更正。未部署、未构建IPA。

## 2026-12-15 — 六项过时回归/SDK fixture 整改（待 CI）
- 用户授权“那你继续”，接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 590473a5213bbf6e103a8902bf2a51ec0775a198。本次仅测试/记录，无生产代码调整。
- CI 49477402199：184 passed, 13 failed, 1 warning；希腊值12组全部通过。CI 49477402177 的独立协议检查已通过，模拟器编译未结案。CI 49477402227 的 owner scope 实际通过；push before 指向已获授权更正的旧提交 f5e1d29，架构 ancestry 审计按原规则拒绝非祖先历史，未修改任何门禁或工作流。本次正常快进提交后按既有流程重新验收；不得将此次提交的架构检查视作对旧非快进事件的通过。
- 6项整改：交易假SDK提供真实类别/标的/行权价及各自引用，保留权利金金额断言；报价年龄提示删除但保留时段/报价可用性；启动200、显式SDK深度仍校验10000；100次切换、重连测试保留；单条无效历史行丢弃、其他真实行保留；交割身份隔离保留且不把ID不连续当作整窗拒绝。其余7项实际深度扩展/历史分页/并发失败仍待修复。尚未执行完整新CI、IPA或部署。

## 2026-12-15 — 历史分页及订阅扩展剩余七项整改（待CI）
- 用户本轮授权“继续”；接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 5c0267253b04c3c52ba74c3c86d61c8f2bb2b3aa。架构49477999914实际通过，网关49478000103实际190 passed / 7 failed / 1 warning，前次6项均通过。客户端协议检查通过，完整模拟器编译仍未结案。
- 最小修改现有 SerialHistory 深度选择：保留显式深度，已验证实时/缓存边界超出旧初始深度时按原有SDK最大10000兜底，避免将250根不足页标为结束、对更早未知边界先重复加载1100。保留真实时间/交割身份及既有并发合并；调整固定5000次数、错误右扩展fixture和原生订阅升级测试，不恢复取消的业务限制。源提交以本次Git记录为准。完整新CI待验，未构建IPA、未部署、未实盘。

## 2026-12-15 — 期权详情 Swift 编译错误最小修复（待CI）
- 用户授权“继续”；接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 5f8bac0f1f1fd7f54382cb055d4e2c353755ef9c。CI 49477402177 / 152312239743 独立协议检查、模拟器源准备成功，Xcode 编译在 OptionChainView.swift:678 失败：catch 内隐式 error 遮蔽视图 error 属性。仅改为 self.error，原提示和恢复流程均不变；无其他业务或UI变更。已同步源码指纹及授权记录。
- 上一提交的历史分页整改待网关CI；最新已完成网关49478000103为190 passed / 7 failed，架构49477999914通过。新提交待验；未构建IPA、未部署、未实盘。

## 2026-12-15 — 3000主图首帧门槛（服务端第一阶段）
- 用户明确禁止旧200预热快照抢跑；接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 a3017b2b5f8e917a2eca6e1a02f194627b6f699a。上轮网关49478550524成功，架构49478653471成功。记录已完成SDK请求深度（非有效行数），3000 SSE首帧等待原生请求完成，短历史正常释放；过滤非正时间及NaN开/收占位行。现有事件/订阅复用，无第二行情缓存、队列。新增真实ASGI测试，尚待CI。
- 客户端3000接入、物理删除Vela分页、200视口及严格新根增量/原生定长滚动尚未全部完成，不得视作交付；未部署、未打包IPA。

## 2026-12-15 — Vela分页桥接物理清理（中间提交）
- 用户授权“彻底移除历史分页与扩容逻辑”；接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 ff7efa049b9afd6e588b6b093016f41d16e527e0。主图最后200可视；删除JS左滑监听、历史网络回调/计时器/map/头拼接、原生历史消息/任务/HTTP入口、期权旧空回调；其他独立图表与归档API保留。主图3000调用、新根双增量及严格滚动裁剪尚未完成；待CI。未构建、未部署。

## 2026-12-15 — 主Vela 3000首帧接通及废弃开关删除（中间提交）
- 用户明确授权固定3000及物理删除分页；接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 bc6efcd744ea58aa9879ff59a3aefaf3827032e0。主图SSE count=3000接通此前SDK请求完成门槛，删除Vela historyActive无效开关；保留独立DEBUG原生图表及其他页面。未变更门禁及上游补丁。
- 注意：盘中新根增量与严格3000裁剪尚未完成。Vela官方0.11.3 EngineOrchestrator.applyBar追加rawBars，setMarket相同bars不触发裁剪；需找到可重复原生定长入口，否则不能声称全部验收。新CI待验。未构建IPA、未部署。

## 2026-12-15 — 哑巴透传强制规范固化
- 用户本轮明确“从现在开始，所有对接天勤 SDK 与 Vela / 客户端的模块，必须严格遵守‘哑巴透传（Dumb Pipe / Pass-through）’原则”。接管 ChatGPT；仅 rebuild/native-chart-dual；运行源码基准/回滚点 316eb78f84facc705f8d28b9feb2ec054449116b。
- AGENTS.md、architecture-policy.md 追加强制规则；明确用户新3000一次性注入及最后200根可视取代旧分页设计。此次仅文档，不修改检查器、工作流、任何运行代码或交易规则。
- 已完成源码阶段：首帧深度等待 ff7efa04，分页桥接清理 bc6efcd7，主Vela3000接入 316eb78f。最新完整CI及全库检索仍待核实；新根严格增量/原生定长裁剪未完成，不得标为交付。未构建IPA、未部署、未真实交易。

## 2026-12-15 — 取消分页后的桥接回归调整
- 用户授权“那你继续啊”，接管 ChatGPT，仅 rebuild/native-chart-dual，基准/回滚点 be0956986e2623685205da7610907d1ecac8f694。CI 49480910527 官方3945项通过，旧桥接断言仍要求左滑发历史请求导致失败；改为实际3000一次加载、200可视、十次左滑零请求、范围外空结果及身份隔离测试。保持其他断言、生产代码及门禁不变。服务端49480711880 198项通过，客户端49480910435编译成功（分页清理提交）；主图最新回归待验。严格滚动及新根增量尚未交付。未构建IPA、未部署。

## 2026-12-15 — 主图既有增量消息支持新根（客户端中间提交）
- 用户明确要求新根及刚收盘根只推增量，继续接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 ffa33199349d298c58a4b9ab1e527047e13f538b。既有SSE bar与DirectChartFeed尾部修订支持新时间追加，现有Swift及JS传输快照保持3000，WebKit沿用qihuiUpdateTail向官方订阅交付。无新增缓存层/队列/协议；旧同根行为保留。
- 网关发送新根仍待接通，Vela官方内部rawBars滚动裁剪仍未解决；未声称完整定长通过。源码待CI，未打包、未部署、未实盘。

## 2026-12-15 — 主Vela首帧后复用bar消息逐根传输
- 用户明确授权“只推送增量（最新那一根和刚收盘的上一根）”；继续接管 ChatGPT，仅 rebuild/native-chart-dual，基准/回滚点 da8a8d048b93d2177f845096c9697df93079e21d。主图3000 SSE单次首帧；后续按已实际发送时间在SDK当前窗口取尾部，发确认根及新根原值，不发整窗。复用既有bar协议，无新增队列/缓存；不可连接的真实断裂终止该连接。其他旧请求不变。
- 新增真实ASGI测试：3000首帧、同根、确认根、新根3001，断言恰好1全量+3增量及最终3000传输窗口完全一致。尚待CI；原生Vela内部rawBars严格裁剪仍未完成，不能宣称定长整体通过。未构建、未部署。

## 2026-12-15 — 官方交易状态接入（用户授权“那你接入吧”）
- 接管 ChatGPT；基准/回滚点 a569a90f0ca9ac379f70bfd44d9a8a1f30b887b5，仅 rebuild/native-chart-dual。物理删除本地时段推算，改为 SDK 3.10.6 官方状态引用及原有交易提示；未知/无权限不猜测、不阻断委托。SDK对象留在owner线程。无新增交易规则或界面布局变化。
- 用户3.10.4实际三项API成功；3.10.6官方接口已核对，生产权限/状态流待真实复验。新增替换后提示及委托不拦截测试，CI未结案。官方日历/通知待接入，未重新打包或部署。

## 2026-12-15 — 官方交易日历和通知服务端接入
- 用户授权“那你接入吧”；接管 ChatGPT；基准/回滚点 61f2110e1a1112afb5b85337b5d5ac03a8c49d2b，仅 rebuild/native-chart-dual。复用盈亏日历接口增加官方date/trading；SDK日历同步HTTP/DataFrame读取不占交易事件循环。TqNotify的SDK自有未读通知经现有认证快照SSE直传，无额外应用通知队列或缓存；通知相关额外唤醒仅针对快照。
- 客户端解码和显示下一提交；新增日历响应、独立通知事件回归，待相关CI和3.10.6实际账号复验。尚未重新打包或部署。

## 2026-12-15 — 用户授权交易及K线页开盘倒计时（服务端）
- ChatGPT；基准/回滚点 343aabe6bf63816cff0e7c56a70203fdfcc8990b。现有主力/精确行情SDK官方事件订阅加入交易状态引用、透传day/night与tradeStatus；交易ticket透传官方trading_time。只展示，无交易准入/价格/K线更改。未新增报价网络请求；现有行情订阅合约增加官方状态订阅。
- 前次架构49490271015通过，网关49490270970仅旧日历账户隔离测试缺commands（199通过1失败），补齐测试模拟SDK日历命令并保留隔离断言。客户端显示与后续回归待完成；无IPA或部署授权。

## 2026-12-15 — 用户授权交易与K线倒计时客户端
- ChatGPT；基准/回滚点 ac0d42661ee46329931f3acacdb8e3337ed24e79。交易页复用原25pt提示栏；两种K线布局星标旁小字号预计开盘倒计时，连续交易时隐藏；原生TimelineView每秒显示，无每秒HTTP、无行情/K线或委托修改。既有FinancialCalendarAPI.holidays使用同一SDK官方节假日表（1–31天请求），仅页面读取，特殊夜盘不能保证，标签为预计；未知状态不推测。
- 盈亏日历无记录的休市日标“休市”，不改变记录/金额；SDK通知原始content进入现有反馈提示，无独立历史、队列、页面。服务端架构49492078721与网关49492078639通过；新增Swift模型自检与更新已授权客户端基线。相关客户端CI及真机待验证；无IPA或生产部署授权。

## 2026-12-15 — 倒计时候选授权范围更正与IPA交付
- 用户本轮要求“等你ipa”。1909c622055ed12e1f66d1ff7a0b8578b171fe2b 的编译/模型自检49492751899成功，门禁49492751888失败：授权记录误包含两个 scripts/*SelfTest.swift（检查器不将其列入受保护路径）。
- 以通过架构和网关的 ac0d42661ee46329931f3acacdb8e3337ed24e79 为第一父提交重提完全相同客户端及测试源码，精确授权仅列7个受保护App文件；原失败候选作为第二父提交完整保留。所有历史commit/门禁/检查器不变，fast-forward且新候选全量校验。用户已在服务器执行更新并返回QIHUI_UPDATE_OK（ac0d426）；不再部署。新的架构及客户端CI待验收；请求IPA但尚未生成。

## 2026-12-15 — 主图状态保留与 SDK 重连一致性专项验收（冻结源码）
- 用户授权：“那你改一下，然后告诉我改了啥。会不会引起实时行情滞后或者跳K”；本轮要求“那就继续，请把这个记录在开发文档。” 接管 ChatGPT；仅 `rebuild/native-chart-dual`。运行源码 `7b5b3ffc1a4b97dbc818d60829ddd89b2ccba132`；修改前回滚点 `3886210154fccb2ac9c36f93b22b08ab04d86b52`。本次文档提交不修改运行源码、工作流或验收门禁。
- 真机 Build 610.1：15次SSE首帧请求至应用约0.454–1.300秒；Vela首批非空应用大多约25–29ms；滑动间隔P99 16.778ms。休市样本、DisplayLink并非真实渲染FPS，不能据此断言实盘延迟。录屏显示切回已访问品种仍有加载等待。已定位旧订阅任务在活动状态变化时无条件清空既有快照；服务端耗时分解未获得，不推断缓存失效。
- 已实施：InstrumentDetailView与DirectChartFeed复用现有保留页面的唯一传输快照；相同合约/交割月/周期不清空，完全相同的完整快照不改变revision；不同身份严格隔离；每次SSE连接先接收完整SDK快照才处理增量。现有历史等待实时标识保留。仅当前及相邻保留host受益，首次访问或已被淘汰的host仍正常加载；未增加预取、全品种缓存或第二条实时通道，未修改Vela、PineTS、交易逻辑及服务端。
- 强制约束：坚持SDK唯一权威和哑巴透传；现有SSE顺序处理，不增加增量队列、合并算法、行情节流或定时刷新。当前合约、交割月、周期、订阅UUID及取消状态需匹配；旧连接回调不得覆盖当前数据。重连首帧必须来自SDK，历史显示不得冒充实时。服务端主图3000协议先完整快照，后续发送已发送末根的确认值及后续真实根；无法跨接时结束连接并重新同步，不伪造K线。断线期间无法保证每个tick都可见。
- 重点风险（用户提供的Gemini交叉复核）：旧快照覆盖新行情、重连首帧和增量交界、跨根确认、视口滚动位置及指标与新快照一致。Vela同身份完整帧通过既有回调应用；数据源重置可能重载视口；首次建图确有K线先于指标初始化的机制。不能把保留传输快照等同于所有指标状态永久保留，也不能假定历史闭合根修正一定被官方回调接受，须验证。重连完整快照历史修正即使末根不变也必须正确传达并反映在指标中。
- 验收清单（不得以编译成功替代）：①连续往返切换当前及相邻已加载品种，图表和指标无不必要清空/闪烁，合约/月/周期无串图；②连续真实行情与基线比较，不引入持续延迟；③断线/前后台/快速切换后旧包不得覆盖当前，完整快照后恢复实时；④同根反复更新、上一根确认、新根追加、跨多根补齐、历史修正，逐根与SDK对照，无漏根/重复/非权威回跳；⑤同身份重连时当前视口及缩放保持合理，不异常跳回，正常跟随最新根的行为保留；⑥BRT、MACD等指标数值、信号、绘图与相同输入的独立全量计算一致，特别是末根不变但历史根被修正、跨根及重连；不将首帧K线出现等同指标已完成。已有原生Vela内部严格3000裁剪的遗留问题单独跟踪，不在本轮擅自扩展。
- 截至本记录：源码架构检查 [49516863264](https://github.com/huangenxu-prog/Futures/actions/runs/49516863264) 已成功；客户端编译 [49516863080](https://github.com/huangenxu-prog/Futures/actions/runs/49516863080) 进行中；详情页UI回归 [49516863108](https://github.com/huangenxu-prog/Futures/actions/runs/49516863108) 排队。新自检已编写但不能称已执行通过；上述专项真实设备/实盘、视口及指标全量对照尚未完成。尚未构建本候选IPA、未部署服务端。冻结源码，先验收，仅按实际失败做最小修复，不新增优化。

## 2026-12-15 — 详情页回归旧按钮名称纠偏（仅测试）
- 主图状态保留源码 7b5b3ffc1a4b97dbc818d60829ddd89b2ccba132；文档基准/回滚点 11934e64a27bf804cc10322e8fd90c6b1dcae2c8。架构49516863264、编译49516863080、TradingChart pilot49516863051成功。详情页49516863108第二次运行（job 152462374888）实际15项通过、1项失败；失败为testTradeFeedbackAnchorAndTimeout第574行查找旧按钮“当日盈亏”，实际CloudTradingAccountView已使用“平仓盈亏”及同名accessibilityLabel，保留打开盈亏日历的入口。仅将测试定位名称更新为实际标签，保留可点击、打开日历、侧滑返回、反馈位置及超时全部断言。未改变运行代码、门禁、测试流程或交易逻辑；剩余断言尚未实际执行通过，需重新验收。实时行情/指标/视口真机专项仍待验证，未构建IPA或部署。

## 2026-12-15 — SSE 首帧分段诊断 IPA（用户授权跳过回归）
- 基准/回滚点 b788d35c1e177e4c12a67754f6bba3eb24ed6702，仅 rebuild/native-chart-dual。仅现有性能采集开启时记录每条新报价/K线SSE首帧 `SSE_FIRST_DETAIL`：响应头、首个可读字节、帧字节数/行数、SSE文本解析、JSON解码、读取路径残差、应用耗时。残差包含网络传输和客户端迭代/追加，不等于纯网络耗时；没有生产服务端逐请求计时，不能单靠该字段区分二者。原SSE_FIRST及传输指标保留。无额外请求、缓存、队列、UI或数据协议变更；3000根及SDK/Vela/PineTS不变。未部署服务器。
- 用户明确要求直接构建，诊断预览IPA不等待独立回归CI、跳过打包中的自检/桥接回归；保留精确授权、资源准备/完整性及真实Release归档，不宣称已通过回归。安装后在原性能采集入口记录A-B-A及A-B-C-A，导出报告。

## 2026-12-15 — 原生Data块 SSE 接收 B 组
- 用户授权“那就改吧”；基准/A组 9890c83cc789d070affea772e133b7e939549c1e（A构建49548412787），仅 `rebuild/native-chart-dual`。使用系统URLSessionTask.delegate接收Data块，复用报价/K线连接池、原SSEFrameDecoder及完整帧顺序。每个原生串行delegate回调同步交付MainActor，不恢复自研frame FIFO、router或每帧Task。取消handler仅结束该请求，continuation至多恢复一次，不持生命周期锁等待主线程。保留禁止重定向、身份/帧格式校验、错误恢复。该同步交付可能延长delegate占用，待真机验证。
- 3000根、Vela/PineTS、页面、服务端、交易均不改；保留A组日志字段，B组新增transport=delegate-chunks、块数/累计块字节及首可读块至解码完成耗时；最后块可能包含后续帧，不能将其视为精确首帧字节数。A/B同网络同合约同数据深度，交替多次测量；不声称已经提速。按上一轮用户要求诊断IPA直接归档，回归不作为构建前提，正式验收待后续。A组构建不得取消。

## 2026-12-15 — 委托与成交交易日展示
- 用户追加授权。仅 `TradeWireV1.swift`、`CloudTradingAccountView.swift` 的展示投影及已有只读日历调用；CTP TradingDay 不在当前 wire。使用既有 SDK 年度交易日历及订单/成交真实 time_ns，普通夜盘集合竞价北京时间20:55为展示分界；普通周五夜盘归下周一，假期前无夜盘（下一普通工作日须官方日历交易标志），节后首日不继承前一晚，跨年按需读相邻年。特殊临时停盘及提前报单无法由当前日历精确识别；日历或时间戳缺失保留原记录。辅助读取401不触发交易会话失效，原盈亏日历调用行为不变。持仓、挂单、撤单/下单/反馈/资金原值、SSE B组、图表、生产服务均不变；未获柜台真实交易日，不冒称柜台级精确归属。

## 2026-12-15 — 3.615 归档编译修复
- 实际 macos-15 / Xcode 26.2 构建 49559064138 job 152606465959 已进入归档，交易页682行、详情页359行 SwiftUI body 类型检查超时（exit 65），非资源排队或SSE明确编译错误。拆分原opaque view表达式，保留修饰器顺序、任务及布局；更新过期的AsyncBytes源检查为已授权Data块接收约束（不移除原无FIFO/身份验证检查）。SSE B组、交易日过滤、3000根及服务端不变。实际新归档待验证。

## 2026-12-15 — K线SSE gzip候选
- 仅K线流显式gzip协商，ASGI每非空body Z_SYNC_FLUSH，保留原生SSE序列化、SDK窗口及心跳；URLSession原生解压、追加线上与解码后字节计数。旧identity兼容，其他接口不变。新增独立中间件测试，待CI和真机验证。未部署生产。

## 2026-12-15 — 隐藏两条例行提示
- 用户明确要求删除「当前非交易时间」与「历史行情 · 等待实时更新」。仅修改交易及详情页展示；保留其他错误提示、SDK状态、下单校验及行情完整快照重连保护。服务端、Gzip、Vela、指标不变。待CI及真机验收。

## 2026-12-16 — 自定义指标库容量调整
- 用户明确要求将上限从12个改为100个。同步修改设置校验、新建按钮和新增保存条件；其余功能、启用机制及运行时保护不变。未部署服务端；待CI及真机验收。

## 2026-12-16 — 实盘缩放全局记忆与详情胶囊调整
- 首次200根，原生水平缩放保存为全局偏好；切换合约/周期及邻页激活按最新偏好定位尾部。只读原生视窗度量；不改原生输入、3000根行情、PineTS及服务端。回放与预览独立。
- 期权移至右上工具第一项；底部胶囊展开宽184pt、高52pt不变，指标及交易各66pt，中间细线，关闭44pt。同步调整菜单与期权UI回归用例。待CI/设备验收。

- 架构门禁拒绝新增Vela底层补丁，已撤回该补丁及构建脚本调整；改用公开视窗事件、实际K线数量及只读触控观察。未修改门禁规则或现有原生手势。CI待验证。

## 2026-12-16 — 竖屏详情胶囊左移
- 用户取消Ft标识方案，仅将原胶囊水平移到左下角；左边距12pt，底部36pt、收起52×52pt、展开184×52pt及原图标/玻璃/按钮不变。收起按钮固定左侧，向右展开；横屏布局、数据、指标、交易及服务端不变。UI回归更新，待CI及真机验证。回滚基准 `beff55dd7924a2f5cd8d33f555d17ffd2a9804d7`。

## 2026-12-16 — 新增深海蓝主题
- Webull截图参考色板：页面/K线 #131C2D、导航/控件/弹窗 #192438、主字 #EEF2F8、次字 #929DB0、分割 #263247、强调 #388CE7；Vela图表网格 #202C40，原生公开主题接口与弹窗token；回放共用新主题。四套主题独立选择、K线样式独立保存，原红涨青跌、既有三套主题及布局/胶囊/行情交易/服务端保持不变。新增主题偏好及Vela桥接测试，待CI/真机验收。回滚基准 `3f83ab2c4b785c5d74050261bb8a065193807e5d`。

## 2026-12-16 — Vela 详情手势三分区
- 用户明确批准左缘20pt右滑返回；右侧实际价格轴贯穿主副图、单指上下切换品种、原生单指纵向缩放禁用；40px/0.8方向比仍双向对称。右轴优先于分隔线交叉处。主副图绘图区恢复原生拖动/双指缩放/长按等；分隔线±12px触摸范围直接拖动，关闭高度调节时不捕获。保留价格轴原生长按菜单及双击复位，取消/多指不触发切换。既有分页桥、布局、主题、服务端及交易不变。更新触摸区单元测试、详情UI回归、设置说明；CI/真机待验。回滚基准 `feff69e4cc88bdf567d06cc244ee17c364f9b620`。

## 2026-12-16 — 深海蓝独立涨跌色与浮动按钮
- 基于手势三分区提交 `3ae90ee429d249f45b3126e832a79866a76d1e9b`，仅深海蓝默认涨#DF4778、跌#65C9AF（行情/K线，依既有继承规则同步默认成交量及原生MACD柱色）；不覆盖用户已有K线自定义色，不改BRT/MACD流焰等自定义脚本。Vela原生主副图浮动按钮使用深海蓝作用域CSS覆盖原硬编码黑色底，保留透明单按钮状态。主题切换/回放同步作用域；其他主题不变。更新主题默认值及桥接回归，CI/真机待验。无手势、布局、行情、交易或服务端改动。

## 2026-12-16 — 深海蓝主题专项查漏
- 基于 `0a4eecaab8d18359a4c27895cdd253aec5c82edf`，核查行情/详情/交易/设置/指标预览及合约、期权、盈亏日历、期限结构等配色路径。修复深海蓝设置色块、选中边框、沉浸菜单与周期强调色；交易按钮买卖方向/平仓及弹窗取消和文字配色；Vela指标预览补主题标识；实机首页分隔线#2E2E2E改为主题#263247，仅深海蓝同位置1pt非交互绘制。保留交易所固定识别色、系统语义状态色、Liquid Glass及自定义指标配色。无交易行为、布局、手势或服务端修改。待CI编译和真机验收。

## 2026-12-16 — 四主题极淡网格
- 基于 `17bb66f0e502ac8d9b5019ea597eae5746bb823d`，Vela四主题普通横向网格保留，深色在实际背景上混合2%白色、浅色#F2F2F2、文华#1C1818、深海蓝#182233；非紧凑预览同样降低横线颜色，纵线可见性保持原状。TradingChart原生共享grid色透明度0.55降至0.25，横纵线共用此色。价格轴/当前价/十字线/指标零轴/用户画线/分隔线独立配色不改。增加桥接色值回归。待CI/真机验证；未请求构建新IPA。

## 2026-12-16 — 文华暗红网格保留
- 用户纠正文华网格应保留红色调。普通网格统一使用极淡暗红#251515（背景#151515，原Vela#431616），两套引擎同步；其他三套主题及功能线不变。TradingChart网格横纵共用原生grid属性。更新桥接预期；CI及真机待验。

## 2026-12-16 — 四主题隐藏窗格浮动工具栏
- 仅Vela HTML CSS：统一隐藏普通主副图悬浮工具栏，已折叠/最大化保留原生恢复chip，隐藏兄弟控件和透明容器不截获触摸。替代原深海蓝专用背景覆盖；不改原生功能、手势、图表和界面配色、交易或服务端。更新桥接静态回归，待CI及真机确认。

## 2026-12-16 — 品种上下滑首尾循环
- 仅修改现有 DetailPager.Coordinator 邻居索引与三页缓存。上滑最后一页回第一页，下滑第一页回最后一页；单页无切换、双页去重，原手势和方向动画不变。扩充既有真机/模拟器 UI 回归，覆盖两个方向完整循环。索引及缓存边界模型检查通过（1–1000页），待原生编译与UI验收。

## 2026-12-17 — 主Vela固定1500根
- 接管 ChatGPT；仅 rebuild/native-chart-dual；基准/回滚点 e9f19ff816682dcbe00ccd9d654eb85f7bca98aa。用户2026-12-17明确授权“那就1500吧”：仅将主Vela固定历史深度从3000改为1500，默认200根可视、无历史分页/扩容、SDK权威首帧和实时增量等其余既有约束不变。为兼容已安装旧客户端，网关同时保留3000请求的现有协议。
- 客户端请求与传输快照滚动、Vela桥接快照与缩放记忆上限同步；旧缩放超过1500时收敛到1500。服务端按1500或旧3000请求等待SDK完整请求深度并复用原有逐根SSE；不恢复分页、不改指标算法、原生Vela内部裁剪遗留问题、不改UI及交易。
- 保留原网关3000回归并参数化新增1500，桥接固定窗口测试改为1500。当前提交为候选源码，实际SHA以Git为准；未执行完整CI、未验证真实行情及指标全量一致性、未构建IPA、未部署生产。

## 2026-12-17 — 1500/3000根SSE回归观察器修复
- 用户授权“那你修复呀”；接管ChatGPT；基准/回滚点 816294240f3c01014ee3bd7a173bdce0e6eaed63；仅 rebuild/native-chart-dual。网关49986781399实际193通过、10超时，架构49986781396成功。七处ASGI测试观察压缩前预期文本data:，HTTPX默认协商gzip导致模拟SDK无法推进；增加每响应独立的流式解压观察器，HTTPX收到的实际响应不变，固定窗口首帧和增量均参数化identity/gzip并核对响应头。不删除或放宽原断言。
- 本轮仅 test_market.py及授权/研发记录，生产代码、Gzip、1500/3000协议、图表、交易及门禁不变。用户已自行更新生产服务端，实际运行状态未直接核实，本轮无需再次部署。候选完整回归及真机待验，未构建IPA；实际源码SHA以Git为准。

## 2026-12-17 — SDK K线就绪等待修复
- 接管 ChatGPT；授权“那就修复”；基准及源码回滚点 117483fe71821a31c99ee83c96fa77121ff31bfb；仅授权分支。生产诊断 DCE.jm2705/86400：200返回145根，1500超时；1500原生sdk_ready=true、valid=145、stage=await、gateway_depth=200，说明SDK原生数据完成而异步await未返回。
- 官方 TqSdk 3.10.6 api.py（register_update_notify、is_serial_ready、_wait_update_until）、objs_not_entity.py（TqDataFrame.async_update）证据：https://github.com/shinnytech/tqsdk-python/tree/3.10.6/tqsdk 。以公开API直接取序列，只在初始化阶段通过全局通知检查原生就绪，再沿用原K线监听与SSE；1500/3000、Gzip、交易、客户端、数据真实性、SDK本身不变。
- 新增三项模拟回归（即时就绪、chart-only就绪、取消释放），既有断言保留；上一轮网关49987782345通过。本提交实际SHA与CI见Git；尚未取得本次完整CI或生产复测，未发起IPA、未部署。生产诊断备份由用户持有，候选部署需移除临时探针并保留回滚。

## 2026-12-17 — SDK owner loop 就绪衔接（第二候选，待验收）
- 接管 ChatGPT；继续修复授权“那就修复”，当前用户要求“现在怎么处理”；基准 7a3e438b046253883426487aed945bff7e245488。上一候选真实生产200返回145、1500超时90s，用户脚本自动回滚（生产回滚源码为原始1500版、非全局通知候选）。CI 50018131044 209 passed/1 failed，测试替身的 getter 误为异步；架构通过。
- 删除失败的全局通知等待实现，使用已存在的SDK owner wait_update返回后检查SDK公开is_serial_ready（包括无数据返回），只维护初始化Future并在完成/取消释放；无新增定时器、线程、私有调用、缓存或行情补偿。原生1500/3000请求、有效行清洗、初帧、增量、交易、客户端及SDK锁定版本不变。
- 修正Feed同步getter；保留100次切换及旧断言，新增实际网关+SSE 200→1500、145根有效日线、无任何通知且wait_update返回False的模拟测试。即时就绪/延迟就绪/取消回归同步更新。尚未取得本候选CI及生产复测结果；不发起IPA、不部署生产。源码回滚至7a3e438b046253883426487aed945bff7e245488之前的已知运行基准117483fe71821a31c99ee83c96fa77121ff31bfb；实际提交号见Git及CI记录。


## 2026-12-17 期汇 Web 独立候选：用户授权“那你搞下 要多久”，范围为本轮定稿（仅搜索、详情、固定五周期、文华、BRT/MACD，无成交量、均线、自选、交易、期权、画线）。基准及回滚点 2a078d164d9a8594f100b8fde17fd7396c952f0b。新增 Experiments/FuturesWeb：静态宿主、现有桥接适配、原生 EventSource、只读 nginx 示例、资源构建说明。无运行资源生成、浏览器测试、生产联调、部署或IPA；实际 BRT 源码及 MACD 火焰外观待确认，当前仅候选。现有 App 和服务端不变。


## 2026-12-17 Web BRT 源码补齐：用户提供 BRT independent regime dashboard colors 完整 Pine v6，固定保存于 Experiments/FuturesWeb/brt.pine，构建默认原样复制，无需外部 BRT_SOURCE。基准与回滚点 05165358cc71601795d0f0b8480b69dc4c690cc4；仅 Web 候选及说明更新，App、行情及交易服务不变。浏览器实测、MACD 火焰、部署仍未完成。


## 2026-12-17 Web MACD 流焰源码补齐：用户直接提供完整 Pine v6，原样固定为 Experiments/FuturesWeb/macd.pine，替换候选内置 MACD 为 PineTS 副图。BRT 仍为主图；保留冰火配色、DIF/DEA、信号、RSI/CCI 数据窗口和 alertcondition 源码，不增加其他副图或通知功能。基准/回滚点 07cbd32cdb904a95ff3e767f21b8435620b5fcc9。未构建、未浏览器实测、未部署，Pine 绘制及收盘语义待验证；App、服务端与交易均不变。


## 2026-12-17 Web 浏览器验收：基准/回滚点 1a0970ef7d21ccd7d51d3c7804cea46b4369c439，架构 50034003013 已成功。本轮“继续”仅进入第一阶段。当前容器具备 Node/Chromium，但 GitHub 上游与 npm DNS 不可达；新增独立 Linux Chromium/WebKit CI，复用未修改的 prepare-vela.sh 和现有 bridge-test.cjs，以合成 HTTP/SSE 夹具验证实际 Web 宿主、Pine 模型、固定五周期和1500/145根、增量及断线重连，归档截图和静态资源。不修改已存在工作流及门禁。未声称测试通过、真实行情联调、指标逐值对照或部署；未构建IPA。


## 2026-12-17 Web 浏览器验收环境修正：基准/回滚 5301b278868b737ee9413e8e2374affe09f17e4b。用户继续验收。50037065096 两个浏览器任务实际完成锁定 Vela 构建、308测试文件/3944测试全通过、既有桥接通过、Web静态构建和原始指标 cmp 通过；浏览器安装因 ubuntu-latest 实际为26.04、Playwright 1.51.1 不支持而失败，未运行浏览器用例。架构50037064897通过。核查 microsoft/playwright v1.51.1 nativeDeps.ts 明确支持ubuntu24.04-x64；仅独立 Web 验收工作流 runner 固定为ubuntu-24.04，不修改测试、门禁、依赖版本、App、服务器或指标源码，不部署。待重跑结果。


## 2026-12-17 Web 验收脚本修正：50037987462 双浏览器构建及安装成功，测试启动时发现第101行缺少右括号，尚未真正执行页面验收。本轮仅补齐括号、在独立工作流前置 node --check；全部断言保持。基准/回滚 2923cc9ed3d5d834c6e76e039c9b2bd2cb7923a0。用户要求若需修改引擎、算法或重构服务端则停止；不扩展范围，不部署。

## 2026-12-18 — 自用 iOS 外盘延时行情候选
- 接管 ChatGPT；用户明确授权“那就接吧，它不需要交易。”并纠正“不是web啊，我自己用”。仅 rebuild/native-chart-dual；基准及回滚点 39a55e6c4913faa5263afc4296ac9924a131419f。独立粉丝版 FuturesWeb 未修改；自用 Web、国内天勤行情/交易网关、生产服务器、Vela/PineTS及现有指标设置不变。
- 新增独立 ExternalQuoteData / ExternalQuoteView：东方财富HTTPS直连，仅当前页面/品种/周期前台15秒请求一次，最多请求500根，100根可视；不要求填满、不分页、不缓存历史、不模拟实时或合成K线。固定五周期、14品种候选；马棕油为用户验证的2705固定合约，不冒充连续或自动换月。首页经典入口及沉浸范围菜单增加外盘导航，离页不执行外盘请求；不新增交易、期权、画线、自选、额外指标。MACD流焰使用原始 Git blob b42f02b29c574ae99ff414bc15bc55ab1e5e65fb，既有VelaSurface承载；主题随原App。
- 实测证据（用户服务器 2026-12-18 01:19 CST）：黄金、白银、WTI日线1500/15分533/5分1500；马棕油2705日239/15分458/5分1374。其余十个代码由东方财富公开合约页面（https://quote.eastmoney.com/globalfuture/）和 AKShare https://github.com/akfamily/akshare/blob/main/akshare/futures/futures_hf_em.py 市场映射核查，未实际请求；30/60分钟及iPhone直连、响应code身份字段、时区/分钟时间标签语义、真实延迟、限流与服务使用条款待核实。页头明确标注延时行情及供应商返回K线时间，不承诺实时。
- 新增离线Swift wire测试（用户返回行+构造身份字段），待执行；源代码及架构CI以实际Git提交为准。未构建IPA、未发布、未部署；不把候选当作实机可用。

## 2026-12-18 — 自用外盘主图 BRT
- 接管 ChatGPT；用户授权“主图还是带指标吧”，基准/回滚 b6f6dbbd6bb82c5ff872401fe24b3704bb297a58；仅 rebuild/native-chart-dual。依据本轮已验收Web的主图配方，选择用户原始BRT（blob 321a99df432d00a10dc354101a8f859b65a23661）逐字节复用至 ChartAssets/ExternalQuote/brt.pine，主图 overlay；MACD流焰仍为唯一 pane。不改公式、参数、行情、500根请求/100根可视、14品种、UI导航、Vela/PineTS底层、国内指标、服务器、Web、交易。
- 上一候选架构50114208782通过，模拟器回归50114208656及TradingChart pilot 50114209966查询时尚未运行完。本轮源码提交后仍需架构、iOS编译及实机外盘/双指标视觉验收；未构建IPA、未部署。

## 2026-12-18 — 自用外盘打包预检
- 用户授权“构建呀，入口是不是在自选，全部……那里”；基准/回滚 e43519a500c3107a5c2e3e54f4f8b1f053ff6237，该提交架构50114811125已成功。现有IPA禁止独立.pine且ChartAssets仅允许Vela/PineRuntime，因此把用户原始BRT/MACD嵌入Swift文本，删除候选独立资源，保留原公式与PineTS计算；增加实际字节对照测试，不修改门禁。
- 更新客户端基线，仅四项已经授权的外盘App文件；首页经典模式“自选/全部品种/行情排行/外盘”，沉浸模式顶部行情列表选择器“外盘”。原服务端、Web、交易、国内图表不改。正式构建须通过原有检查、编译与新外盘离线测试；未完成真机验收。

## 2026-12-18 — 实盘交易异常断线专项取证（不修改运行逻辑）
- 接管 ChatGPT；用户授权“那你继续”，限定既有交易断线恢复及未确认委托，基准/回滚 `e8c42c569fcc809ff129d4da7bfc9fdd65a96016`；生产交易网关 Git blob `e062c3b695cbd19bfcbce014807111ea2169ec92` 与基准一致，天勤 3.10.6。生产旧 PID 919268 原生日志核验：21:40:16/24 两笔甲醇完成 WebSocket send，未查到对应 received；21:43:25 `td_0` 连接异常断开（no close frame received or sent）后重连；21:44–45 撤单请求完成网络发送但未获对应回报；21:46:44 白糖获得对应回报，发送至首条接收 14.4ms。完成发送不等于柜台已接收，日志不能判定网络故障发起方或订单最终柜台状态。实际旧会话重启后占位单消失，不能当作终态证据。
- 锁定 SDK 源码证据 https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/connect.py#L453-L494 及 api.py L1436–1457/1577–1587。离线真实 SDK 方法夹具复现：异步报单在进入发送队列前/后缺少回报时均为无价、待确认；重连处理器正常清除缺席持仓，但不会清理缺席未确认委托，不重放下单/撤单。无真实账户、无网络报单、无第三方协议绕过。现有投影已将缺少 is_online 确认的 ALIVE 单展示为待确认，保留 potentiallyOpen，不把原始状态当作终态。
- 新增两项离线证据回归；本地 29 项交易专项 pytest、33 项既有交易 unittest、客户端静态契约均通过，基准架构及授权检查通过；新提交架构/授权检查见提交后结果，Actions 待核验。运行代码、已冻结界面、SDK、生产环境均不改，无 IPA。不擅自恢复已删除的原始 SDK 通知、不新增重发、终态推断、自动重启或本地订单账本。下一步等待所有者选择是否在既有提示位置呈现明确的未确认委托核对提醒；真实根因归属仍须天勤/柜台核实。

## 2026-12-18 — 交易重连未确认委托专项提醒
- 用户明确选择“仅在交易断线恢复且有未确认委托时，用已有提示位置提醒核对快期；不自动补单、不删除、不重启（推荐）”。基准/回滚 GitHub `f6b645980d834f54ceffe585bc0c667a656ab028`（本地同树证据提交 `8ba3be34c99a10226b0bf2443322a88144b9d204`；离线证据测试，无生产运行代码改动，本地架构及授权检查通过）；原运行基准 `e8c42c569fcc809ff129d4da7bfc9fdd65a96016`。
- 在 TradeWireV1 解码可选 SDK 通知 code/conn_id，仅官方交易重连事件 2019112902 + td_* 且同一快照 working_orders 有非终态“待确认”委托时，调用交易页已有 4 秒 showFeedback：“交易连接已恢复，仍有待确认委托，请核对快期”。不展示任何原始 SDK 通知、不改变现有订单列表、状态/交易准入、报撤单、账户操作、SSE、连接和服务端、K线/指标/界面布局；不自动清除、重发、重启。未订阅时不承诺即时弹窗。SDK 上游断开具体原因和真实柜台终态仍待核对。
- 新增 Swift 自检覆盖真实事件、正常/无委托、行情重连、首次建立、断线、旧协议、无事件；本地客户端静态契约、批准基线通过，SDK 两项复现及现有交易专项合计29项通过。无本地 Swift 编译器，Swift 自检及 iOS 编译由现有 CI 验证（待查）；不构建 IPA、不部署、不连接实盘。

## 2026-12-18 — 重连提醒自检样本隔离
- 接管 ChatGPT，沿用同一专项及用户已授权分支推送/现有CI。GitHub候选基准/回滚点 d9ce8e66dadcb1c005214f2cf42f857df7c31652，架构50315716830通过；交易客户端50315716877的Swift自检运行报position_totals缺失：前序负向测试修改了共享样本。
- 仅将缺必填字段的负向样本隔离为副本，保留全部原断言及新断言；运行源码、基线和工作流均不变。当前修订SHA见Git；待新版CI确认，不构建IPA、不部署。

## 2026-12-18 — 首页固定交割月自选
- Dot 接管；用户说“但是，现在的逻辑，是从sdk读取主力的”，确认保留天勤主力后授权“那你调整”。基准/回滚 `876d0ec6dfe558fb26516c58d5f7720065ef8782`，独立于正在交付的交易重连 IPA。源码提交以 Git 为准。
- 复用现有合约搜索，PVC/PVC2705 可查 DCE.v；搜索结果星标按天勤实际合约与交割月保存，原产品主力自选与顺序不迁移。固定项可移出和排序；用既有具体合约实时 SSE 与详情，断流清空该行价格，返回首页或重新挂载该行恢复订阅，不另建重试机制；交易/设置仍读取原产品自选。不新增行情网关、接口或交易行为。不部署，不触发本项 IPA。
- 扩展既有模拟器回归（搜索→星标→与主力共存→重新启动→打开固定交割月→移除）；模拟器/真机待验收，先完成上一轮签名构建再推送本项。

## 2026-12-18 — 详情固定交割月自选及主力空心圆
- 用户确认搜索添加正常、详情添加失败，要求去掉“固定”，主力代码前小空心圆，明确要求修改并构建。基准/回滚 `260c6ed2e9556f2c9ee426a272cfc494f33fe0ee`，接管 ChatGPT。详情三个星标统一读取及切换现有 Favorites.Delivery ID；未选择具体合约仍跟随SDK主力。经典和沉浸自选移除固定标签，自动跟随主力显示6pt空心圆，保留搜索已有主力提示。无交易、服务端、图表更改。
- 扩展现有详情模拟器回归：切换交割月→星标→首页搜索确认同一保存项；保留搜索添加/重启/移除原断言。源码提交见Git；架构、编译及设备构建待CI，真实视觉验收待用户。未部署。

## 2026-12-21 — 首页固定交割月右轴切换修复
- ChatGPT接管，基准/回滚点 5a9f658d0d5637e1cee6d0a928d0e83f9ffb1936；用户授权仅修复首页非主力合约右侧价格柱上下切换，沿用顺序及手势，提交并构建IPA，不部署。
- 原首页详情入口 exact != nil 只传单页；主力序列过滤固定交割月。复用已有Favorites.Delivery复合ID区分分页身份，按当前首页/搜索展示序列传入，进入详情时还原真实产品和精确合约。保持既有UIKit循环分页、右轴手势、UI、行情和交易接口不变。
- 扩展既有testPinnedDeliveryRealtimeQuote：固定月份从自选进入后实际右轴上下滑动、返回固定月及主力身份；保留原价格和自选断言。本地基线/授权/架构检查，iOS专项CI待验；构建与真机待验，服务器未修改。候选源码SHA以Git为准。

## 2026-12-21 — 预览 IPA 构建与专项 CI 并行
- ChatGPT 接管；用户授权“那你修复”“继续呀”。基准/回滚 2ba5b4aeb1af6d5bf64f45a3e0db25da1a40bdab；仅调整 IPA 工作流和研发记录。固定月源码仍为 7ebfe28acac9c5cc6fd49ad2087df1102eef5595。
- 保留一次性请求、源码 SHA 和文件范围授权核对在编译前；将两项既有 CI 的 exact-source success 等待移至打包后、附件上传前。未来明确授权的预览入口可复用 PREVIEW_CI_SOURCE/PREVIEW_CI_RUNS，不增加触发路径，不放宽验收或变更正式验收门禁。
- 旧构建 50717000908 已失败：架构 50716848206 成功，详情 UI 50716848215 失败（固定月测试行907未找到 detail.back，尚未运行新增滑动断言；既有沉浸共享入口测试行263期限结构侧滑未返回）。不得将失败视为验收通过。当前不重复构建、不部署；待专项回归实际通过方可交付。工作流提交 SHA 见 Git。

## 2026-12-21 — 固定月专项测试定位修正
- ChatGPT；沿用用户固定月分页修复及专项测试授权，基准/回滚 1557b6c0dc638b28786a0c827294af81e16acd87。旧测试使用经典 detail.back，但沉浸模式既有合约标题 detail.contract.CZCE.SR 本身调用 goBack；仅两处定位修正，保留所有价格、自选及实际上下滑动断言。生产运行源码未改；现有详情 CI 自动触发，尚未通过；既有期限结构侧滑失败非本次修复范围，未绕过。无新增 IPA、无部署。


## 2026-12-21 — 手动改价价格步进（第一阶段）
- 用户授权“应该增加左右，有➕➖符号。”、“另外，能不能增加：止损，止盈。”、“另外，止损止盈，你得有盈利金额和亏损金额的显示”、“那就改吧”。接管 ChatGPT；基准/回滚点 6d353a3043f77bc6f18e45f807b50bb918335c70；仅授权分支。
- 手动改价复用现有定制确认面板及原有十进制 tick 步进；同合约 SDK 行情元数据有效时启用两侧按钮，缺失时保留手输；默认不弹键盘，确认后原样调用 replaceOrder，原撤单终态/余量重报实现未修改。对价跟进保留原 alert、交易网关、其他页面及门禁不变。
- 实测本地交易契约静态检查 TRADE_CLIENT_EVENT_ONLY_OK、修改文件架构前后比较 ARCHITECTURE_CHANGED_FILE_OK、replaceOrder 源码一致性通过。当前环境无 Swift/Xcode，完整逐提交架构 CI、模拟器编译及真机交互待验，以实际 Git SHA 和 Actions 为准。未申请 IPA、未部署、未执行交易。
- 止盈止损及预计盈亏金额/价格联动均未实现；需明确触发执行、持仓及挂单状态、今昨仓、部分成交与重复触发的专项回归，不能以仅 UI 预览冒充可用保护单。

- 源码 da945bd88ffcdcb5251e296c95f4853d063f2567：架构 CI 50743939886 已成功，交易编译 50743939910 在 client-baseline 的唯一已授权改价文件 SHA 不一致处停止，尚未开始 Swift 编译。仅登记该文件的实际 blob 25a8c5d39ca20b1da701ffe1cbd8b46925f589c3 和明确授权、测试证据；其他基线、检查器、工作流不变。重新触发原 CI，仍未构建 IPA 或部署。


## 2026-12-21 — 改价 IPA 编译修订
- 用户授权“构建呀”“允许，直接构建”；此前准确源码 7dcb30a3e01ae7343b0f1071a86825434584e1f4，架构 50744140487 成功，编译 50744140482 在 Swift 中报告 CloudTradingAccountView.swift:2049:42 无法找到 TradePriceStep。一次性 IPA 4eac0fb2cd4996c16115a0571ed754328774982b 已发起，旧源码 CI 失败不得交付。
- 本轮单一引用改用现有 adjustedPrice，登记实际 blob，原撤单重挂、其他界面及服务端不变。修订 CI 待验。重绑同次用户授权的一次性 IPA 入口，保留现有准确源码架构/交易编译 pre-upload 通过门禁；不部署，不实际下单。

## 2026-12-21 — 自选市场洞察（源码候选，等待止盈止损版合并后构建）
- 接管 ChatGPT；仅授权分支 rebuild/native-chart-dual；基准/回滚 `86ad11ed434b20ea469f6237ff7b8b0689689ef9`（手动改价 IPA 请求，止盈止损仍未在该基准完成）。用户原始任务及后续明确将全市场缩为自选、周期缩为15/60分钟（默认15），普通左滑进入/普通右滑返回，长按后左右滑均显示自选操作、点击才执行；明确要求最终 IPA 以止盈止损版为基础。
- 新增独立 MarketInsightView/MarketInsight：自选合约涨跌分布、按板块等权涨跌、BRT 多空中性筛选、上一根实际有后继的已确认K线、趋势切换/通道破位/放量及日增仓涨跌标签，主力及固定交割月真实身份、已有详情导航。复用 MarketPalette 和实际现有四种主题模式；不修改已有主题值、首页行尺寸、原有星标、图表引擎/PineTS内核、交易与服务端。
- 现有网关 /v1/klines ready_only=true 读取已经就绪的 SDK 序列不调用 register；请求最多1500根，兼容返回更少，缺失数据明确显示未分析；只在当前选中周期、可见洞察页和前台按需逐品种计算，报价使用现有增量 SSE，趋势按周期重新评估并逐行更新（并非跨合约 PineTS 增量执行）。固定交割月报价复用现有精确 SSE；不扫全市场、不付费、不加模型、不部署。当前生产的实际自选K线覆盖和耗时待真机联调。
- 原生 SwiftUI 长按序列与普通横滑互斥；长按0.45秒、横向大于70pt且横/纵比大于2，均为本次产品手势区分设计参数，不改原生系统返回代理或详情手势；长按双向仅出现单个操作按钮，原纵向滚动排序保留。实际手势竞争须模拟器/真机确认。放量标签展示阈值1.5倍/此前20根均量，仅分析展示非交易规则。
- 本地实际：架构检查器自检 ARCHITECTURE_SELF_TEST_OK、授权检查器自检 OWNER_CHANGE_SCOPE_SELF_TEST_OK、改动文件架构比较 ARCHITECTURE_CHANGED_FILES_OK、静态契约 INSIGHT_SOURCE_CONTRACT_OK。新增现有 testHomeEntriesAndImmediateSheet 内两主题长按双向不误增删、点击操作、15/60周期、真实 PineTS 夹具 BRT 输出、点击详情及普通右滑返回断言；原排序/行情/交易断言保留。无本地 Swift/Xcode，完整架构 CI、编译、BRT 输出和 UI 专项均待实际 Actions；源码 SHA 以本提交为准。IPA 尚未发起（须等待止盈止损源码及原门禁成功），无服务器部署、无真实交易。

## 2026-12-21 — 洞察手势避让交易所横向筛选
- 同一用户授权范围；基准/回滚 `4a94ca25793ce97ca60d777def0c17ba9531be72`。检查源码确认 categorySelector 自带 ScrollView(.horizontal)，移除这一处洞察翻页修饰，保留原筛选滚动及行情行/顶部导航正常左滑；未改任何其它布局或功能。
- 上一源码架构 50747256151 成功，交易编译 50747256627 的源码及 wire 检查成功，模拟器准备及 UI 50747256244 尚未结束。本变更局部静态检查，不以此前 CI 冒充最终 SHA 验收。新源码 CI 自动启动；仍不发起 IPA，不部署，等待止盈止损版。

## 2026-12-21 — 自选双周期洞察及三页循环导航（候选）

- 接管 ChatGPT；基准及回滚 `4740a7057ec58fda1acbf1944712fc16b57e0656`。用户明确要求三页双向循环、原主题字体色彩、继续研发；最终 IPA 必须建立在止盈止损版本及原有 CI 成功记录上。当前远端尚无止盈止损源码，不发起 IPA、不部署生产。
- 自选15/60分钟同时独立计算；同向多/空、周期分歧、尚未同向、未分析仅描述两周期 BRT 状态，不输出预测或自动下单。现有公式追加 structure 数值投影，沿用同一独立 PineTS worker，15分钟每轮、60分钟每四轮，逐行发布；仍仅 ready_only，初始一次顺序扫描两个周期。不是跨品种 PineTS 增量算法，真实覆盖、负载和真机视觉待验；保留按昨结涨跌、现有板块及异动。
- 合约名称独立一行，代码下一行，引用 MarketPalette.contractName/ink/muted/up/down 和现有16/13/17pt沉浸行字号及 layout.scale；不改主题配置。显示每个周期收盘采样日期时间，避免误认实时预测。
- 普通左滑 行情→洞察→交易→行情，右滑反向，启动行情。保留原首页与洞察栈/滚动状态；交易使用既有同一 CloudTradeSession，保持原离页卸载行为，未提交订单表单不保证保留。交易页仅登录区/账户概览可翻页；确认弹窗、输入与子导航时禁止根页切换，不拦截交易表横向滚动；原来详情页系统返回及交易命令/账户/订阅源码不变。用户长按左右滑仍仅显示自选按钮；排序、排行、交易所滚动不变。
- 上一源码架构 50747500853、交易编译 50747501317 成功；UI 50747500775 查询时 pending。本地 OWNER_CHANGE_SCOPE_SELF_TEST_OK、ARCHITECTURE_SELF_TEST_OK、ARCHITECTURE_CHANGED_FILES_OK、PEER_SCOPE_STATIC_OK；离线静态检查不等同 Swift 编译/模拟器。既有 UI 测试改为双周期实际 PineTS 结果与结构字段、双向循环、长按不误触，其它原断言保留。源码提交以本提交为准，新的架构/编译/UI 结果待 CI，未进行真机/生产联调。

## 2026-12-21 — 首页长按横滑回归专项修复（候选）

- 用户授权“修复一下”；基准及回滚 `84da8574eb3632ac02753e1bb8a31dd133c962f5`。架构 50752209433、iOS 编译 50752209398、TradingChart pilot 50752209414 均成功；UI 50752209452 仅 testHomeEntriesAndImmediateSheet 失败，日志第769行首次0.7秒长按左滑后自选按钮未出现，后续双周期与循环断言尚未执行；其他15项 UI 用例通过。不能从日志单独确定是手势取消、未送达还是误翻页。
- 仅 LightMarketView 行级原生 SwiftUI 手势改为同步 DragGesture(minimumDistance:0)，初始时间与首次越过12pt移动时的时间差判定0.45秒长按，结束仍用既有70pt及2:1横向判定；取消清理状态。未改自选操作、页面布局、图表、交易或行情接口。保留测试原断言，首个按钮缺失时增加页面可见状态、可访问树及截图诊断。官方 DragGesture 文档：https://developer.apple.com/documentation/swiftui/draggesture/minimumdistance 。实际手势竞争及纵向排序须在新源码 CI 验证，未假定已修复。
- 验收依本提交触发的架构检查、iOS编译及既有 UI 回归；未真机验收，当前仍未合并止盈止损版本；不启动 IPA、不部署。

## 2026-12-21 — Vela 0.11.4 官方依赖升级（独立候选，尚未交付）

- 接管 ChatGPT；用户确认“刚才的版本行，你可以优化了”，此前明确询问基于已装版本独立迁移七项补丁及精确校验值、保留检查、不改其他模块。已安装 3.642.1 基准/回滚 SHA `5595d300bae215f949229f2e67b47252a6fb80c8`，候选分支 `rebuild/vela-0.11.4-candidate`，实际运行源码提交 `e77c3c0c3596bfcf60acc1fbf0bda19be0445dc5`。此次仅依赖更新，不覆盖原交付分支或旧正式分支。
- Vela 0.11.3 → 0.11.4，官方 SHA `7486fe6bc1c99915ac10620d491eab029b211fbc`；Vela-PineTS addon 0.3.5 → 0.3.6，独立 PineTS 0.14.0 不变。七项原补丁内容保持，仅锁定版本/源码 SHA 迁移，门禁仅替换七项精确 blob 校验值，全部检查和工作流保持，追加授权记录。App、交易、服务端、界面、手势和画质不变，不设 DPR 限制，不新增历史分页/预热或业务逻辑；官方 suspend/resume 尚未接入 App 生命周期，待单独验证其数据恢复行为。
- 预检：通过官方 GitHub API 获取 14 个受影响源码/测试文件及 package.json，逐文件 Git blob 校验一致；在独立局部源码快照上按原顺序执行七项补丁，全部适用，git diff --check 通过。仅预检副本以本地快照提交标识代替上游 HEAD 检查，候选脚本仍锁定真正上游 SHA。bash -n、ARCHITECTURE_SELF_TEST_OK、OWNER_CHANGE_SCOPE_SELF_TEST_OK、8 项受保护路径的精确账本增量校验均通过。非完整上游仓库构建、非浏览器及模拟器执行；网络环境无法直接克隆 GitHub，未宣称完整验收。
- 待完成：官方完整测试、Chromium/WebKit 数值与画面回归、iOS 模拟器详情页回归及真机帧时间 P50/P95/P99 对照。全量 CI 当前不在该独立分支自动触发范围内；需用户批准专属验收入口，现有门禁不绕过。未启动 IPA 构建、未部署，原 3.642.1 仍有效。

## 2026-12-21 — Vela 与市场洞察菜单合并交付（待 CI）

- 用户明确授权：“以刚装的 3.642.1 为底，Vela 升级和菜单调整一起做：把「市场洞察」从设置页移到首页「···」菜单，放在「财经日历」正上方。保留原来的自选手势，不动交易和服务器，验收后只出一个 IPA。” 基准/回滚 `5595d300bae215f949229f2e67b47252a6fb80c8`，此前 Vela 迁移基准 `249b20cbb35f21bc38c315f12f412c11ca053b12`，合并运行源码 `99cc30e4419c483119596f4952ae4c3cc9b423f9`，分支 rebuild/vela-0.11.4-candidate。
- 沉浸首页菜单顺序为交易、设置、市场洞察、财经日历；设置内移除旧入口。经典首页原来无更多菜单，仅补两项原生 Menu（顺序固定），原交易/设置按钮保留；沿用现有 MarketInsightView 和原生栈导航，首页可见性和旧设置入口一致；不改自选行、拖动排序、洞察算法、交易、服务端或画质。Vela 0.11.4 和 addon 0.3.6 及原七补丁迁移范围不变。
- 单元静态核查：三个 App 实际 blob 完整匹配授权账本，原账本历史一致，62 个 App/Vendor manifest 项全部匹配候选树；仅更新精确三项，不改检查器。UI 回归保留此前自选增删与排序、双周期真实 BRT、交易非循环、财经日历返回断言，改为新菜单入口、顺序紧邻、设置无旧入口和原生返回。无本地 Xcode，待 CI 实际编译与模拟器运行。将使用独立一次性精确候选验收入口，先完整原架构、原 Vela 测试和 Chromium/WebKit 数值测试、详情模拟器回归，再单次 IPA；不部署，不访问真实交易。

## 2026-12-21 — 合并版网格断言修复（候选，继续验收）

- 用户授权“那就继续，哈哈哈哈”，只修复实际失败。第一次合并版 CI [50828654058](https://github.com/huangenxu-prog/Futures/actions/runs/50828654058)：架构、源资源校验、311 个文件/3967 项 Vela 测试全通过；Chromium 指标 52900 项比较、主副图调节通过；第175行网格精确颜色断言失败（实际 #161616，旧断言 #191919），WebKit、模拟器及 IPA 尚未运行。
- 核验已安装 3.642.1 源码 5595d300bae215f949229f2e67b47252a6fb80c8 的 ChartAssets/Vela/bridge.js：quietGridColor 在深色默认背景 #111111 下按 2% 混白得到 #161616，原 settings 以同值设置横竖网格。与候选运行源码完全一致。缺陷在旧测试期望，不是 Vela 新版画质回归。仅修正 scripts/vela-numerical-test.cjs 两个精确颜色期望；所有断言仍执行，未改运行代码、未降低分辨率、未跳过任何测试；候选源码 `d5250508e5867949f0633c5bb0d73a99d41dcc9a`，回滚点 `47769ad12df4087653c977d2cd516107bc357cff`。
- 继续原一次性验收入口，更新锁定源码 SHA，严格检查相较安装基准的新增测试文件及历史验收入口路径；既有工作流和所有验收步骤不放宽。仅验收全通过后打包一次，第一次未生成 IPA，不部署、不改交易/服务端。后续 Chromium/WebKit、完整模拟器回归及最终产物待核验。

## 2026-12-22 — 合并版固定历史窗口验收修复（待 CI）

- 用户反馈“失败了”，继续既有合并交付任务。第二轮 Actions [50835403866](https://github.com/huangenxu-prog/Futures/actions/runs/50835403866)：架构、Vela 全量测试、Chromium 52900 项比较、首帧/网格、价格轴、BRT 实时及主副图稳定性均通过；第489行旧分页测试等待400根失败，WebKit、后续模拟器和IPA未运行。
- 已装版本 `5595d300bae215f949229f2e67b47252a6fb80c8` 的 AGENTS.md 2026-12-17 授权、ChartAssets/Vela/bridge.js provider 与 Experiments/VelaDemo/bridge-test.cjs 均明确固定1500根SDK窗口、默认200根可视、无向服务端历史回补；旧测试却模拟已删除的 qihuiHistory 桥，要求扩容至5300。只将该实际失败的浏览器测试替换为同口径真实 Vela 验收：1500根逐字段 Pine worker 输入一致、最后200根可视、往返多个历史区段、渲染器不重建、早于源窗口无数据、不发原生回补事件、无错误。官方 renderer 对逻辑边界 ceil/floor 取整允许至多一根边缘量化误差。其他测试原样保留，node --check通过；真实浏览器结果待 CI，无运行代码改变。
- 本次测试源码 `6f21594217758a9ab6939e1e887e763e3b91ffd1`；回滚 `096bfaca3c05643278a008fa0f837e9190863277`。复用本次专用验收入口，仅更新精确源码绑定及历史入口 blob；仍须所有架构、Vela、Chromium/WebKit、模拟器门禁成功才出唯一IPA；未部署，无新IPA。



## 2026-12-22 — 详情页原生双击轮换指标（隔离候选，待 iPhone 验收）

- 用户授权“那就双击吧。你改造   其他不变。”，确认“允许，仅更新本次双击补丁哈希”、VOL 不进入轮换、两个副图互相排除。以已交付 Vela 0.11.4 源码 e12d3c251eadb4fb6a2d81e02aad1548dca2450e 为唯一基准，独立候选分支 feature/vela-indicator-cycle-20261222；远程运行源码 f8760c6c9f21a64784b8133d6080d7a401a9e921，已核对与本地验收源码树 8b178d9ad09dbd676d5c5fc79e32f5d195f659bb 完全一致。未合入包含其他风控研发的正式远程分支。
- 仅复用 Vela 原生 dataDblClick 的 pane 命中及双击识别，详情页双击轮换启用主图指标或对应副图槽位，可在指标管理选择 1/2 个副图；两副图互斥，VOL 独立原位置与开关保留。使用官方 Pane move/heightWeight API 保存槽位顺序与比例，不改行情/交易、K线布局、右轴上下滑切合约、缩放、十字线、画线与其他页面的双击。原补丁唯一精确 blob 按用户授权更新；架构检查规则、其他哈希、工作流均不改。
- 本地真实 Vela 0.11.4 全量测试 311 文件、3967 项全通过；Node 桥测试、真实 Chromium 合成 K 线原生主/副图双击、MACD 与 RSI 两槽位、原生与 Pine TSI 替换、VOL 句柄不变、另一副图句柄及高度比例、视野不变、非详情双击最大化均通过。静态 owner scope、architecture boundary、chart engine、client baseline、trade client 检查通过。Swift 自测新增两个槽位互斥、VOL 排除和设置回读断言，当前 Linux 环境未运行 Swift/Xcode 或 iPhone 模拟器，尚无本次 Actions/IPA。未部署、不触及真实交易；需独立授权本次 IPA 构建入口并通过完整门禁后交付。回滚点 e12d3c251eadb4fb6a2d81e02aad1548dca2450e。



## 2026-12-22 14:46 — 双击指标轮换版 3.644.2 交付完成

- 用户已授权“允许，验收后构建 IPA”，本次专用入口触发提交 5f96b61bbcd71532f62e2a4afbb7b2da742389da，实际打包源码 118a5e5f95d8ff9e8aba8f103597788dcffcf13e（运行代码为 f8760c6c9f21a64784b8133d6080d7a401a9e921）。[Actions 50975995617 第2次运行](https://github.com/huangenxu-prog/Futures/actions/runs/50975995617/attempts/2) 最终成功。第1次仅原有白糖交割月份页左缘滑返失败，原样重跑，无源码或门禁修改；第2次全架构、Vela、Swift、Chromium/WebKit、完整 iPhone 模拟器回归及设备归档上传已成功。
- 成品 artifact 17518832883，ZIP SHA256 a0f278c782cd578eb958a0ae687519f337319b7c70c56bfbe419a260bf2e2fe8，唯一未签名 IPA 5842116 字节，SHA256 e12432e4273ffd8f23272d303d006ec8a3a74e3557816469e87cbc6a92579d15，Info.plist 查验版本 3.644.2、构建号 644.2、bundle com.huangenxu.futures，内嵌完整源码 SHA 匹配。14:46 原始未签名 IPA 已向用户私人会话提交附件，仍待 iPhone 真机签名安装验收。
- 本轮仅详情页主/副图双击轮换与1/2副图槽位，VOL独立保留，双副图互斥。服务器、真实交易与自动止盈止损未改、未部署、未真实下单。隔离分支保持独立；回滚为已交付上一版 e12d3c251eadb4fb6a2d81e02aad1548dca2450e。文档提交不冒充已验收打包源码。



## 2026-12-22 14:56 — 真机双击换图闪屏修复（候选）

- 3.644.2 真机反馈“ 不行。会闪屏 ”。用户提供18.93秒/30fps录屏；0.667秒、13.100秒、15.100秒等画面清楚显示旧副图先消失，主图临时加高，然后创建空白新副图再恢复，非手机性能结论。仅修复该切换绘制生命周期，不改 Vela 上游补丁、检查器或既有工作流、Swift/行情/交易、服务端及其它页面。
- 采用 Vela 公共 IndicatorHandle ready/moveTo 与既有 pane 高度 API：保留旧图，新 Pine 指标在官方 price-pane 路由先准备，首次输出 ready 时换入原槽位同一渲染事务再移除旧图；原生指标同一流程，VOL和另一槽位不动，错误保留旧图并报告。无新增手势、指标计算、缓存、行情传输或服务端逻辑。
- 真实 Chromium 1500根K线复现原版3帧非正常布局，修复后连续9次主图、上下副图、原生与Pine互换及实时 tail 测试共176帧，0异常布局/空白帧，主图高度、右轴宽度和可视范围不变、VOL不动。Node桥测试、静态owner scope、architecture boundary、client baseline、chart engine、trade client全通过。
- 源码 6ddd9f03485be97d6a650cb6f89f8fa8684d857a，本地验证树 1017fb8e99316422eb04decf9490587a535f36aa 一致；回滚为已交付3.644.2实际打包源码 118a5e5f95d8ff9e8aba8f103597788dcffcf13e。当前独立分支候选，未构建新IPA，WebKit/完整iPhone模拟器和真机视觉回归仍待验证。无实盘调用、未部署。

## 2026-12-22 15:55 — 双击轮换闪屏修正版 3.645.1 交付完成

- 用户在15:00授权“允许，验收后构建”。独立分支 feature/vela-indicator-cycle-20261222，构建入口 bf0fab583ac1e29fc248ba54554dd53bae3536b7；精确打包源码 d9a38b8f6194a793b548421621d6235c0b6c3ad7，运行修复源码 6ddd9f03485be97d6a650cb6f89f8fa8684d857a。[Actions 50996043783](https://github.com/huangenxu-prog/Futures/actions/runs/50996043783) 第一次运行成功，源码冻结/架构门禁、Vela、Swift、Chromium/WebKit数值及逐帧稳定性、16项iPhone模拟器回归、设备归档及打包上传全部通过。
- Artifact 17524521669，ZIP SHA256 04339b273eaa5edee98e9d1fc92b23103022b253a3843ff8509931b346857b3a；未签名IPA 5843043字节，SHA256 3a20f13ac85f2ff8ae3640a3b3c2ac18adaa0245fe7924ffb5efe2269ce3660e。核对 Info.plist 版本3.645.1/build645.1、bundle com.huangenxu.futures、QIHUI_SOURCE_COMMIT 精确匹配；实际附件15:55已提交用户私人会话。真机闪屏是否消除仍待用户安装确认。
- 仅修复指标替换帧稳定性，VOL原有独立开关和位置不变。未改交易、服务端、Swift及Vela上游补丁，未部署、未合并、未真实下单。回滚至上一交付精确源码 118a5e5f95d8ff9e8aba8f103597788dcffcf13e。本记录为文档提交，不冒充已验收的打包源码。
- 15:58 用户安装后真机反馈“完美 哈哈哈”，闪屏修正版获得用户验收；未进行真实交易或生产部署验收。保留原3.645.1成品，不触发新构建。

## 2026-12-22 18:53 — 个人期汇品种显示与预热名单精简（源码候选）

- 用户明确授权中金所四股指 IC/IF/IH/IM 仅停止预热、仍显示，20个品种（CFFEX.T/TF/TL/TS；CZCE.CY/JR/PF/PM/RI/WH/ZC；DCE.bb/fb/lg/rr；GFEX.pd/pt；SHFE.ad/op/wr）不预热并从行情首页自选、全部、排行、搜索及市场洞察隐藏；保留其实际 SDK 目录、直接按需 K 线、交易账户、既有持仓、委托及历史成交。用户明确回复“对。 就当这17个不存在 哈哈哈”，随后追加“61 钯、63 铂、70 铝合金 也不要。屏蔽”。基准/回滚为已验收3.645.1源码 d9a38b8f6194a793b548421621d6235c0b6c3ad7，分支文档基准 0e8d340d4e40405e8b30c095b9f8a118eb5dbd54。
- 18:37 生产真实健康接口89个主力、501组实时K线全ready、445组全市场预热（89×5）、无错误；行情服务 cgroup 1.63GiB。18:42实际目录89品种。候选69显示、65预热×五周期=325组（少120组，27%）；保留4股指行情及直接请求，不限制其它真实行情。此为预热序列数量，不冒充实际内存降幅。现存显式启动订阅、历史按需新增不改变；生产实际文件与配置仍待核对，未部署。
- 源码 a168de7045bc94de108e186b71bad3c407c1b9b4（树 be50db2ed468017ef9045e99fc52e9d818ac7d71，本地验证树一致）。仅客户端市场显示/自选预热、市场洞察筛选、现有行情网关自动预热准入名单；无交易代码、手势、图表、其他 SDK/HTTP 路由、检查器或工作流改动。新增 DEBUG 隔离模拟器验收和实际89品种专项测试；所有原断言保留。固定TqSdk 3.10.6/FastAPI 0.135.1下市场、K线恢复、切换、报价增量、历史序列回归130 passed，专项6 passed；owner_scope、architecture boundary、client baseline、chart engine、trade client 全通过。Linux无Xcode，模拟器验收尚未运行，未授权IPA构建及生产部署；现有3.645.1原始成品不变。
- 下一步：只有用户明示授权后才对本候选发起原完整验收与IPA构建；生产行情服务需先确认当前文件/启动配置、无持仓或委托时独立授权重启与实际内存复测，交易服务不动。此文档提交不是打包源码。


## 2026-12-22 19:06 — 自选优先、全市场三周期预热（仅服务端候选）

- 用户明确授权“那就这样愉快决定。自选不变， 非自选里的。就预热15 30 日。三个周期。”、“嗯 对  自选里的 就要预热”。保持客户端既有自选触发及 /v1/cache/warm 的5、15、30、60分钟和日线不变，固定交割月、已有显式启动配置、按需K线、24排除品种、目录与交易均不改。全市场主力预热常量独立改为30、15分钟和日线。已订阅序列由既有SDK会话保留，不额外实现退订或缓存。90品种-24=66主力候选×3=198组基础预热，另计自选补齐、显式启动和真实访问。
- 18:57上一品种过滤补丁由用户在腾讯云非交易时段执行，实际运行文件与仓库版本不同，因此只做精确锚点补丁；备份 /var/backups/qihui-market-20261222-185742.py，交易PID2975031不变。18:59真实接口349/349就绪，330主力预热、errors=0、目录90品种871合约；行情cgroup内存1672→406.8 MiB，暂减1265.4MiB（重启清空旧缓存，不将全部降幅归因于预热）。本轮服务器尚未更新，用户锁定现行文件blob 25e373a6a0b8aa524cdcb732fd7ce677f956f692。
- 精确运行候选 2e1af20c2db59a2f6a2071cc90bf5899ad12aafd，树 6c89d3237e3ffac1db03f499d3afe16fb34c5480（本地实测树一致），基准/回滚741dd87fc8d9505a7c5aabf2e102acce8c278e5a。仅 market.py、相关回归测试与授权清单；完整锁定依赖市场测试130 passed（67.06s），含89品种195组三周期、自选五周期补齐和重复去重、固定月自选、非自选5分钟直接请求、排除品种直接请求。架构边界、owner scope、client baseline、chart engine、trade client均通过。无UI、交易路径、门禁、工作流改动；不需要新IPA。
- 上一客户端精简版经用户授权启动独立Actions 51039557220，冻结源码983ff83c2e6e828e1d47794b005de0fefc4a057d，目前未交付。它不包含本次服务端常量调整，但完全兼容。继续原完整验收，不重跑、不修改打包源码；生产另由用户执行单一常量精确补丁。


## 2026-12-22 19:17 — 腾讯云分层预热及旧回测预览停用验收

- 19:07用户在非交易时段执行经校验的单一预热常量补丁，成功标记 QH_TIERED_PREWARM_OK。原生产文件blob 25e373a6a0b8aa524cdcb732fd7ce677f956f692，备份 /var/backups/qihui-market-tiered-20261222-190725.py；仅行情服务重启，交易PID 2975031不变。未覆盖生产其余源码、未改变交易、策略、目录及自选5周期入口。
- 真实健康接口19:09:55：219/219就绪、198主力基础预热、1 SDK会话、0错误；19:17:15：291/291就绪、198主力预热、1会话、0错误，行情服务 cgroup 313.4MiB。非自选三周期66×3=198，新增实际自选/访问订阅后仍就绪。上一轮18:59曾349/349就绪，但19:01:21出现SDK待处理协程销毁/GeneratorExit，19:07前349组报错；日志未证明根因，本轮近10分钟验证无错误，不宣称永久稳定。
- 19:16用户明确授权仅停止旧独立预览服务 qihui-backtest-preview（127.0.0.1:18096，昨日12:39最后访问）；执行成功，备份 /var/backups/qihui-backtest-preview-20261222-191634，程序和数据库未删除。正式回测 PWA 8096（今天17:10仍访问）、策略引擎8097、交易、行情仍active，PID依次2280044、2852117、2975031、3320585。
- 整机可用内存由18:35的884MiB升至19:16的2.4GiB；行情以精确值1753509888字节=1672.3MiB下调至313.4MiB。初始501组追踪、445主力预热→291组追踪、198主力预热，前后均0错误。重启释放既有缓存且停用旧预览，不将所有内存降低归因于缩减预热。夜盘真实压力与长期运行仍待观察。
- 本轮运行候选 2e1af20c2db59a2f6a2071cc90bf5899ad12aafd，固定依赖130项通过；实际服务仅精确小补丁，未改变客户端打包。品种显示IPA仍由独立Actions 51039557220验收，冻结源码983ff83c2e6e828e1d47794b005de0fefc4a057d；未新增IPA构建、未修改工作流或门禁。



## 2026-12-22 20:39 — 价格轴左滑进入交易（源码候选）

- 用户明确选择“允许，按左滑方案”：仅现有右价格轴触控松手分支及其唯一精确哈希；竖直翻页保持原阈值/方向，右滑留空，主副图/长按/双击/多指与胶囊原位置和操作不变。左滑仅复用既有 openTrade()，按当前精确合约进入交易，不下单，不触及账户、服务端、指标、交易执行或当前IPA。
- 基准/回滚：15e0a7a6f0fa1178aeac3c5cf13cb6c9e6a88b33。运行候选 60920da67b7149034795e87216fa99075fbbd128，实际树 46aacae661ff32b76d99b3a33a2b32a9894890cf，本地检测提交794fb2ba011c4a7a185eff403e2b7679eca4f832的树逐字相同。只修改已授权的现有补丁（固定Vela 0.11.4），精确哈希9ba03c667200fd279a84de0c4a92b40a90219f7a→3dac626bf5c5e32639c6c3a4b0b0f58b617fba9b，工作流与其余门禁没有修改。
- 本地原生Vela补丁完整复现、构建、17项相关回归、真实Chromium 390px/48px价轴导航事件、桥接专项、owner scope、architecture、client baseline、chart engines和trade client校验均通过。全Vela 3967/3968通过，唯一旧drawing settings panel测试5s超时，完全相同未修改基准的独立测试亦18/19、同项超时；不降低阈值，不宣称全量通过。Linux缺WebKit系统依赖且无iOS Xcode，已添加真实iPhone模拟器专项测试，WebKit/模拟器/真机待验收。
- 构建/部署：未发起新IPA、未动生产。此前独立冻结源码983ff83c2e6e828e1d47794b005de0fefc4a057d的Actions 51039557220与本候选分开。用户后续还提出缩小胶囊的视觉设计，当前仅方案讨论，未改变胶囊布局或指标位置。



## 2026-12-22 20:46 — 单圈小胶囊与左滑交易合并验收

- 用户定稿：“那就这么干”“啥都不变 就是改了圈圈”，以及“前面的ipa的基础上。就新增： 价格签左滑 进入交易。 然后 胶囊变了圈圈”；明确选择“允许，直接验收构建新版”。指标位置不挪，保留原点击功能与展开/收起动画、中心锚点，收起30pt原生Liquid Glass、展开132×34pt，三个44×44pt热区；同一17pt空心细线圆始终不换x；原指标与交易图标、弹窗及回调不改。仅ImmersiveInterface.swift、相关尺寸断言及两份授权/客户端基线变更，不改行情服务、交易执行或其他页面。
- 本轮源码0080ecab9b07848d51e26468a0593d373d03b57e，树b5b294ff04e9af34659e1dfb9c92765003c6d4e2，本地已核验d28a8931fbd37652dcae7e27191d012a67db0d29的树相同；回滚到774a9054f9fd22a8fa27dc58d263c0b096a7a3c3保留左滑但恢复原胶囊。owner scope、architecture、chart engine、client baseline、trade client本地通过，iOS编译、WebKit、模拟器和真机仍待验收。
- 原品种精简Actions 51039557220第二轮原全屏测试通过、首页菜单testHomeMoreMenuUnderRefresh和原首页交易入口testHomeEntriesAndImmediateSheet失败，未归档、未出IPA。旧候选停止重复构建，不降低断言，不擅改这两个非本次交互模块。
- 用户明确批准新增固定版本的一次性验收入口：触发1332b0e00f7fe92ecab97ae9a1f4431d0b7819f0，Actions 51060934380已排队，拟打包3.647.1。保留旧精简版原验收项目及其冻结架构检查，在新批准的补丁固定哈希边界之后逐提交审查；全服务端、真实浏览器及原全量模拟器测试，新增testPriceAxisLeftSwipeTradeEntry。只有全部通过才构建原始未签名IPA，实际文件SHA、版本及真机另验。无服务器部署。此文档不冒充冻结运行源码。


## 2026-12-23 01:52 — 原指标交互恢复版 3.648.4 已交付

- 用户最终选择恢复原交互，取消主副图双击指标轮换，保留 Vela 原生双击放大/恢复；勾选即可显示，主图可叠加、副图数量不限制。价格标签左滑进入既有交易页、上下翻页、单圈玻璃胶囊及原菜单保留。不改交易执行、行情服务器或其他模块。
- 冻结源码 `594fed90f40903d62fc8b63c327973aad807d414`，tree `dd1f3c6f3695ca8dcec5fbde080df7f131a3301f`；分支 `feature/vela-indicator-cycle-20261222`。打包触发 `951bf54a960b793371b0089eb87293450dd7c3b4` 与冻结源码仅一次性工作流不同。原价轴与小胶囊源码 `0080ecab9b07848d51e26468a0593d373d03b57e` 可作为恢复前行为参考，不作为最终交付。
- 确切同源码 Actions 51103937843/job 157806176582 的架构、11个聚焦Vela测试文件、Swift模型迁移、Chromium/WebKit 数值与交互通过。9个聚焦 iPhone 模拟器回归通过8项（包括左滑交易、上下翻页、绘图、指标、图表输入）。唯一 testImmersiveFullBottomChart 在15秒等待超时，随后日志证实有效K线范围且布局几何不变；用户01:20明确要求不再重验未改布局。未宣称9项全部通过。此前同服务器源码130项通过；不重复无关测试。
- 新打包 Actions 51121498479/job 157868035690 全部成功，核验前次证据并编译锁定资源、归档、包内容校验。Artifact 17574434111，IPA 5,835,451 bytes，`CFBundleIdentifier=com.huangenxu.futures`，`CFBundleShortVersionString=3.648.4`，`CFBundleVersion=648.4`，`QIHUI_SOURCE_COMMIT=594fed90f40903d62fc8b63c327973aad807d414`；ZIP与原IPA均二次校验，IPA SHA256 `d414330010c24c7561eac94213c3e628020f46bc145bbba8577a6a8f77ac272c`。
- 01:52 已交付未签名原IPA；所有者签名及真机验收尚未完成。未合并正式分支、未部署服务器、未执行真实交易。此前3.647.5/3.648.2失败候选不交付，3.648.3单项复验候选已被用户决定取代。此文档记录交付，不改变冻结源码或触发构建。


## 2026-12-23 10:14 — 价签双击指标面板与工具面板精简（候选）

- 基准：已交付 3.648.4 的记录提交 `9e45e71681b90e0a7a35e4a6d32a4271ad783cfa`，分支 feature/vela-indicator-cycle-20261222。原 IPA 保留，回滚点为上述基准。
- 所有者明确选择价格签双击直接打开原指标选择面板（不论指标是否全部关闭），不要改 Vela 原生指标菜单，注释停用胶囊，保留原实现便于回滚；右上角六项工具宽190pt、高44pt，功能顺序不变。10:14 允许本轮精准验收并构建，授权仅更新现有价轴补丁精确哈希及一次性工作流。
- 最小实现：原生 Vela 双击识别与价轴命中不变，现有右轴回调新增沉浸详情指标意图，桥接到现有 SwiftUI 快捷指标面板；不新增识别器、不触碰主副图双击放大、上下翻页、左滑交易、行情和交易服务。
- 测试：新增/修订直接涉及价轴双击和面板几何的测试；尚待专项 CI、iPhone 模拟器及归档。旧未改功能不重复验收；无生产部署或真实交易。最终源码 SHA、Actions、IPA 校验值在交付后追加。

### 10:16 补充：原快捷面板按主图和副图分组

- 同一交付候选，前一源码提交 `6740186a043ca8eec94b9dc99a3765dfab5d475f`。用户明确要求主图标签放一起、副图标签放一起、一个设置入口。只重排原面板，VOL列在副图组、长名称换行，计算及显示位置不变；专项测试包含两组、全关恢复及重启用。尚未构建。

## 2026-12-23 11:04 — 价格签双击指标版 3.649.1 已交付

- 用户确认沉浸详情价签双击打开原快捷指标面板，价签左滑交易与上下翻页、主副图双击放大、Vela原生菜单、计算和行情/交易服务不变；注释停用胶囊保留原实现，右上角六项工具190pt宽、44pt触控，原快捷指标主图/副图分组与唯一设置入口，VOL只调整菜单归类。10:18 设计预览已获认可。
- 冻结源码 `fc7ea1647c141a01e07525934dee123406814703`（tree `98633f7dd2424c0b8e7b28e7d6c4da5a06c442ad`），构建触发 `237cb6087f4fd3dc99bd602b46e8a227882eb0a0`，分支 feature/vela-indicator-cycle-20261222；前一改动提交 `6740186a043ca8eec94b9dc99a3765dfab5d475f`，回滚基准 `9e45e71681b90e0a7a35e4a6d32a4271ad783cfa`。一次性打包工作流不改变冻结源码。
- Actions [51226641946](https://github.com/huangenxu-prog/Futures/actions/runs/51226641946) / job 158229567435 全部成功：精确授权/架构检查、锁定Vela构建与原生双击定向单测、仅两项iPhone UI（testPriceAxisIndicatorMenu/testCompactDetailTools，包含主副图分组、全关恢复、重新勾选、隐藏胶囊及工具宽度和顺序），归档、包内容核验及上传。未复验未改且不受影响模块；真实设备待验。模拟器证据 Artifact 17620950429。
- IPA Artifact 17620814869 `Futures-price-axis-indicator-fc7ea164`；外ZIP SHA256 `54e6b6ed9adffa33f6867dabb45b49c1017bc0020531b41ea608c5887ebd46cd`。原始IPA 5,828,897 bytes，SHA256 `e6915a238aff2af8761f4841381e6a393573ccbf597f50205b27391320a03843`；两层ZIP完整，核对 Info.plist bundle `com.huangenxu.futures`、版本 `3.649.1`、构建 `649.1`、QIHUI_SOURCE_COMMIT 与冻结源码完全相符，未签名。
- 11:04 用户聊天交付单个原始 IPA，用户自行签名和真机验收。未改服务器、未合并正式分支、未执行真实交易。此处仅记录交付，文档提交不触发新构建。

## 2026-12-23 11:08 — 仅修复指标弹出位置（候选）

- 3.649.1 真机截图证明指标快捷面板错误从右上角工具按钮弹出，用户明确要求放下面，11:08 同意只验弹出位置并构建。基准 `a14afceb51f4ac04071887bacd42adf6cc0f92c5`，回滚点为同一已交付版本。
- 原胶囊仍注释停用；原快捷指标面板用 SwiftUI 原生 popover 锚定到原指标按钮下方区域的透明、不可交互锚点。去除页头工具菜单误挂的指标状态，原右上角六项工具与布局保持不变，主副图与价签手势、图表算法和服务器全部不变。
- 只增加底部锚定几何的单项 UI 验收，其他已通过测试不重复。复用 3.649.1 已验收 IPA 中完全相同的图表资源，校验源与包身份后归档新版，未部署服务器。构建结果、源码 SHA 和 IPA 校验值交付后补充。

## 2026-12-23 12:45 — 3.650.3 底部指标面板真机验收候选包已交付

- 11:08 用户授权仅修弹出位置；12:16 明确要求“你直接出”，不再等待模拟器。冻结源码 `5ae3f274a2af593e04bc8c924afe40f587230c39`（tree `09bc935fea0993ea864dcc3e8f2a1958c5869cf4`），回滚基准为 3.649.1 交付记录 `a14afceb51f4ac04071887bacd42adf6cc0f92c5`。
- 原专项 run 51234945098 attempt 1 源码范围/图表资源复用/模拟器编译成功，WebView 无法获取辅助功能层级，面板未检测到（testIndicatorPopoverBottomAnchor 第569行，未到位置断言）；attempt 2 不再作为交付依据。不能宣称模拟器或真机位置验收通过。仅按本次授权另设一次性真机候选包工作流，原正式门禁未变。
- 触发提交 `6ec4f7e7a1d8a282997b14a330a83c45d3fd6306`（tree `b50d3fb58a9ba000cbb2bd65ce8c0077a799fa6e`），分支 feature/vela-indicator-cycle-20261222；[Actions 51245423157](https://github.com/huangenxu-prog/Futures/actions/runs/51245423157) / job 158291722834 全部成功：精确授权和架构检查、复用经哈希验证的上一版图表资产、Release archive、未签名原始 IPA 核验及上传。此工作流不启动模拟器、不重复不相关的测试。
- Artifact 17626433758 `Futures-bottom-device-candidate-5ae3f274`，外ZIP SHA256 `a856c599474d359b7741310d3f3e2d28ce0ecbf2c8ff22c6c4f405d80c436e14`；原始 IPA 5,826,668 bytes，SHA256 `4619ff5bbe04c439b9b48f7538ea52ba14ff3d941b3c2b923a4c8c4811a28e67`。两层 ZIP 完整，Info.plist bundle com.huangenxu.futures、版本 3.650.3/构建 650.3、QIHUI_SOURCE_COMMIT 与冻结源码相符，未签名，acceptance-source 为 owner-authorized-device-candidate-ui-position-not-verified-unchanged-assets-verified。
- 12:45 在用户聊天交付单一 IPA；真机只需核实双击价签时面板从底部弹出，用户自行签名。其余 UI、手势、指标、交易、服务器不变；未部署、未合并正式分支、未执行交易。此处仅记录实际交付，不触发新构建。

## 2026-12-23 21:05 — 详情页原生跟手返回专项（候选）

- 以 3.650.3 已交付记录 `4b40dde5fe0551b56515cca2a4e074b6e7b6e858` 为正式开发基准与回滚点；用户明确要求直接改正式版，并授权仅当前详情页使用系统前缘交互式返回局部例外。非全屏返回，不接管 UINavigationController.delegate，不修改其他页面或 Vela。
- 现有20pt左缘 DragGesture 在 onEnded 才 dismiss，不是真正交互式返回。沿用原 UIPageViewController、SwiftUI NavigationStack，保留系统转场动画；仅在详情当前为栈顶且未被子页面覆盖时临时启用 interactivePopGestureRecognizer，单指横向右滑且无进行中转场/弹窗；离页恢复先前代理，不覆盖新页面UIKit状态。无系统边缘手势时保留原局部 fallback，不并行拦截图表。保留原点击返回、价签、原生图表手势、分页及订阅。
- NAV-01 新增精确授权块 blob `a26537924d4d54a270e8566133f383de55dfec07`；自测保证篡改、移动、重复及块外引用仍失败。只新增 iPhone testDetailInteractiveEdgeReturn，短慢拖动要求 UIKit 实际交互进度且取消、原合约和几何保持，近边缘内部平移不返回，完整侧滑及原点击返回；不跑其它不相关测试。编译、模拟器、真机尚待验证；未部署、未改交易。


## 2026-12-23 23:07 — 3.651.2 详情页原生跟手返回已交付（真机待验）

- 交付 `Qihui-3.651.2-unsigned.ipa`（Build 651.2；5,830,223 bytes；未签名）。SHA256：`19a0c25ab8c82c5e08feb9b693552e1f91121db359d8978b175c43f2e230f3e0`。已核对 ZIP 完整性、IPA 内部完整性、Bundle ID、版本及源码身份，并上传给用户。
- 交付源码 `c2f976be56e114567301c806ab873ecc35ad902b`，tree `ee30447c815f7f0cee7d2f5004e9b8e13dcc66b7`；构建触发 `3ebc1d26883ff908c10b18756bf3e1b3acddbccc`，tree `745faf9097bb1a7232bb050d4a7ca5f1972b7d16`。[Actions 51352184882](https://github.com/huangenxu-prog/Futures/actions/runs/51352184882)，job 158650397990，IPA artifact 17674156346，模拟器证据 artifact 17671739174，ZIP SHA256 `f012ba1a9281c41304b3695e1e44033bb8a2253f57b033dcb2ee7baf185a7c46`。
- 首轮 51340312602 在实际滑返进度/取消断言失败；录像发现首屏实际绘制与输入重叠。复测仅等待真正的可见图表数据并输出失败探针，原断言不降低；生产 InstrumentDetailView blob `5215ed0350ba012331fd50270865de1edc6812a1` 与首轮完全一致。复测 `testDetailInteractiveEdgeReturn` 1 项 0 失败：真实 UIKit 交互进度、短滑取消保留原合约和几何、图表近边缘内部拖动不返回、完整侧滑返回及原点击返回均通过。所有范围/架构检查及未改图表资产复用检查通过，未重复测试无关功能。
- 仅详情页局部导航例外，保留原 Vela、指标、价签、分页与订阅；服务器、交易未改动及未部署。用户真机体验尚待验证。上一交付回滚点 `4b40dde5fe0551b56515cca2a4e074b6e7b6e858`（3.650.3）。交付记录为文档更新，不触发新构建。



## 2026-12-24 00:08 — 详情页跟手返回边缘触点隔离专项（候选）
- 用户真机录屏逐帧匹配：PVC 滑返启动约 3.53–3.70 秒，整页标题平移约25录像像素时，图表平移约69像素（相对44像素）；焦煤同样出现小幅额外位移。源代码确认 3.651.2 隐藏原20pt fallback 时没有独立命中层，祖先系统 pop recognizer 与底层 WKWebView 可观察同次触点，且 Vela 原生 pan 启用。证据支持手势竞争，而非布局宽度变化；以专项真实输入记录验证修复。
- 用户明确授权查明并修复、构建。以 `431efe7f091286ddf45814fdab5220c163250b23` (3.651.2交付记录) 为基准及回滚点。只在现有 DetailNativeReturnPager 原授权块内恢复20pt透明原生命中层，祖先原生系统手势接收，图表区域内部不接管，离页移除；不新增手势或修改Vela。原生完成、取消、价格轴、图表面积、主副图、订阅和交易、服务器不变。
- NAV-01 精确块 blob `bb31d8da0408d2a139ffd3f4ad0381756d14bd8c`，不扩大原授权。新增专项断言：短滑的触点命中隔离层，真实 WebKit 指针/Touch 诊断不变，取消后真实 K 线可见范围及布局不变；紧邻隔离层的正常图表平移仍收到原始 WebKit 输入、真实可见范围变化，完整侧滑和原点击返回仍有效。不重复无关测试；编译/模拟器/真机尚待验证。


## 2026-12-24 09:07 — 3.652.2 详情页边缘触点隔离修复已交付（真机待验）

- 交付 `Qihui-3.652.2-unsigned.ipa`（Build 652.2，5,831,401 bytes，未签名）。IPA SHA256 `5f0d4cb408e9b25100229ad485d6961048e09e6c46421dfc36d644f10f0fb5fd`；独立核对外ZIP、内IPA完整性、Bundle ID `com.huangenxu.futures`、版本、源码身份、未签名状态并交付用户。
- 冻结源码 `1f306a5cd846a6f31187d84395f9609c613e6801`，tree `6d6b58c351cb94bb64464725e14d827987d51054`；触发 `367ba682ad690cb0d1f7f4dab551e55b4a1edaaa`，tree `d4934c50d075583dd8f933ee9d01f5c99bb8dfa9`。[Actions 51378386744](https://github.com/huangenxu-prog/Futures/actions/runs/51378386744)，首次 job 158741358152 在执行步骤前取消，获用户授权后同源重试 job 159050434000 全部成功；IPA artifact 17722453684，模拟器证据 17720593652，ZIP SHA256 `55e216bea6dc160240384cbade32a18b070f47b36804e4800fcd95d4e4a0b9a7`。
- 专项 `testDetailInteractiveEdgeReturn` 1项0失败（101.845s），真实交互返回/取消、边缘命中隔离、取消后可见范围和WebKit原始输入记录不变，20pt外图表实际可平移及输入控制、原点击返回均通过；原生转场不变。精确范围检查、未修改图表资源复用验证通过；未重复测试无关模块。验收状态 `owner-scope-detail-edge-isolation-only-passed-unchanged-assets-verified-device-not-tested`。
- 仅详情页原授权的边缘触点隔离，Vela、其他界面、交易和服务器不改、不部署。已交付但真机视觉效果须用户确认；上版回滚点 `431efe7f091286ddf45814fdab5220c163250b23`（3.651.2）。本次交付记录仅文档更新，不再触发构建。

## 2026-12-25 — 期汇产品精简五项（源码待推送，不构建）

- 基准/回滚点：`1a26238ecb4b53253046720cc9d5055cff3069b3`，已交付3.652.2。用户要求逐点提交、统一构建；前4项原本地临时目录失效，已在持续工作区恢复且逐个核对原运行源码blob一致。以下为新的本地实际提交。
- 第1项 `bad854aef037f19c42ce728d68b1c511b5117032`：自选自动跟随主力不显示标记，固定月份完全复用原6pt灰圈。当前月＋下个月红星优先，自选和交易持仓共用北京时间自然月提示，非精确平仓截止日。普通期货仅展示，不动交易和服务器。
- 第2项 `26c7514062ef67901ca178f48076080234ce3c95`：盈亏日历底部原盯市口径文字改为「仅汇总已记录日期 · 按实际平仓成交计盈亏」，其它全部不动。
- 第3项 `a53039005ccab8c8d92af592baaf0c91d6c5b154`：设置→交易连接→界面显示「显示期权入口」，默认开启；关闭只隐藏交易分类入口，保留正在查看或有SDK期权持仓/挂单的管理入口，不动交易权限或数据。
- 第4项 `605c09335c167ef272841838b67d77ddbba03bf7`：详情页只有既有行情流重连时显示橙色小字「重连中」，恢复即消失。正常和休市不展示额外状态；不计算延迟、不新增定时器或请求，不修改原重试和图表。
- 第5项 `a7367052d9c29655d2355d76dce0a24cff0eb03e`：交易页仅持仓合约名称长按0.8秒进对应普通期货详情，名称区域长按与短按互斥；短按名称/其他列仍选仓，选仓函数未改。通过既有精确行情查询与已有导航目的地，不改下单、持仓、手数、服务端或图表引擎。离页取消未完成的行情跳转。
- 用户拒绝最新价字号改动、扩大收藏热区、手势说明及CSV导出，未调整这些功能。
- 验收：本地全历史授权及5提交架构边界检查、图表引擎源和资源检查、diff校验全部通过；Linux无Swift编译器，日期自测和iOS专项交互未执行。后续授权构建前仅验收改动项，特别是短按选仓与长按互斥、准确月份、返回交易状态及重连提示恢复。未推送、未触发构建、未部署。

## 2026-12-25 01:25 — 第6项与六项统一交付授权

- 用户明确：「那你调整这6项目，构建吧！我授权你改！其他非授权的，不准改。这6项的调整，直接同意，直到你交付ipa。测试验收，非相关的，不要测试验收了。」同批仅六项，不改服务器、Vela/PineTS源码或交易逻辑。
- 第6项源码 `552f06f`，仅 ChartAssets/Vela/index.html 宿主 CSS 局部：隐藏原生图例折叠箭头及眼睛、设置、移动、删除操作；图例只读以保留原生名称和实时数值。使用锁定 Vela 0.11.4 已有 DOM 标志；未修改其源码/补丁/二进制。
- 专项测试准备 `adc92f5`：独立 Swift 交割年月自测（含跨年）；盈亏日历单句和圆圈样式静态检查；三个离线 iOS 专项（期权入口持久化、真实断线重连提示、持仓长按精确详情与短按互斥/返回状态），DEBUG fixture 无真实账户、token、endpoint或下单能力；仅重连专项观察窗口使用DEBUG参数。第6项真实 WebKit 图例可见性及原生拖动专项。Linux 工作区浏览器下载403，未宣称浏览器/模拟器通过。授权、架构、冻结基准、交易路径与图表引擎静态门禁已通过，待统一CI。
- 以已验收源码基准 `1a26238ecb4b53253046720cc9d5055cff3069b3` 为回滚点，复用3.652.2已核对Vela/PineTS资源字节，仅新详情CSS不同。新一次性入口绑定精准源码、白名单、原门禁，仅六项验收成功后构建一个未签名 IPA。保留3.652.2，未部署。


### Remote commit identity

The approved local changes were published through the authenticated GitHub Git-object API after CLI authentication was unavailable. All runtime and test file blob hashes and each original commit tree were verified byte-identical. Local development IDs in the notes above map to remote commits as follows:

- `bad854aef037f19c42ce728d68b1c511b5117032` → `7fa0cdcaa506764302986d83b1a5bb8ffe7ef74c`
- `26c7514062ef67901ca178f48076080234ce3c95` → `e220d31a6ade919723856878e9dced183aecede7`
- `a53039005ccab8c8d92af592baaf0c91d6c5b154` → `2181a3d86c50dd42ac3cf2a738b93c66708c95d0`
- `605c09335c167ef272841838b67d77ddbba03bf7` → `1b997dc7f6036d262e3cb53a631b427a534b85c6`
- `a7367052d9c29655d2355d76dce0a24cff0eb03e` → `2cd02f0aaf4031b039ad46b79a964a9da4834926`
- `75fa065b0c2286d29bfff7a4be3ef2ec935973b1` → `79dbd9800c4333e474d078bf1cd9999e23533cae`
- `552f06f8729c34e4658c1c270159a39901806fa3` → `fa02d8ff4094371ff9affeeeec4e873f70b6d64e`
- `adc92f5f5783e5faf424556401c33862074a1c3d` → `a01a921dccc4522c22a426800b3026b34448ca81`
- `dad8008f9026f6984077ca2fad12ddc59e018d03` → `15bf95ec9666f210cc4f9e9de00264f6a3440786`
- `6882d2c3235293e49cdae4a16f4e1a00e65dd0f3` → `8dd4fbbc06681a4789e96367712822d553e5d14e`


## 2026-12-25 10:04 — 期权入口显示补正（专项候选）
- 已交付 3.653.1 源码 `05563386644d18684fc4992ba5c6c56fc76c7ab3`，构建 51648877336 全部通过，IPA SHA256 `391978284b0050fa208af999ba2ae69c7063ce54aae39ea3662774ed5bc341a5`。真机确认偏好开关关闭，但原详情「期权」入口遗漏。
- 用户授权「允许，修复并构建」「放在常规里」。基准/回滚 `313fe56ca7bfb30d8d608d448b5300a2e7391026`；只移同一 AppStorage 开关至常规设置、联动沉浸/经典详情入口，不改交易逻辑或任何其他功能。当前候选实际 SHA 见 Git。
- 只验常规设置切换、详情两种布局、原交易页隐藏及恢复/持久化；保持原强制门禁，复用前版已验证资源。构建及真机待验，不部署。接管 ChatGPT Dot。

## 2026-12-25 19:40 — 两个详情页面精简（源码候选）
- 用户明确要求去掉「行情概览」「期限结构」。以已交付3.654.1源码 5a9a8088b930b59f2739ab4c4dc566ed4dde9274、分支头/回滚 3c9e04f8f0eae22052ad6dc2bb7a6ffa8e2b2237 为基准。候选SHA以Git提交为准。
- 沉浸详情共用工具菜单移除两入口，经典价格摘要原合并分析入口直接指向龙虎榜，保持原按钮尺寸。底层页面留作回退，无法由正式入口触发其专用分时与期限结构请求。既有龙虎榜、期权开关、画线、合约切换及其他UI、行情与交易全不动。
- 仅修改去掉功能的旧验收预期，保留其他断言；新增两种详情布局入口缺失且龙虎榜直达专项。Linux客户端基线、所有者范围与架构自检、入口静态核对通过；iOS专项/构建待用户授权；服务器未修改。

## 2026-12-25 19:47–19:51 — 浅色主题替换为经典版（源码候选）
- 基准/回滚 `3443bc521593678e4ef64353b1959f6df9286e9a`，两入口精简源码 `b7d93fff867eff2f541a9920ea7dee1baaf99bc2` 已进入 Actions 51780114258，尚无 IPA。新主题候选 SHA 见 Git。
- 用户明确要求浅色替换成「经典版」，包含原经典布局默认K线，不删除经典布局；同意深色永远纯黑、经典版永远深炭灰。经典精确复用原 dark 的全部界面颜色与默认涨红 #FF5B5B、跌青 #23C6C8、上涨空心/下跌实心；深色统一原沉浸黑白灰角色；两布局共用色板，主题含义一致但布局独立。旧浅色选择迁移，不继承旧浅色自定义。文华经典、深海蓝保持原样，无布局、手势、Vela资源、服务端和交易逻辑变更。
- 仅新增主题选择及 Vela 图表截图专项、更新纯 Swift 主题自测检查全角色一致、默认K线、旧选择迁移、独立覆盖。Linux 静态对照及现有门禁通过；Swift/iOS 真机未执行，新增构建待用户明确授权。

## 2026-12-25 19:54–19:56 — 双布局配色最后对齐（源码候选）
- 基准/回滚 `95728abf67c1225fe51be010b0c11ce868ef9454`，用户确认四主题以沉浸版为母本，新经典版为原经典布局深炭灰及原始默认K线。
- 经典布局深色首页顶、列头改用纯黑同沉浸版；文华经典合约名（含详情）从 #F0C010 改为原沉浸版普通文字 #F0F0F0；红绿涨跌和所有K线颜色不变。布局、手势、服务器及交易逻辑均未改。
- 仅主题颜色模型和首页背景调用链静态核对，补充纯Swift断言与经典深色/文华两张离线模拟器截图取证。尚未执行 iOS 专项，构建待授权；上轮两个功能精简构建 51780114258 正在进行。

## 2026-12-25 20:00 — 市场洞察退出正式入口（源码候选）
- 用户明确要求删除市场洞察。基准/回滚 `57d2e8e9ba8e321ae8637c212e137d5403e5a259`，已授权合并配色与两个详情入口的构建 51781578900 已触发。
- 经典、沉浸首页更多菜单删除市场洞察；移除唯一导航、状态与回调，保留底层页面及模型便于回滚，正式客户端不再挂载该页面启动额外分析。财经日历、设置、交易、行情排行及其他功能保留。服务器未动。
- 仅更新退役入口原测试预期与新增两布局入口缺失且财经日历仍可用专项。静态调用路径及门禁核对；iOS专项未执行，新范围构建待用户确认。

## 2026-12-25 20:42 — 最终合并版专项取证修正（测试代码）
- Actions 51782148956 / job 160083831260 / runtime source ebafb4438c96364597510495b94b0ab50308e62a：THEME_APPEARANCE_TEST_OK；testRetiredMarketInsightEntry、testRetiredOverviewAndTermEntries 均通过。testClassicPaletteReplacesLight 的主题选择及默认色设置截图已生成；详情测试在第641行 WKWebView 远端 AX 元素读取中断（kAXErrorServerNotFound / Interrupted by waiter），不是颜色模型断言失败。证据 artifact 17848288134，摘要 sha256:51f3a9b0c42bd4e2181e6b4cfcda38ef4be570e8e8d06bbea953d4e84399fc3b。
- 仅在该失败测试中，将 Vela viewport AX 读取改为真实模拟器屏幕像素验收：中央图表区域必须出现经典炭灰 #111318 和离线上涨K线红 #FF5B5B，限定 30 秒，成功/失败均保留截图；原四主题选择及经典深色、文华截图仍保留。两个已经通过的入口专项方法逐字节不变。产品源码、图表、行情、交易、服务端无改动。
- 基准/回滚 abb5b514cbd9ed646204b666815489bf1c0bcfbf。保留既有门禁，下一次仅重测失败主题专项及纯Swift默认值；另严格核验同一运行源码、原两入口专项通过的证据，不重复验收已通过模块。候选实际 SHA 见 Git。未构建 IPA、未验真机。

## 2026-12-27 19:48 — 经典详情、外盘及菜单精简（源码候选）
- 接管方 ChatGPT Dot；已交付基准/回滚源 3.659.1 `70f0a574aa7293a991ad359f75e8d50722ae82ad`（Actions 51789702282）。本轮源码候选 GitHub commit `7d88bf0b24d80482c59ed4a9c302c42b9495ea22`，前一批准提交 `30c2866ad3542921f5183cbec5401afbb5d88c77`；与本地验收提交 `bac0ed056c890334581327838b708e8d0f3041e4` 的 Git tree 完全一致。未改生产分支指针，未构建IPA，未升级服务端。
- 用户定稿经典详情顶部收藏、周期、指标、更多（19:48明确移除交易图标），更多仅龙虎榜、画线、合约切换；交易继续复用既有价轴滑动回调。取消底栏，底部三行盘口与报价全宽下沉。经典首页交易快捷入口删除，金融日历直达。两布局外盘入口及唯一导航、页面、联网调用删除，保留纯离线验收模型与共享指标。沉浸详情工具弹窗190→132点，仅收窄右侧空白，经典纯文字菜单108点；四套主题、国内行情、交易逻辑与Vela/PineTS资源均不变。
- 源码授权记录逐提交追加，已核对两提交实际 blob；本地 Git 树差异、架构边界、owner change scope、客户端基线、图表引擎资产、交易事件静态门禁通过。专项 XCTest 仅更新授权的菜单、布局及交易导航预期并补充收窄菜单宽度检查，尚未实际运行 iOS 模拟器/真机。Linux 无 Xcode，不能宣称已编译。现有工作流及检查器不改。构建、真机验收、正式合并待后续明确授权。

## 2026-12-27 20:48 — 经典详情专项验收及 3.660.1 IPA 交付
- 用户 19:51 特别要求详情页配色必须随四套主题，19:52 明确授权开干，19:54 指示「不涉及的地方，不用验收」。本轮实际构建源 `fcee250f0347e3ad6350dd2235e58e19a3cf67f0`（仅新增两项专项测试，本轮运行源码与 `7d88bf0b24d80482c59ed4a9c302c42b9495ea22` 一致），回滚 `70f0a574aa7293a991ad359f75e8d50722ae82ad` / 3.659.1；接管方 ChatGPT Dot。
- 仅授权内容：经典详情四图标、文字工具菜单、下沉盘口与原价轴滑动进交易；首页金融日历直达；两布局外盘移除；沉浸工具菜单缩窄；四套既有主题色共享，国内行情、交易底层及服务器未动。Actions 52104743584 / job 161113742489，交付分支 delivery/20261227-classic-refinement，触发 `70ccce01d8a38466e8877c82b17be488da5f662b`，所有步骤成功。源码范围、架构门禁和两项限定模拟器专项通过；四主题实际截图取证、经典首页日历和价轴交易导航、双版外盘入口消失、沉浸菜单宽度验证通过。复用原版已验证的 Vela/PineTS 资源，不跑无关功能验收，无真实交易。
- 未签名 IPA 3.660.1 (build 660.1), 5,732,932 bytes，SHA256 `81bad356f3ca4ce451890f1d5936d85e9981f4feac538e9881f5aca6be243e53`；artifact 17976262289，ZIP digest `f08add599345287dd9e6e9ecc6e3a8a55340c134f3f7ed3e082c5bd0fdd18d32`。核对 ZIP、IPA CRC、SHA256、bundle com.huangenxu.futures、版本及 QIHUI_SOURCE_COMMIT，20:48 已向用户交付原始IPA。未签名，真机实测待用户，服务器未部署，生产分支指针未动。

## 2026-12-27 20:56 — 真机底部成交量圆角与盘口分隔线色（专项候选）
- 本轮基线为已交付3.660.1源码 `fcee250f0347e3ad6350dd2235e58e19a3cf67f0`、交付记录分支头 `a82e47106b8bb6bac5edc1fcab327a59c6177073`。用户先明确右侧成交量向左移动，左侧忽略；后确认文华模式盘口线与图表网格色不一致，要求修正。源码候选 `c96da7c6d8b64bdaa54c5be8dc9fc8cec3f3c751`，先前一项提交 `d8321cc99f492016845ea9606c6e92afa8e9b946`；本地同树校验。
- 仅经典详情底部成交量右边距增加12pt（原5→17），底部高度、左侧、文字和值不变。中央主题模型按 Vela 已有 quietGridColor 计算经典详情独立盘口分隔线色：深色 #050505、经典 #16181D、文华 #251515、深海蓝 #182233；四主题动态选择、横竖分隔线一致，顶部、K线、指标、沉浸界面以及网络/服务器/交易全不动。
- 源码范围、架构、客户端基线、Vela资源、交易事件静态门禁通过。仅新增一个离线重点测试四主题实际盘口横线颜色、成交量右侧净距及截图；尚未运行iOS专项、未构建IPA、未部署。真机待验，构建待明确授权，回滚3.660.1。

## 2026-12-27 22:42 — 经典详情底部微调专项通过及 3.661.1 IPA 交付
- 用户于20:59明确授权「直接专项验收并构建」。锁定实际源码 `2c5a45eae044937167ec44c15a2a1e20a8bc36f3`，触发提交 `a852e770268f14241a60fd88ebb2dc07225dd513`，交付分支 delivery/20261227-classic-refinement；回滚为3.660.1源码 `fcee250f0347e3ad6350dd2235e58e19a3cf67f0`、交付记录 `a82e47106b8bb6bac5edc1fcab327a59c6177073`。
- 仅右侧成交量左移12pt、盘口横竖分隔线动态复用四主题网格色（深色 #050505、经典 #16181D、文华 #251515、深海蓝 #182233）。Actions 52112309776 / job 161137934440 全部成功。原门禁、锁定图表资源复用、四套主题模拟器像素及成交量净距专项通过，证据 artifact 17980061005。无关模块未验收，Vela/PineTS、国内行情、交易及服务器未修改。
- 未签名 IPA 3.661.1 (build 661.1)，5,732,728 bytes，SHA256 `cb3cff8fbf0814503f4bd11b2c52301eb1f599dadc4b08d87ea04e3f100d3628`；artifact 17980313918，ZIP digest `283e9836e0dcbf4becacd82b79bf7ae8ef923172a0a5aad935eef76abe30ba87`。独立核对外层ZIP、IPA CRC、SHA256、bundle com.huangenxu.futures、版本及 QIHUI_SOURCE_COMMIT；22:42 已交付原包。真机显示待用户确认，无生产分支更新，无服务器部署。

## 2026-12-28 15:34 — 天勤交易登录失效通知专项（源码候选）
- 接管 ChatGPT Dot；用户15:24:55明确选择「允许，专项修复通知展示」，仅真实天勤交易错误/登录通知展示。已交付3.661.1，准确远程交付记录与回滚点 `4c02986e7191cc2fa14ddffd9a5ecc6602d07f96`；本次远程运行源码 `7b29b3899dad32a11f4cc2ae68d4b5527284e73f`，本地同树验证 `be1b9724ac49ff30bf33f2c44f02ff708e5cd41a`，tree `b807e56f169f6a46863d10737b19fdccfa820b22`。
- 12-28 实盘取证：两笔烧碱买平4手1471已 SDK WebSocket send，均在约6ms内收到原生通知 `-20003 下单失败,下单连接未登录`；14:56:38收到 `320 已经重新连接到交易前置`，随后快期成交正常回流。仅透传这两个已证实的原生通知，复用已有 TqNotify→snapshot SSE 与4秒提示条；单独显示生命周期防止等待回报覆盖拒单，保留 原重连提醒。无订单ID不推断终态，其他通知仍按原规则。
- 用户随后提出日盘8:30、夜盘20:30开盘前硬登录，下午不重复。此项独立研究中，尚未实施、未扩大授权范围：3.10.6原始安装包公开 `TqAuth.login()` 和授权期查询，并无银河交易前置独立登录状态/公开重登方法；SDK原生连接自动恢复与交易前置状态不能混同。不得擅存服务端密码、强制重启、重报或撤单。
- 本地客户端61文件基线、交易事件静态契约、架构及所有者范围门禁、两项门禁自检、diff check通过；新增Swift真实错误/恢复/同帧/无关通知样本断言；当前环境无Swift编译器，Swift自检/真机未验，Actions未运行。只修改两运行文件，服务端、报撤单、登录行为、持仓、行情、资金、其他界面不动；未构建IPA、未部署，当前已安装仍3.661.1。

## 2026-12-28 15:52 — 开盘前交易SDK硬登录与状态展示（源码候选）
- 接管 ChatGPT Dot；用户15:29「开盘前半个小时，肯定要硬登录的」，15:30「下午不用」，15:37:43批准「允许，按这个范围研发」，仅内存凭据、两时段重建官方SDK、不自动操作委托、先验收不部署；15:38询问状态显示。远程基准/回滚 `cb1791e73cc6c60eba7e0f80a70ef9fe0364ab4b`，本次远程运行源码 `212ea38f139957f163d7605be3274d2efe6a8eab`，本地同树验证 `7e808f0533ab8298052cc5521065421d18316388`，tree `01d5da1e446196da93180bc8422676e8cfd3cb7e`。
- 新增授权的服务端会话生命周期：北京时间交易日08:30、20:30各一次，使用官方SDK日历核验，当天及次工作日可交易才安排夜盘（无法确认临时交易所夜盘调整，日历缺失跳过）。成功显式登录的SecretStr仅在当前会话进程内存保留，关闭/退出/替换/失败清除，不新增磁盘或日志凭据持久化。重登通过已存在SDK owner、TqAccount/TqAuth/TqApi及关闭流程，保留手机令牌；只在开盘前窗口内启动。先停止新指令准入并完成已接收指令，再从SDK真实订单集合验证无未结束/不明订单才关闭旧SDK，禁止并存SDK、自动报单、撤单、重放、伪造终态；预开盘窗口过期/前置失败立即停止本次调度并记录。客户端账户入口展示本次SDK初始化认证时间、最近原生前置通知、重登结果，不声称持续在线；保留原生-20003/320提示。服务端失败401带明确原因，重建进行中503而非会话替换。
- 锁定3.10.6原始官方PyPI wheel AST及源码：`TqAuth.login()`在TqApi构造中调用，`expire_datetime`是授权期限；TqAccount/TqApi无银河独立实时登录状态或公开单独重登方法。初始化完成只证明该次SDK认证/数据初始化，不证明交易前置当前可下单。`connect.py`原生重连保留req_login而不重播委托。`TqNotify.get_notifies()`沿原有通道透传，不增加通知消费队列或订单账本。
- 离线隔离SDK测试 `test_preopen_relogin.py` 5项与既有 `test_live_cutover.py` 27项，共32项通过（全部断言保留）；覆盖时间/交易日、保留同一令牌、临时准入503、旧owner关闭后新建、有未确认订单时跳过、失败清除凭据、显式退出不再登录、原生消息回流不猜测状态。新增Swift解码断言；本地架构、所有者授权、客户端61文件基线、交易静态契约、diff check通过。无Swift编译器，Swift运行/真机和真实银河连接未验证，Actions未运行。未构建IPA、未部署、无真实报撤单；期汇3.661.1仍为现行安装版本。后续独立授权构建和服务器部署，实盘状态需官方确认。

## 2026-12-28 19:30 — 个人配置云端备份（源码候选，构建获授权）
- 基准/回滚 `c4eb46d181ee416235f83edcdd967b48ca14dff3`，承接已交付3.662.1与已部署交易修复。用户19:26要求腾讯云读取全部配置（明确含账户资料），19:28/19:29明确授权云备份版构建。新增独立设置入口，CryptoKit AES-GCM 端侧加密个人偏好和钥匙串资料；高熵恢复码独立存储，服务端仅授权派生值和密文；条件写与上一版快照；恢复必须退出交易，凭据仅预填，不自动下单。无交易或行情逻辑改变，既有服务不动；上线前独立配置服务对接、真实旧版迁移与真机验证待完成。
- 专项服务端离线测试已通过（身份、无备份、拒绝明文、条件写、回读、回滚文件、权限、超限）；Swift加解密专项将由 macOS CI 执行，真机待验证。详细部署与迁移边界 `docs/ops/personal-cloud-backup.md`；无生产部署、真实账户测试或实际下单。不得删除旧版或声称旧版数据已迁移。

## 2026-12-28 19:58 个人配置云备份版 3.663.1 交付
- 远端精确源 `290eb8f5a7d8c8430d841763ba7a42f5fc519d3e`（本地等树验证 `ccedd0167dc4423ce0752201701fc410eb144d3c`），触发 `96338f039519af961fd2c44e9fb13ef1b44f43fe`；用户19:34:25明确允许推送原仓库并构建。Actions [52286758622](https://github.com/huangenxu-prog/Futures/actions/runs/52286758622) job 161700028097 全部成功，架构与范围、Swift 加密和独立服务专项通过；不重新验证未变化的交易和图表业务。未执行生产部署、真实账户或真实交易验证。
- 未签名 IPA `Futures-663.1-290eb8f5.ipa`（5767997 bytes），bundle `com.huangenxu.futures`，3.663.1 / 663.1，SHA256 `4d706ee862af7b2c083222c1326b4aec170ded6e143f7195f8e8ef14079c103c`，artifact 18048280812，外层 SHA256 `7939e0e8e6be16c6080248266d4abff200011de528b541665152ad13d6d905f4`。外内压缩包 CRC、源码指纹、验收清单、包标识核验成功，原始 IPA 已交付。
- 19:39 用户更换证书后成功打开662，截图确认天勤本次已认证（19:35:46），银河无独立回执，首次20:30重登待验。663真机恢复未验，腾讯云独立备份服务待部署；已要求用户先只读核查Nginx及8767端口，不删除原期汇。配置本地照旧读写，云端仅加密备份/恢复。不可声称现有用户配置已备份。

## 2026-12-28 20:17 — 云端同步简化（源码候选）
- 基准 `ac92105998f4c1f44528baf0e2bb95a1f3a44b61`。用户已安装663；20:09第一次部署因旧网关服务名不符无任何修改，第二次独立依赖成功、服务认证成功、Nginx语法正常，但 HTTPS 路由检查失败自动回滚；旧行情及交易服务未被命令重启，实际端口8765/8766仍由rebuild-market及trade监听。用户明确不要恢复码、要直接同步。取消单独恢复码与独立钥匙串项，复用已保存的私人交易网关访问凭据（新设备仅原密钥，无新增密码），本地数据照旧读写。App前台/配置变更自动同步，存在不同云端版本时不覆盖，恢复时只替换个人配置、需退出交易并主动登录。市场、交易、图表及SDK专业逻辑不动。
- 新增定向的一键部署脚本复用已校验的663服务源和独立依赖，不重装；服务以原交易网关凭据的分域派生令牌初始化，实际IP路由轮询验证、失败回滚；不输出任何凭据。未部署、未实际读取用户交易账户；服务端读取/写入专项原样保留，新增 Swift 凭据格式/大小写和配置相等检查，CI编译待验。真实恢复待用户设备。

## 2026-12-28 20:45 自动同步版 3.666.1 已交付
- 用户20:24指定“叫666”。精确源码 `c98b58cadc53a7d84f16709bb2baa31fbee82a8b`，本地等树 `dc006105a04fff3820bb691eae7806b75e99960b`，构建触发 `8cff84ceaea87b5f7083749f4c108c38cac14b25`，Actions [52294130472](https://github.com/huangenxu-prog/Futures/actions/runs/52294130472) job 161724654801 全部成功；变更范围、现有门禁、Swift加密与服务端备份测试通过，未实盘或生产部署。原CI IPA 3.664.1 / 664.1、5772812 bytes、SHA256 `d3f5b7985beb45bb79676f4d1cf7be7ffeadf91f32c052a986d5dc7e0c670f9f`，artifact 18051011677 外层 ZIP SHA256 `6b01065afdd562e94165c76908e8feb5256ddea660f810c6e45402f50561bbd1`。
- 按用户命名要求仅将已验未签名IPA Info.plist中 CFBundleShortVersionString 与 CFBundleVersion 改为3.666.1 / 666.1；全部其他ZIP entry、Mach-O、资源、路径、模式、压缩类型逐项一致，CRC通过，bundle `com.huangenxu.futures` 和源码commit均不变。交付 `Futures-666.1-c98b58ca.ipa`，5774993 bytes，SHA256 `43640a8b8fbc108911c00cbc3869d1366ffcff102af385121f00645129e84478`。明确不是原始CI包哈希，未重编译。20:45已交付原样重新打包的未签名IPA。
- 自动同步复用原私人交易网关密钥，无额外恢复码。本地数据读写不依赖云同步。已给出一键部署命令，精确源 `server/personal_config/deploy_existing.py` blob `fd6bfda7d1904fc80a4e3a5e16924b310e520067`、SHA256 `3e179ea3f64c6de81f0d7a33172a8d842dd3d332f468c465d7b4c5f0a2c55396`；复用上轮已装独立依赖，用户亲自部署，待实际首同步和恢复验证。
- 20:30重登日志：旧会话20:06:36正常结束，用户证实当时安装/退出；20:30:00无活动登录，任务跳过，20:30:09客户端自动初始化，20:30:10账户快照就绪。银河没有独立确认回执，不声称已接受真实订单；交易逻辑暂无改动，计划12/29 08:30正常状态复验。用户不愿再使用快期。

## 2026-12-29 14:45 — 第三方Pine行情数据面板（666.6源码候选）
- 基准/回滚：已交付3.666.1记录 ebe0da3e0c979be387d7a62b78c1a8232336b16b。接管方 ChatGPT Dot；用户14:35、14:37、14:38限定三项及四角，14:39:42授权修改、指定666.6，14:44:29明确改第三方指标、14:44:53拒绝内置。此前未推送本地内置候选弃用，本次从已交付远端基准独立重做。
- 仅把现有报价成交量、持仓量、日增仓通过Vela官方inputValues/setInputs提供给主动声明保留标题的第三方Pine公式；独立显示通道不纳入K线payload、不新增行情请求、缓存、交易、页面或内置指标，原始图表和SDK不动。公式 docs/indicators/live-quote-panel.pine 仅末根table，字号/位置/颜色可编辑。官方输入更新重新启动该公式会话，不影响其他公式；现价快照不是历史序列，禁止用于历史回测。用户关闭或删除指标即不传输该报价。
- Node 专项以已交付666.1的固定引擎实测四角及流式会话输入更新，未改变用户参数；桥接模拟隔离、缺失值检查通过。Swift/iPhone真机待CI及安装验证。只验新增内容及原架构门禁，未部署服务器或实盘。运行代码提交SHA由独立交付记录明确。

## 2026-12-29 16:01 — 第三方Pine行情数据面板 3.666.6 交付
- 分支 `delivery/20261227-classic-refinement`，精确源码 `f00cc8dec1249389845e2e857aa639e998179609`；初次 Actions 52468297880 失败、日志未生成，原因未确认。用户15:40要求重触发；仅工作流父提交校验更新，触发 `13fe8581f5af5d29cc8856060df47e4b86563636`，Actions [52474866807](https://github.com/huangenxu-prog/Futures/actions/runs/52474866807) / job 162335048449，全部成功；准确范围门禁、新报价接口专项、设备archive、IPA打包均通过。
- Artifact 18124549762 外层ZIP SHA256 `3fc8eb7290b9d51dd06ced305e2af3f9363d98b6d21c52812d9e64c0b4fa72ea`；内层原始未签名IPA同字节改名交付 `Futures-666.6-f00cc8de.ipa`，5776982 bytes，SHA256 `076b2bf558daa4c9a886650e1f560f45de7af7355ecc45ed72bcc9eaea97e717`，bundle `com.huangenxu.futures`，3.666.6 / 666.6，源码字段、外内CRC、资源及未内置Pine确认。16:01已通过私聊交付。
- 仅新增可自定义第三方指标实时成交量、持仓量、日增仓输入，不改原指标、交易、行情服务、图表引擎、不增加服务器部署。真机显示/真实银河登录/实盘交易未测试，用户自行安装验证。回滚基准为前一版已交付3.666.1。不合并生产分支。本条仅文档，不触发构建。

## 2026-12-31 19:54 — 价格轴改为横向缩放快捷入口（666.9 修正版）
- 基准/回滚 `8faa980de0eaa0718641d437fc400ce7ffba9585`，原 666.8 IPA SHA256 `46ec78393c2c74c75c6d32b585c071b938af765c5415099704c211e56126a06b`。19:41首次 666.9 （本地 362ba16e60506152617c4e7ef3a5c47878906ba3）尝试改纵向拉伸算法；用户19:46反馈不符合预期，本次弃用首个候选，以已确认的 666.8 重新应用原补丁。用户19:50提供快期二段录屏，核实价格签缩放实际改变可见K线根数、主副图同步，纵轴随范围自动适配。19:54明确授权仍叫666.9。
- `scripts/patch-vela-price-axis-viewport-zoom.py` 仅修改锁定 Vela 0.11.4 (`7486fe6bc1c99915ac10620d491eab029b211fbc`) 的 InputController touch 价格轴分支；抽取已有时间轴原生缩放逻辑而不改变公式和时间轴行为，右端点保持原位；实际滑动开始恢复自动纵轴，后续移动只调 barSpacing 和原 rightOffset。保留既有价格签横滑、双击菜单、分隔线、双指、绘图区跟手翻页、左滑返回、鼠标和滚轮。未改变 Swift 原生程序、PineTS、行情交易或服务器。
- 仅重新编译 Vela 并用 666.8 的原生二进制重新打包，按用户要求不跑自动化测试、不部署、不触发CI。实际真机表现由用户验证；未推送远端，保留旧版回滚。


## 2026-12-31 20:30 — 666.9 扩大缩小范围（真机候选）
- 基准为用户已认可的 666.9 快期式修正版 `030780753b62931da4d5a95235590e3622394a96`，IPA SHA256 `20e1abe4fd442686400f450881b71ebc499be559bc67507898d805774b673b83`。用户20:21确认双指与价签均达缩小极限，比较快期、同花顺和文华；20:30明确授权仅改下限 0.5→0.2 CSS px，版本仍666.9。
- 一处运行代码常量补丁 `scripts/patch-vela-min-bar-spacing.py`，原生 ViewportState.MIN_BAR_SPACING 0.5→0.2；图表宽度相同的理论可见根数可增加约2.5倍，实际取决于数据量、绘图宽度与渲染，不承诺一屏恰好1500根。默认200、历史1500、不增加行情请求，沿用已认可的价签拖动和原缩放公式，不改变原生程序、PineTS、行情交易与其他手势。
- 本地仅重编译 Vela，复用已交付的 666.9 原生二进制；无需自动化测试，用户自行真机验收，未触发CI、未部署、未推送。回滚上一修正版。

## 2027-01-01 09:21 — 指标数值独立显示（源码候选）
- 基准/回滚：用户验收666.9 483ca652d8323f61c95bea1222b34a722b462188；用户09:17:46要求移植第2项，09:19:53确认“那就只2”。Vela 0.11.4 锁定不变；仅移植 0.11.13 上游 ea44b90aef483ba4aa5ab53510e55089b1352af2 中图例数值独立可见性相关代码，忽略同提交中行情缓存与计算竞争修复。原生 UI 仍使用现有指标管理，新增折叠“指标数值”开关，使用稳定的 VelaStudy ID 保存到现有 ChartDisplaySettings；旧配置默认显示。绘制、名称、价格轴、十字线、行情交易及计算逻辑不变。JS 仅调用官方回移 API，显示偏好变化不重建指标。
- 补丁对现行666.9引擎源码的 git apply --check 成功。已记录授权与完整前后 blob，尚未提交/推送/编译/自动化测试。既有门禁禁止未登记上游补丁，须由用户明确授权后仅精确批准相关补丁；当前未改门禁。实际 IPA 尚未生成，真机待授权构建后由用户验收。源候选以工作区差异为准，不冒充源码提交或构建成功。

## 2027-01-01 09:25 — 666.10 个人体验包获准构建
- 用户选择“允许，构建给我体验”，随后明确“不用自动化测试”“我人肉测试”。仅精确登记三份已授权补丁的 blob（前两份保留已验收的666.9价格轴/最大缩小范围，不是新增功能），其他门禁不变。上游源编译成功；独立 iPhone 体验包待单独的构建工作流，不运行功能、模拟器或回归测试。生产分支、服务器、真实交易不变。
- 远端体验候选以 666.8 远端8faa980为父提交，合并已验收的本地0307807/483ca652两个缩放补丁及此次显示开关；远端授权 ledger 一条记录覆盖精确的完整运行差异，保留远端既有全部历史。旧666.9 IPA保留，尚未经真机验收的666.10不是正式发布版。
