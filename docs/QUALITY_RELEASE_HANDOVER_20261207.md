# Futures 2.0 — 质量修复候选交接（2026-12-07）

状态：离线候选，未授权部署或 IPA 构建，不是正式版验收通过证明。

## 固定版本与覆盖范围

- 唯一开发分支：`rebuild/pinets-pilot`。
- 服务端候选：`24b801d9d28a2a2dfa66a3c9354beaf38629311b`，与本次交接前 HEAD `bdaf1cc66d92cb2b5301dcda2db2b8a69fec84a2` 的全部运行模块及依赖清单一致。
- 上次生产部署记录：`a5f42257a1902e30eb9d5bd595aca88c3fbfeacd`（依据 Phase 28 记录，尚未独立核实当前生产文件）。
- 17 项完整依赖组：行情及回测 10 模块，交易 5 模块，两份依赖清单。8 项运行模块变更，7 项运行模块及两份依赖清单不变。

| 服务 | 文件 | 旧 Git blob | 候选 Git blob |
|---|---|---|---|
| 行情/回测 | `market.py` | `1656746fc06bf7fab1ac57241edbd71209c65c4b` | `c2bebd848103d0601dd5aacaf5720c1d5be9a9e6` |
| 行情/回测 | `quotes.py` | `dd2edd9bdb06a5aef2e0adc50b72e7a756abbbff` | `1db7d321518b5c1507be01d3d797a821473814c8` |
| 行情/回测 | `catalog.py` | `27a743a4e60642d54ddf3eb1d44647661f673df2` | `d22c3204127e096bee9c58a4683d9aa2fbd7515e` |
| 行情/回测 | `ohlc_backtest.py` | `fe053b5cb6809d3019538735fba15af2beb9e9f9` | `f466e9c9628b808459c78974fba1b32d127c38c9` |
| 交易 | `client_v1.py` | `6753ce798e967df1eb4ade377ae1976f52e2366e` | `cff3ed3f97451a8ee5327bfed616475e45787069` |
| 交易 | `margin_preview.py` | `2abe4e4a8755b1e0eb5094fd7f5c20ff423099be` | `f978f20a1e72dae727190d44cdc7c76d8455bc82` |
| 交易 | `trade_gateway.py` | `320bb925ba285b7fff7195bf7a5a30c998df9e49` | `2e22ee67dd59c062aeb8bb6e161310d6576f8114` |
| 交易 | `production_trade.py` | `bd362c47f6a208d506ceb5a6191b72dfe4aaeceb` | `6f430fda538710e40f2ec47e4102db3e7bd4c449` |

## 已确认的自动化证据

| 验收 | 固定提交 | CI | 结果 |
|---|---|---|---|
| gateway | `24b801d9d28a2a2dfa66a3c9354beaf38629311b` | [47856415949](https://github.com/huangenxu-prog/Futures/actions/runs/47856415949) | success |
| market | `24b801d9d28a2a2dfa66a3c9354beaf38629311b` | [47856416139](https://github.com/huangenxu-prog/Futures/actions/runs/47856416139) | success |
| trade | `16629c902c824fb61512a2a8e30610e5213dd964` | [47846410727](https://github.com/huangenxu-prog/Futures/actions/runs/47846410727) | success |
| pine | `4d9ada2e37a93750bf54981e5626875d9cdded22` | [47854719828](https://github.com/huangenxu-prog/Futures/actions/runs/47854719828) | success |

交易专项提交的5个运行模块与候选完全一致；Pine 专项通过不代表最终客户端整包已编译。原生指标371组、均线240组对照及因果检查为测试证据，不证明所有自定义公式不存在重绘。

## 离线核验（不启动任何服务）

在拥有该仓库的开发环境执行：

```bash
manifest=server/rebuild/ops/quality-staging-manifest.json
stage=$(mktemp -d)
git archive 24b801d9d28a2a2dfa66a3c9354beaf38629311b server/rebuild | tar -x -C "$stage"
python3 server/rebuild/ops/verify_staging.py "$stage" "$manifest"
python3 server/rebuild/ops/verify_staging.py . "$manifest"
```

最后一条用于比较当前 checkout 的运行依赖组；若后续有运行模块修改，必须重新固定候选并取得相应测试证据，不得降低哈希校验标准。历史 Phase 19 清单与固定候选保持不变。

## 发布前阻塞及验收顺序

1. 最终客户端完整编译（当前运行 47858318908 尚未确认完成）；详情页模拟器全部回归（47858778581 尚未确认完成），不得把诊断改动当成已修复。
2. 生产只读预检：实际服务入口、运行目录、文件哈希、进程、环境变量存在性、代理配置、行情健康及交易会话状态。只报告非敏感信息，不打印凭据。
3. 对照实际运行哈希确认基线。若不匹配，暂停部署并调查，禁止以历史部署记录假定实际环境。
4. 单独编制实际服务器适配的部署和回滚方案；先确认交易会话已安全退出及无未处理委托。备份运行代码、服务配置并核实恢复路径，保留账本和行情数据库。不得执行真实委托、撤单、银期转账或自动登录。
5. 经用户授权后进行服务端变更、只读健康检查及回测验收，随后一次统一 IPA 构建。真机核对行情、K线、指标、菜单滚动、交易只读及连接恢复。
6. CPU、内存、耗电专项按用户要求暂缓。生产实测和真机验收前不得宣称正式版完成。

本交接仅提交清单、验证步骤及 CI 检查，不执行生产变更。
