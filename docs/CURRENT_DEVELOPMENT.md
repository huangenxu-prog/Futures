# 期汇当前唯一开发基准与全局审计

## 2026-12-13 小Q早期真实源码证据（最新研究）

- 参考版本1.19.9、f43809c8779d39ad92a458cc90713f5d55f44b2b；真实源码证实24行订阅与200根首屏，历史扩展+100不同于Vela深度倍增。详见 [专项对照](XIAOQ_REFERENCE_AUDIT_2026-12-13.md) 及总日志第89节，覆盖先前“24仅注释”的证据状态。
- 期汇基准 `42b9ba2de466b5a50cf567b9a7649699b9144164`；仅记录，无业务源码修改、未构建IPA、未部署、未真实交易。A01–A06仍暂缓修复，900秒及历史深度策略继续核查。

## 2026-12-13 最新用户优先级：暂缓交互，继续底层与授权审计

- 用户明确暂缓 A01–A06 交互修复，先完成 B01–B08、固定参数及全仓授权；原失败与验收门槛保留。分支 `rebuild/ipad-adaptive`；业务源码 `77148e37399f6cdbcf18cb2adbd7db0bd0f22e14`；回滚点 `d0f87561f065a5f4d312e5c3143dadc426a32e4d`。
- B07 删除prepare全量交易展示投影，复用已有选中持仓可平量计算，保持原确认语义，补离线回归。历史文档已证实200/1200/5000设计依据，但非小Q原始证据；24/900及辅助具体限额仍待追溯。详见 DEVELOPMENT_LOG.md 第88节。未构建IPA、未部署、未真实交易。

## 2026-12-13 精确合约目录通知及共享事件清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `12455eb24eb4076efb668abf18f27a5661b82b52`；回滚点 `a6dfe4857f0d8338d499da0b96cea7465a7583d7`。删除无消费者目录全局通知，避免共享事件重复分配；保留首次报价及实时不同语义、身份检查和预热通知。新增回归，第86节期权网关及架构已通过。
- 详见 DEVELOPMENT_LOG.md 第87节。旧详情回归实际失败，最新布局与详情仍在执行，未通过完整验收。未构建IPA、未部署、未真实交易，十字线和界面不变。

## 2026-12-13 期权首次请求复用标的级通知（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `076c8843d4d1edf5b43c27ea8eec3618d711cad4`；回滚点 `71b55fb66deccd905cbf0876b15b77fa088bbd5e`。HTTP首次等待复用期权SSE按标的通知及引用计数，删除全局通知，补多读者隔离/取消/失败回归。上轮分时优化两项CI通过；本轮CI以实际结果为准。
- 详见 DEVELOPMENT_LOG.md 第86节。客户端及十字线未动，剩余授权审计、交互回归和参数依据待核查；未构建IPA、未部署、未真实交易。

## 2026-12-13 分时交易日边界定位优化（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `f8be4b7100a7b17e5fff7ca6a878b5961b9be382`；回滚点 `18d47d086e63bcee14ba5896ff4a3b1609227583`。分时元数据使用标准库二分定位SDK官方交易日边界，保留原返回值和行情频率，补10000根合成对照测试。第84节两项CI均通过。
- 详见 DEVELOPMENT_LOG.md 第85节。完整客户端交互、固定参数及全仓授权仍待验收；不改十字线、界面，不构建IPA、不部署、不真实交易。

## 2026-12-13 行情板无变化重配及目录精简（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `3d04026e2da4fd1c84fbbaf02939a958d50e0f89`；回滚点 `df81fcf533dacb14bc278b178bd44c402530b7f3`。相同品种集合不重复复制行情或唤醒SSE；目录复用身份变更集合及已有报价，删除重复排序。补回归，真实行情通知与目录预热保留。
- 上轮Vela客户端编译和架构通过。两次旧四布局iPad通过/iPhone原生对照与应用边缘滑动失败，系统按钮成功；一轮详情取消，不能视作通过。详见 DEVELOPMENT_LOG.md 第84节。未构建IPA、未部署、未真实交易。

