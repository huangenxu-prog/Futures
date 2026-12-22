# 期汇 Futures 开发记录（持续更新）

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

- test 基准 `f9dd00d956423e11101ccec671bb67270d4ba411`；所有者 myssh 输出 exit=0。六交易所七周期42组全部有样本，共12142根重叠K线，报告字段差异0、缺值0、共同时间区间内单方独有时间戳0、JSON重复时间戳0，交易所前缀与周期标识检查通过；见 `docs/production-baseline/2026-11-29/CACHE_SAMPLE_02.json`。两轮累计比较15789根次（非去重总根数）。第二轮按文件大小抽样，不是全市场覆盖；未核验独立SDK/HTTP/客户端、区间外历史、SQLite重复记录或精确文件名身份。下一步只读 local=1 HTTP 传输及生产运行健康验证。不修改产品源码、架构、界面、功能、服务器或main，不部署、不重启、不下单。版本及构建号不变。

## 34. 2026-11-29 生产统一K线异常诊断补丁准备

- test基准 `9485a39104c3690b3044262d99b2693991811968`。所有者通过myssh确认 local=1 白糖2701/300秒返回200根，36.1ms；两次健康检查统一模式、容量128、内存容量256、tracked38/ready0、connected=false、会话2286→2307、订阅72154→72868；过去30分钟267次统一K线Exception，日志显示WebSocket建连后反复异常；TqSdk 3.10.4、Python3.12。真实原因未确定。所有者明确同意仅加诊断日志并重启行情服务一次，不改变业务逻辑。准备 `docs/production-baseline/2026-11-29/apply_unified_diag.py`，限定生产原始SHA256，唯一锚点，语法编译后独占备份、原子替换，输出安全原因标签、栈文件/函数/行号、故障合约周期（若调用栈可定位）、已安装/跟踪数；不输出原始异常、源码行、任意局部变量或凭据。脚本不自动重启；所有者执行前尚未部署或实际验证。仅增加审计目录脚本与日志，不改产品运行代码、客户端、架构、功能、main或历史分支。原始生产归档保持不变。

## 35. 2026-11-29 生产本地HTTP与SQLite对拍通过

- 所有者已部署诊断补丁，SHA256 `1e0edb50fd9a2ff49265eba0fd11dd0cfc4a2f33a586b4e501c974c0e9c0f8bf`，原始备份成功，仅行情服务重启一次。0→17→37订阅；17及37均全部ready，SDK会话1次，未出现新诊断日志；历史异常根因未定位，待盘中验证，不人为增加压力。
- `docs/production-baseline/2026-11-29/HTTP_SQLITE_SAMPLE.json`：8组（6交易所、7周期），每组200根，合计1600根；DB前后稳定，全部精确匹配且合约周期标识正确。7组计时中位数3.2ms，范围3.0–40.9ms。服务器回环local=1接口，不证明独立行情来源正确或实时推送和客户端延迟。历史传输抽样验收通过，进入交易专项只读核查。
- 本提交仅归档业主提供的实测证据，不改变运行代码、界面或架构，不触发部署。

## 36. 2026-11-29 交易专项生产证据与离线验收准备

- 生产 trade_gateway.py SHA256 6105c5bd36449cc4892ccb2021f11b16031f04d71d553394637323c892815051 与归档一致；simulation / AUTO_LOGIN=0 / SDK_FIRST=0；无访问密钥403、无会话401。
- 用户提供历史聚合审计：97次order_attempt、6次cancel_attempt、103次command_result（200:100、422:2、503:1），1次等待超时（order_attempt在超时前11.5s，503结果在超时后18.513s），1次command_exception、2次session_exception；1990次核对最大冲突0，最后confirmed55/not_confirmed35；97个独立委托ID，重复ID0，持久化90条，超时ID匹配1条。未确认真实成交及差额原因，历史日志跨版本。无敏感原始数据。
- 准备 `docs/production-baseline/2026-11-29/audit_trade_offline.py`：原始生产源码指纹校验，非main执行，假对象/临时数据库测试，不调用SDK、不发送实际或模拟订单、不触碰生产数据库。明确区分现有保护与疑似缺陷，尚未运行。test仅增加验收脚本与日志，不修改运行代码、架构或界面。

## 37. 2026-11-29 生产交易离线缺陷复现与候选修复

- 用户执行原生产源码审计脚本：12通过、5失败（malformed_login_returns_400 AttributeError；unknown_position_not_flat、fractional_position_not_truncated、uncertain_order_not_success_from_placeholder、unstarted_timeout_not_left_executable 均AssertionError）。历史实际超时仅证实已开始的请求结果不确定；未开始超时风险是离线复现，不代表已发生实际迟到订单。
- 以原生产归档为基础生成 `docs/production-baseline/2026-11-29/trade_gateway_candidate.py`，仅修复非法登录JSON对象检查、未知/小数/负持仓拒绝发布、同ID不确定占位对象不得冒充本地成功、HTTP超时与worker领取原子协调（未领取则放弃，已领取保持未知）。保留生产单inflight限制、ALIVE撤单对象、平仓警告转发、200响应明确非broker ack、禁用定时重启。不覆盖现有test运行文件，不改main，不部署。
- `docs/production-baseline/2026-11-29/audit_trade_candidate.py` 校验当前生产原始SHA256，内嵌候选源码和18项离线测试；只写临时目录。强化未开始超时测试：实际执行worker但使用注入的假SDK，确认未调用insert_order；额外检查已开始超时保持不确定。尚未运行，待所有者执行。

## 38. 2026-11-29 生产交易最小修复候选离线验收通过

- 所有者执行已校验Git blob的audit_trade_candidate.py（raw下载超时，GitHub API下载49530字节成功）。实际候选SHA256 d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c。18项全部PASS，exit=0；原版12通过5失败，5项缺陷测试现通过，额外已开始超时未知状态测试通过。
- 此为模拟对象、临时数据库及假SDK验证，不是盘中真实SDK或客户端验收，不证明不同ID重复意图安全。候选未部署，生产交易源码仍保持上次核验版本；本次仅归档验收证据。部署与交易重启须另获所有者明确授权。保持现有界面、架构、单请求限制、撤单和平仓行为；不合并main。

## 39. 2026-11-29 正式模拟交易网关最小缺陷修复部署

- 所有者明确授权直接部署正式环境，执行原版/候选SHA256、脚本blob及simulation模式检查，备份原源码后原子替换；DEPLOY_OK d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c，exit=0。仅重启qihui-trade.service；MainPID592320，NRestarts0，active/running，无访问密钥snapshot返回403。原版备份路径见 TRADE_DEPLOYMENT.json。
- 18项离线通过及部署启动通过，不等于真实SDK交易流程、已认证快照或真机验收通过；后续先登录模拟账户核对数据，不触发实际交易。不同ID重复意图仍有局限；实时行情SDK异常根因仍未确认。
- 本提交仅归档部署证据，不覆盖test运行文件或合并main，不触发构建或其他部署。

## 40. 2026-11-29 行情重连根因追查与最小候选

- 历史PID491195日志：12:01:37错误预热批次HTTP400；12:01:44 DCE.m2701/900 SSE 200；12:01:54首次统一Exception；12:02:05 CZCE.SR2701/900 SSE 503（源码首帧等待11s，响应日志非请求起始）；SDK源码明确缺失合约可在_ensure_symbol_async抛普通Exception。CZCE四位月份不符合SDK文档；原supported_symbol只校验品种，release保留订阅，单异常可令全会话重连。高度可信假设，历史异常无栈/原文，不能宣称已证实原事故根因。
- 准备 `docs/production-baseline/2026-11-29/audit_market_missing_symbol.py`，仅从已部署诊断版指纹生成内存候选，不写生产、不连接SDK。执行真实安装SDK方法（合成缺失元数据），使用假SDK复现旧代码重复订阅；候选仅拒绝不合法CZCE具体代码，SDK明确单合约不存在时移除该合约的所有周期并临时阻止重新加入（300秒，最多max_series个；不针对超时/权限）。保留原统一会话重建、容量、缓存、界面和交易。尚未运行或部署；真实SDK/历史原因仍待证实。

## 41. 2026-11-29 按所有者指示撤回直接拒绝郑商所四位月份的候选方案

- 所有者明确要求兼容而非拒绝。旧fa656fd的拒绝候选未部署，不再使用。新 `docs/production-baseline/2026-11-29/audit_market_symbol_compat.py` 从现有诊断版SHA256生成候选，CZCE近期YYMM转换标准YMM，保留期权后缀及其他交易所。以北京时间当前年-1至+2作为近期范围，超范围不盲目折叠十年历史；保留K线HTTP/SSE原请求symbol响应标识，内部订阅/缓存统一，warm先转换去重再执行原已知合约验证；行情quote/options使用标准SDK代码，不改交易网关或客户端。真正不存在的单合约保护保留，超时/权限不隔离。9组离线测试含实际SDK方法摘取、旧故障复现、别名共享及假HTTP接口验证；尚未执行。未修改运行文件、main、服务器或架构。

## 42. 2026-11-29 郑商所代码兼容与重复重连防护候选离线验收

- 所有者执行已校验blob 975454d0218877f87289a62921fd38a65aefec7c，实际候选SHA256 0c8aee61f62d0a916814db87f01a496c665f4716f1aed7c4316c10b029295912，9组PASS、0失败、exit=0。真实安装SDK的缺失合约方法在合成元数据下抛普通Exception；旧网关在假SDK下连续两次订阅CZCE.SR2701失败并重连；候选兼容两种写法、同一订阅键，真正不存在的合约隔离后正常合约恢复，网络/权限异常不误删，HTTP入口模拟通过。
- 未部署；不将隔离复现等同于历史事故根因完全确认或真实SDK盘中验收。需授权后部署行情网关，保留诊断、缓存、原架构及交易网关；不改main或客户端。详见 MARKET_SYMBOL_COMPAT_RESULT.json。

## 43. 2026-11-29 正式行情网关合约兼容补丁部署

- 所有者明确授权部署。下载校验14048字节脚本，备份诊断版并原子替换；DEPLOY_OK 0c8aee61f62d0a916814db87f01a496c665f4716f1aed7c4316c10b029295912，exit=0。仅重启qihui-gateway.service，PID600931，NRestarts0，active/running；启动时tracked/ready/session/subscription均0，connected=false，报价84品种；容量128/256、历史长度1200不变。
- 9组离线已通过，正式服务启动验收通过；真实SDK双写法、缓存一致性、持续连接验收待完成。保留诊断日志，未改交易网关、界面、架构、main。备份及状态见 MARKET_SYMBOL_COMPAT_DEPLOYMENT.json。

## 44. 2026-11-29 正式行情网关郑商所双写法功能验收

- 所有者在生产本机使用鉴权HTTP /v1/klines，白糖CZCE.SR701及CZCE.SR2701，900秒/200根；BARS_EQUAL True，响应symbol分别保留原请求。初始tracked/ready/subscriptions30/30/30；标准写法后31/31/31；兼容写法后仍31/31/31。SDK会话始终1，connected=true，未增加别名订阅；功能验收通过。
- 周日静态行情快照验证，不等同于盘中SSE实时连续性、全部合约或长期稳定性验收；真正不存在合约的隔离在离线通过，生产未主动注入错误合约。历史故障根因高度可信但原始异常缺失，仍保留诊断。交易网关/客户端/main无变更，无需再重启。证据见 MARKET_SYMBOL_COMPAT_ACCEPTANCE.json。

## 45. 2026-11-29 正式运行源码对齐 test

- 按所有者继续整合授权：以原生产归档、已部署诊断补丁、已部署合约兼容补丁按顺序精确重建行情源码，逐段SHA256验证通过；交易直接使用已部署候选；local_history使用已核验生产原件。三个文件SHA256与生产提供的指纹一致，见 PRODUCTION_RUNTIME_SHA256SUMS。保留原归档及旧版本Git历史。
- 同步 server/market_gateway.py、server/trade_gateway.py、server/local_history.py；不修改任何App、Vendor、测试、工作流或部署入口；旧部署入口继续锁定。旧test交易队列测试包含未部署的多并发准入行为，历史行情测试包含旧SharedKlineHub预热/缓存语义，可能需要后续按真实生产合同区分，不能为测试引入未授权功能。此提交触发仓库现有CI（包含iOS构建），不是部署；CI结果尚待核查。main不变，未访问或重启生产。

## 46. 2026-11-29 正式源码同步后首轮CI及测试契约对齐

- 7d8b00e的iOS Build #46249044716、PR Build #46249049027全部成功（含冻结客户端基线）；Gateway #46249044723运行65项，59通过、5失败、1错误，后续步骤未执行。逐项复核：旧测试未设置真实历史确认时间、仅live尾巴不能当完整历史、旧Store.read不接受frame、近期未认证文件需区别于近期已认证短历史。修正这些测试的模拟及断言，增加生产UnifiedKlineHub别名共用订阅及ready generation保护测试。并将旧多并发准入测试对齐正式单inflight合同、保留真正队列满、未开始/已开始超时、持久意图核对；不恢复旧多并发代码。保留原测试于Git历史。
- 本提交只修改测试文件及日志，三份正式源码不动；未运行生产命令或修改客户端、工作流、部署入口。新CI结果待核验；测试模拟不证明真实SDK交易/盘中验收。

## 47. 2026-11-29 七周期预热及持仓契约回归、生产SSE验收准备

- test 先后提交 d26bfc4、4fc9854；行情核心67项通过，历史预热补齐7200秒有效期（沿用30/60分钟的12小时策略），8项通过；交易持仓数量拒绝布尔、负值和小数，冻结量保持整数或未知，恢复SHFE/INE今昨仓可平字段，新增容量异常输入回归。最终 Gateway Streaming Tests 46251402639 全部通过。上述为仓库变更，不是生产部署。
- PRODUCTION_RUNTIME_SHA256SUMS 仍记录已部署生产指纹，交易网关候选归档与此前同步版本一致；4fc9854的交易增量尚未部署，禁止把test当生产原件。行情网关、local_history及客户端未变。
- 新增只读审计脚本 audit_market_sse.py：核验生产三文件SHA256、现有统一SDK模式、单个已知合约本地HTTP与SSE首帧的完成K线交集，排除双方最后一根，报告覆盖/缺值/字段差异、短时心跳及更新、服务PID和SDK会话数。只读环回HTTP，复用现有网关，不直接创建SDK、不发委托、不部署、不重启；SSE请求会正常使用现有订阅机制。尚未在生产运行，休市无更新不算实时验收通过。main及运行代码不变。

## 48. 2026-11-29 正式行情 SSE 首帧与短时连接验收

- 所有者提供 audit_market_sse.py 实际生产输出：三份部署源码指纹全部匹配；白糖 CZCE.SR701、900秒、200根，已有订阅的服务器本机SSE首帧2.5ms；与local=1完成K线交集198根，七字段差异0、共同区间单方独有时间戳0、持仓量缺值0。48秒内4次心跳，1个完整帧、0个增量、0个行情变化；PID600931、SDK会话1、订阅及就绪31均不变，connected=true。RSS 330596→332176 KiB。
- 见 MARKET_SSE_ACCEPTANCE.json。首帧及短时连接抽样通过；周日无实时变化，盘中更新、冷启动、客户端/公网耗时、长期资源稳定性及已认证交易端到端仍待验证。不能由短时RSS推断无泄漏。仅归档实测证据，未修改任何运行源码、配置或部署状态，不重启、不下单、不合并main。

## 49. 2026-11-29 模拟交易真机双客户端对拍与撤单状态差异

- 所有者截图：资金、风险度及可见8笔成交方向/价格/手数/时间与天勤对照一致（资金显示精度不同）；瓶片2701买平7750一手未成，撤单后两端挂单消失、期汇可用资金恢复5.88元、平仓按钮恢复，天勤显示已撤，期汇显示终止；历史甲醇3155买开也存在相同状态差异。未获取真实原始SDK状态字段，未验证实盘或所有委托。
- 当前服务端order_state只认有限成功措辞；FINISHED不能直接等同已撤。新增只读audit_cancel_status.py，尝试从现有模拟SDK日志提取两笔委托的状态、数量、last_msg及确定性标志，限定日志范围、不输出账号/令牌、不登录SDK、不发送委托、不重启。日志可能未开启或无完整数据，尚未执行。先取得实际证据再调整状态映射，不擅自覆盖终态或改变业务逻辑。用户要求与天勤状态一致；main及产品代码未修改。

## 50. 2026-11-29 撤单终态日志首轮结果与证据补充

- 所有者执行 audit_cancel_status.py：1个SDK日志，MA701 3155买开及PR701 7750买平均FINISHED、原始1/剩余1、last_msg及三个判断属性日志输出null。此前真机天勤显示已撤；不能把日志字段缺失视为SDK运行时属性实际null，也不能将FINISHED剩余量直接作为撤单证据。官方Order定义见 https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.objs.html#tqsdk.objs.Order 。
- 补充只读 audit_cancel_evidence.py：同一订单生命周期ALIVE/FINISHED、交易所委托编号是否非空、消息字段是否存在、有效时间条件、现有本地审计撤单HTTP结果按精确ID本地关联；不输出委托ID或账户凭据。HTTP200只代表本地处理，不能独立证明撤单。脚本未执行；未修改运行源码、部署、重启或下单。

## 51. 2026-11-29 模拟委托撤销余量状态兼容修复

- 所有者第二轮日志：MA701、PR701 均有非空交易所单号、GFD、FINISHED、原始/剩余1/1、last_msg字段未出现、本地撤单结果200；PR701另有ALIVE→FINISHED记录。两笔均经快期客户端对照显示已撤。HTTP200不是柜台确认；日志缺失属性不等于运行时属性。官方文档仍只定义FINISHED为结束，未公开快期客户端精确显示算法。
- 仅针对模拟模式新增兼容映射：已获交易所单号、GFD、FINISHED且剩余量大于0、无消息、无明确错单/在线冲突，显示已撤或部分撤销；含义是接受过的委托剩余量已结束，不断言由谁主动撤单。保留原始状态及数量，不改SDK指令、交易准入、持仓、行情、实盘只读状态或客户端。其他未知原因及明确失败回报保守处理；这是一项根据实测样本推导的兼容规则，不声称覆盖所有快期状态。新增两笔真实字段形态和正反例离线测试，等待CI；生产未部署，仍需真机复验。

## 52. 2026-11-29 生产撤单显示最小候选准备

- test 基准 dd9efaeeefed2a2755d953b205f77c714ebb3a2b，Gateway Streaming Tests #46254158936 已通过。以实际已部署 trade_gateway_candidate.py（生产SHA256 d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c）为唯一基准，仅迁入 order_state/order_row 两函数，不迁入此前test冻结量及今昨仓增量。归档候选 trade_gateway_cancel_candidate.py；只读 audit_trade_cancel_candidate.py 在生产核对旧SHA256、模拟模式、唯一替换锚点、AST其他节点不变，并运行完整订单状态离线测试，输出候选SHA256。尚未在服务器执行，未部署、未重启、不下单；生产指纹记录保持不变。兼容规则是基于两笔真机样本的剩余量结束显示，并非天勤公开的精确算法。

## 53. 2026-11-29 撤单显示生产离线验收及部署授权

- 所有者生产只读审计：旧源码SHA256 d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c，5/5测试通过，候选SHA256 23279522cd878d473982e95986a82c40a36ca114384d658dc210a50a0f092a0e，PID 592320，simulation，未写入生产、未重启。所有者明确同意此次单独部署。
- 准备 deploy_trade_cancel_20261129.py：仅允许上述旧/新指纹，验证候选Git blob及AST非目标函数不变；备份、正常停止交易服务、原子替换、启动及本地未授权403检查，失败在可安全停止时回滚；行情服务不操作。由所有者在SSH执行，脚本尚未运行，生产指纹尚未更新。禁止在部署期间操作委托；成功后须重新登录并核对两笔历史状态。403仅证明HTTP及访问控制，不证明账户登录或真实状态已验收。

## 54. 2026-11-29 撤单显示补丁正式部署成功

- 所有者授权并执行部署脚本，输出 BACKUP_OK、DRAINED_STOP_OK 592320、DEPLOY_OK、EXIT=0。交易PID 592320→626308，生产交易源码SHA256 23279522cd878d473982e95986a82c40a36ca114384d658dc210a50a0f092a0e，与离线验收候选完全一致；行情PID 600931不变，未授权snapshot HTTP403，simulation。备份 /root/tq_test/server/trade_gateway.py.pre-cancel-20261129。
- 更新生产运行指纹，并归档 TRADE_CANCEL_DEPLOYMENT.json。生产交易准确源码为 trade_gateway_cancel_candidate.py，不等同test全量server/trade_gateway.py。仅服务启动和未授权访问验证通过，仍需所有者重新登录后对拍甲醇与瓶片历史撤单状态；不重新下单，不触发新部署。

## 55. 2026-11-29 撤单状态真机验收通过，专项冻结

