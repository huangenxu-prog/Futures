# 期汇双分支管理与迁移清单（历史）

> 2026-12-02：本文件是旧 main/test 时代的历史记录，**现行唯一开发分支为 rebuild/pinets-pilot**。最新分支审计、精确 SHA 和合并条件见 [CURRENT_DEVELOPMENT.md](CURRENT_DEVELOPMENT.md)。不得依据下方旧规则重新使用旧分支。

## 固定规则

- `main`：正式稳定基准，仅合入经过测试及验收的版本。
- `test`：唯一长期开发和验证分支。禁止建立其他开发分支；历史稳定版本以 Git Tag 保留。
- 从 main 发布正式 IPA 和服务端；部署前核对真实生产文件及配置，保留回滚；不得直接整文件覆盖存在差异的生产环境。
- 天勤 SDK 是交易及账户数据权威。iOS 和网关仅传递用户确认的交易指令与 SDK 回报；不得自行新增交易规则。保留身份验证、请求格式检查、只读权限、相同请求防重发与网络异常提示。
- 已验收分页架构冻结；未经授权不得重构。
- 根据所有者确认，17 个历史分支物理保留、逻辑冻结，不再提交、构建发布或作为新开发基准。无需实际删除。独立成果只允许经审查提取到 test；不能把旧分支构建成功等同于新基准测试通过。

## 2026-11-29 迁移审计

本清单记录创建 test 时的精确分支指纹。清单不是合并凭证，也不是分支删除凭证。正式 main 仍为 `5857a6b9a66740cc930f20135b701514b67f1ca6`。PR #4 起始迁移目标 `9a1a923ad387bacbb3a9269914a190acc0fc0a11`，最新 IPA 已通过，iOS 完整渲染回归仍在运行；不提前合并。腾讯云未修改。

| 分支 | 精确提交 | 处置 |
|---|---|---|
| `experiment/pinets-integration` | `81bb0fb0f2a6ddd1ee1575b9daea84d636ea1362` | 独立实验；此前不在正式公式兼容范围，禁止直接引入。 |
| `experiment/trade-sdk-first` | `fadbc28b0bff10a5dd4c11be59020a5e15548f86` | 独立交易测试通过但网关全量回归失败；只复用与 SDK 原则一致且经验证的改动。 |
| `experiment/unified-sdk-kline` | `af5def82a05b3eb7991b477f4a28f3d902d2be9b` | 旧分支网关回归通过；与 final 首帧分支分叉，不能直接覆盖生产。 |
| `feature/formula-platform-compatibility` | `69fd67c5b706b8b619044827692b621bd0d8bffe` | 旧基准上的独立公式实现；旧分支构建通过不代表新基准兼容；与另一指标分支合并前比较公式语义及样本。 |
| `feature/indicator-compatibility` | `6a2f22f2a285575472202386ed99d5161fb901b5` | IPA 通过；包含 32 个独立提交，涉及公式、UI、交易及 K 线；逐文件比对 test，禁止整树覆盖。 |
| `feature/trade-data-completion` | `5a71b66ceb2d3b3df3daad030d39d39c69ae58b7` | main 已包含全部提交；可清理。 |
| `fix/detail-native-vertical-pager` | `001a0c47c3a2e83987890d0d9d0d4fc37f3b691e` | main 已包含全部提交；PR #2 已合并并经真机验收；分页冻结。可清理。 |
| `fix/ios-trade-sdk-compat` | `092b58fdc13a78d926934df13bbe5c19454cbde9` | 完整包含在 feature/indicator-compatibility；后继分支仍须保留，之后可清理。 |
| `fix/kline-first-frame-final` | `3fa15c230831e3a165facdfb2889130300b3d5f4` | 旧分支网关回归通过；与 unified 分支各有独立修改，生产实际文件须重新核验。 |
| `fix/server-kline-first-frame` | `806964c5113031f341c5094f469204d3db4154b0` | 完整包含在 fix/kline-first-frame-final 和 experiment/unified-sdk-kline；后继分支仍须保留，之后可清理。 |
| `fix/trade-quote-integrity-20261129` | `9a1a923ad387bacbb3a9269914a190acc0fc0a11` | test 起始提交相同；PR #4 尚未完成最后渲染回归，先保留，待合并后清理。 |
| `fix/verified-contract-paging` | `601349ee7cca58f9be539af1806f952fc541e0e8` | PR #1 已关闭，旧分页替代方案，不合入已冻结分页；独立历史仍保留，归档后清理。 |
| `main` | `5857a6b9a66740cc930f20135b701514b67f1ca6` | 正式基准；生产服务器尚未与仓库完成字节级对齐。 |
| `quality/device-diagnostics` | `dd5074e796451fab29568da401e2c6fc844dfbc7` | main 已包含全部提交；可清理。 |
| `quality/performance-audit` | `43d6a192d2d869ba79ef62adb284c9b1ca46c4ac` | 独立性能基准通过，但基于旧版本；保留，待 test 重新验证。 |
| `quality/performance-optimization` | `ce3d2f81541f9d7bb5087d25ab996fd45e2fe3c4` | main 已包含全部提交；可清理。 |
| `quality/polyline-tool` | `0c0b3527611ff0bb0e652078b77059b7e00ade24` | main 已包含全部提交；可清理。 |
| `server/cache-4g-archive` | `b8832715f7b205a60983e7a3f324c1d9ff52c0dc` | 网关回归失败；部署记录和历史归档有独立成果，不能当作当前生产快照。 |
| `test` | `9a1a923ad387bacbb3a9269914a190acc0fc0a11` | 唯一测试分支；起始于交易整改 PR #4 的精确提交。 |