## 2026-12-13 Vela历史页重复主线程校验清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `f0159d52722bd315f00fcac0568021d6fc8d1bef`；回滚点 `d489450c39f2938a7c3535f37be3f3a2bd3dc86a`。删宿主重复全页校验和重复数量截断，保留网络层完整验证、SDK上限、生命周期和切换保护。56文件哈希匹配，十字线及界面未动。
- 详见 DEVELOPMENT_LOG.md 第83节。上轮历史身份CI通过；客户端回归仍未完成，旧布局失败需核查日志。未构建IPA、未部署、未真实交易。

## 2026-12-13 历史身份判断精简（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `aba44b97d8fb9949af310f8dfedbac0ea2900232`；回滚点 `3080bd9e9e3003a9931033fb4dd63a7976dea96d`。复用合约分类并删除同步路径重复别名校验，保留前后必要身份检查；补月份冲突回归。删除 catalog 无用 import。上轮历史分页CI均通过。
- 详见 DEVELOPMENT_LOG.md 第82节。Vela historyStatus 为浏览器验收所用，保留。完整分页审计及客户端交互仍待验收；未构建IPA、未部署、未真实交易。

## 2026-12-13 K线历史页精确边界优化（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `a2b3e0ed7ed6c465142663d48cd75214bcc1c7ca`；回滚点 `498bff0c49f9e8e67eb55f507e230e7f4bd96275`。历史实时页使用标准库二分定位，保留原边界、页长及数据来源规则，补充边界回归。第80节两次源码提交六项CI均成功；本轮以实际CI为准。
- 详见 DEVELOPMENT_LOG.md 第81节。十字线浮窗、界面与小Q有效优化不变。完整客户端交互及剩余审计未完成；未构建IPA、未部署、未真实交易。

## 2026-12-13 交易快照与高频票据精简（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `9aa69d01b6cd020ccf44f8a4e4b931a55d526e2f`；回滚点 `471a43e42937775d656c9a9ebbf558f850cc6226`。同次SDK更新复用委托变化检测；ticket/price_step 不再重复转换完整账户、委托及成交展示数据；prepare 与完整快照协议保留。补离线回归。
- 详见 DEVELOPMENT_LOG.md 第80节。上轮SSE编译及架构通过，新交易CI以实际结果为准；未构建IPA、未部署、未真实交易。客户端交互与剩余优化尚未完整验收。

## 2026-12-13 SSE无效回调及正式版诊断开销清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `798ac32d67616628b2c6395c55715735e1686e8e`；回滚点 `b2af54e19406474cf9e6b8140bd6e3170ccf3a09`。删除无调用重定向回调、完成时重复锁操作、正式版无效DEBUG日志格式化；原生连接池、事件解析、真正重定向拒绝及十字线显示保持不变。56个文件哈希匹配。
- 详见 DEVELOPMENT_LOG.md 第79节。新客户端CI尚未全部通过；未构建IPA、未部署、未真实交易。剩余模块及原生交互回归待验证。

## 2026-12-13 图表无效参数清理与原生导航对照（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `2811cfa5149e896e97fccc8e322d570dbfe44e56`；回滚点 `5444b5ad9a2df56cdd3aca545e274a0c1d306f35`。删除无消费的 previousSettlement 参数，保留 DEBUG 图表性能回放与十字线浮窗。冻结清单56个文件哈希匹配。
- 上轮服务端三项CI通过。四布局iPad通过/iPhone失败，纯原生导航对照同样边缘滑动失败，实际交易设置原生返回按钮通过；不得以此豁免回归或恢复自研手势。详见 DEVELOPMENT_LOG.md 第78节。未构建IPA、未部署、未真实交易。

## 2026-12-13 十字线数值显示明确保留（最新授权）