- 所有者19:23截图：模拟账户已连接，瓶片2701 7750买平、甲醇2701 3155买开两笔历史委托均从终止改为已撤，手数1、成交0、剩余1不变，与此前天勤对照截图一致。其他可见已成委托及账户数据保持一致。
- 记录 TRADE_CANCEL_DEPLOYMENT.json 客户端验收通过（限上述历史样本），冻结本次生产状态兼容专项。不修改业务代码、不重启服务、不触发手动构建。尚未覆盖部署后的新增撤单、部分成交撤单、拒单、盘中实时及实盘行为，不据此宣布完整交易系统验收通过。

## 56. 2026-11-30 周末性能回归专项A/B

- 所有者报告全部周期缩放转圈、上下滑动卡顿、最新K线不如11月27日流畅。设备诊断P50 16.643ms/P95 37.686ms/P99 70.724ms/max 445.567ms，尾K模型耗时低、客户端排队峰值78.6ms；混合操作缺时间标记，不能证明单一根因。
- 明确授权恢复周五交互历史策略，不为自定义指标额外取历史。以 ba19c318bfad94f71b4d9070532ce9482a6def3f 为参考：恢复各周期历史数量、日期、SDK深度限制及加载停止条件，保留周末已知耗尽游标防重复探测；月线明确300根、100年宽松日期界限（此前默认值不适用月线）。仅撤销 a030975 新增的活动页并行archive预览，保留邻页localOnly轻量预览及SSE完整帧/不足时HTTP补齐、旧数据保护。未修改分页架构、图表渲染内核、指标或交易、服务端、回测历史。增加纯预算边界测试；尚需CI及真机对照。生产首帧修复不回滚。

## 57. 2026-11-30 性能回归诊断 V2

- 所有者真机反馈5917857历史限制及活动页预览回退未改善；IPA成功，分页UI测试因模拟器destination不存在未执行。新增仅主动开启采集时记录的翻页阶段及慢帧、pager refresh/host creation、chart init/appear/attach、指标重算、历史请求成功/失败/取消和返回数量。报告附app版本和构建号；阶段回调间隔不是实际GPU帧率。指标时序hook默认nil，停止采集后清除。不改变历史容量、订阅、指标计算、分页架构、交易及生产服务器。服务端序列转换计时尚未部署；客户端诊断需真机验证。

## 58. 2026-11-30 性能诊断V2编译修复

- IPA #46335816182 archive失败，KlineDiagnostics.swift:189 字符串插值内错误转义。将版本号及构建号先读取为局部变量再插值，其他诊断及业务行为不变。更新冻结源码指纹；新构建待验证。


## 59. 2026-12-02 全仓分支审计、开发记录补录与当前版本基准

- 上一记录第58节停留在 11月30日性能诊断编译修复。日志确有断档，本次按实际 Git 记录补录 105 条北京时间12月1日至12月2日的提交（11月30日北京时间晚间至本次切换的更早改动仍需核对历史记录，不虚构）。时间为 Git committer 时间，不是生产部署时间。
- 唯一开发分支 `rebuild/pinets-pilot`，最新已成功产品构建 `11ecf81b0290a50245ebc98a88363fd96c94c37e`；2.410 / 509.1；IPA 46795354668，artifact 15563517081；主题配置测试、只读资金回归46795354778通过；分页最新任务46795354660记录时 in_progress。回滚可用上一成功 IPA 153ec05（46793935575），但其分页测试也失败，不标记全量稳定。真机最终验收待完成。
- 12月1日：由原双图表切至 Vela 单引擎，移除旧生产图表/公式依赖；PineTS自定义公式与回测信号、通用指标设置、画线、历史、多周期、实时窗口、BRT元数据、紧凑坐标轴等逐步修复；具体 SHA 见下表。交易只读保证金预览、DCE估算候选与部署脚本区分；保证金/最大可开专项暂停。不得将 DCE 本地估算候选写为已经部署。
- 12月1日深夜回测：d5c2dd1 修复 chunked/无 Content-Length 误报413，c0fd08c 加入1001/8001根上传验收脚本；用户提供部署验收 BACKTEST_UPLOAD_DEPLOY_OK。Nginx /v1/backtest/run 精确 POST 路径 8m，用户执行后 HTTPS 200（服务器配置未入仓）。980df55 修复 Backtrader OCO撤单重复退出与平仓权益核对，用户提供 FAILED_SAMPLE_NOW_OK/TRADES 6/INITIAL 20000/FINAL 20450/四组ORDER_CANCEL_OK/HTTPS_STATUS 200/BACKTEST_ENGINE_FIX_OK；以上为历史用户报告，不是此次重新连接生产的证据。入场K线保护仍下一根激活，列为未完成。
- 12月2日：灰蓝主题、统一外观、HEX/色块、独立主题行情与K线、恢复默认、移除周期栏重复倒计时、移除图表可见署名与额外处理脚本；保留许可证文件。b7cb471 主题单元测试通过但 Swift 初始化访问权限导致 IPA 失败；153ec05 修复后 IPA 成功；11ecf81 统一有效颜色解析、期权K线样式、交易弹窗对比度、选中色与表单背景，增加测试及 CI 并发取消，509.1构建成功。尚未取得完整真机验收。旧分页测试153ec05失败9.6667pt > 7.3333pt，未解决。
- 23分支全量祖先核对及当前首轮 App 审计见 [CURRENT_DEVELOPMENT.md](CURRENT_DEVELOPMENT.md)。main 是祖先，test 有6个独有交易提交，其他分支中已包含者无需合并；分叉的旧实现不可整体覆盖。旧 main/PR#5 保持不变；本次只提交文档，不修改运行文件、服务器、账户或委托。后续每次提交必须追加日志，最终构建完成后补录实际版本、结果与部署状态。

### 59.1 Git 提交证据（北京时间 UTC+8，倒序；原提交说明，不等同验收）