## 测试入口

iOS Build、IPA、网关回归和 Live Candle Probe 的自动 push 工作流限定为 main/test；分页回归针对 test 的分页相关文件变化触发，保留手动运行入口。旧分支在迁移完成前不再接受新开发。

## 已完成的正式合并

PR #4 的完整 iOS Build（46221379034）、IPA（46221375610）及未改变服务端文件的网关测试（46221336086）均通过，已合并到 main `0205ce05a09e0a23814ba18ff09c8cf4d76fe8fb`。已核对 main 合并树与 `9a1a923ad387bacbb3a9269914a190acc0fc0a11` 完全一致。旧 PR #4 分支现已被 main 包含，允许清理。尚未部署腾讯云，也未核验手机实际安装版本。

本次同步将 main 合并回 test，仅保留双分支工作流及本清单的差异，不修改已验证的应用或网关源码。仍有独立提交的旧分支不可直接删除；接口目前不提供删除分支操作。

## 历史分支冻结与成果迁移

所有者确认：历史分支可以永久保留，不要求物理删除。仅 main/test 是活动分支。下表记录仍有独立成果的处置，不代表代码已合并。

| 历史来源 | 处置 |
|---|---|
| quality/performance-audit `43d6a192d2d869ba79ef62adb284c9b1ca46c4ac` | 原样迁移独立基准测试脚本至 test，工作流只对 main/test 触发；不修改产品业务代码，待当前基准重新跑测。 |
| feature/formula-platform-compatibility `69fd67c` / feature/indicator-compatibility `6a2f22f` | 旧版公式实现有交叠；后者还有独立导航、分页、交易与历史数据改动，禁止整树合并。旧 PR #3 归档，不视作验收；后续公式改动逐模块迁移到 test。 |
| experiment/trade-sdk-first `fadbc28` | 订单状态相关改动已由 PR #4 实现；可选重启策略和本地处理回报尚需核对生产配置，不直接合并。 |
| fix/kline-first-frame-final `3fa15c2` / experiment/unified-sdk-kline `af5def8` | 共同包含旧首帧修复；两个分支独立变更尚未统一。生产文件不能通过旧分支名称推断，保留待实际源码对照。 |
| server/cache-4g-archive `b883271` | 旧 4GiB 配置归档，不是腾讯云当前快照；全量测试未通过，不能整体合入。 |
| experiment/pinets-integration `81bb0fb` / fix/verified-contract-paging `601349e` | 超出当前公式范围或已淘汰的分页方案，保留历史，不合入。 |

所有旧分支指纹保留在上表及前文原始清单。严禁重新启用旧分支进行新开发。此操作没有修改腾讯云。