- Vela 负责原生十字线交互与选中数据，期汇负责已认可的 OHLC 日期时间数值浮窗、格式化、避让及必要事件衔接，严禁作为无效代码删除。详见 AGENTS.md 第14条及 DEVELOPMENT_LOG.md 第77节。
- 本轮仅文档，业务源码仍为 `491e742d980c84c245c87b998e42a11527a8f3cc`；不改手势和界面，不构建IPA、不部署、不真实交易。原有回归阻塞仍待解决。

## 2026-12-13 无调用归档包装与重复数值校验清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `491e742d980c84c245c87b998e42a11527a8f3cc`；回滚点 `e2ea737068985a1893a776a7292b519eeda80e8a`。删除现行无调用 read_archive 包装及重复布尔数值判断，旧历史候选保留。详见 DEVELOPMENT_LOG.md 第76节。
- 上轮三个服务端CI及客户端编译已通过；四布局仍待验收，详情页6项失败仍未修复，龙虎榜实际失败在返回而非入口。未改变界面或验收规则，未构建IPA、未部署、未真实交易。

## 2026-12-13 保证金缓存清理及详情回归阻塞（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `1474708b0a473be84b284b7ec6404b68fcc5a288`；回滚点 `bb9d51c7bac6ff0a88cfebe774bacbe3132af1a5`。删除无用缓存时间及试算参数，保留官方超时和金额；上轮三项服务端CI通过。
- 详情回归49065260420实际6项失败，见 DEVELOPMENT_LOG.md 第75节。不得恢复已禁止自研手势或弱化测试。最新编译/布局仍待验收。未构建IPA、未部署、未真实交易。

## 2026-12-13 保证金无效时间参数清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `3c595f10d17ae58f0242cf128cdcd3e488ab3d50`；回滚点 `49ffac9c1dd612fea58352caa091ee5277bf6b7b`。删除 MarginPreview.request 无效 now 参数，保留 SDK 试算超时、金额及真实交易路径。详见 DEVELOPMENT_LOG.md 第74节。
- 上轮架构和网关均成功，本轮以实际 CI 为准；全仓引用扫描未完成、客户端验收未完成。未构建 IPA、未部署、未真实交易。

## 2026-12-13 无依据希腊值数量限制及历史参数清理（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `35d8d337df479595c4ee15770f633ba7d078d3f8`；回滚点 `5b0af349a8d43f2cce7604f3ad8b7ca43fe5b236`。删除希腊值512合约硬上限、无效 fresh 参数及期权取消异常重复转发；保留 SDK 真实计算和历史边界，补513合约离线回归。
- 详见 DEVELOPMENT_LOG.md 第73节。上轮网关及架构通过，本轮按实际 CI 结果验收；未构建 IPA、未部署、未真实交易。并发队列参数依据和其余模块尚需复核。

## 2026-12-13 废弃预热参数与客户端基准修整（最新）

- 分支 `rebuild/ipad-adaptive`；业务源码 `50cc5d048928862cb4eaa2db12a842de5aef6619`；客户端已授权变更登记 `9b694cb8354ae7680236c2e5eb3b136a8a448758`；回滚点 `f50fb471c14e606b763db49193da070787e1447a`。删除无效全主力批次参数及目录重复判断/取消转发；冻结清单只登记两个已审查文件，56个文件哈希匹配。
- 详见 DEVELOPMENT_LOG.md 第72节。旧专业历史清理 CI 已通过；新网关、编译及布局 CI 以实际运行结果为准。没有修改验收规则，不构建 IPA、不部署、不真实交易。

## 2026-12-13 小Q参考策略决定（最新约束）

- 保留有依据的小Q参考优化；删除无依据的额外限制。16、48已取消且不得恢复。按需加载及24行现有参考窗口暂保留，原始小Q证据待追溯。详见 AGENTS.md 第13条、DEVELOPMENT_LOG.md 第71节。
- 本轮仅文档；源码基准仍为 `8ad7546ceb9e66f2794596d9439d9082b069fb21`，上轮服务端及架构CI通过；客户端验收仍有冻结基准阻塞。无构建、部署或真实交易。

## 2026-12-13 免费历史单链路清理基准（覆盖以下历史）

