# 期汇 3.0 行情改造交接记录

授权仓库 `huangenxu-prog/Futures`，唯一交付分支 `rebuild/pinets-pilot`。运行源码以 `f047b62a8ddb00f0225d53c5a9e90d730d32ae09` 为验收锚点，后续交接及部署说明提交未修改运行源码。尚未提交最终 IPA 构建请求。

| 项目 | 实现与证据 | 保留边界 |
| --- | --- | --- |
| A01 服务端 | TqSdk 的 `register_update_notify`、`is_changing` 驱动订阅更新。已删除 Python DataFrame 深拷贝、闭合前缀比较和 SSE 订阅端整窗比较。直接调用锁定 TqSdk 3.10.6 的单合约更新实现做离线回归，覆盖原地更新、换根和重新订阅。 | SDK 在末根 ID 不变时只回写末根，较早历史修正不保证进入正在滚动的 DataFrame。测试证明重新初始化可读取 SDK 已有的修正。生产上游是否发出修正仍待实测。初始、换根、恢复保留完整校验；归档保留闭合窗口更新判定。 |
| A02 Swift | 正常实时尾帧直接采用网关校验过的窗口，WebKit 仅编码末根。移除额外窗口、重复排序和 Combine 上一次快照引用。 | 完整帧标识用于 SwiftUI 合并渲染时防止跳过历史变化，回放保留排序与历史行为。 |
| A03 JavaScript / OPI | 明确增量直接交给 Vela，正常尾帧绕过全量扫描。两个持仓字段均随行情传递，并通过双浏览器定向验证。 | 兼容完整帧一次有序匹配，用于结构变化、恢复或已有网关的历史修正。它不扫描正常尾帧。旧内置 OPI 已随不受支持的旧指标路由停用。 |
| A04 实例复用 | 双浏览器验证同一 Vela 实例切合约和周期、拒绝旧周期增量、BRT 使用新合约真实输入字段。切换前先清理已失效的指标，避免旧 Pine 在新市场多跑一次。 | 锁定的 Vela 数据层没有公开的符号元数据逐项失效接口。缓存的最小变动价位或乘数与源数据冲突时重建数据源与实例。切换时由现有 BarStore 清理可能过时的数据。 |
| A05 副图 | Chromium、WebKit 均以真实渲染的分隔线验证长按上拖 75 像素、短拖和长按横拖。 | iOS 真机触控、刷新时长与设备差异留待后续验收。 |

跨周期行情传输和自定义 WebKit ACK 维持已删除状态。正常周期切换使用当前周期的独立订阅。保持 Vela 原生指标与用户自定义公式路径。启动请求为 200 根，已有分页按需加载。当前提交无交易业务调整。

## 自动化验收和接管入口

- 最终服务端源码 Python 语法检查和本地回归 215 项通过。[网关 CI](https://github.com/huangenxu-prog/Futures/actions/runs/48316603910)及[K 线恢复 CI](https://github.com/huangenxu-prog/Futures/actions/runs/48316604076)通过。
- JavaScript 语法、模拟桥接、原生源码清单均已检查。[上一笔 Swift 与验收用例提交的完整双浏览器 CI](https://github.com/huangenxu-prog/Futures/actions/runs/48315579218)通过。引入旧指标提前清理后的[完整双浏览器 CI](https://github.com/huangenxu-prog/Futures/actions/runs/48315867734)须以最终结果为准。该修复已通过两种浏览器的定向实际运行。
- [Swift 模拟器编译及直接行情分发测试](https://github.com/huangenxu-prog/Futures/actions/runs/48315579175)跟踪最近一次 Swift 源码变化。当前 Runtime 的[详情页模拟器回归](https://github.com/huangenxu-prog/Futures/actions/runs/48315867842)受同分支[较早运行](https://github.com/huangenxu-prog/Futures/actions/runs/48311497429)串行占用，需等当前 Runtime 的完整结果。
- 离线验收通过后，通过 `.github/workflows/ios-device-ipa.yml` 的既有授权入口构建一次 unsigned IPA。交付记录须包含具体 Actions 运行、产物链接、内置提交 SHA 和 IPA 校验值。现阶段无最终 IPA 或下载入口。
- 生产未部署。制品打包、只读预检、隔离联调与回滚指引见 [行情网关部署与回滚](20261209-market-acceptance-and-rollback.md)。真实天勤行情、真机验收和生产环境核对待用户配合。