| 时间 | 完整 SHA | 原始提交说明 |
|---|---|---|
| 2026-12-02 10:28:47 | [`11ecf81b0290a50245ebc98a88363fd96c94c37e`](https://github.com/huangenxu-prog/Futures/commit/11ecf81b0290a50245ebc98a88363fd96c94c37e) | Consolidate effective appearance palette and correct remaining theme inconsistencies |
| 2026-12-02 10:17:39 | [`153ec05d74c4c98c2fc79a293970c5de2f8f0f44`](https://github.com/huangenxu-prog/Futures/commit/153ec05d74c4c98c2fc79a293970c5de2f8f0f44) | Fix chart memberwise initializer access after theme preference integration |
| 2026-12-02 10:09:45 | [`b7cb471e89715b1e5637337c29a4290652a55b13`](https://github.com/huangenxu-prog/Futures/commit/b7cb471e89715b1e5637337c29a4290652a55b13) | Scope quote and candle appearance to each active theme |
| 2026-12-02 09:49:22 | [`0fecd9fb9cc0a1cc8b25fefc9d6ef5d4cf935a58`](https://github.com/huangenxu-prog/Futures/commit/0fecd9fb9cc0a1cc8b25fefc9d6ef5d4cf935a58) | Simplify personal chart display and remove redundant IPA post-processing |
| 2026-12-02 09:47:10 | [`0d09841acf1ab6f0397ccfa22c38926a81ca8dd1`](https://github.com/huangenxu-prog/Futures/commit/0d09841acf1ab6f0397ccfa22c38926a81ca8dd1) | Separate local personal chart display from public attribution defaults |
| 2026-12-02 09:42:43 | [`fc7bf013c44566e714f3ed700deec2ac262402ed`](https://github.com/huangenxu-prog/Futures/commit/fc7bf013c44566e714f3ed700deec2ac262402ed) | Improve theme tap targets and simplify visible Vela attribution |
| 2026-12-02 09:33:49 | [`d09699b4c9cd8c9b906ad3137c6a91f535b62ff5`](https://github.com/huangenxu-prog/Futures/commit/d09699b4c9cd8c9b906ad3137c6a91f535b62ff5) | Remove duplicate candle countdown from period toolbar |
| 2026-12-02 09:21:08 | [`e6e18d510e47a46947fa068812b332ec08d3a12a`](https://github.com/huangenxu-prog/Futures/commit/e6e18d510e47a46947fa068812b332ec08d3a12a) | Add precise HEX entry and live palette refresh for unified appearance |
| 2026-12-02 09:19:42 | [`af0dfefb3151231c1769d3ea4f0f1f343e347a4b`](https://github.com/huangenxu-prog/Futures/commit/af0dfefb3151231c1769d3ea4f0f1f343e347a4b) | Unify appearance settings with editable theme colors and default reset |
| 2026-12-02 09:09:30 | [`550679fcb28a37a922a2caf2670538d2af2180e9`](https://github.com/huangenxu-prog/Futures/commit/550679fcb28a37a922a2caf2670538d2af2180e9) | Replace pure gray appearance with owner-approved Blue Gray palette only |
| 2026-12-01 23:32:43 | [`980df55254eab91287b620e2112c4ab84e20c7fe`](https://github.com/huangenxu-prog/Futures/commit/980df55254eab91287b620e2112c4ab84e20c7fe) | Make position-reducing Backtrader OCO protection immediately cancellable and reconcile realized P&L |
| 2026-12-01 22:49:31 | [`c0fd08c81bdd2da2573cf3fbdc8c45d8140f43b4`](https://github.com/huangenxu-prog/Futures/commit/c0fd08c81bdd2da2573cf3fbdc8c45d8140f43b4) | Guarded upload-only deployment with 1001 and 8001 bar HTTP acceptance tests |
| 2026-12-01 22:48:41 | [`d5c2dd1dbb63ac9f738fd338bd7153e3be96fbf4`](https://github.com/huangenxu-prog/Futures/commit/d5c2dd1dbb63ac9f738fd338bd7153e3be96fbf4) | Accept bounded chunked backtest uploads without weakening authentication or size limit |
| 2026-12-01 21:21:31 | [`85f4370af471d90059acf22e7b8b471ba0419ac0`](https://github.com/huangenxu-prog/Futures/commit/85f4370af471d90059acf22e7b8b471ba0419ac0) | Prepare guarded incremental commodity margin deployment with cached calculation smoke test |
| 2026-12-01 21:20:56 | [`da6b90b5702ecbb5f6ef165410fbc52f88bbf0e5`](https://github.com/huangenxu-prog/Futures/commit/da6b90b5702ecbb5f6ef165410fbc52f88bbf0e5) | Replace DCE option seller preview with cached underlying margin and settlement-rule estimate |
| 2026-12-01 21:08:32 | [`af9d712e2c1dbaeed07fe9ea9d17471b38ae30d8`](https://github.com/huangenxu-prog/Futures/commit/af9d712e2c1dbaeed07fe9ea9d17471b38ae30d8) | Deploy option preview diagnostics incrementally on verified simulation gateway |
| 2026-12-01 21:04:52 | [`4fcb5114acedd2a9505b9fed22044c4d38d95e99`](https://github.com/huangenxu-prog/Futures/commit/4fcb5114acedd2a9505b9fed22044c4d38d95e99) | Import option quote timestamp dependencies and retain successful priced preview preference |
| 2026-12-01 21:04:18 | [`df025dc2ce6d226002b69b8931890653dc31a181`](https://github.com/huangenxu-prog/Futures/commit/df025dc2ce6d226002b69b8931890653dc31a181) | Diagnose option preview replies and compare fresh bid with SDK zero-price request |
| 2026-12-01 21:00:10 | [`343d8cb3ea7da9bc8f83b1e2de259cb47e433fa4`](https://github.com/huangenxu-prog/Futures/commit/343d8cb3ea7da9bc8f83b1e2de259cb47e433fa4) | Require causal BRT metadata reproduction and compare real Pine worker bands gradients labels |
| 2026-12-01 20:56:47 | [`5259f20cd3ee64e790bd9b59ec4b47a38144d922`](https://github.com/huangenxu-prog/Futures/commit/5259f20cd3ee64e790bd9b59ec4b47a38144d922) | Separate exact contract metadata from unavailable live market prices |
| 2026-12-01 20:55:39 | [`aed0fc5b14182c72163156ebfe2c5d47ce27b807`](https://github.com/huangenxu-prog/Futures/commit/aed0fc5b14182c72163156ebfe2c5d47ce27b807) | Populate simulation opening capacity from fresh nominal costs and available funds |
| 2026-12-01 20:46:54 | [`e5f72716b72b923c07289b5f0b66cedb78b08dd8`](https://github.com/huangenxu-prog/Futures/commit/e5f72716b72b923c07289b5f0b66cedb78b08dd8) | Restore exact contract metadata during quote outages and refresh Pine context on late metadata |
| 2026-12-01 20:33:42 | [`53b47df03e6e3ade5660689830344f545ebaafc9`](https://github.com/huangenxu-prog/Futures/commit/53b47df03e6e3ade5660689830344f545ebaafc9) | Accept successful Uvicorn SIGTERM only with fresh lifespan drain evidence |
| 2026-12-01 20:14:47 | [`efe78bd6d9813eb179210f229a572d2a6853043b`](https://github.com/huangenxu-prog/Futures/commit/efe78bd6d9813eb179210f229a572d2a6853043b) | Backport funding preview to deployed ledger-preserving gateway without changing order semantics |
| 2026-12-01 20:05:15 | [`0d4889a626b695486cca51b564768409b647b52a`](https://github.com/huangenxu-prog/Futures/commit/0d4889a626b695486cca51b564768409b647b52a) | Add guarded simulation-only funding gateway deployment and rollback |
| 2026-12-01 20:00:32 | [`d354822a5846f262148bfce739e5616ff77133a7`](https://github.com/huangenxu-prog/Futures/commit/d354822a5846f262148bfce739e5616ff77133a7) | Remove permanent crosshair reserve from compact chart axis and test narrow study panes |
| 2026-12-01 19:56:33 | [`3dec31cae3776c20cca5ab17b66ade9a6df33065`](https://github.com/huangenxu-prog/Futures/commit/3dec31cae3776c20cca5ab17b66ade9a6df33065) | Show a single opening funding amount for the selected option holding side |
| 2026-12-01 19:54:16 | [`5505961a060debd672b62660df1244c409cee098`](https://github.com/huangenxu-prog/Futures/commit/5505961a060debd672b62660df1244c409cee098) | Keep futures funding display single and respect selected holding direction |
| 2026-12-01 19:51:10 | [`21c0489c8d673bfd765e40b987725d1494c60dea`](https://github.com/huangenxu-prog/Futures/commit/21c0489c8d673bfd765e40b987725d1494c60dea) | Restore empty-position close-button price placeholder only |
| 2026-12-01 19:41:38 | [`e47bb4b1668c60f5048622d20b58de2e2f027335`](https://github.com/huangenxu-prog/Futures/commit/e47bb4b1668c60f5048622d20b58de2e2f027335) | Remove trailing blank line from generated Vela axis source |
| 2026-12-01 19:40:33 | [`c55c9ffbf600f79b63744905eaa29da88914296e`](https://github.com/huangenxu-prog/Futures/commit/c55c9ffbf600f79b63744905eaa29da88914296e) | Show opening funding for selected quantity without altering trading actions |
| 2026-12-01 19:39:30 | [`1c8e622d0ebd6cf51b5bbec12c41b8e54a1d391d`](https://github.com/huangenxu-prog/Futures/commit/1c8e622d0ebd6cf51b5bbec12c41b8e54a1d391d) | Add nonblocking read-only TqKq opening margin preview and contract tests |
| 2026-12-01 19:23:23 | [`3758973a84a789c104f167a1aba4aad91190e550`](https://github.com/huangenxu-prog/Futures/commit/3758973a84a789c104f167a1aba4aad91190e550) | Right-align compact price ticks and chips with shared measured gutter |
| 2026-12-01 19:17:11 | [`7858ae890c99135092df3ae681915f494c4cdaa4`](https://github.com/huangenxu-prog/Futures/commit/7858ae890c99135092df3ae681915f494c4cdaa4) | Cover shared study axis width and trigger Vela contract for source patches |
| 2026-12-01 19:16:24 | [`17fdf066e9d93ff3a525c2675ea04fbb033107a4`](https://github.com/huangenxu-prog/Futures/commit/17fdf066e9d93ff3a525c2675ea04fbb033107a4) | Reuse existing Vela clock import for adaptive axis |
| 2026-12-01 19:16:05 | [`6a2f5ae03966d9a09e94e2fe8a78aab39883b145`](https://github.com/huangenxu-prog/Futures/commit/6a2f5ae03966d9a09e94e2fe8a78aab39883b145) | Adapt compact Vela price gutter to formatted axis text |
| 2026-12-01 18:44:24 | [`649f9792f4a730c1b9105b0fdf51917e14885843`](https://github.com/huangenxu-prog/Futures/commit/649f9792f4a730c1b9105b0fdf51917e14885843) | Unify indicator settings in chart and load editable Pine inputs automatically |
| 2026-12-01 17:56:16 | [`69607a117fa41ff811054226628ac60fa0a35ed3`](https://github.com/huangenxu-prog/Futures/commit/69607a117fa41ff811054226628ac60fa0a35ed3) | Add one-tap full formula source copy to existing editor toolbar |
| 2026-12-01 17:43:57 | [`95e48403a9d23ba3c37f53bf8f55c61efd5b6d8c`](https://github.com/huangenxu-prog/Futures/commit/95e48403a9d23ba3c37f53bf8f55c61efd5b6d8c) | Correct Vela footer geometry regression and cover explicit quote change bases |
| 2026-12-01 17:32:02 | [`f5d292c67b372fb3c2c1b44370ccbbfc428e126c`](https://github.com/huangenxu-prog/Futures/commit/f5d292c67b372fb3c2c1b44370ccbbfc428e126c) | Add independently configurable rising and falling candle fills to pinned Vela |
| 2026-12-01 17:30:14 | [`7cdbcfdf7662ec7561b5e494329d62a19d05a47a`](https://github.com/huangenxu-prog/Futures/commit/7cdbcfdf7662ec7561b5e494329d62a19d05a47a) | Allow built-in MACD line and histogram color customization |
| 2026-12-01 16:33:44 | [`372c84cf0aad91e4bd4ce62811f6dc2028824d90`](https://github.com/huangenxu-prog/Futures/commit/372c84cf0aad91e4bd4ce62811f6dc2028824d90) | Use compact floating crosshair OHLC inspector and move legend up |
| 2026-12-01 16:18:44 | [`df8c3849354b9b18f0dd6958dcf85a3db80da293`](https://github.com/huangenxu-prog/Futures/commit/df8c3849354b9b18f0dd6958dcf85a3db80da293) | Simplify detail chrome: hide indicator tags, time strip and vertical grid |
| 2026-12-01 15:47:56 | [`a665a2b87282ec1112eca7889750663d3f8464a4`](https://github.com/huangenxu-prog/Futures/commit/a665a2b87282ec1112eca7889750663d3f8464a4) | Polish detail chart to approved compact unified-background design |
| 2026-12-01 14:40:20 | [`a567820bb010802d53f7d2d2083463e9e8245e1b`](https://github.com/huangenxu-prog/Futures/commit/a567820bb010802d53f7d2d2083463e9e8245e1b) | Add bounded cold versus ready SSE first-frame latency measurement |
| 2026-12-01 14:12:48 | [`8ca54923f1a2ed84fe3edff578a2d37d15cfd5cf`](https://github.com/huangenxu-prog/Futures/commit/8ca54923f1a2ed84fe3edff578a2d37d15cfd5cf) | Stage guarded live SDK dataframe versus publication diagnostic for observed market release |
| 2026-12-01 13:58:47 | [`e4c5acd17f3b3ec877cf3b77053b6c356af83b91`](https://github.com/huangenxu-prog/Futures/commit/e4c5acd17f3b3ec877cf3b77053b6c356af83b91) | Add read-only production quote and candle SSE alignment audit |
| 2026-12-01 13:47:18 | [`51b157d190edf91591fa14f80c61667e1f083924`](https://github.com/huangenxu-prog/Futures/commit/51b157d190edf91591fa14f80c61667e1f083924) | Keep live quote independent and accept authoritative same-candle gateway updates |
| 2026-12-01 13:39:15 | [`7ca539643ec0034c015ae5cbc12b3ba782ac4634`](https://github.com/huangenxu-prog/Futures/commit/7ca539643ec0034c015ae5cbc12b3ba782ac4634) | Add local personal chart appearance preference without changing public attribution default |
| 2026-12-01 13:33:50 | [`016ace79ec20185baf0b4872f55b7765df2900c0`](https://github.com/huangenxu-prog/Futures/commit/016ace79ec20185baf0b4872f55b7765df2900c0) | Restore compact Qihui chart chrome and generic custom indicator controls |
| 2026-12-01 13:11:48 | [`4625872719449c40425c3feefef962d6037edb74`](https://github.com/huangenxu-prog/Futures/commit/4625872719449c40425c3feefef962d6037edb74) | Reproduce device main and sub indicator jumps with actual native snapshot bridge |
| 2026-12-01 13:08:28 | [`8dc51fe1ea3da7798dc84e03aec924650b05309c`](https://github.com/huangenxu-prog/Futures/commit/8dc51fe1ea3da7798dc84e03aec924650b05309c) | Retain Vela study handles across JSON field ordering and test browser lifecycle |
| 2026-12-01 13:05:26 | [`8cb9507c692ea17a7c9fa8fdd97b22537ca97450`](https://github.com/huangenxu-prog/Futures/commit/8cb9507c692ea17a7c9fa8fdd97b22537ca97450) | Avoid renderer resets for study changes and exercise live BRT worker against actual chart |
| 2026-12-01 12:52:54 | [`16784b0ad4b58360288fe5a4157e402cb5e969e7`](https://github.com/huangenxu-prog/Futures/commit/16784b0ad4b58360288fe5a4157e402cb5e969e7) | Fix blank K-line initialization by using official renderer crosshair API |
| 2026-12-01 12:50:42 | [`f6cd74eb9f9f5902f3dafb398ebfba94fe709df1`](https://github.com/huangenxu-prog/Futures/commit/f6cd74eb9f9f5902f3dafb398ebfba94fe709df1) | Recover stalled chart initialization and verify real Vela first frame |
| 2026-12-01 12:42:14 | [`944ea01b42d85498b02f85fcf630ea1f3c87cf58`](https://github.com/huangenxu-prog/Futures/commit/944ea01b42d85498b02f85fcf630ea1f3c87cf58) | Use fully closed historical weekly fixtures and report exact assertion failures |
| 2026-12-01 12:39:49 | [`3330a28471543a4efa9eca857757fecb7f80cd1b`](https://github.com/huangenxu-prog/Futures/commit/3330a28471543a4efa9eca857757fecb7f80cd1b) | Run frozen pager regression against actual Vela viewport events on pilot branch |
| 2026-12-01 12:37:10 | [`9374d9154b1c104598d9094154e4d33b6898f401`](https://github.com/huangenxu-prog/Futures/commit/9374d9154b1c104598d9094154e4d33b6898f401) | Remove retired Pine chart scheduler and make pinned runtime downloads resilient |
| 2026-12-01 12:34:37 | [`4ad2b2187bd9cc496bfd9733b1ff28c0a1b0c30f`](https://github.com/huangenxu-prog/Futures/commit/4ad2b2187bd9cc496bfd9733b1ff28c0a1b0c30f) | Await Vela snapshot application through WebKit and remove duplicate queue |
| 2026-12-01 12:32:15 | [`ae55edec5efda90f7d3a8970670bf847e79a578f`](https://github.com/huangenxu-prog/Futures/commit/ae55edec5efda90f7d3a8970670bf847e79a578f) | Test actual shipped Vela Pine engine against independent numerical references |
| 2026-12-01 12:30:18 | [`5f8361f94c20155482ef040adfea33270e119343`](https://github.com/huangenxu-prog/Futures/commit/5f8361f94c20155482ef040adfea33270e119343) | Fix Vela study appearance preference keys and KDJ warmup |
| 2026-12-01 12:27:59 | [`21b22b3a5530eb6698e6b0a2275bd3c6e3c6f2fb`](https://github.com/huangenxu-prog/Futures/commit/21b22b3a5530eb6698e6b0a2275bd3c6e3c6f2fb) | Share bounded secondary Vela live streams with explicit foreground lifecycle |
| 2026-12-01 12:22:12 | [`ff3ef810ac6dd458851cfa4c68f752104b45bfe1`](https://github.com/huangenxu-prog/Futures/commit/ff3ef810ac6dd458851cfa4c68f752104b45bfe1) | Connect bounded secondary timeframe history through Vela data provider |
| 2026-12-01 12:19:53 | [`88c55595bf2e23a6a4f62b85eb60c2d8147a686c`](https://github.com/huangenxu-prog/Futures/commit/88c55595bf2e23a6a4f62b85eb60c2d8147a686c) | Retire standalone intraday chart and migrate saved indicator preferences |
| 2026-12-01 12:17:31 | [`abc1d35910ac1a1ec56ce1c4e695c2f23cee709b`](https://github.com/huangenxu-prog/Futures/commit/abc1d35910ac1a1ec56ce1c4e695c2f23cee709b) | Restore exact exchange open interest through Vela native indicator extension |
| 2026-12-01 11:34:48 | [`ed18884c794b43fd5ffa04e00f1215bf63f2b9f5`](https://github.com/huangenxu-prog/Futures/commit/ed18884c794b43fd5ffa04e00f1215bf63f2b9f5) | Persist Vela drawings by contract; simplify native indicator preview type checking |
| 2026-12-01 11:30:19 | [`352ca6af47faa8926e6649eecd8f198d81f464be`](https://github.com/huangenxu-prog/Futures/commit/352ca6af47faa8926e6649eecd8f198d81f464be) | Physically remove legacy chart engines, packages, assets and adapters; enforce Vela-only builds |
| 2026-12-01 11:25:58 | [`2435986b6693be9f3d99516aa69d4e83540fbaa3`](https://github.com/huangenxu-prog/Futures/commit/2435986b6693be9f3d99516aa69d4e83540fbaa3) | Use Vela native drawing toolbar and shared renderer for indicator previews |
| 2026-12-01 11:22:55 | [`4c1a1ddc81c23032c25dc2e887f7274c4243ec41`](https://github.com/huangenxu-prog/Futures/commit/4c1a1ddc81c23032c25dc2e887f7274c4243ec41) | Fix WKWebView history callback overload for Swift async task |
| 2026-12-01 11:22:20 | [`772d7c2a7528cee985dcbf590202f04253792f9d`](https://github.com/huangenxu-prog/Futures/commit/772d7c2a7528cee985dcbf590202f04253792f9d) | Unify Vela indicator management and wire native candle style; remove period settings entry |
| 2026-12-01 11:09:05 | [`33b78797b6c9a18007e7dc719a7e52d6622c2d50`](https://github.com/huangenxu-prog/Futures/commit/33b78797b6c9a18007e7dc719a7e52d6622c2d50) | Fix Vela historical range paging and isolate stale chart responses |
| 2026-12-01 11:09:02 | [`7bea46354cdfd73adaf708112134e5d20596c38a`](https://github.com/huangenxu-prog/Futures/commit/7bea46354cdfd73adaf708112134e5d20596c38a) | Add Vela history overlap and stale contract regression tests |
| 2026-12-01 11:06:41 | [`6279c739a9c7f27e2628b170ce2da89889ef6bed`](https://github.com/huangenxu-prog/Futures/commit/6279c739a9c7f27e2628b170ce2da89889ef6bed) | Route live chart and replay through official Vela Pine provider; remove engine picker |
| 2026-12-01 10:53:11 | [`6693cdb2f1c15521d3fa458187c647454c26b8bc`](https://github.com/huangenxu-prog/Futures/commit/6693cdb2f1c15521d3fa458187c647454c26b8bc) | Use self-contained official Vela browser bundles without installing conflicting peer dependencies |
| 2026-12-01 10:49:55 | [`daa848b2ea77d4675b76e2125bc396b66a67aedd`](https://github.com/huangenxu-prog/Futures/commit/daa848b2ea77d4675b76e2125bc396b66a67aedd) | Add isolated Vela official Pine worker chart demo and standalone unsigned IPA build |
| 2026-12-01 10:41:57 | [`6e170cf4c80cbef0e65638474f7f1d9d9e1e9b87`](https://github.com/huangenxu-prog/Futures/commit/6e170cf4c80cbef0e65638474f7f1d9d9e1e9b87) | Isolate Pine scheduling from live quotes and restore verified header price policy |
| 2026-12-01 10:36:25 | [`61228982e773b6f4c9ee8a1868c7295962bd2059`](https://github.com/huangenxu-prog/Futures/commit/61228982e773b6f4c9ee8a1868c7295962bd2059) | Use real same-contract quotes for period-independent detail header and diagnose separate K-line stream lag |
| 2026-12-01 10:16:18 | [`bc0afa6f661e3fe1dc258ef3236ec6e796d0108f`](https://github.com/huangenxu-prog/Futures/commit/bc0afa6f661e3fe1dc258ef3236ec6e796d0108f) | Enable daily and weekly Pine evaluation with conservative TqSdk trading-day boundaries |
| 2026-12-01 10:10:51 | [`51b6dc38d73879f0bdd37f4342d2c794c6d754b3`](https://github.com/huangenxu-prog/Futures/commit/51b6dc38d73879f0bdd37f4342d2c794c6d754b3) | Add Pine pane overlay and K-line attached placement with both native price scales |
| 2026-12-01 10:00:54 | [`cc086fa60ef4a867f64dbb264da304c90b95493c`](https://github.com/huangenxu-prog/Futures/commit/cc086fa60ef4a867f64dbb264da304c90b95493c) | Exclude Pine data-window-only values from CandleKit price autoscale; regress BRT at real price scale |
| 2026-12-01 09:41:30 | [`bc667c517047ba3e838120ba8204b3c4e037a95e`](https://github.com/huangenxu-prog/Futures/commit/bc667c517047ba3e838120ba8204b3c4e037a95e) | Remove Lua and TA-Lib from production source and package graph; retain pinned historical differential tests |
| 2026-12-01 09:35:27 | [`0d42e29fae9a27547f267005dd9393e00edc9de7`](https://github.com/huangenxu-prog/Futures/commit/0d42e29fae9a27547f267005dd9393e00edc9de7) | Remove legacy formula execution from chart hosts and migrate custom settings to Pine with backup |
| 2026-12-01 09:32:40 | [`3e28caf64fded80d8942df5cc288ecbf90881748`](https://github.com/huangenxu-prog/Futures/commit/3e28caf64fded80d8942df5cc288ecbf90881748) | Migrate strategy signal calculation to PineTS with timestamp-aligned outputs and preserve default EMA rule |
| 2026-12-01 09:28:52 | [`7801a5c01e4de2a2bd838b39b2b0c6fef516b3f5`](https://github.com/huangenxu-prog/Futures/commit/7801a5c01e4de2a2bd838b39b2b0c6fef516b3f5) | Move fixed averages off Lua and gate IPA on numerical parity against legacy formulas |
| 2026-12-01 09:25:36 | [`e9d3b8f0a3f921d5bb4416ace4b3e6c07678183c`](https://github.com/huangenxu-prog/Futures/commit/e9d3b8f0a3f921d5bb4416ace4b3e6c07678183c) | Activate verified native KDJ ATR SAR calculations and retain independent test-only TA-Lib reference |
| 2026-12-01 09:21:58 | [`47c40a00994f7877fb5e03c786905420f8be56db`](https://github.com/huangenxu-prog/Futures/commit/47c40a00994f7877fb5e03c786905420f8be56db) | Fix Swift unary operator tokenization and preserve EMA coefficient operation order |
| 2026-12-01 09:19:33 | [`75d5717824db1cb852b7351a0fa484aa9c9ec13c`](https://github.com/huangenxu-prog/Futures/commit/75d5717824db1cb852b7351a0fa484aa9c9ec13c) | Prepare native built-in numerical replacement and differential parity tests against TA-Lib |
| 2026-12-01 09:14:08 | [`51e7437a6f02ded6851a058257abd6c5304ed12f`](https://github.com/huangenxu-prog/Futures/commit/51e7437a6f02ded6851a058257abd6c5304ed12f) | Split TradingChart host view type checking and explicitly erase Pine indicator arrays |
| 2026-12-01 09:11:39 | [`b08d749b5642fdcc1b4fac3c0d195ff35f063ed3`](https://github.com/huangenxu-prog/Futures/commit/b08d749b5642fdcc1b4fac3c0d195ff35f063ed3) | Run pinned public Pine indicator numerical and signal regressions in CI |
| 2026-12-01 09:09:21 | [`8f7fb301b01333a1b1394dadec694d1b01ad94fd`](https://github.com/huangenxu-prog/Futures/commit/8f7fb301b01333a1b1394dadec694d1b01ad94fd) | Restore verified Work handoff patch for Pine editor, dual native chart integration and IPA workflow |
| 2026-12-01 08:49:39 | [`9b0af30c53292f0aa10823cfb793b9f7b755e849`](https://github.com/huangenxu-prog/Futures/commit/9b0af30c53292f0aa10823cfb793b9f7b755e849) | Reuse PineTS compiled programs and roll back plots before verified live tail updates |
| 2026-12-01 08:46:08 | [`45b336daefc1129e7accbd4f5a4419e88d0dc285`](https://github.com/huangenxu-prog/Futures/commit/45b336daefc1129e7accbd4f5a4419e88d0dc285) | Preserve Pine marker locations and verify every target coordinate |
| 2026-12-01 08:34:50 | [`816d3a0d007d4dad6caea3d125fd50eb21ea30cc`](https://github.com/huangenxu-prog/Futures/commit/816d3a0d007d4dad6caea3d125fd50eb21ea30cc) | Fix native shape text fallback and overlapping gradient culling; expose adapter diagnostics |
| 2026-12-01 08:32:25 | [`e9452d11f4104122bb5d6d37d62ce8276d58cb92`](https://github.com/huangenxu-prog/Futures/commit/e9452d11f4104122bb5d6d37d62ce8276d58cb92) | Extend TradingChart native drawing layer for generic Pine visual output and geometry tests |
| 2026-12-01 08:27:48 | [`4114ee62acb08a6769cbc6727149dde3915fdc94`](https://github.com/huangenxu-prog/Futures/commit/4114ee62acb08a6769cbc6727149dde3915fdc94) | Add production PineTS JavaScriptCore worker, resource packaging and coalescing scheduler |
| 2026-12-01 08:24:09 | [`0330a1d40f594773fea78d4e9af1f405a7965309`](https://github.com/huangenxu-prog/Futures/commit/0330a1d40f594773fea78d4e9af1f405a7965309) | Add owner-supplied BRT compatibility fixture and generic Pine source preamble and symbol metadata support |
| 2026-12-01 08:20:12 | [`a560ec58113b22ff36bc2fabdd0cd0f39fe89f6e`](https://github.com/huangenxu-prog/Futures/commit/a560ec58113b22ff36bc2fabdd0cd0f39fe89f6e) | Introduce shared native Pine drawing frame and verify dynamic gradient, markers and colors |
| 2026-12-01 08:17:39 | [`ed6bb8dfc8dc271f947fe62d789491f1916fe3f4`](https://github.com/huangenxu-prog/Futures/commit/ed6bb8dfc8dc271f947fe62d789491f1916fe3f4) | Provide UTF-8 TextEncoder compatibility for PineTS compiler budgets |
| 2026-12-01 08:10:51 | [`2aeeef29c4d3d5023472e5fb09f888f8b5d54a81`](https://github.com/huangenxu-prog/Futures/commit/2aeeef29c4d3d5023472e5fb09f888f8b5d54a81) | Adapt PineTS to offline JavaScriptCore host and enforce native Pine execution budgets |
| 2026-12-01 07:49:54 | [`e863542e49cb2ad239632fda19a44a81e1c4d3b8`](https://github.com/huangenxu-prog/Futures/commit/e863542e49cb2ad239632fda19a44a81e1c4d3b8) | Add pinned PineTS replacement contract probes for native chart signals and Apple JavaScriptCore |
| 2026-12-01 02:03:24 | [`bc61f7e283707ce8241fc11a6289304fcdd74cd4`](https://github.com/huangenxu-prog/Futures/commit/bc61f7e283707ce8241fc11a6289304fcdd74cd4) | Combine order-history lot columns into filled/ordered quantity |
| 2026-12-01 02:01:53 | [`e8236a5847f148c14e2a7adc6e3502dd6cfa516e`](https://github.com/huangenxu-prog/Futures/commit/e8236a5847f148c14e2a7adc6e3502dd6cfa516e) | Remove time column only from pending orders |
| 2026-12-01 01:41:13 | [`8ba5938ece800b222da2df5235b50679e7b59945`](https://github.com/huangenxu-prog/Futures/commit/8ba5938ece800b222da2df5235b50679e7b59945) | Keep trade layout stable during selected quote loading |
| 2026-12-01 01:07:38 | [`dfa326ae02ada30fdde386beba681f34a2ac924f`](https://github.com/huangenxu-prog/Futures/commit/dfa326ae02ada30fdde386beba681f34a2ac924f) | Hide redundant legends and price markers in indicator preview only |
| 2026-12-01 00:33:52 | [`3fed8695a3d34903ce5e92179184f47856affbdb`](https://github.com/huangenxu-prog/Futures/commit/3fed8695a3d34903ce5e92179184f47856affbdb) | Restore original trading record tables and append order time |


## 60. 2026-12-03 01:01（北京时间）三套固定主题与性能诊断归位

- 用户批准：原默认深色保留；柔白浅色（白底、近白灰顶部、低饱和蓝灰周期选中）；文华经典（暗灰底、金色品种、红涨绿跌报价、红/青K线、橙强调）。仅活动分支 `rebuild/pinets-pilot`，基准 `44b8481e216c378fed2060709ecc3b5f85a65671`。
- 取消灰蓝、纯黑、跟随系统入口及全局界面/行情调色；旧自定义界面和行情键保留但不生效。旧主题选择迁移为原默认深色；现有深色和浅色K线覆盖值、空心/实心独立保存，文华使用新默认值。内置指标仅对未自定义的适用颜色做主题适配，用户公式与自定义指标颜色不改。
- 首页、详情页仅颜色变更，不调整原有字号、行高、列宽、图表、分页或数据处理；常规设置展开区底部保留按需性能诊断，开始/停止采样与复制报告同一行。内存诊断逻辑不改，不自动启动、不上传。
- 本次源码提交触发原有分支 IPA CI；主题测试、桥接测试已更新但尚未实际执行。构建号、运行 ID、真机结果待核验。未部署服务器、未修改实盘/模拟交易、未合并 main/test。回滚基准为上述 HEAD。产品提交号以本条所在 Git commit 为准，不提前宣称构建或验收成功。


## 61. 2026-12-03 02:03（北京时间）文华白色参考图配色定稿

- 唯一开发分支 `rebuild/pinets-pilot`，基准 `63bbec44fe35026284064416f60698b4d1deec5b`。用户明确要求参照其文华浅色自选、甲醇详情截图，仅替换现有浅色主题，仍为三套主题。
- 参考图实测：白底 FFFFFF、顶部 F8F8F8、表头 F0F0F0、品种名称 414141、红 EA5458、绿 0F9363、周期橙 FC7F4D、详情合约金 D1981C。小字号强调色为较深橙 C65325，横网格 D0D0D0；保持现有网格几何、无新增竖线。默认浅色 MA/WMA 的相应短长线及 MACD DIFF/DEA 为深灰 303030、橙 F97503。已有均线/MACD/K线显式自定义颜色仍优先。
- 按前次讨论，三套主题的默认 MACD 正负柱及成交量柱跟随当前有效 K 线涨跌色，保留显式 MACD 自定义；同步参数编辑预览和颜色入口。指标计算表达式、周期及柱体样式不变。主题测试、Vela source 测试和 bridge 测试更新；CI 的独立 Swift 编译命令加入主题模型依赖。深色和文华暗色界面预设未改，性能诊断位置保持前版，分页、行情、交易、服务器均未改。
- 实际自动化及 IPA 结果待核验；未部署、未合并 main/test。回滚基准为上述 HEAD。本条所在源码提交为产品提交，构建/真机未核实不得标记成功。


## 62. 2026-12-03 期汇2.1成熟组件集成审计与轻量优化

- 唯一分支 `rebuild/pinets-pilot`；冻结基准 `8eb215aba65620df9c9d66faec8061f3af79b13a`。所有者明确批准 A01–A09 的限定范围，检测项不改产品源码、不得新增自研架构或依赖、不得升级组件、不得改变界面或业务规则。
- 产品代码仅三处：A02 OPI 官方 onBars 已同步发布当前持仓量映射时跳过桥接层重复补发（保留历史、纯持仓量修正 fallback）；A04 等值行情字典不重复赋值，SSE 接收、合并规则、身份保存、行情通知全部保留；A06 诊断报告显示 App 进程覆盖边界与未保留的帧间隔数量，不改采样频率/容量、入口、后台行为。
- A02 同一个新增回归套件在旧桥接上失败（实际4次累计发射、期望3次），在新桥接上通过。运行环境为隔离 V8（Node assert/fs/vm API 适配），使用候选及旧版真实源码；非正式 Node/Xcode/Vela WebView 真机测试。既有基准 IPA run 46935670923 通过 SSE 解析、窗口、指标、交易报价等步骤。候选 CI/IPA 尚待核实。
- A01 本地 Linux Swift JSONEncoder + Node 合成窗口采样，非 iPhone 或生产环境；A03 源码生命周期检查，不声称排除泄漏；A05 未确认可无风险合并的等价请求，不改交易；A07 失败日志数值与图标可访问区域几何高度吻合，未获外层工具栏真机 frame，不改分页/断言；A08 既有离线合同测试通过、物理网络恢复待真机。详情见 OPTIMIZATION_AUDIT_2026-12-03.md。
- A09 独立 Backtrader 专项：仓库锁定1.9.78.123，现有保护单在入场后下一根生效；官方 bracket 子单同样在后续 broker cycle 激活。仅记录测试矩阵和需确认的成交语义，不修改策略、broker、服务器或回测结果。详见 BACKTRADER_ENTRY_BAR_AUDIT_2026-12-03.md。未安装锁定依赖、未执行真实回测新用例。
- 回滚基准 `8eb215aba65620df9c9d66faec8061f3af79b13a`；只在本分支提交，不合并 main/test、不部署。保持三套主题、分页、交易、缓存、网络、公式、回测架构全部冻结。


## 63. 2026-12-06 五项指标及六项画线能力

- 用户批准11项：主图 SuperTrend、Pivot Points、VPVR，副图 ADX、ROC；平行通道、价格区间、多空仓位测算、黄金分割、文字。多空使用 Vela 同一 position 工具，通过目标在入场价上/下选择方向。默认不启用新指标，不改现有公式、布局、交易、服务端、依赖版本；不引入 VWAP、倒计时、图表类型切换。
- Vela 0.10.20 官方原生 SuperTrend/ADX/ROC/VPVR 及画线工具。枢轴点官方 UTC 日历桶与国内夜盘交易日不一致，故采用最小 qihui.pivot 适配，通过现有 Vela 数据口及 SDK 日线时间戳对齐上一实际日线 OHLC；未修改通用公式检查器。跨周期行情只在启用时请求；日周月图使用上一根真实 K 线。新交易日日线到达前可能暂留旧值，真实夜盘及节假日需验收。VPVR 为 K 线成交量分布估算；position 仅价差及盈亏比，不计算期货手数、保证金或实际账户风险，默认隐藏通用数量/金额标签。
- 基准及回滚点 `f7efd8bf25a7dbc58e210acd5051b79d91f27868`，仅 `rebuild/pinets-pilot`。更新 Swift 偏好迁移测试、bridge 回归与实际 bundle 浏览器专项；正式 CI/IPA、真机及生产数据未核验，不提前标记成功。


## 64. 2026-12-06 按需历史分页修复与统一5000根上限

- 用户真机 512.1 与513.1均出现向历史滑动不再加载。现场本机 HTTP/SSE 5/15分钟均200根、末根3366；512.1真机诊断各合约周期 SSE 每次200根、末根与报价一致、典型接收20–29ms。锁定 Vela 0.10.20 源码明确 `setMarket({bars})` 是原地增深官方接口；原桥接只被动响应 getBars，并且 count-bounded `to===first` 边界未触发加载。此次接入接近最左20根、向过去移动时的官方深度扩容；每次300根、上限5000，首次仍200；保留身份隔离、旧页去重、视口和指标，不重建引擎。回放、预览及非活动页面不得请求主图历史。无自然天数截断，短页不永久锁死；本机原35s历史超时对应JS40s。Vela实时增量可能在一次新K线时短暂越界，按官方depth-only裁剪到5000（同目标无操作时4999），非逐tick重建。
- 审计服务端：当前仓库 server/rebuild/market.py 的实时 SDK 1200根、HTTP/SSE 单次5–500根、history 单页5–300根、SDK深度500–8964及SQLite逐页按时间查询，与5000总量兼容，故不扩大服务端实时缓存或取消单页安全边界。历史归档缺页可能503，独立SDK冷查最长366日且受真实合约可用数据限制；服务端仓库月线period白名单未见2592000，不能承诺月线实际支持。生产现场仅验证过首帧，尚未验证16页、真实部署代码/归档深度；未部署或重启服务。跨周期公式请求1200及离线回测8964属于独立用途，未改。
- 新增 Swift 预算/滚动窗口测试、真实桥接边界/16页/5000上限回归、实际 Vela bundle 历史分页测试和服务端 SQLite+HTTP 5000根分页测试。候选真实桥接在隔离 V8 Node API 适配环境已通过，正式 Node/Swift/浏览器/服务端 CI 及真机待核验。上版新增指标浏览器测试 Real pivot model missing 仍为独立未解决事项；底栏既有UI测试失败未改。
- 唯一分支 rebuild/pinets-pilot，基准及回滚点 7674f59d940e21e253207c7865ce33a079c489e1。不改其他分支、UI布局、行情首屏、回测、交易、Vela/PineTS版本或服务端生产逻辑。详见 HISTORY_PAGING_AUDIT_2026-12-06.md。


## 65. 2026-12-06 合约误切换抑制及移除内置 SuperTrend

- 用户批准纵向100pt、纵横位移比2.5、起始方向锁定，保护横向拖动与双指缩放。UIKit原生无阈值交互分页停用（dataSource=nil及内层pan禁用），保持 UIPageViewController 容器、相邻页缓存及 setViewControllers 动画。WKWebView 独占图表区域触摸，原生辅助识别器只负责非WebView区域；避免两条路径重复切页。JS在首次12px有效位移锁定方向，拒绝横/斜向起步、短滑、多指、取消、画线工具及最大横向偏移超限；纵向≥100且严格大于最大横向偏移2.5倍。原生起步判方向，记录最大横向位移。不得宣称未经真机验证的交互效果。变更不调整页面几何、交易、行情传输或依赖。
- 用户追加要求仅删除本次内置SuperTrend：删除原生枚举、内置参数入口和study生成，旧版enabled/toolbarKinds采用已有rawValue过滤，丢弃仅两项内置色值。自定义Pine定义按UUID保留，不根据名称或source过滤、不清空公式设置、不换偏好存储key。新增同名SuperTrend自定义公式迁移测试，检查旧内置标识与自定义并存时只移除内置，自定义source/UUID/启用/toolbar/placement及参数模型保留。其他四项新增指标不动；上游Vela内置实现及PineTS ta.supertrend不删除。
- 514构建失败于锁定Vela GitHub源码抓取：fatal could not read Username / expected flush after ref listing（非已证实Swift编译失败）。真实浏览器同样准备阶段失败。Gateway Streaming Tests #177 已通过（含新增5000根分页测试）；隔离V8适配完整桥接测试含5000根和本次手势事件测试通过，真实Node、Swift、浏览器及iOS模拟器待CI。上次独立Pivot渲染问题仍未解决。新提交不升级依赖，不用未补丁的npm bundle冒充生产构建，不改生产服务器。


## 66. 2026-12-13 恢复统一研发记录及当前基准

- 本节为补录，不抹去原第1–65节历史。当前唯一授权开发分支为 `rebuild/ipad-adaptive`；本节、[CURRENT_DEVELOPMENT.md](CURRENT_DEVELOPMENT.md)、[AGENTS.md](../AGENTS.md) 与 [architecture-policy.md](architecture-policy.md) 的最新决定优先于旧分支及功能描述。其他分支不修改、不合并。
- 用户要求最大程度减少自研；TqSdk 行情/交易、Vela 图表/内置指标、PineTS 自定义指标；SwiftUI/UIKit 界面。回测已整体删除，禁止恢复；只保留必要衔接和用户明确指定的组件缺失能力。未经授权不构建、不部署、不真实交易。
- 已核实源码基准 `565ad64e0fad85f4be820f506c036282070350cb`：架构检查 [49063732046](https://github.com/huangenxu-prog/Futures/actions/runs/49063732046)、行情网关 [49063732043](https://github.com/huangenxu-prog/Futures/actions/runs/49063732043)、实盘交易契约 [49063732047](https://github.com/huangenxu-prog/Futures/actions/runs/49063732047) 均成功。前一提交 `5b2707eb80a9a28bd866de3d6d1d47d9811cc7c2` 的架构 [49063489644](https://github.com/huangenxu-prog/Futures/actions/runs/49063489644) 与行情网关 [49063489677](https://github.com/huangenxu-prog/Futures/actions/runs/49063489677) 均成功。
- 累计源码清理见架构决策文档 A01–A07、B05/B06/B10、D01/D02/D06、T20/C09 及回测残留、登录状态清理。新增 `5b2707eb` 删除订阅无效异常转发；`565ad64e` 删除重复 simulation_orders 赋值并使 IPA 包内显示版本不再固定 3.0，而按 3.<run_number>.<run_attempt> 编号；仍未实际构建验证该版本规则。
- 待完成：行情窗口/预热/恢复/快照、SSE、保证金私有协议与估算、交易时间、委托反馈、旧协议、历史分页、相邻页面缓存以及未授权功能逐行核查。生产实际部署和真机尚未核验，不能以 CI 替代。当前仅文档补录，回滚基准为上述源码提交；不更改 UI、业务代码、检查器或工作流，不构建 IPA、不部署、不真实交易。
- 12月7日至当前其他专项记录仍见 docs/ops、QUALITY_RELEASE_HANDOVER_20261207.md、日历专项文档；未逐一重新核验其部署和测试结果，不将其列为新验收。以下补录旧 pinets-pilot 基准至当前分支的45个 Git 提交（提交说明不等同测试通过；UTC 时间）。该范围不代表12月7日以来所有提交均已补录。

- 2026-12-12T12:13:38Z UTC | `497f26b45d0310a98503ba4a6e6761c2f96ae9e2` | Require explicit trade login after disconnection or session expiry
- 2026-12-12T12:15:27Z UTC | `c01b3ae128d8fca291364f171e05480891dc8071` | Enable universal device family and four display profiles
- 2026-12-12T12:16:12Z UTC | `1764c68fcba325b3afa2afc262e1ce0ada2f88c6` | Adapt chart header and term chart height, scale iPad market rows
- 2026-12-12T12:16:37Z UTC | `b92df8221e7e3e049fd27dfc3c7e9433ace157d4` | Keep landscape trade controls scrollable and preserve portrait layout
- 2026-12-12T12:17:37Z UTC | `0388f2ae53759eb695d74ecdb88d24798c1f14f1` | Add adaptive iPhone and iPad simulator acceptance and preserve portrait regressions
- 2026-12-12T12:26:25Z UTC | `3fbbe17aaa48140318853dbb65215e3e9cefb407` | Distinguish replaced trade sessions in HTTP and active SSE streams
- 2026-12-12T12:27:27Z UTC | `1d4f86fd092c437e1776837f0f9679102542dab7` | Display explicit login replacement alert without automatic sign-in
- 2026-12-12T14:05:00Z UTC | `d877ae42c0fb1188ed070f201281a079bd53c0f0` | Fix scoped analysis and calendar edge return; target actual chart in pinch regression
- 2026-12-12T15:00:01Z UTC | `8fa6a01ee3caf52c395ea123c3ec54dc305cb507` | Compare baseline and adaptive gestures using identical simulator assertions
- 2026-12-12T15:10:19Z UTC | `f257e9c07ba62022693e65291a04eaa3559a65c4` | Apply scoped edge return to pushed market overview
- 2026-12-12T15:27:06Z UTC | `a969de3036e69f1d2deeaa17dd0eab236169f656` | Request universal device verification preview
- 2026-12-12T16:06:56Z UTC | `09a7b82a843c3ac00e70f3764f3e66df2cacad74` | Preserve native pinch anchor across same-series history index shifts
- 2026-12-12T16:10:27Z UTC | `37371dc609121cea090b77933ba7a9f8f73e7638` | Cover pushed iPad pages with scoped edge return and device regression
- 2026-12-12T16:19:52Z UTC | `ed5f0283243affc4cad8adcaadb2525d777a007a` | Upgrade pinned Vela to 0.11.2 preserving chart appearance and history anchor correction
- 2026-12-12T16:22:48Z UTC | `30a3bec80b52c9f6847a570530315a288d990a17` | Remove local pinch fix and use official Vela 0.11.2 gesture behavior
- 2026-12-12T16:30:27Z UTC | `33d66132dfddac790c0ba81c5209ee78e5d581a6` | Move immersive market ranking and sort to scope menu
- 2026-12-12T17:25:06Z UTC | `b9b0dc45007fdaf403a65f36b49e0ffed384ea3e` | Use established screen-relative edge swipe in adaptive navigation acceptance
- 2026-12-12T17:45:49Z UTC | `94ccfdb75a2141603f8138eedd9e8ca0b0dd1e7f` | Reuse scoped native-priority edge fallback on pushed phone trade settings
- 2026-12-12T18:10:08Z UTC | `1e63efceefeab7014109d9da969ada36c20db3fd` | Use native NavigationLink for phone trading settings; remove ineffective edge fallback
- 2026-12-13T01:24:12Z UTC | `f5ab400cee6aa33a1bdad96c1fdf1c3cc5732e4f` | Capture failing native navigation state and back-button probe without relaxing swipe acceptance
- 2026-12-13T01:36:58Z UTC | `fc1aeba56330998e8ca371eb4115b776bc67f4d6` | Prepare exact-source final universal IPA gate without requesting a build
- 2026-12-13T01:38:25Z UTC | `fb2488dce50fc73b3caab709bbe08c654923b109` | Scope native screen-edge return priority to failing phone trade settings
- 2026-12-13T01:41:44Z UTC | `4fb1f1351df28c9068fb19b4f5ba5b31fd0a1d7c` | Trace actual WebKit touch contacts and Vela input regions in pinch regression
- 2026-12-13T01:43:48Z UTC | `abddff3ee05ccc7bcf8aae1e97392f611248dc74` | Reuse destination-scoped phone edge priority for market overview
- 2026-12-13T02:05:40Z UTC | `c3219d373bd97f496ea6514ad8c918a6c3a97950` | Remove unsuccessful phone edge overrides and isolate native navigation control
- 2026-12-13T02:13:51Z UTC | `a02a798d54b642cc8e9b0f1b601e92298cdeeea3` | Remove custom navigation and chart gesture arbitration; use native UIKit and Vela
- 2026-12-13T02:14:30Z UTC | `c87ccf28eef278bef220d8a200703314899d7866` | Keep passive pane persistence release handling after native gesture cleanup
- 2026-12-13T02:32:52Z UTC | `37a79f80b9d03244371d2fc3d75788377c946966` | Enforce native component architecture boundaries and monotonic technical debt in CI
- 2026-12-13T02:39:12Z UTC | `ef5f5b9070fec5c74f7e86f24af8f64a1ac8860b` | A01 remove retired native indicator calculations and dedicated legacy tests
- 2026-12-13T02:41:12Z UTC | `497449cdcec2d6f3d169fccb0e27fd99fb27a455` | A02 remove unused completed K-line cache and its dedicated tests
- 2026-12-13T02:43:04Z UTC | `539b48b7f06383a4385511bd1dfc8dbb4326ab98` | A03 remove unused historical K-line correction policy
- 2026-12-13T02:48:06Z UTC | `64c25cdea959c0c391ae0645c4e3fdebc6c9473d` | A04-A07 delete retired chart windows, unused views and inactive profit estimation
- 2026-12-13T02:59:44Z UTC | `4d17bcc7b816d631d2d68e999501b3561be59eb3` | Remove entire backtest feature and native average engine at owner request
- 2026-12-13T03:01:16Z UTC | `73483080f2aa9cb6eaf8556efdc4ffb47348ed14` | B06 persist pane heights using Vela native events without touch tracking
- 2026-12-13T03:03:08Z UTC | `cd7bc39aecaf6e5aa0b4bfe93026809371e12612` | D06 render server funding fields without client arithmetic
- 2026-12-13T03:07:37Z UTC | `6c62a140de15b68df698c1b79f61fdf16dec963a` | B10 replace option Canvas charts with Vela native linked crosshair
- 2026-12-13T03:18:07Z UTC | `60a00e53b5ac66a3b0f211bf82180db88afc12cb` | Remove unused legacy funding text from client decoding and display
- 2026-12-13T03:27:20Z UTC | `9aedaed0086e65130593e24bc73cd6180514b8d1` | D01 D02 honor owner decision to remove independent order intent ledger and memory state
- 2026-12-13T03:30:42Z UTC | `94bb730a8daa81f71db7470156d0b4a70be0dc45` | Honor T20 native SDK cancellation and remove redundant client quote precedence
- 2026-12-13T03:33:14Z UTC | `061d7bf02a4fcb97da59b73047245bd1b50f450a` | Remove overlooked historical TqBacktest replay and its isolated simulator
- 2026-12-13T03:42:19Z UTC | `744f3dd8db6273b339dec1c4cd1ca53a3d3adbab` | Remove dead live gateway login flags and simulation-only status inference
- 2026-12-13T03:44:03Z UTC | `1f601824886cdcd027b83e6aeb0eebe55543b4e1` | Publish authoritative SDK quotes without local timestamp override
- 2026-12-13T03:44:43Z UTC | `5a91e8829b018d23b6d40652f4b0f9612e1fb320` | B05 read native Vela drawing state instead of duplicated edit owner
- 2026-12-13T03:49:34Z UTC | `5b2707eb80a9a28bd866de3d6d1d47d9811cc7c2` | Remove redundant exception passthrough in SDK market subscriptions
- 2026-12-13T03:52:24Z UTC | `565ad64e0fad85f4be820f506c036282070350cb` | Assign distinct IPA display versions and remove duplicate live snapshot flag


## 67. 2026-12-13 K线订阅精简与后续重点核查

- 用户要求继续精简并强制记录；授权分支 `rebuild/ipad-adaptive`；开始基准/回滚点 `de4422a2113b57c36497edbc482eb69c0a63eb86`；实际源码提交 `d540eda13df0ead7744d3a75757938612e7caaea`（提交时间 2026-12-13T04:06:14Z UTC，北京时间 UTC+8）。
- 修改 server/rebuild/market.py：watch_once 内部 refresh 不含真正 await，改为普通函数，去除两处无必要 await；TqSdk 协程订阅、is_serial_ready、is_changing、数据转换、归档发送顺序和错误恢复不变。属于小幅衔接清理，不宣称肉眼级速度提升。
- 已核查：requirements 锁定 TqSdk 3.10.6；现行行情使用 register_update_notify(serial) 和 is_changing(serial)；官方 API 文档支持对象级通知、就绪判断和交易状态（https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.api.html），但未核实锁定版通知与二次变化判断完全等价，不删除。ValidatedSerialWindow 和 Snapshots.last_time 尚有回归断言，不能把已授权删除报价时间覆盖直接扩大到 K线。预热生产容量与上限为 None，已有 ASGI/SDK 两层按键去重；客户端仍按16个合约批请求，非已证明重复订阅。SSE 已复用 LaunchDarkly 3.4.0 UTF8LineParser/EventParser，URLSession 持有网络；完整 EventSource 生命周期替换需核对重连与鉴权。交易状态公开 get_trading_status 已存在；当前交易时间仍本地时段推断，需锁定版和真实状态验证。保证金仍私有协议，未找到等价公开接口，不用不准确估算替代。read_archive 全仓引用扫描工具达到调用上限，未完成，不删除。
- CI：Gateway Streaming Tests [49064903542](https://github.com/huangenxu-prog/Futures/actions/runs/49064903542)：in_progress；Architecture boundaries [49064903469](https://github.com/huangenxu-prog/Futures/actions/runs/49064903469)：completed / success。上一验收源码 565ad64e 的架构、网关、实盘契约三项成功记录见第66节；不能用其替代本轮验证。
- 下一阶段优先：K线窗口/变化/预热和快照，后续 SSE、保证金/交易状态、委托反馈、旧协议、Vela 分页、UIKit 页面缓存及未授权功能逐行审计。累计完成见第66节和架构政策。本轮未触发 IPA、未部署、未真实交易，不改变既有 UI、交易语义、构建版本规则或 CI 门槛。


## 68. 2026-12-13 多模块整改阶段报告（未整体核销）

用户授权：剩余模块一并优化、整改完成后出详细报告；沿用不新增功能、不改认可界面、不构建 IPA、不部署、不真实交易的边界。北京时间 UTC+8；本轮开始/回滚基准 `b7e32cb51111afe559dab14c4cb6c2f293ab3ff8`。最新源码提交 `cd99a3042e5d3445b20c762ea59dfbd3837254cf`，提交时间 2026-12-13T04:10:28Z UTC。报告如实区分源码已改、已有成熟实现、待核实和待验收，不宣布全部完成。

### 本轮实际改动

| 提交 | 文件 | 实际改动 | 接管/理由 |
|---|---|---|---|
| `7c8f77513f0f3a506e81e20afb0836923224a8fb` | App/Models/MarketDataService.swift | 取消16合约串行预热批次、48品种报价硬上限 | 已有网关按键去重及不限量业务准入；单次请求保留去重、取消检查、认证及 HTTP 错误处理 |
| 同上 | server/rebuild/test_market.py | 增加49品种报价及预热、重复预热不重复注册测试 | 验证网关契约，不代表真机或生产反代已验证长 URL |
| `cd99a3042e5d3445b20c762ea59dfbd3837254cf` | App/Views/InstrumentDetailView.swift | 删除 followMainQuote 对主力报价时间字符串回退的本地拦截 | 网关的 scoped SSE 快照是当前主力报价来源；同一任务的 HTTP 恢复在 SSE 退出后执行。保留取消检查、合约范围、指定交割合约路径；后者还有并行 HTTP/SSE，不能混同 |

### 剩余14个整改范围核查

| 范围 | 当前源码及证据 | 处理结果 / 未决事项 |
|---|---|---|
| 01 K线窗口 | market.py ValidatedSerialWindow；test_market.py 锁定SDK单序列更新测试 | SDK 已负责滚动序列；适配器只转换有效字段并复用未变前缀。保留 M19 有效性及尾部增量，尚未证明更短替代在性能与数据契约等价 |
| 02 K线变化 | register_update_notify(serial)、is_changing(serial) | 两者均 SDK 官方实现；3.10.6 中前者注册 DataFrame root channel，后者判断本次 diffs；不再视为自研算法。尚未证明删除二次判断性能更好且语义等价 |
| 03 行情快照 | quotes.py QuoteBoard、market.py Snapshots、InstrumentDetailView.swift | 此前已移除网关报价时间覆盖及首页覆盖，本轮移除详情主力覆盖。K线跨窗口时间限制与指定合约并行 HTTP/SSE 时间判断仍有独立语义与回归，不盲删 |
| 04 行情预热 | market.py Config.from_env、warmFavoriteHistory | 本轮已移除客户端固定16批次；生产 capacity/warm_limit 为 None，ASGI/SDK 均按键去重；保留用户认可的自选预热，真实长 URL、资源与生产版本仍待联调 |
| 05 异常恢复 | market.py watch、collect、quotes.py RecoveryBackoff | SDK 内部网络重连与应用任务异常退出不同；现有任务监督在 SDK 任务终止后重订阅。无证据可全部交给 SDK；保留并待实际断线验收 |
| 06 SSE | App/Models/SSELineBuffer.swift、MarketDataService.swift、App/ThirdParty/LDSSE | 已用 LaunchDarkly swift-eventsource 3.4.0 原版解析器；URLSession 管理连接、路由器分发各任务。完整 EventSource 替换尚需验证鉴权、取消、并发、重连和顺序 |
| 07 交易时间 | live_cutover/client_v1.py outside_scheduled_session | SDK 3.10.6 get_trading_status 需要 tq_trading_status 权限，未确认本账户具备；当前只是提示，非拒单。不新增订阅、不擅删用户提示；后续按权限核实 |
| 08 保证金查询 | live_cutover/margin_preview.py | SDK 3.10.6 _get_margin_rate 是私有同步函数，内部 wait_update、5秒截止、失败会降级 Quote.margin；与当前非阻塞原始预占用读取不等价。暂留现状，未找到公开等价接口 |
| 09 保证金/可开量 | client_v1.py funding_projection、trade_gateway.py close_capacity | 客户端重复金额计算此前已删；服务端仍需数量/价格映射与展示；不得把估算当柜台保证。无官方等价证据，不修改真实交易 |
| 10 委托反馈 | live_cutover/trade_gateway.py cached_orders、feedback_orders | 已读取 SDK 原生订单并调用 is_changing；独立回报是 HTTP/SSE 传输，不是另一订单引擎；缓存/反馈路径尚未全量审计 |
| 11 旧兼容协议 | QuoteBoardPush.init、旧 staging 网关及部署路径 | 新旧协议并存尚需确认已安装客户端与生产入口，不能认定全无调用；留待确认后移除 |
| 12 历史分页 | ChartAssets/Vela/bridge.js installHistoryPaging | Vela 拥有 backfill、range cache、merge、historyComplete；宿主触发左边缘扩深，尚未证实锁定版可完全自行触发；保留最小宿主调用 |
| 13 相邻缓存 | InstrumentDetailView.swift DetailPager.Coordinator | 已使用 UIPageViewController/UIHostingController，dataSource=nil 的产品切换路径保留相邻 host；原生 dataSource 等价替代需验证已认可滑动、画线及缩放 |
| 14 未授权功能 | AGENTS.md、architecture-policy.md、全仓逐文件清查 | 尚未完成所有菜单、隐藏入口、生产路由、历史脚本及功能授权证据审计，不能整体核销 |

官方版本证据：[TqSdk 3.10.6 发布源码 4ca1760a9d5908d4ff4e55606ed98ad27be829a1](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py)，已实际读取 register_update_notify、is_changing、get_trading_status、_get_margin_rate。未登录真实账户验证权限，未执行生产网络/柜台或真机测试。源码能力不等同运行性能。

### CI 与交付状态

前轮 d540eda13df0ead7744d3a75757938612e7caaea 的 architecture 49064903469、gateway 49064903542 已实际确认成功。本轮读取到：
- `7c8f77513f0f3a506e81e20afb0836923224a8fb`：Trade client compile-only [49065174068](https://github.com/huangenxu-prog/Futures/actions/runs/49065174068) queued；Four layout modes acceptance [49065173975](https://github.com/huangenxu-prog/Futures/actions/runs/49065173975) queued；Architecture boundaries [49065173989](https://github.com/huangenxu-prog/Futures/actions/runs/49065173989) completed / success；Detail pager UI regression [49065173987](https://github.com/huangenxu-prog/Futures/actions/runs/49065173987) completed / cancelled；Gateway Streaming Tests [49065173971](https://github.com/huangenxu-prog/Futures/actions/runs/49065173971) completed / success
- `cd99a3042e5d3445b20c762ea59dfbd3837254cf`：Detail pager UI regression [49065260420](https://github.com/huangenxu-prog/Futures/actions/runs/49065260420) pending；Four layout modes acceptance [49065260413](https://github.com/huangenxu-prog/Futures/actions/runs/49065260413) queued；Architecture boundaries [49065260410](https://github.com/huangenxu-prog/Futures/actions/runs/49065260410) completed / success

累计既有26项及第67节1项见第66、67节及 architecture-policy.md；本轮新增3项实际清理（16批次、48上限、详情主力时间覆盖），按该统计口径累计30项，不是完成率或已验收功能数量。客户端构建/测试可能排队；不将网关测试替代 Swift 编译或设备验收。本轮未构建 IPA、未部署、未进行真实交易；原版本号规则不变，未做性能量化。后续优先完成本轮 CI 与修复实际失败，然后处理 K线、SSE 生命周期、交易状态权限和历史兼容依赖；未完成范围继续保留记录。



## 69. 2026-12-13 TqSdk 免费版能力重新核查与生产路径整改

- 用户明确现有 SDK 为免费版，按既有最短成熟组件链路统一整改，不要求升级、其他账户或额外付费能力。授权分支 `rebuild/ipad-adaptive`；本轮开始/回滚点 `c2f42f3f95053d0f5e1b108396a668f4e894cc60`；实际源码提交 `14294655d3f48bd11d2d275685f1497ca020bef4` 及启动配置提交 `f1ac2fd934594b55594fb16b70b047506610f7e7`，后者提交时间 2026-12-13T04:17:22Z UTC（北京时间 UTC+8）。
- 核查官方[3.10.6发布源码](https://github.com/shinnytech/tqsdk-python/tree/4ca1760a9d5908d4ff4e55606ed98ad27be829a1)、[api.py](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py)、[专业版权限](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/doc/profession.rst)、[TqScenario 官方参考](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/doc/ai_editor/skills/tqsdk-trading-and-data/references/scenario-and-margin.md)。

| 能力 | 锁定版本核查 | 当前决定 |
|---|---|---|
| 行情、滚动 K 线 | get_quote/get_kline_serial，单序列最多10000根 | 保留 SDK，实际数据覆盖由账户及合约决定 |
| 历史任意时间段数据 | get_kline_data_series/get_tick_data_series 有 tq_dl 权限检查；DataDownloader 专业版 | 取消生产专业历史配置，使用已有 SerialHistory 和真实归档 |
| 交易状态 | get_trading_status 检查 tq_trading_status | 免费账户不作为可依赖能力；不增加调用、不把本地交易时段提示当作实时交易所状态 |
| 账户/订单/持仓/成交 | get_account/get_order/get_position/get_trade 与 insert_order/cancel_order | 保留原始 SDK 真值，免费实盘限获支持期货公司，账户实际权限待核实 |
| 龙虎榜 | query_symbol_ranking 接口未见直接付费权限判断 | 改用原行情账户；不承诺未经实际账户验证的服务权限 |
| 保证金 | TqScenario 已存在且公开；仅期货、同步、BUY 方向率、查询失败可降级 Quote.margin，非真实柜台精确计算 | 更正第68节未找到公开接口的表述：存在公开试算，但不是现有非阻塞期货/期权预占用的等价替代；暂不替换、不绕权限 |
| 期权希腊值 | query_option_greeks 现有调用 | 保留原有接口，账户和具体合约权限未实测 |
| 回测、付费本地风控 | 回测已删除；add_risk_rule 有 tq_lc_rk 检查 | 不恢复、不增加本地风控引擎 |

### 代码修改与边界

- server/rebuild/market.py：Config.from_env 不再读取 QIHUI_REBUILD_HISTORY_AUTH_FILE，生产固定启用现有官方滚动 K 线 SerialHistory（不是新建历史引擎）；RankingService 使用 config.auth，取消专业历史账号耦合。旧 ColdHistory 及显式 Config.history_auth 仍留在隔离测试/历史兼容构造，尚未物理删除；正式 app_factory 不再从环境启用它。现有 SQLite 归档保留，连续合约与期权的深度历史可能仅有现有归档，不能承诺全部10000根、任意起止日期或无限历史。启用既有精确期货序列路径可能改变原来关闭该功能的生产配置，部署前核实实际配置和覆盖。
- server/rebuild/ops/start-market：取消旧专业历史凭据环境导出；market.env.example 说明无需专业凭据及历史开关。没有读取或删除任何服务器凭据/数据库，没有部署。
- server/rebuild/test_market.py：在现有生产配置测试中加入旧专业凭据及关闭滚动历史开关的环境，断言正式配置不再采用旧凭据、默认走滚动序列，原容量断言保留。
- AGENTS.md 第12条记录免费版正式能力约束。没有修改架构/测试门槛、UI 或真实交易路径。下次获准 IPA 构建版本号规则不变。
- 尚待：清查旧专业历史类、旧脚本和测试的全部依赖并收敛；连续/期权历史覆盖、实际免费账号交易与排行榜/希腊值、现有保证金试算用户授权及等价替代；其余第68节未完成项。不能把免费版权限限制自行补成额外业务功能，也不能把用户明确指定的功能未经核查删除。

### 验收

- `14294655d3f48bd11d2d275685f1497ca020bef4`：Gateway Streaming Tests [49065806916](https://github.com/huangenxu-prog/Futures/actions/runs/49065806916) in_progress；Architecture boundaries [49065806912](https://github.com/huangenxu-prog/Futures/actions/runs/49065806912) completed / success
- `f1ac2fd934594b55594fb16b70b047506610f7e7`：Architecture boundaries [49065844854](https://github.com/huangenxu-prog/Futures/actions/runs/49065844854) completed / success；Gateway Streaming Tests [49065844857](https://github.com/huangenxu-prog/Futures/actions/runs/49065844857) in_progress

没有构建 IPA、部署、真实交易或真实账户认证；CI 尚未成功的项目不计作已验收。上述改动属于免费版适配候选，不冒称全仓整改结束。累计既有30项见第68节，本轮另记录生产历史依赖与启动凭据清理、龙虎榜账号解耦，不以数量代表功能验收率。


## 70. 2026-12-13 免费版历史运行链路进一步收敛

- 用户要求继续执行免费版及最少自研整改。唯一授权分支 `rebuild/ipad-adaptive`；本轮开始/回滚点 `c448fa5487f02f79e8649a9363e128614a7f009b`；实际源码 `1fcfff5c77f5cd66abe55f7d49fc7d7718c67384`、`8ad7546ceb9e66f2794596d9439d9082b069fb21`；最新提交时间 2026-12-13T04:27:32Z UTC（北京时间 UTC+8）。未构建 IPA、未部署、未真实交易。
- 上轮 `14294655` 架构 49065806912、网关 49065806916；`f1ac2fd9` 架构 49065844854、网关 49065844857，均实际核实 completed/success。

### 已实施

| 文件 | 实际改动 |
|---|---|
| server/rebuild/market.py | 物理移除 ColdHistory 导入、Config.history_auth、实例化、关闭和付费历史回退 HTTP 分支。保留官方滚动序列、真实 SQLite 归档、部分页与缺页语义，保留连续合约及期权既有归档读取。 |
| server/rebuild/cold_history.py | 删除完整的专业版在线冷历史类，不再保留测试专用启动方式。 |
| server/rebuild/import_history.py | 删除独立的专业版任意日期历史导入 CLI；不迁移到其他实现，不改真实数据。 |
| server/rebuild/test_cold_history.py | 删除已退役专业版路径专属测试，HTTP 断开取消测试迁入免费滚动路径。 |
| server/rebuild/test_serial_history.py | 保留免费版最后等待者取消队列测试，新增免费版 HTTP 断开取消及失败后下一显式请求重新打开 SDK 测试；保留既有身份/归档/深度/并发断言。 |
| server/rebuild/test_market.py | 更新配置断言为 history_auth 属性不存在；删除已退役专业 CLI 的专用测试。 |

- 已核对历史 release-candidate.json、production-release.json、phase19/quality staging manifest 及固定历史部署脚本仍引用旧 ColdHistory/CLI 文件或旧源码哈希；这些是旧版本的固定证据，保留不改，不能用于发布当前版本。verify_staging.py 仍是旧17文件清单的校验器，production_preflight.py 仍能观察旧部署文件和旧环境变量是否存在；这不等同生产运行依赖。正式发布前需要按现行完整依赖组另做验收，未擅自改写历史清单。
- 不是全仓所有历史文档/脚本的穷尽审计；本轮只处理已核实的运行路径。现有 SQLite 文件未读写或删除；没有新增历史算法、付费权限、界面或业务规则。免费版数据覆盖以及连续/期权历史深度仍需现场测试。
- 已退休的专业版下载不能作为免费版备用链路。剩余重点：历史固定清单/正式发布依赖核查，免费历史单路径实际覆盖、行情窗口/快照、SSE、保证金、交易状态及授权全量复审，见第68、69节。

### 本轮 CI

- `1fcfff5c77f5cd66abe55f7d49fc7d7718c67384`：Gateway Streaming Tests [49066653205](https://github.com/huangenxu-prog/Futures/actions/runs/49066653205) in_progress；Architecture boundaries [49066653226](https://github.com/huangenxu-prog/Futures/actions/runs/49066653226) completed / success
- `8ad7546ceb9e66f2794596d9439d9082b069fb21`：Architecture boundaries [49066693575](https://github.com/huangenxu-prog/Futures/actions/runs/49066693575) completed / success；Gateway Streaming Tests [49066693553](https://github.com/huangenxu-prog/Futures/actions/runs/49066693553) in_progress

尚未成功的项目不记为通过；源码清理已提交，不等于完整整改及真机验收。

## 71. 2026-12-13 小Q参考策略与无依据限制的用户决定

- 用户明确：“参考小Q的保留，找不到依据的，删除。比如16，48。” 当前唯一授权分支 `rebuild/ipad-adaptive`，本轮基准 `f1e96d1483cc044b3da73ae31756e1e348610551`，实际业务源码基准仍为 `8ad7546ceb9e66f2794596d9439d9082b069fb21`。本轮是规则与证据记录，不改业务源码、不构建、不部署、不真实交易。
- 核实 `7c8f77513f0f3a506e81e20afb0836923224a8fb` 已删除 M08 的16合约串行分批和 M09 的48品种硬上限；当前 MarketDataService.swift 仍保持删除状态。用户12月7日填妥的98项决策清单中 M08、M09 均为“取消”。49品种报价与预热回归所在 Gateway Streaming Tests 49065173971 已成功。不能因缺少性能实测而恢复用户取消的限制。
- LightMarketView.swift 206–210 行的按需加载及24行窗口当前保留，源码注释表明参考客户端；尚未找到小Q原始版本、源码或原始行为证据，不能断言24精确源自小Q。其余固定参数需逐项溯源；区分参考实现、SDK原生要求、用户授权和额外无依据限制。
- AGENTS.md 增第13条。已核实上一轮免费历史删除提交的架构与网关检查（49066653226、49066653205、49066693575、49066693553）均成功。客户端冻结基准仍存在此前两文件变更阻塞（49065174068、49065260413）；本轮不改验收门槛。完整小Q原始证据及其余参数审计未完成。

## 72. 2026-12-13 清理废弃预热参数与客户端冻结清单阻塞

- 用户要求继续优化并删除无效代码，沿用免费 SDK、保留小Q有依据优化及最少自研约束。唯一分支 `rebuild/ipad-adaptive`；回滚点 `f50fb471c14e606b763db49193da070787e1447a`；实际业务源码 `50cc5d048928862cb4eaa2db12a842de5aef6619`，批准变更清单提交 `9b694cb8354ae7680236c2e5eb3b136a8a448758`，后者时间 2026-12-13T04:45:03Z UTC（北京时间 UTC+8）。
- server/rebuild/market.py：删除恒为 None 的 MAIN_WARM_BATCH、main_warm_batch 的废弃 batch 参数和相应数量拒绝分支（M03 已取消）。生产原本未启用该限制，故此次是死配置/逻辑清理，不能声称会额外提高速度。保留五周期、30m 优先、SDK 主力身份、去重、隔离测试使用的 capacity/limit；没有恢复 M08/M09。检查函数内及当前主要测试调用，未宣称全仓外部脚本均已穷尽。
- server/rebuild/catalog.py：row 非空时 code 已在前置判断核实，删除重复 elif 身份条件；两处 asyncio.CancelledError 捕获后原样 raise 无附加行为，Python 当前 CancelledError 继承 BaseException，不被 except Exception 捕获，删除重复转发不改变取消语义。保留精确合约时间判断、交割身份、通知和重连；不能把主力报价的已授权简化自动扩大到尚有并行 HTTP/SSE 的指定合约路径。
- 客户端验收阻塞：实际日志 49065174068 和 49065260413 显示 check-client-baseline.py 发现 MarketDataService.swift 与 InstrumentDetailView.swift 两个 blob 未登记；并非已证实 Swift 编译故障。读取两次原始源码提交的完整 diff：7c8f7751（M08/M09 已授权；49品种网关回归 49065173971 success）及 cd99a304（主力详情 C09，架构 49065260410 success），核对用户授权、保留逻辑及实际现有树，确认冻结清单仅这两个文件不匹配，没有缺失/新增文件或其他变更。
- docs/client-baseline.json：仅登记上述两项已批准源码 blob 与具体批准原因，保留旧 verified_client_tree（不能提前冒称完成 CI）；精确检查更新后 56 个 App/Vendor 跟踪文件全部匹配。没有修改检查器、工作流、测试断言或其它哈希；由既有 CI 路径自动触发客户端测试，不主动构建 IPA。
- 已核实第70节源码 8ad7546c 的架构 49066693575 与网关 49066693553 均 success。最新详细结果如下。其余待办：read_archive 全仓引用未穷尽，不删；剩余快照/SSE/历史分页/保证金及交易状态/授权清单和小Q原始依据需继续核查。新版 UI、客户端实际编译和实盘免费账户/性能尚未完整验收，未部署、未真实下单、未生成 IPA。

### 实际 CI

- `50cc5d048928862cb4eaa2db12a842de5aef6619`：Gateway Streaming Tests [49068138650](https://github.com/huangenxu-prog/Futures/actions/runs/49068138650) in_progress；Architecture boundaries [49068138705](https://github.com/huangenxu-prog/Futures/actions/runs/49068138705) completed / success
- `9b694cb8354ae7680236c2e5eb3b136a8a448758`：Trade client compile-only [49068166217](https://github.com/huangenxu-prog/Futures/actions/runs/49068166217) queued；Architecture boundaries [49068166168](https://github.com/huangenxu-prog/Futures/actions/runs/49068166168) completed / success；Four layout modes acceptance [49068166182](https://github.com/huangenxu-prog/Futures/actions/runs/49068166182) in_progress

文档与哈希匹配不代表编译、布局或设备验收通过；保留所有验收门槛。

## 73. 2026-12-13 期权希腊值额外数量限制及无效历史参数清理

- 用户要求继续认真优化、删除无效代码。遵循免费 SDK、小Q有依据策略保留、无依据限制删除。唯一分支 `rebuild/ipad-adaptive`；回滚点 `5b0af349a8d43f2cce7604f3ad8b7ca43fe5b236`；业务源码 `59b364c1993ac03975ccfaa6121a7e52e60163b8`、`35d8d337df479595c4ee15770f633ba7d078d3f8`，后者提交时间 2026-12-13T04:48:50Z UTC（北京时间 UTC+8）。
- 核查锁定 TqSdk 3.10.6 [api.py query_option_greeks](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L3612) 和 [TqOptionGreeksDataFrame](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/objs_not_entity.py#L559)：接受非空列表，校验参数长度、期权类型，调用官方 get_quote_list 并计算；未见512上限。docs/ops/option-greeks-integration.md 记录用户批准五列、按需加载、隔离子进程及与龙虎榜共享锁，未给512限制依据。不能据此保证实际免费账户支持任意数量或没有上游资源限制。
- server/rebuild/option_greeks.py 删除本地512合约硬拒绝；保留按已验证期权链构造的代码列表、去重、真实 SDK 计算、模型单位、隔离子进程、共享锁、现有超时和缓存。test_option_greeks.py 添加513个不同合约加一个重复项的离线测试，断言完整传给加载器、仅调用一次、结果覆盖全部513个。该测试不是实际免费账户报价或计算性能实测。
- server/rebuild/options.py 删除仅原样 raise 的 asyncio.CancelledError 捕获；Python CancelledError 属 BaseException，不会被 except Exception 拦截，保留故障通知和取消语义。
- server/rebuild/serial_history.py：VerifiedWindows.read 的 fresh 参数在函数体内完全未读取，删除参数及唯一传递点；初次读与 SDK 加载后的再次读保留。test_serial_history.py 将重复 fresh 参数调用改为加载前后边界验证；原并发测试通过 native load release 门控，两次初始 read 完成前绝无加载后读取，直接计数代替无效参数识别，仍验证两个读者、一次 native load、边界错误。不改 SQLite schema、归档、交割身份及历史数据内容。
- 有意暂保留 Greeks pending=2、Ranking pending=4 的排队控制及共享锁：原文档记录 bounded queue/隔离会话，具体2/4的依据尚未核实，不能把 SDK 无数量上限自动等同于并发无限制。后续专项复核，不能认定已优化完成。也不删除期权模型输入验证、旧 read_archive 包装（全仓引用未穷尽）或专属历史身份约束。
- 第72节源码 50cc5d04 架构 49068138705、网关 49068138650 均核实 completed/success。未改客户端或界面，未修改验收规则，未生成 IPA、未部署、未真实交易。

### 实际 CI

- `59b364c1993ac03975ccfaa6121a7e52e60163b8`：Gateway Streaming Tests [49068450379](https://github.com/huangenxu-prog/Futures/actions/runs/49068450379) in_progress；Architecture boundaries [49068450344](https://github.com/huangenxu-prog/Futures/actions/runs/49068450344) completed / success
- `35d8d337df479595c4ee15770f633ba7d078d3f8`：Gateway Streaming Tests [49068479610](https://github.com/huangenxu-prog/Futures/actions/runs/49068479610) in_progress；Architecture boundaries [49068479616](https://github.com/huangenxu-prog/Futures/actions/runs/49068479616) completed / success
- `9b694cb8354ae7680236c2e5eb3b136a8a448758`：Trade client compile-only [49068166217](https://github.com/huangenxu-prog/Futures/actions/runs/49068166217) queued；Architecture boundaries [49068166168](https://github.com/huangenxu-prog/Futures/actions/runs/49068166168) completed / success；Four layout modes acceptance [49068166182](https://github.com/huangenxu-prog/Futures/actions/runs/49068166182) in_progress

仍需继续剩余快照/SSE/交易试算/授权审计、小Q证据及真机验证。不以源码清理或单项离线测试冒称全仓优化完成。

## 74. 2026-12-13 保证金试算无效请求时间参数清理

- 用户要求继续优化及删除无效代码，保留有效小Q参考策略与免费SDK原生能力。唯一授权分支 `rebuild/ipad-adaptive`，回滚点 `49ffac9c1dd612fea58352caa091ee5277bf6b7b`，实际源码 `3c595f10d17ae58f0242cf128cdcd3e488ab3d50`，提交时间 2026-12-13T04:51:11Z UTC（北京时间 UTC+8）。
- server/rebuild/live_cutover/margin_preview.py：MarginPreview.request 的 now 参数在完整函数体中未被读取；正式调用 trade_gateway.py 494 行不传此参数，删除无效参数。缓存按SDK合约身份、交割年月、报价日期、结算价和乘数变化失效，不重新引入固定缓存冷却。step 的 now、5秒官方预查询超时、finish 的现有缓存表示、响应匹配、请求清理、金额及开仓数量展示全部保留；不改变交易指令。
- server/rebuild/test_live_cutover.py：五处测试调用同步删除无效参数，使用实际受控 step(now=999) 保留长时间后缓存复用及无额外请求的断言；其余方向、无真实下单、失效及超时断言不变。未修改客户端或UI。
- 上轮 59b364c1 架构 49068450344、网关 49068450379；35d8d337 架构 49068479616、网关 49068479610，均已核实 completed/success。客户端 9b694cb8 编译 49068166217 最近仍 queued，四布局 49068166182 最近仍 in_progress。
- read_archive 全仓引用扫描尝试覆盖候选104文件中的34个重点文件，工具调用上限中断，未取得完整结果，不删除。复查 RankingService 和 OptionGreeksService 仍有共享锁及有界队列，未取得具体2/4参数的完整依据；不将有界并发调度与无依据品种数量限制混为一谈，继续复核。保证金公开SDK替代能力及其余中间层、授权审计尚未完成。
- 未构建 IPA、未部署、未真实下单、未修改验收门槛或生产数据。此次无效参数清理不宣称实际性能提高。

### 实际 CI

- Gateway Streaming Tests [49068679019](https://github.com/huangenxu-prog/Futures/actions/runs/49068679019) in_progress
- Architecture boundaries [49068679036](https://github.com/huangenxu-prog/Futures/actions/runs/49068679036) completed / success
- Galaxy live trade contract [49068679027](https://github.com/huangenxu-prog/Futures/actions/runs/49068679027) completed / success

本轮尚需相关CI完成，未宣称全仓整改结束。

## 75. 2026-12-13 无效保证金缓存时间及试算参数清理；详情回归阻塞

- 用户要求继续优化、删除无效代码；唯一分支 `rebuild/ipad-adaptive`，回滚点 `bb9d51c7bac6ff0a88cfebe774bacbe3132af1a5`，业务源码 `1474708b0a473be84b284b7ec6404b68fcc5a288`，提交时间 2026-12-13T04:55:18Z UTC（北京时间 UTC+8）。
- margin_preview.py：缓存原值 (amount,now) 中时间不参与有效期、金额、请求或身份判断，读取仅使用索引0。直接保存金额，删除 finish 的 now 参数及两处调用传参；trade_gateway.py 异常清理调用同步调整，保留 SDK 真实超时、请求匹配、失效和清理。交易网关仍比较缓存字典以通知变化；删除时间分量后同一身份、同一金额不再仅因记录时刻不同产生不同字典。无实际性能百分比结论。
- client_v1.py：funding_projection 的 symbol 参数在完整函数中无读取，唯一当前调用同步删除；估算公式、容量、旧客户端兼容字段不变。test_live_cutover.py 更新两处缓存夹具为金额值，保留失效、方向和金额断言。未改界面、交易提交、重试或生产数据。
- 上轮 3c595f10 网关49068679019、架构49068679036、银河协议49068679027 均核实 completed/success。
- 实际读取旧源码 cd99a304 的详情页回归 [49065260420](https://github.com/huangenxu-prog/Futures/actions/runs/49065260420) job 150926260367 完整失败摘要：6个测试失败。testImmersiveSharedEntries（概览物理边缘返回）、testImmersiveNativeReturnAndBadge（捏合未产生要求的实际图表范围变化）、testImmersiveFavoriteReorder（SHFE.au按钮命中点无效）、testRankingEntryIndependentOfMarketData（入口断言）、testDeliberateVerticalPagingOnly（原生边缘返回市场）、testCalendarEdgeReturnOnAllTabs（财经日历边缘返回及后续入口）。这些是实测失败，原因尚未完全定位，不能把全部归因于一次行情修改、不能断言真机必然同样失败；禁止恢复自研手势或降低断言以使CI通过。当前源码客户端文件与该次回归之间的变更为已登记基准/后端等，需核对最新设备回归。9b694cb8 编译49068166217、四布局49068166182 最近核实 in_progress。优先排查 SwiftUI NavigationStack / Vela 原生输入及原有可访问性布局，保留认可视觉与行为。
- read_archive 全引用扫描尚未完成；队列2/4参数、快照/SSE、历史分页、保证金公共SDK等价替代及全仓授权审计仍待核实，不能宣称完成。未构建IPA、未部署、未真实交易。

### 本轮实际 CI

- Gateway Streaming Tests [49069018481](https://github.com/huangenxu-prog/Futures/actions/runs/49069018481) in_progress
- Architecture boundaries [49069018515](https://github.com/huangenxu-prog/Futures/actions/runs/49069018515) completed / success
- Galaxy live trade contract [49069018424](https://github.com/huangenxu-prog/Futures/actions/runs/49069018424) completed / success

详情回归失败必须在正式交付前处理；当前不具备完整交付条件。

## 76. 2026-12-13 无调用归档包装与重复数值校验清理；客户端编译复核

- 用户要求继续优化并删除无效代码，唯一授权分支 `rebuild/ipad-adaptive`；回滚点 `e2ea737068985a1893a776a7292b519eeda80e8a`；业务源码 `491e742d980c84c245c87b998e42a11527a8f3cc`，提交时间 2026-12-13T05:00:06Z UTC（北京时间 UTC+8）。
- market.py：read_archive 仅封装 Archive(path).read(...)，本文件只有定义。按当前准确 SHA 分四批实际读取32个相关文件（docs/ops 三个历史 market candidate；benchmarks/kline_gateway.py；server/benchmark_cold_kline.py、local_history.py、test_legacy_deployment_guard.py；server/rebuild 的 catalog/history/options/serial_history/quotes/generate_wire_fixtures、test_market/test_market_switches/test_serial_history/test_production_preflight/test_release_quality/test_market_kline_recovery/test_quote_delta；ops 的 accept_market/audit_live_alignment/audit_startup_latency/verify_staging/cutover_market/promote_authoritative/promote_capacity/promote_full_window/promote_observed_market/stage_observed/deploy.sh/production_preflight）。未发现调用或通配导入。三个历史候选文件只有其自身同名定义，原样保留。删除现行无调用包装，实际归档仍直接使用 Archive.read，数据库不动。此为相关文件核查，不声称104个脚本全量审计或外部调用均已核实。
- margin_preview.py：positive() 通过 client_v1.finite() 已拒绝 bool，删除 step 中重复 isinstance 判断及临时 raw 变量。保留正值、响应身份、超时、错误和交易语义。不改变真实下单或金额。
- 前轮1474708b：Architecture boundaries 49069018515、Galaxy live trade contract 49069018424、Gateway Streaming Tests 49069018481 均 completed/success；客户端冻结基准整改9b694cb8 的 Trade client compile-only 49068166217 已 completed/success，四布局49068166182 最近核实 in_progress。
- 对第75节失败进一步复核：testRankingEntryIndependentOfMarketData 第550行实际为 rankingTab.waitForNonExistence，之前多头页已进入；不是已确认龙虎榜入口缺失。概览日志显示 navigation bar 标题“白糖2701 · 行情概览”、overviewHittable=true、detailHittable=false，失败发生在物理滑动后仍停留；pinch trace 显示两个 CANVAS pointer 接触，测试 scale=0.5 前后图表范围未改变，具体原因未定。查阅 LightMarketView、InstrumentDetailView、QihuiPageStack、FinancialCalendarView、TermStructureView、VelaChartHost 及对应测试，原生导航和自定义视觉约束存在待验证交互问题；尚不足以证明单一根因或安全修复。未恢复已禁止手势、未改变认可界面或测试标准。六项回归仍阻塞交付，需继续定位。
- 本轮无 IPA、部署、真实下单或验收规则修改；仍待全仓授权、快照/SSE、历史分页、原生导航回归及固定参数来源审计。无实际性能提升数值。

### 实际 CI

- Architecture boundaries [49069392996](https://github.com/huangenxu-prog/Futures/actions/runs/49069392996) completed / success
- Gateway Streaming Tests [49069393033](https://github.com/huangenxu-prog/Futures/actions/runs/49069393033) in_progress
- Galaxy live trade contract [49069393019](https://github.com/huangenxu-prog/Futures/actions/runs/49069393019) in_progress

尚未通过的检查不记为成功。

## 77. 2026-12-13 十字线显示层明确保留

- 用户明确要求：“Vela好像十字线的手势用它，呈现数字，是你研发的，要保留”。唯一分支 `rebuild/ipad-adaptive`；本轮基准及回滚点 `b340c9164005bd24632ddfa362e59bbaa53eaa52`；业务源码仍为 `491e742d980c84c245c87b998e42a11527a8f3cc`。本轮仅登记授权，不改运行源码或界面。
- 核实 ChartAssets/Vela/bridge.js 117–161、315、519–520 行：使用 Vela renderer.onCrosshairMove 原生事件和 event.ohlc，期汇 renderDetailOHLC 只负责开高低收和日期时间的显示、格式化、位置避让及配色；触点记录为 passive 监听，不接管十字线手势。detailPrice 仅处理特定数值标签尾零；保留。ChartAssets/Vela/index.html 14–19 行 qihui-ohlc 浮窗 pointer-events:none，不拦截输入。App/Views/VelaChartHost.swift 72、632 行转发选中时间；570–575 行使用 Vela 外部十字线桥接。以上为用户已认可显示能力，不属于应删除的专业算法或额外业务限制。
- AGENTS.md 新增第14条；不得因架构精简删除此显示层或其必要衔接，也不恢复已禁止的自研手势仲裁。当前检查的是源码实现，不等于真机交互已经验收；第75–76节的图表缩放及导航回归仍须处理。未构建 IPA、未部署、未真实交易；本轮无业务源码变更，无新功能验收结论。

## 78. 2026-12-13 图表无效昨结算参数清理与原生导航对照证据

- 用户要求继续优化，并明确保留 Vela 十字线事件与期汇数值浮窗。唯一授权分支 `rebuild/ipad-adaptive`；回滚点 `5444b5ad9a2df56cdd3aca545e274a0c1d306f35`；业务源码 `2811cfa5149e896e97fccc8e322d570dbfe44e56`，提交时间 2026-12-13T05:05:27Z UTC（北京时间 UTC+8）。
- ProfessionalChartHost.swift 定义 previousSettlement，但 body 完整转发 VelaChartHost 时从未读取或传递。InstrumentDetailView.swift 327行传入该无效参数；删除两处。其他昨结算价数据、行情涨跌幅、指标、图表显示、十字线、画线、手势及性能策略不改。未触碰 bridge.js/index.html/VelaChartHost.swift。
- ChartReplayView.swift 整体受 DEBUG 编译条件保护，QihuiappApp.swift 专用 -qihui-chart-replay 启动分支确有调用，通过真实 ProfessionalChartHost 测量模拟行情更新。其 isReplay/onReplayApplied 有实际测试用途，不属于用户已取消的生产策略回测；保留，不以名字判断为死代码。QihuiToolbarTint 等未做完整引用核查，暂不删除。
- docs/client-baseline.json 仅同步上述两个已授权删除无效参数的文件哈希和原因。实际 Git 树56个 App/Vendor 文件全部匹配，无新增、缺失或未登记变化；不改检查器、验收断言、工作流、旧 verified_client_tree。
- 前轮491e742d 的 Gateway Streaming Tests 49069393033、Galaxy live trade contract 49069393019、Architecture boundaries 49069392996 均核实 completed/success。
- 四布局49068166182 已完成：iPad job 150935281077 success，iPhone job 150935280836 failure。原生导航对照测试 NativeNavigationControlFixture（App/DetailPagerFixture.swift 55行起，仅 NavigationStack/NavigationLink/Form/toolbar，无期汇自研图表或手势）在 hiddenRoot=false 与 true 下物理边缘拖动均返回 false；正常交易设置页物理滑动失败，随后独立系统返回按钮 probe 成功。iPhone 横竖屏旋转与手动交易登录测试通过。这是证据表明故障不仅出现在期汇图表页面；仍不能断言是模拟器输入缺陷而非系统或其他环境影响，更不能以此豁免失败。现阶段不恢复自研边缘手势，不为通过测试改变认可界面，保留完整原生回归门槛。真机尚未验证。
- 本轮实际源码已提交，相关测试自动运行，未主动构建IPA、未部署、未真实交易。小Q原始依据、剩余辅助队列参数、SSE/历史分页与UI回归及全仓授权审计仍未完成。

### 本轮实际 CI

- Architecture boundaries [49069865540](https://github.com/huangenxu-prog/Futures/actions/runs/49069865540) completed / success
- Detail pager UI regression [49069865532](https://github.com/huangenxu-prog/Futures/actions/runs/49069865532) queued
- Trade client compile-only [49069865520](https://github.com/huangenxu-prog/Futures/actions/runs/49069865520) queued
- Four layout modes acceptance [49069865519](https://github.com/huangenxu-prog/Futures/actions/runs/49069865519) queued

不得将源码清理、编译或原生对照失败冒充完整交付通过。

## 79. 2026-12-13 SSE中间层无效回调与正式版诊断开销清理

- 用户继续授权实际精简；唯一分支 `rebuild/ipad-adaptive`，回滚点 `b2af54e19406474cf9e6b8140bd6e3170ccf3a09`，业务源码 `798ac32d67616628b2c6395c55715735e1686e8e`，提交时间（北京时间）2026-12-13 13:11:10.000 UTC+8。保留小Q参考优化、十字线显示层、已认可UI、免费SDK约束。
- 逐段核查 MarketDataService.swift 的 HTTP/SSE 会话创建、events 消费、SSEConnectionRouter/SSEEventReceiver，SSELineBuffer.swift、SSEReceiveTrace.swift、现有解析自测和市场协议集成；服务端 market.py 快照/报价/K线SSE 及 production_trade.py SSE。FastAPI 原生 EventSourceResponse 负责服务端传输，URLSession负责连接复用，LaunchDarkly swift-eventsource 3.4.0 的原版 UTF8LineParser/EventParser 负责解析。现有每请求 decoder/task 路由为必要衔接，不贸然重写或合并独立行情传输队列。
- SSEEventReceiver 未注册为 URLSession delegate，SSETaskReceiver 协议也无重定向回调，删除其无调用重定向函数；真正注册的 NoRedirect 和 SSEConnectionRouter 两处拒绝重定向仍保留，私有网关键不会因此被转发。
- SSEConnectionRouter.remove 直接返回字典删除值，完成回调由先查找再移除（两次锁）改为一次原子取出并移除；defer 仍取消任务、清理路由及结束 continuation，不影响其他连接。
- SSEReceiveTrace.record 只在 DEBUG 写日志，但原 receiver 每个数据块仍增长 chunkSequence、每个 K线 frame 在调用前构造 details 字符串。将这些仅供 DEBUG 的状态和字符串格式化移入 #if DEBUG；保留事件到达时间、原生解析器、完整数据、按序 continuation.yield、错误处理、Release 性能采样及 DEBUG 原有诊断。属于减少不必要工作，不声称实际性能提升百分比。
- docs/client-baseline.json 仅登记 MarketDataService.swift 的新 blob 与具体原因；实际 Git 树56个 App/Vendor 文件哈希全部匹配，无缺失、新增或未批准文件；未修改冻结检查器、工作流及验收断言。
- 服务端 Snapshots.last_time 用于断线后防止倒退窗口，tail_base 用于增量基准身份，未见等价替代证据；保留。Trading SSE 前后会话确认属于传输身份衔接，不恢复已取消的业务委托限制。尚未完成全量语义审计。前轮491e742d 三个服务端CI通过；2811cfa5架构通过，客户端编译运行中，布局/详情排队。四布局旧iPhone纯原生对照失败仍为待验证阻塞；不恢复自研手势，不放宽测试。
- 本轮仅客户端与登记文档；未构建IPA、未部署、未真实交易；无真机性能对比。继续核查剩余SSE中间层、行情快照、Vela分页、交易反馈、授权和参数依据。

### 实际 CI

- Trade client compile-only [49070346598](https://github.com/huangenxu-prog/Futures/actions/runs/49070346598) queued
- Architecture boundaries [49070346484](https://github.com/huangenxu-prog/Futures/actions/runs/49070346484) completed / success
- Four layout modes acceptance [49070346483](https://github.com/huangenxu-prog/Futures/actions/runs/49070346483) queued
- Detail pager UI regression [49070346486](https://github.com/huangenxu-prog/Futures/actions/runs/49070346486) pending

未完成的编译和回归不记为通过。

## 80. 2026-12-13 交易快照与高频票据重复处理精简

- 用户继续授权实际研发优化。唯一分支 `rebuild/ipad-adaptive`；回滚点 `471a43e42937775d656c9a9ebbf558f850cc6226`；源码提交 `a4d93164b047ce6e7a0f60c86c3470fa3710cd33`、`9aa69d01b6cd020ccf44f8a4e4b931a55d526e2f`，后者提交北京时间 2026-12-13 13:20:03.000 UTC+8。免费 SDK、有效小Q优化、十字线浮窗、已认可界面及既有禁止事项保持不变。
- 逐段读取 live_cutover/trade_gateway.py 的 SDK owner 更新、order_records、snapshot、process_command，client_v1.py 的 project_snapshot、ticket、step、prepare，以及 production_trade.py 和实际测试。官方锁定 TqSdk 3.10.6 [is_changing 实现](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2254) 使用本次 wait_update 的 diff，不消费 diff；同次循环对 orders 的判断可复用。
- trade_gateway.py 每个有效 SDK 更新周期仅调用一次 is_changing(orders)，委托反馈和完整账户快照共享布尔结果。保留未初始化时的读取、独立委托反馈、账户/持仓/成交更新及实际 SDK 委托集合；不新增业务状态或交易限制。离线 fake SDK 回归增加每轮至多一次委托检测的断言，并避免账户/持仓短路掩盖旧重复路径。
- process_command 对 ticket/price_step 原来每次调用 project_snapshot，重复格式化整份账户、所有持仓、委托、成交、排序和统计；核查 ticket 实际只消费原始账户可用资金、持仓方向/数量、提交可用标志及报价；step 只消费报价和输入。改用既有第二次 self.read() 取得的原始快照，不再执行全量展示投影。prepare 仍调用 project_snapshot，以保留现有 closable 等字段；原先等待报价后第二次读取及其现有行为保留，未新增门槛。完整账户快照及交易反馈接口的格式未变。
- 增加集成回归：将 project_snapshot 替换为会抛错的测试函数，ticket 和 price_step 仍应成功并保持原票据/价格，证明不走全量投影；保留既有准备、确认、撤单、成交、会话及金额断言。注意此处离线模拟并非真实经纪商操作，实际收益需真机/真实服务端性能测量。
- 前轮798ac32d Trade client compile-only 49070346598 与 Architecture boundaries 49070346484 已核实 success；详情及四布局仍待执行。2811cfa5 编译49069865520 success，相关详情及四布局最近仍 in_progress；旧iPhone导航回归阻塞尚未解决。
- 本轮未改客户端、图表、手势、工作流、验收门槛；未构建 IPA、未部署、未真实交易。继续核查其余快照转换、Vela历史分页、剩余参数依据和全仓授权，尚不具备完整交付条件。

### 实际 CI

- `a4d93164b047ce6e7a0f60c86c3470fa3710cd33`：Architecture boundaries [49071017493](https://github.com/huangenxu-prog/Futures/actions/runs/49071017493) completed / success；Gateway Streaming Tests [49071017601](https://github.com/huangenxu-prog/Futures/actions/runs/49071017601) in_progress；Galaxy live trade contract [49071017555](https://github.com/huangenxu-prog/Futures/actions/runs/49071017555) completed / success
- `9aa69d01b6cd020ccf44f8a4e4b931a55d526e2f`：Gateway Streaming Tests [49071089046](https://github.com/huangenxu-prog/Futures/actions/runs/49071089046) in_progress；Architecture boundaries [49071088995](https://github.com/huangenxu-prog/Futures/actions/runs/49071088995) completed / success；Galaxy live trade contract [49071089035](https://github.com/huangenxu-prog/Futures/actions/runs/49071089035) completed / success

未完成检查不冒称通过；未作实际性能百分比结论。

## 81. 2026-12-13 K线历史页精确边界定位优化

- 用户继续授权实际研发；唯一分支 `rebuild/ipad-adaptive`，回滚点 `498bff0c49f9e8e67eb55f507e230e7f4bd96275`，业务源码 `a2b3e0ed7ed6c465142663d48cd75214bcc1c7ca`，提交北京时间 2026-12-13 13:24:19.000 UTC+8。
- 核查 market.py history_page、已验证 SDK 窗口转换、serial_history.py、history.py、Vela 历史分页衔接及现有回归。现行 SDK 快照按时间严格递增，历史实时窗口快速路径原先遍历全部行构造前缀，再检查边界存在；改用 Python 3.11 标准库 bisect_left（网关CI已锁定3.11）直接定位排他时间边界，仅截取所需页。定位从 O(n) 降为 O(log n)，输出页复制仍为 O(count)。不另建索引或历史缓存，不改变请求规模、数据来源、真实K线或分页协议。
- 保留原条件：边界必须实际存在且有足量前序K线，才采用 SDK 实时页；不存在的时间、超出窗口或不足一页仍进入原有归档/已验证序列路径。保留交割身份、历史数据真实性、SDK 深度上限。Vela 原生历史合并和现有宿主分页触发本轮未改，不能称其审计已结束。
- test_market.py 在原有真实 SDK 页优先和不拼接归档回归基础上，增加精确页长边界、窗口内不存在时间、窗口外时间及含正常时间间隔的历史页断言，确认不因二分定位误切换数据来源。未修改其他断言或验收门槛。
- 第80节两个源码提交的 CI 已全部核实 completed/success：a4d93164（架构49071017493、银河49071017555、网关49071017601）；9aa69d01（架构49071088995、银河49071089035、网关49071089046）。798ac32d 的客户端编译及架构成功，四布局49070346483仍运行中、详情49070346486仍pending，完整交互尚未验收。
- 保留小Q有效优化、十字线浮窗、免费SDK约束及界面；未构建IPA、未部署、未真实交易。复杂度改善有源码依据，实际耗时及真机体感提升尚无测量。剩余全仓审计、分页及客户端回归未完成。

### 实际 CI

- Gateway Streaming Tests [49071450056](https://github.com/huangenxu-prog/Futures/actions/runs/49071450056) in_progress
- Architecture boundaries [49071450048](https://github.com/huangenxu-prog/Futures/actions/runs/49071450048) completed / success

## 82. 2026-12-13 历史查询重复身份判断精简及分页诊断核查

- 用户继续授权实际优化。唯一分支 `rebuild/ipad-adaptive`；回滚点 `3080bd9e9e3003a9931033fb4dd63a7976dea96d`；业务源码 `aba44b97d8fb9949af310f8dfedbac0ea2900232`，提交北京时间 2026-12-13 13:29:44.000 UTC+8。
- market.py history_page：同次查询复用 verified_future 和 reused_code，避免重复执行相同合约正则分类。明确交割月份的 CZCE 别名在实时页之前已与 catalog 核对；CZCE 分支不会进入非CZCE归档 await，至 serial_history.page 之前没有挂起点，故删除第二处相同别名判断。保留首次身份校验、缺失元数据拒绝及异步 SDK 查询后的身份复核，保留非CZCE归档优先和其余数据来源。不是取消合约真实性判断。
- test_serial_history.py 新增明确交割别名的测试：正确月份可取实时页；目录月份冲突时，无论完整实时页还是需请求历史的最早边界均返回503 history_identity_unverified，且不启动辅助SDK。实际CI结果见下。
- catalog.py 完整文件中 math 仅出现于 import，删除无用导入。
- 核查 ChartAssets/Vela/bridge.js history:complete/historyStatus、VelaChartHost.swift 消息接收和 scripts/vela-numerical-test.cjs 第469行：historyStatus 虽未在 Swift 消费，却被实际浏览器测试用于历史完成验证，保留，不按无效消息删除。原生历史分页的宿主触发、深度策略和剩余固定参数仍待进一步核查。保留十字线数值浮窗及小Q有效优化。
- 上轮 a2b3e0ed 的 Architecture boundaries 49071450048、Gateway Streaming Tests 49071450056 均核实 completed/success；SSE客户端编译及架构通过，最新四布局49070346483最近仍运行、详情49070346486最近仍pending。客户端完整交互和真机性能尚未通过完整验收。
- 本轮未改客户端、UI、工作流或验收门槛；未构建IPA、未部署、未真实交易。不声称具体性能提升或全仓整改完成。

### 实际 CI

- Gateway Streaming Tests [49071887202](https://github.com/huangenxu-prog/Futures/actions/runs/49071887202) in_progress
- Architecture boundaries [49071887252](https://github.com/huangenxu-prog/Futures/actions/runs/49071887252) completed / success

## 83. 2026-12-13 Vela历史页重复主线程校验清理

- 用户继续授权实际优化。唯一分支 `rebuild/ipad-adaptive`；回滚点 `d489450c39f2938a7c3535f37be3f3a2bd3dc86a`；业务源码 `f0159d52722bd315f00fcac0568021d6fc8d1bef`，提交北京时间 2026-12-13 13:33:09.000 UTC+8。
- 核查 ChartAssets/Vela/bridge.js provider、历史请求和分页完成事件，VelaChartHost.swift older/onHistory、MarketDataService.swift fetchOlder/historyPage、KlineStartupMerge.swift validHTTPWindow，以及真实浏览器历史回归 scripts/vela-numerical-test.cjs。MarketDataService 已严格验证 HTTP 状态、合约/周期、最大页长、真实OHLCV、递增时间及排他边界，并仅返回非空已校验页面；空页仅在服务端明确窗口结束时转为 noData。宿主取得同一不可变值数组后再次执行 validHTTPWindow，属重复全页遍历；删除第二次遍历及宿主重复 min(10000,count)，网络适配层仍按SDK最大10000处理，桥接原有上限也未变。保留请求取消、页面活跃状态、合约/周期切换防串页及 JS provider 边界检查；不改变历史返回内容和绘图。
- Vela 仍负责历史合并、缓存及回填。当前宿主深度倍增钩子由浏览器5300根历史分页测试覆盖（测试设计非本轮实测通过），暂不改变初始200根、分页增长或历史深度参数，尚需核查上游等价能力和来源。十字线事件、数值浮窗、联动、界面、小Q有效策略均不改。
- docs/client-baseline.json 仅更新授权修改的 VelaChartHost.swift blob 与原因，实际 Git 树 56 个 App/Vendor 文件全匹配，无缺失、新增、未登记变化；不改检查器、测试断言、工作流。
- 第82节 aba44b97 架构49071887252、网关49071887202 均核实 completed/success。798ac32d 编译与架构成功，四布局49070346483最近运行中、详情49070346486最近pending。2811cfa5 四布局49069865519已失败（本轮只确认状态，尚未读取该次具体失败日志，不能归因）；详情49069865532最近运行中。原生交互尚未完成验收。
- 本轮未构建IPA、未部署、未真实交易；减少一次主线程整页校验属明确工作量精简，未测真机耗时和性能增幅。剩余分页策略、快照、授权、参数依据及UI回归仍待核实。

### 实际 CI

- Four layout modes acceptance [49072192972](https://github.com/huangenxu-prog/Futures/actions/runs/49072192972) in_progress
- Trade client compile-only [49072192967](https://github.com/huangenxu-prog/Futures/actions/runs/49072192967) in_progress
- Detail pager UI regression [49072192992](https://github.com/huangenxu-prog/Futures/actions/runs/49072192992) pending
- Architecture boundaries [49072192965](https://github.com/huangenxu-prog/Futures/actions/runs/49072192965) completed / success

## 84. 2026-12-13 行情板无变化重配与目录重复处理清理

- 用户继续授权实际研发，唯一分支 `rebuild/ipad-adaptive`；回滚点 `df81fcf533dacb14bc278b178bd44c402530b7f3`；业务源码 `3d04026e2da4fd1c84fbbaf02939a958d50e0f89`，提交北京时间 2026-12-13 13:38:05.000 UTC+8。
- quotes.py QuoteBoard.configure：原先即使 SDK 发现的品种集合完全相同，也重建 rows/revisions 字典并唤醒所有报价 SSE 订阅者。品种集合相同则直接返回；实际增加/删除仍按原逻辑过滤报价、版本并通知行情与结构订阅者，reset 和正常实时价格通知不变。catalog.replace 仍通过独立 on_replace 回调通知主力预热，因此元数据发现不受影响。test_market.py 扩充原1000次价格事件测试，断言同集合重配不复制字典、不替换或唤醒两个事件；保留真实报价、主力换月、目录发现及清空测试。
- catalog.py：同次目录替换复用已计算 changed 集合生成 retained，去除第二次交割月份分类；原 quote_seen 与待首次报价事件清理、初始报价身份不匹配过滤全部保留。discover 取消查询结果的提前排序去重（allowed 本身是集合，ordered 已确定 SDK 请求排序，最终返回亦排序）；quote 复用 previous，不重复读取字典。未修改 exact quote 时间顺序判断，仍需完整审计并不能据此认定小Q来源。没有额外业务限制。
- 前轮 f0159d52 客户端编译49072192967 与架构49072192965 已核实 completed/success，布局49072192972运行中、详情49072192992 pending。
- 实际读取两次旧四布局失败日志：49069865519 iPad job150940667703 success，iPhone job150940667386 failure，纯原生对照 hiddenRoot true/false 均不能返回，应用设置页滑动失败但系统按钮 probe 成功；49070346483 iPad job150942216760 success，iPhone job150942216523 failure，纯原生对照两种配置同样失败，应用交易设置边缘返回失败但按钮成功。SSE源码的详情回归49070346486 cancelled，并非通过。旧2811cfa5详情49069865532最近运行中。证据不能证明真机失败或证明模拟器为唯一根因；保留验收要求，不恢复自研返回手势、不弱化断言。
- 本轮未改客户端、Vela十字线浮窗、认可界面、SDK权限、工作流或验收门槛。未构建IPA、未部署、未真实交易。实际运行性能未测量，剩余分页增长策略、参数来源、快照及全仓授权与交互验收仍待核实。

### 实际 CI

- Gateway Streaming Tests [49072594200](https://github.com/huangenxu-prog/Futures/actions/runs/49072594200) in_progress
- Architecture boundaries [49072594170](https://github.com/huangenxu-prog/Futures/actions/runs/49072594170) completed / success

## 85. 2026-12-13 分时交易日边界查找精简

- 用户继续授权实际研发；唯一分支 `rebuild/ipad-adaptive`，回滚点 `18d47d086e63bcee14ba5896ff4a3b1609227583`，业务源码 `f8be4b7100a7b17e5fff7ca6a878b5961b9be382`，提交北京时间 2026-12-13 13:42:21.000 UTC+8。
- market.py intraday_session：此前每次分时SSE准备元数据时从末尾逐根扫描当前交易日。核实锁定 TqSdk 3.10.6 [官方源码](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/datetime.py#L85)：交易日按时间顺序非递减（18点切换、周末映射至周一）。现行ValidatedSerialWindow 发布严格递增的K线时间，因此使用Python标准库 bisect_left 在官方交易日映射上直接定位首根本交易日K线，从线性扫描改为对数次查找。仍使用SDK原函数，未自研交易日历，未改变会话起点、完整性标志、行情、SSE频率或分页范围。无需新增缓存、状态或限制。
- test_market.py 保留原有周五夜盘/周一日盘/下一夜盘/空窗口测试，新增单根K线、10000根合成分钟窗口与官方逐条计算对照、对数调用次数断言。合成时间序列仅用于算法验证，不代表实际交易所行情。性能复杂度改善可证实，实际设备及服务器耗时尚未测量。
- 前轮3d04026e Architecture boundaries 49072594170、Gateway Streaming Tests 49072594200 均已核实 completed/success。f0159d52 客户端编译和架构通过，四布局49072192972最近运行中、详情49072192992 pending；2811cfa5详情49069865532最近运行中。旧iPhone原生导航对照失败尚未解决，不能视为已交付。
- 本轮继续核查快照与期权通知机制，未取得足以删除剩余 tail_base、last_time 或等待事件的证据，暂保留；固定参数、小Q原始依据、全仓授权与交互回归仍待核实。保留用户认可的十字线显示层及界面；未构建IPA、未部署、未真实交易。

### 实际 CI

- Architecture boundaries [49072954928](https://github.com/huangenxu-prog/Futures/actions/runs/49072954928) completed / success
- Gateway Streaming Tests [49072954961](https://github.com/huangenxu-prog/Futures/actions/runs/49072954961) in_progress

## 86. 2026-12-13 期权首次请求复用标的级通知

- 用户继续授权实际研发；唯一分支 `rebuild/ipad-adaptive`，回滚点 `71b55fb66deccd905cbf0876b15b77fa088bbd5e`，业务源码 `076c8843d4d1edf5b43c27ea8eec3618d711cad4`，提交北京时间 2026-12-13 13:47:07.000 UTC+8。
- 核查 options.py OptionBook/collect_chain、market.py option_chain/stream_option、现有期权并发与大链测试。原 HTTP 首次等待使用全局 options.event，而实时订阅已使用按标的隔离的 chain_stream/stream_events；每次任意期权链更新都会创建全局事件并唤醒所有等待标的。改为首次 HTTP 等待复用现有 chain_stream 引用计数及对应标的事件。删除全局 event、notify 及三个通知调用；不新增缓存、队列、等待限制或自研调度器。实际期权链订阅仍由 TqSdk get_quote_list/register_update_notify 负责。数据返回、原超时策略、错误状态、期权链无生产数量限制以及 SSE 通知保留。
- 同一标的多个 HTTP/SSE 读者共享事件；成功、错误、取消后通过原 contextmanager 清理引用计数，不会因一个读者退出而移除其他读者的事件。保留 reset 唤醒全部在读标的的现有语义。没有扩大为重新设计 SDK 断线恢复。
- test_market.py 新增三个并发 HTTP 请求（两读者同标的，第三读者另一标的）的真实 ASGI 路由测试，断言另一标的更新不会唤醒当前事件，取消单个读者后其他读者仍等待，失败后返回既有503并清理所有引用。保留600合约无截断、原期权SSE隔离及所有既有回归。CI尚需核实结果。
- 前轮 f8be4b71 Architecture boundaries 49072954928 和 Gateway Streaming Tests 49072954961 均已核实 completed/success。Vela宿主 f0159d52 编译和架构已成功，四布局49072192972 最近运行中，详情49072192992 最近pending。旧2811cfa5详情49069865532最近运行中；iPhone边缘返回阻塞未解决。没有真机或免费SDK账户实时联调证据。
- 未修改客户端、十字线数值显示、现有界面、固定参数、工作流及验收门槛；未构建IPA、未部署、未真实交易。本轮减少跨标的无效通知，但未测实际性能提升比例。全仓授权、剩余固定参数及Vela分页策略仍待核查。

### 实际 CI

- Gateway Streaming Tests [49073348598](https://github.com/huangenxu-prog/Futures/actions/runs/49073348598) in_progress
- Architecture boundaries [49073348543](https://github.com/huangenxu-prog/Futures/actions/runs/49073348543) completed / success

## 87. 2026-12-13 精确合约目录无消费者通知与共享事件分配清理

- 用户继续授权实际研发；唯一分支 `rebuild/ipad-adaptive`；回滚点 `a6dfe4857f0d8338d499da0b96cea7465a7583d7`；业务源码 `12455eb24eb4076efb668abf18f27a5661b82b52`，提交北京时间 2026-12-13 13:52:03.000 UTC+8。
- 核查 catalog.py、market.py、现行行情/期权测试及相关运维脚本，目录全局 event/notify 在现行行情路径未发现消费者；首次报价由 quote_events/quote_seen 驱动，实时合约由 exact_stream/stream_events 驱动，目录变化对主力预热由 on_replace 通知。删除全局 event、notify 和 replace/quote/reset_quotes 中无消费者的通知调用，保留上述三类真实消费者。未删除首次报价独立事件：它与实时通知语义不同，初次无报价回调、交割身份变化和 reset 必须唤醒首次等待，而单纯元数据变化不能被误判成首份报价。未修改现有时间顺序策略及身份校验。
- catalog.py exact_stream/await_quote 与 options.py chain_stream 原用 dict.setdefault(key, asyncio.Event())，已有共享事件时也先构造一个丢弃的 Event。改为仅在事件缺失时创建；现有读者引用计数、取消、通知、重连及数据返回语义不变。无新增业务状态、等待限制或队列。
- test_market.py 保留原实时隔离、目录变化、首次报价及期权并发回归，新增共享事件已有读者时 Event 构造器不再调用的断言，并确认无用全局目录事件被移除。减少资源分配有源码依据，尚无实际性能测量。
- 上轮076c8843架构49073348543、网关49073348598 均核实 completed/success。f0159d52 编译、架构成功，四布局49072192972 和详情49072192992 查询时运行中。已读取2811cfa5详情49069865532 job150940667567实际失败日志：共享入口第237行、缩放未改变实际范围第360行、龙虎榜返回第550行、行情页边缘返回第730行、财历各Tab返回失败。该次日志未见自选排序失败，不因此认定所有排序问题已修复；前轮原生对照仍有失败。不能宣称真机交互或整体回归通过，不恢复自研手势、不放宽断言。
- 本轮未改客户端、图表、十字线显示、界面、SDK限制、工作流或验收门槛。未构建IPA、未部署、未真实交易。剩余固定参数、小Q原始依据、Vela分页策略及全仓授权审计未结束，客户端交互仍为交付阻塞。

### 实际 CI

- Gateway Streaming Tests [49073754201](https://github.com/huangenxu-prog/Futures/actions/runs/49073754201) in_progress
- Architecture boundaries [49073754200](https://github.com/huangenxu-prog/Futures/actions/runs/49073754200) completed / success

## 88. 2026-12-13 用户调整研发顺序：暂缓交互，继续底层精简及参数审计

- 用户明确：“第一阶段放一放，优化后面的”。A01–A06 交互问题暂缓修复，保留已有失败证据及原验收门槛，不等于取消功能或批准恢复自研手势。先处理 B01–B08 底层技术债、固定参数、全仓功能授权审计，再进行适用的离线验收。实际免费账户、生产与真机验收仍需独立权限和环境。唯一分支 `rebuild/ipad-adaptive`；回滚点 `d0f87561f065a5f4d312e5c3143dadc426a32e4d`；业务源码 `77148e37399f6cdbcf18cb2adbd7db0bd0f22e14`，提交北京时间 2026-12-13 13:58:22.000 UTC+8。
- 本轮 B07：trade_gateway.py prepare 不再转换完整账户/持仓/委托/成交展示快照。client_v1.py 将 project_snapshot 既有可平量逻辑原样抽取为 closable_capacity，交易确认仅读取选中持仓，非SHFE/INE 使用同一计算；SHFE/INE 继续使用原平今平昨数量。保留可平数量未知、数量不足提示（非额外本地下单门槛）、原报价、方向、价格、手数和 SDK 执行路径；未恢复委托账本。新增离线用例，禁止调用全量投影时仍能生成普通平仓、超可平提示及平今确认。真实交易未发生。
- 固定参数溯源：实际读取 docs/HISTORY_PAGING_AUDIT_2026-12-06.md，明确记录初始200根（首屏不增加）、SDK常驻1200根（避免每个订阅常驻5000根）及历史5000根目标（旧容量方案，并非SDK上限）；这些属于已有项目技术决策证据，不能说全部无依据，亦不能冒称小Q原始实现。现行SDK最大10000有官方依据。24行窗口仍只有参考客户端注释，900秒预热仍待原始证据；不更改上述参数。读取 docs/ops/ranking-integration.md 和 option-greeks-integration.md，确认辅助会话单并发、有限缓存/队列及共享锁存在既有设计记录；具体4/2待处理上限、128/32缓存条目与300/3600/45秒TTL尚未找到明确数值依据，不将整个资源控制视为无授权业务限制，暂保留待查。历史5000目标与客户端当前10000深度请求的协调仍待核查。
- B01/B02/B03/B05/B06/B08尚未结案；已读取 DirectChartFeed、相邻页生命周期、MarginPreview、交易SSE及辅助查询实现，未取得完全等价替代证据。不可因看到旧名称或私有接口就盲删，不新增备用机制。B04 已完成多轮快照/通知精简，仍需最终语义审计。
- 前轮12455eb2架构49073754200及网关49073754201均 completed/success。f0159d52四布局49072192972 iPad job150948092468 success、iPhone job150948092710 failure；再次读取日志，纯原生两种对照均失败，交易设置边缘返回失败但系统按钮成功。详情49072192992最近 in_progress。按用户要求暂缓该类修复，不放宽测试。
- 未修改客户端、十字线数值浮窗、已认可界面、工作流或验收门槛；未构建IPA、未部署、未真实交易。尚无实际性能测量，不能宣称全仓整改完成。

### 实际 CI

- Architecture boundaries [49074258867](https://github.com/huangenxu-prog/Futures/actions/runs/49074258867) completed / success
- Gateway Streaming Tests [49074258847](https://github.com/huangenxu-prog/Futures/actions/runs/49074258847) in_progress
- Galaxy live trade contract [49074258844](https://github.com/huangenxu-prog/Futures/actions/runs/49074258844) completed / success

## 89. 2026-12-13 小Q早期开源源码重新溯源（仅研究记录）

- 用户要求重新研究小Q并对比。期汇源码基准/回滚点 `42b9ba2de466b5a50cf567b9a7649699b9144164`；原官方仓库404，三个保留副本一致为2019-06-25 1.19.9 `f43809c8779d39ad92a458cc90713f5d55f44b2b`，README确认为快期小Q，GPL-3.0。详见 [专项证据报告](XIAOQ_REFERENCE_AUDIT_2026-12-13.md)。
- 已从实际源码确认24行订阅窗口与初始200根，历史按左缘+100；滚动停止才订阅、重复列表去重、增量更新与可见页通知生命周期。期汇后期倍增、1200/5000与SDK10000不同来源；900待查，16/48不恢复。过去实际引用的具体SHA仍不能断言。
- 仅研究文档，无业务源码修改、未构建IPA、未部署、未真实交易；不触发主动验收，不更改规则。交互问题继续暂缓；现有记录及门槛保留。

## 90. 2026-12-13 用户取消无依据的限定：预热定时与龙虎榜一年限制

- 用户明确：“没有依据的限定，取消！” 延续暂缓 A01–A06 交互修复的决定。唯一分支 `rebuild/ipad-adaptive`；回滚点 `44b62dd1400e08c1d1557d2ccad8d656e3cc025d`；业务源码 `0190b22d43a4b23eef4d4f8f8046ecc4912057a4`，提交北京时间 2026-12-13 14:10:42.000 UTC+8。
- LightMarketView.swift 删除自选预热900秒冷却、循环睡眠及两份客户端时间/签名状态。复用已有 .task(id: warmTaskID) 的首页可见、前台及自选合约身份变化触发；服务端 register 依据 store.keys 去重，SDK collect 的 wanted 跨SDK重连保留，不因重复HTTP请求新开订阅。一次预热失败或服务器整个进程重启且首页始终不变时，不再靠900秒定时自动补预热；下一次已有生命周期/身份事件重新提交，直接图表请求仍按需注册。预热非数据获取的正确性前提，实际加载时延仍待验证。没有增加新轮询或备用机制。
- market.py / TermStructureView.swift 删除滚动366/365天龙虎榜历史限制，改为锁定 [TqSdk 3.10.6 官方接口文档](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2756-L2848) 的2020-07-20数据起始日期至中国当前日期。保留真实合约身份、官方返回的准确日期、空数据不伪造、未来日期拒绝。新旧客户端服务器要配套才能完整解除限制。不承诺任意合约或免费账户能查询所有历史日。新增真实ASGI路由测试（SDK loader替身），验证超过一年请求、官方起始日被接收，以及超出官方日期范围/未来日期拒绝。
- 24行、首屏200已由小Q 1.19.9原始保留副本证实，保留。1200常驻为12-06历史审计已记录的资源设计，5000为既有历史加载目标，10000为SDK原生最大滚动长度；后两者是深度策略而非任意业务拒绝上限。当前Vela固定请求10000可能过度加载，但缩短后可能无法到达旧边界或误触历史结束，尚未取得等价方案，暂不盲改。辅助待处理4/2上限仍需要处理：存在共享锁与shield后续执行，直接删队列上限会导致已超时请求继续堆积；需核查取消生命周期及既有证据再移除无依据的数量拒绝。缓存期限、其他无依据固定参数继续审计。16/48/512已删除不恢复。
- 更新两项客户端授权记录与实际blob，完整App/Vendor 56 文件哈希匹配；不改架构检查器、工作流、手势或视觉布局。前轮交易精简实际CI：Gateway Streaming Tests 49074258847 completed/success；Architecture boundaries 49074258867 completed/success；Galaxy live trade contract 49074258844 completed/success。
- 本轮未构建IPA、未部署、未真实交易；不宣称所有无依据限制均已清除，未测真机性能；完整客户端交互验收仍按原门槛暂缓。

### 实际 CI

- Four layout modes acceptance [49075320374](https://github.com/huangenxu-prog/Futures/actions/runs/49075320374) in_progress
- Trade client compile-only [49075320440](https://github.com/huangenxu-prog/Futures/actions/runs/49075320440) in_progress
- Detail pager UI regression [49075320432](https://github.com/huangenxu-prog/Futures/actions/runs/49075320432) pending
- Gateway Streaming Tests [49075320414](https://github.com/huangenxu-prog/Futures/actions/runs/49075320414) in_progress
- Architecture boundaries [49075320391](https://github.com/huangenxu-prog/Futures/actions/runs/49075320391) completed / success

## 91. 2026-12-13 用户要求把参考依据及限制决定直接写入源码

- 用户明确：“都给我代码里注释上去，别下次又不知道了！” 唯一分支 `rebuild/ipad-adaptive`，回滚点 `e1b448d66bf773fdafa6306cd0aa231561c8282f`，注释提交 `164384ece3f1d104eaa631c0d27685d415bfd5c4`、`c74e9d7738da632fc9e41282f5c77dd06e22d014`。末次注释提交北京时间 2026-12-13 14:16:48.000 UTC+8。
- Swift五文件：LightMarketView、KlineStartupMerge、MarketDataService、VelaChartHost、TermStructureView；图表及服务端五文件：bridge.js、market.py、serial_history.py、ranking.py、option_greeks.py。参数旁直接标注已证实小Q 1.19.9（锁定提交f43809c8779d39ad92a458cc90713f5d55f44b2b、源文件及行号）、官方TqSdk 3.10.6（锁定提交4ca1760a9d5908d4ff4e55606ed98ad27be829a1）、项目历史设计、用户取消与待审计。
- 明确24/200的用途而非全局上限；记录小Q历史+100与Vela倍增的不同含义、1200项目常驻依据、5000最低深度与固定10000请求的待审计性质、10000 SDK单序列边界、300/1100默认值待查、官方龙虎榜起始日期。16/48/512/900秒/365及366天已取消，不得恢复或换值重建；4/2排队上限和128/32缓存、300/3600/45秒TTL标注未证实，仍需完成实际整改，不视为已经取消。
- 逐文件比较去除注释后的文本完全一致；仅注释及授权文件哈希变化，无运行逻辑变化。App/Vendor全部56文件实测哈希匹配。更新AGENTS强制溯源规则，不修改检查器或降低验收。
- 第90节实际网关已通过。各提交CI状态如下，以真实Actions为准；未构建IPA、未部署、未真实交易。交互修复继续暂缓；本轮不声称全部参数已完成审计。

- 0190b22d43a4b23eef4d4f8f8046ecc4912057a4: [Architecture boundaries 49075320391](https://github.com/huangenxu-prog/Futures/actions/runs/49075320391) completed/success；[Four layout modes acceptance 49075320374](https://github.com/huangenxu-prog/Futures/actions/runs/49075320374) in_progress/未完成；[Gateway Streaming Tests 49075320414](https://github.com/huangenxu-prog/Futures/actions/runs/49075320414) completed/success；[Trade client compile-only 49075320440](https://github.com/huangenxu-prog/Futures/actions/runs/49075320440) completed/success；[Detail pager UI regression 49075320432](https://github.com/huangenxu-prog/Futures/actions/runs/49075320432) completed/cancelled
- 164384ece3f1d104eaa631c0d27685d415bfd5c4: [Trade client compile-only 49075758311](https://github.com/huangenxu-prog/Futures/actions/runs/49075758311) queued/未完成；[Architecture boundaries 49075758220](https://github.com/huangenxu-prog/Futures/actions/runs/49075758220) completed/success；[Four layout modes acceptance 49075758235](https://github.com/huangenxu-prog/Futures/actions/runs/49075758235) queued/未完成；[Detail pager UI regression 49075758242](https://github.com/huangenxu-prog/Futures/actions/runs/49075758242) completed/cancelled
- c74e9d7738da632fc9e41282f5c77dd06e22d014: [Architecture boundaries 49075835870](https://github.com/huangenxu-prog/Futures/actions/runs/49075835870) completed/success；[Gateway Streaming Tests 49075835853](https://github.com/huangenxu-prog/Futures/actions/runs/49075835853) in_progress/未完成；[Vela numerical contract 49075835863](https://github.com/huangenxu-prog/Futures/actions/runs/49075835863) queued/未完成；[Detail pager UI regression 49075835895](https://github.com/huangenxu-prog/Futures/actions/runs/49075835895) pending/未完成

## 92. 2026-12-13 删除龙虎榜与希腊值无依据固定排队上限

- 用户继续授权底层精简，唯一分支 `rebuild/ipad-adaptive`；业务源码 `495a2b1d78fc05acbb6dd8471645e7ab11eb5221`，北京时间 2026-12-13 14:24:18 UTC+8；回滚点 `49e7aa67d60ede0aa952bfdd980acc7ecab4e987`。
- ranking.py 与 option_greeks.py 删除4/2待处理数量拒绝，不另设数量上限；保留已有共享 asyncio.Lock 单会话串行、同key合并、成功结果缓存及官方SDK调用。使用标准库Task取消与等待者引用计数：最后等待者退出且尚未执行时取消排队任务；运行中的 to_thread 保持锁直到SDK线程结束，避免取消HTTP等待者导致并行SDK会话。未改变价格、交易、模型计算、HTTP既有超时、缓存容量和TTL。源码旁记录取消决定。
- test_ranking.py 增加两组参数化离线回归（龙虎榜/希腊值各一组）：6个不同key不受旧上限拒绝、共享等待者退出不影响其余读者、无等待者的排队任务不执行、取消后同key可重新请求、已执行任务保留共享锁及合并语义。新增测试尚未实际执行，不能声明通过；等待原有push CI结果，不主动发起构建。上轮 c74e9d77 网关49075835853及架构49075835870 已核实 completed/success；Vela49075835863 queued、详情49075835895 pending；164384ec 架构49075758220 success，编译49075758311 queued、四布局49075758235 in_progress、详情49075758242 cancelled。
- 未修改客户端、已认可界面、十字线、交易规则、架构检查器或工作流，未构建IPA、未部署、未真实交易。剩余缓存容量/TTL、历史深度策略、完整授权审计及暂缓的交互验收仍需核查；未测生产时延及免费账户并发行为。累计已取消16/48/512、900秒、365/366天及本轮4/2；保留小Q 24/200、SDK原生10000与已有项目常驻1200设计，5000/固定10000请求仍待审计。

## 93. 2026-12-13 历史冷加载按真实行情边界确定首次请求深度

- 用户继续授权底层精简，唯一分支 `rebuild/ipad-adaptive`；业务源码 `6c3063e924609f152d9d43881ff36056ed0d661a`，北京时间 2026-12-13 14:27:35 UTC+8；回滚点 `c68790313ba9f77b48f7cead6d5b146dfa06fe2e`。
- market.py、serial_history.py：对现有Vela请求SDK最大10000深度、且排他边界确实位于已验证常驻行情序列的历史页，以常驻序列总长减边界索引加所需页长计算首次SDK滚动请求深度（含最新可能未完成K线）；不猜交易时间、不设另一固定最小值。例：1200根序列首根之前请求300根，首次SDK深度1500，而非10000。保留原深度合同、缓存完整页优先、合约身份校验、SQLite真实数据及SDK单序列上限；初始窗口不足时仍可扩展到原请求深度，不能把较小窗口边界当成真实历史结束。无新数据源或业务算法。对超出常驻窗口、没有可靠索引的请求仍保留原路径。5000旧默认深度及客户端传输10000尚未整体取消，继续研究；额外会话扩展可能抵消节省，未测真机/生产性能。
- test_serial_history.py 添加2项真实HTTP路由参数化回归，使用合成SDK数据，分别验证常驻边界同步和落后50根时的请求深度、精确页内容、更旧历史可达及最终滚动边界。新增用例尚未运行，不冒称通过。第92节实际网关 [49076497147](https://github.com/huangenxu-prog/Futures/actions/runs/49076497147) completed/success，job150961627560日志为 python -m pytest -q server/rebuild，163 passed, 1 warning；架构 [49076497168](https://github.com/huangenxu-prog/Futures/actions/runs/49076497168) completed/success。第93节以push CI实际结果验收。
- 未修改客户端、界面、十字线、SDK专业能力、交易规则、验收脚本或工作流，未构建IPA、未部署、未真实交易。累计保留已取消16/48/512、900秒、365/366天、4/2排队上限决定；24/200有小Q证据、1200有项目记录、10000为SDK原生边界。剩余固定5000/10000请求的完整按需方案、缓存容量/期限、逐行授权审计及暂缓交互回归继续核查。

## 94. 2026-12-13 由Vela官方配置接管成交量自动创建策略

- 用户明确要求继续优化，能交给天勤SDK就交给SDK、能交给Vela就交给Vela。唯一分支 `rebuild/ipad-adaptive`；业务源码 `054bf45d1cc52e804a9faf2ce4c9b44e7c5476e5`，提交时间 2026-12-13T06:31:35Z；回滚点 `21085f4315f5d0967e17d9a405115996c0192976`。
- 核实锁定Vela 0.11.2（3f2e31d42d96a87a064eacecf33cca4c881669ad）[官方options.ts L175-L178](https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/core/options.ts#L175-L178) 提供volume:false；[EngineOrchestrator.ts](https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/core/engine/EngineOrchestrator.ts#L1609-L1632) 自动创建受此配置控制；addNativeIndicator在L2105起对单实例已有handle直接返回、新实例按options.inputs初始化。现有bridge先允许自动创建再遍历删除未选volume、对volume再重复setInputs。改用官方volume:false，原用户VOL选择直接调用官方addNativeIndicator，删上述两段应用层补偿；保留既有用户选择、颜色/参数、指标handle生命周期、布局与其他指标，不新增引擎或手势，不改Vela上游及补丁。参数旁注明来源。
- scripts/vela-numerical-test.cjs 增加真实浏览器回归：全新未选VOL不自动出现（包括延后创建）、选中唯一原生VOL、相同配置保留handle、取消及重新选中。新增测试尚未实际运行，不冒称通过。上轮实际 [Gateway Streaming Tests 49076783360](https://github.com/huangenxu-prog/Futures/actions/runs/49076783360) completed/success，job150962524735 日志165 passed,1 warning；[Architecture boundaries 49076783286](https://github.com/huangenxu-prog/Futures/actions/runs/49076783286) completed/success。
- 核实官方历史API setMarket({bars})及historyComplete、backfill负责分页、合并及代际取消；锁定版本普通蜡烛viewport事件仅驱动range-aware指标重算，不自行增深，因此保留原有左缘深度触发衔接，不擅自删除历史拖动能力。尚未证明固定5000/10000、缓存TTL/容量、其他技术债可直接等价移交，继续审计。
- 未修改Swift、界面布局、十字线显示、交易、上游库、验收规则及工作流；未构建IPA、未部署、未真实交易。累计保留已取消16/48/512、900秒、365/366天、4/2排队上限；小Q 24/200及SDK10000边界保留，1200有项目记录，第93节按需首载通过服务端回归。真实账户、真机及第94节浏览器CI尚待验收，不能宣称全仓精简完毕。

## 95. 2026-12-13 精确合约报价移除本地时间覆盖规则

- 用户继续授权底层精简，沿用天勤SDK/Vela/PineTS接管原则；唯一分支 `rebuild/ipad-adaptive`；业务源码 `ed8a9d83e37ee27f404a86d9474ad8592bfb89b5`，提交UTC 2026-12-13T06:35:10Z；回滚点 `c1ad974c0a2a3d1e56170a7547e4f52d73cef447`。
- catalog.py：精确合约报价原先只有time字符串不早于缓存值才接受，可能把SDK当前快照覆盖成旧价格。核实market.py collect/drain_requests每个精确合约在同一SDK会话内只有一个watch_exact生产者，使用同一ASGI loop.call_soon_threadsafe投递；TqSdk 3.10.6 [get_quote官方源码](https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L422-L429) 返回持续更新的行情引用。删除本地time比较，当前有效快照按生产者到达顺序传递，和已整改主力报价规则一致；不新造价格、时间或补偿规则。保留合约code、交割月份、目录有效性检查、缺失行情清除及变化通知，不修改交易链路或K线时间有序验证。源码旁注明依据。该修改刻意不再屏蔽同一合约的SDK时间回退，真实SDK是否会发生此类事件以及客户端表现仍待现场验证。
- test_market.py 现有HTTP测试保留全部断言，新增较早时间的当前SDK报价必须原样返回、目录同步展示、错误code和交割月份不得覆盖现价的回归断言。尚未运行本轮测试，不冒称通过。第94节实际CI：Architecture boundaries [49077128691](https://github.com/huangenxu-prog/Futures/actions/runs/49077128691) completed/success；Four layout modes acceptance [49077128692](https://github.com/huangenxu-prog/Futures/actions/runs/49077128692) in_progress/未完成；Vela numerical contract [49077128719](https://github.com/huangenxu-prog/Futures/actions/runs/49077128719) in_progress/未完成；Detail pager UI regression [49077128610](https://github.com/huangenxu-prog/Futures/actions/runs/49077128610) pending/未完成。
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