- 分支 `rebuild/ipad-adaptive`；源码 `8ad7546ceb9e66f2794596d9439d9082b069fb21`；回滚点 `c448fa5487f02f79e8649a9363e128614a7f009b`。已删除专业 ColdHistory 运行模块与独立付费历史导入 CLI，保留免费滚动序列及真实归档，已迁移适用回归测试。
- 详细记录见 DEVELOPMENT_LOG.md 第70节；旧固定发布清单保留作历史证据，禁止直接用于本版部署。上一轮 CI 全部成功，本轮待验证。未构建 IPA、未部署、未真实交易。

## 2026-12-13 免费版 SDK 适配基准（覆盖下方历史）

- 用户确认免费版 TqSdk 3.10.6，生产不依赖专业历史凭据、付费交易状态及付费本地风控。授权分支 `rebuild/ipad-adaptive`；源码基准 `f1ac2fd934594b55594fb16b70b047506610f7e7`，回滚点 `c2f42f3f95053d0f5e1b108396a668f4e894cc60`。
- 生产改走已有滚动历史序列，龙虎榜采用行情账户，保留真实 SQLite 归档；旧专业历史类/显式测试构造尚未物理删除。详见 DEVELOPMENT_LOG.md 第69节及 AGENTS.md 第12条。
- 当前仍待 CI 和免费账号现场验收，未构建 IPA、未部署、未真实交易。

## 2026-12-13 多模块整改最新基准（覆盖以下历史）

- 分支 `rebuild/ipad-adaptive`；源码 `cd99a3042e5d3445b20c762ea59dfbd3837254cf`；本轮回滚点 `b7e32cb51111afe559dab14c4cb6c2f293ab3ff8`。取消16合约串行预热、48品种报价硬上限、详情主力报价本地时间覆盖。
- 详细整改矩阵及实际测试状态见 [DEVELOPMENT_LOG.md 第68节](DEVELOPMENT_LOG.md)。尚未整体完成；不得以文档提交或前轮CI代替本轮验收。不构建 IPA、不部署、不真实交易。

## 2026-12-13 最新研发增量（覆盖下方旧基准）

- 当前唯一授权分支 `rebuild/ipad-adaptive`；源码基准 `d540eda13df0ead7744d3a75757938612e7caaea`；回滚点 `de4422a2113b57c36497edbc482eb69c0a63eb86`；Gateway Streaming Tests [49064903542](https://github.com/huangenxu-prog/Futures/actions/runs/49064903542)：in_progress；Architecture boundaries [49064903469](https://github.com/huangenxu-prog/Futures/actions/runs/49064903469)：completed / success。
- 本轮仅 K 线订阅同步转换包装精简。详细证据、未完成事项及边界见 DEVELOPMENT_LOG.md 第67节。无 IPA 构建、生产部署或真实交易。

## 2026-12-13 当前有效基准（覆盖以下全部历史说明）

- 唯一授权研发分支：`rebuild/ipad-adaptive`，每次开始先核对远程 HEAD；本轮源码基准及回滚点为 `565ad64e0fad85f4be820f506c036282070350cb`。文档提交不能当作已打包版本。
- 已核实源码基准 `565ad64e0fad85f4be820f506c036282070350cb`：架构检查 [49063732046](https://github.com/huangenxu-prog/Futures/actions/runs/49063732046)、行情网关 [49063732043](https://github.com/huangenxu-prog/Futures/actions/runs/49063732043)、实盘交易契约 [49063732047](https://github.com/huangenxu-prog/Futures/actions/runs/49063732047) 均成功。前一提交 `5b2707eb80a9a28bd866de3d6d1d47d9811cc7c2` 的架构 [49063489644](https://github.com/huangenxu-prog/Futures/actions/runs/49063489644) 与行情网关 [49063489677](https://github.com/huangenxu-prog/Futures/actions/runs/49063489677) 均成功。
- 当前只做源码精简与必要回归：TqSdk / Vela / PineTS / SwiftUI/UIKit；回测整体删除，禁止恢复，不增加未经用户授权的功能、限制、补偿或备用实现。
- 当前不构建 IPA、不部署、不真实交易。下一次明确获准构建时改变对外版本号，遵循 AGENTS.md；该打包规则尚未经实际 IPA 验证。
- 总研发记录见 [DEVELOPMENT_LOG.md 第66节](DEVELOPMENT_LOG.md#66-2026-12-13-恢复统一研发记录及当前基准)，具体授权和清理范围见 [architecture-policy.md](architecture-policy.md)。

---

## 历史记录（保留原文，不作为现行开发指令）


更新时间：2026-12-02（北京时间，10:32 之后；以本记录 Git 提交时间为准）。

## 当前基准（覆盖历史文档的分支指令）

- 唯一日常开发、提交和 IPA 构建分支：`rebuild/pinets-pilot`。所有后续会话先读 `docs/DEVELOPMENT_LOG.md`、本文件与实际 HEAD。本文档更新后 HEAD 可为仅文档提交；不得把文档 SHA 当作已构建 IPA SHA。
- 最近已成功构建的产品源码：`11ecf81b0290a50245ebc98a88363fd96c94c37e`；App 2.410，内部构建 509.1，IPA [46795354668](https://github.com/huangenxu-prog/Futures/actions/runs/46795354668)，归档日志 PACKAGED_IDENTITY，artifact ID 15563517081。主题配置测试通过；资金回归 [46795354778](https://github.com/huangenxu-prog/Futures/actions/runs/46795354778) 通过。
- 最新分页回归 [46795354660](https://github.com/huangenxu-prog/Futures/actions/runs/46795354660)：记录时 in_progress。上一版 153ec05 的 [46793935508](https://github.com/huangenxu-prog/Futures/actions/runs/46793935508) 失败，testChartInputAndPaging 第101行，底部间隙9.6667pt超过7.3333pt容差；后续测试未执行。不得降低断言或重构冻结分页来掩盖问题。
- main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb` 是当前基准的祖先，非最新产品。正式 main 前移必须先解决回归、复核独有变更及真机确认。禁止以旧 PR #5 的 test 整体覆盖新代码。当前不直接合并未验收分支，不删除历史分支。所有已包含祖先无需再合并。
- 现有 Vela 单引擎（上游 7ba0aaff958d25386c2f6fb5ebdcd6c247c43f66）、Vela-PineTS 0.3.5，PineTS 公式/信号；Backtrader OHLC 回测；UIKit 纵向分页；行情 HTTP/SSE、模拟交易独立网关。生产服务器与 Git 仓库不能等同。服务器不在本次文档审计中修改。实盘只读；不触发真实订单。

## 23 分支实际关系（审计基准为上述产品 SHA）

ahead 是当前产品超前于该分支的提交数；unique 是该分支相对当前产品独有提交数。祖先关系只证明 Git 历史包含，不能证明每个旧实现仍然启用。

| 分支 | 精确 SHA | ahead / unique | 处置 |
|---|---|---:|---|
| `demo/native-chart-evaluation` | `f9d9e2177751791e7fcbf4b11fff258ceb635a3e` | 121 / 1 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `experiment/pinets-integration` | `81bb0fb0f2a6ddd1ee1575b9daea84d636ea1362` | 381 / 18 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `experiment/trade-sdk-first` | `fadbc28b0bff10a5dd4c11be59020a5e15548f86` | 338 / 2 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `experiment/unified-sdk-kline` | `af5def82a05b3eb7991b477f4a28f3d902d2be9b` | 338 / 8 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `feature/formula-platform-compatibility` | `69fd67c5b706b8b619044827692b621bd0d8bffe` | 383 / 3 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `feature/indicator-compatibility` | `6a2f22f2a285575472202386ed99d5161fb901b5` | 306 / 0 | 祖先，逻辑冻结，无须合并 |
| `feature/trade-data-completion` | `5a71b66ceb2d3b3df3daad030d39d39c69ae58b7` | 371 / 0 | 祖先，逻辑冻结，无须合并 |
| `fix/detail-native-vertical-pager` | `001a0c47c3a2e83987890d0d9d0d4fc37f3b691e` | 457 / 0 | 祖先，逻辑冻结，无须合并 |
| `fix/ios-trade-sdk-compat` | `092b58fdc13a78d926934df13bbe5c19454cbde9` | 337 / 0 | 祖先，逻辑冻结，无须合并 |
| `fix/kline-first-frame-final` | `3fa15c230831e3a165facdfb2889130300b3d5f4` | 338 / 6 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `fix/server-kline-first-frame` | `806964c5113031f341c5094f469204d3db4154b0` | 338 / 2 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `fix/trade-quote-integrity-20261129` | `9a1a923ad387bacbb3a9269914a190acc0fc0a11` | 329 / 0 | 祖先，逻辑冻结，无须合并 |
| `fix/verified-contract-paging` | `601349ee7cca58f9be539af1806f952fc541e0e8` | 474 / 14 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `main` | `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb` | 328 / 0 | 历史正式；验收后快进 |
| `quality/device-diagnostics` | `dd5074e796451fab29568da401e2c6fc844dfbc7` | 377 / 0 | 祖先，逻辑冻结，无须合并 |
| `quality/performance-audit` | `43d6a192d2d869ba79ef62adb284c9b1ca46c4ac` | 378 / 1 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `quality/performance-optimization` | `ce3d2f81541f9d7bb5087d25ab996fd45e2fe3c4` | 373 / 0 | 祖先，逻辑冻结，无须合并 |
| `quality/polyline-tool` | `0c0b3527611ff0bb0e652078b77059b7e00ade24` | 378 / 0 | 祖先，逻辑冻结，无须合并 |
| `rebuild/mature-stack` | `0320cb16655b85a36373a2abe80bc847cac90831` | 120 / 0 | 祖先，逻辑冻结，无须合并 |
| `rebuild/native-chart-dual` | `bc61f7e283707ce8241fc11a6289304fcdd74cd4` | 100 / 0 | 祖先，逻辑冻结，无须合并 |
| `rebuild/pinets-pilot` | `11ecf81b0290a50245ebc98a88363fd96c94c37e` | 0 / 0 | 唯一活动 |
| `server/cache-4g-archive` | `b8832715f7b205a60983e7a3f324c1d9ff52c0dc` | 338 / 12 | 历史分叉，冻结；仅有明确需求和兼容性证据时择取 |
| `test` | `4edf7105d7d39e68f9369f2a927f8112c7af1259` | 237 / 6 | 交易专案6个独有提交待迁移审计，禁止整树覆盖 |

### test 特别处置
独有提交 57fcec2、486f45f、bd5d257、ec6bc9f、cd2fe91、4edf710。旧 test 的交易接受文档以 SDK 3.10.4 /root/tq_test 为基础，涉及版本化完整快照、客户端长轮询、两段反手、模拟验收夹具和交易 UI。当前新架构和实际服务器不同，且用户此前暂停保证金/最大可开专项。先对照现版交易组件、当前服务指纹、SDK版本和接口兼容；仅迁入已验证、未被替代的成果。不直接执行旧部署脚本。旧 PR #5 暂不合并；不得声称 test 六个提交已完整迁入。
quality/performance-audit 的独有提交仅早期基准脚本与工作流，现版已经存在相同路径的后继基准；demo/native-chart-evaluation 的独有提交仅旧演示工作流，不恢复多引擎。其余分叉全部保留历史，不盲目合并。

## 全 App 首轮审计（代码路径、CI 和已有验收证据；非完整真机穷举）

| 模块 | 检查结果 / 风险 | 下一步 |
|---|---|---|
| 首页/自选/分类/行情 | 当前主题配色读取路径和真实报价/SSE路径已检查；未重放所有主力、排名、搜索、收藏排序 | 真机核对四主题和全部入口、断网恢复、合约轮换 |
| 合约详情/图表 | Vela 单入口、历史分页、周期共享、实时更新和当前配色有明确代码路径；已发现自动化底栏几何失败；未证明真机错位 | 核对测试夹具真实工具栏 frame/安全区及 UIHostingController 边界；保持冻结分页架构 |
| 指标/编辑器 | PineTS 数值与 BRT 真实元数据专项曾通过 46651817754；尚未覆盖每个公式/周期 | 重放用户公式、多周期、实时末根、编辑保存与恢复 |
| 外观 | 509.1 的主题独立配置、迁移、恢复、RGB解析/选择逻辑测试通过；系统原生控件及自定义颜色对比度需真机检查 | 逐主题设置、切换、重新启动和弹窗核对；保留原功能 |
| 期权/期限结构 | 已审查期权小图配色与空心/实心、时间轴路径；真实合约及行情可用性未核实 | 认购/认沽、不同交易所、期限和权利金、长短轴真机测试 |
| 回测 | 服务端 ohlc_backtest.py:182-184 明确止损/止盈从入场下一根K线才激活；入场K线可能穿越止损却未成交，回测风险可能低估 | 修复前不将回测收益视为真实可实现收益；专门验证入场同根双触及、跳空、滑点、手续费、期末仓位 |
| 交易 | 当前只读资金回归通过；客户端 canTrade 禁止 live_readonly；旧 test 交易6提交待审核 | 不下真实订单；先做模拟账户生命周期、失败/重复回包、反手/平今昨专项；保证金专项维持暂停 |
| 网络/服务器 | 客户端认证 HTTP/SSE、历史、回测接口已抽查；没有新SSH/SDK核验 | 对照真实服务版本、健康状态、生产指纹及当前网关；不自动部署 |
| 构建/发布 | 最新 IPA 成功；新旧同分支 workflow 并发取消规则已加入 | 分页全量通过及真机验收前不标记正式稳定；每次实际构建绑定 SHA/版本/内部号 |

当前首轮是静态与CI证据审查，不等于完整安全/性能/功能测试；未运行生产指令、真实账户测试或全 App 真机自动化。未核验用户手机安装版本。不存在可以无风险直接合并的独有分支。本次只更新记录、冻结分支指令；不动业务代码，不自动部署。

## 后续记录规则
每次开发在 `docs/DEVELOPMENT_LOG.md` 追加记录：北京时间、基准与最终完整 SHA、活动分支、用户授权、详细改动及未动边界、自动化结果/失败、实际 IPA 版本/内部构建号/run ID、真机结果、服务器部署及回滚点、未完成事项。文档-only 提交不触发 IPA。正式版本必须基于精确已验收产品提交，不能用最新文档 SHA 冒充构建产物。


## 2026-12-03 外观专项增量

三套固定主题与常规设置诊断迁移已进入产品源码提交；原基准 `44b8481e216c378fed2060709ecc3b5f85a65671`。原默认深色不变，柔白与文华为新预设，K线样式仍可按主题设置。旧灰蓝、纯黑、跟随系统退出选择列表。构建及真机验收尚未核实；最近成功构建记录仍以上文为准。不得改变分页或交易逻辑。详见 DEVELOPMENT_LOG 第60节。


## 2026-12-03 文华浅色修订

在 `63bbec44fe35026284064416f60698b4d1deec5b` 上按用户文华白色截图替换浅色预设，三主题默认 MACD/VOL 柱同主图有效 K 线颜色，自定义指标和样式不覆盖。保持布局及业务冻结，构建/真机尚未核实。详见开发日志第61节。


## 2026-12-03 期汇2.1轻量优化

基准 `8eb215aba65620df9c9d66faec8061f3af79b13a`。仅 A02 OPI重复补发、A04等值状态赋值、A06诊断口径三处产品修改；其他六项仅检测/独立研究。详情：OPTIMIZATION_AUDIT_2026-12-03.md 和 BACKTRADER_ENTRY_BAR_AUDIT_2026-12-03.md。候选 CI、真机及生产验收未核实，严禁修改 main/test 或部署。开发日志第62节。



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
