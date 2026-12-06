# 2026-12-06 历史K线容量审计

## 已知现场证据
- 两版真机复现；本地服务 HTTP/SSE 5、15分钟各200根、最后3366；512.1手机 SSE 甲醇/白糖/豆粕首帧200根，接收/应用正常。未把历史分页失败归因于服务端。

## 逐层数量边界
| 层 | 修改前 | 本次决定 |
|---|---|---|
| Swift SSE initialCount及validate | 200 | 保留，首屏不增加 |
| Swift ChartHistoryBudget | 按周期300–1500根及7–36525天 | 统一5000，取消自然日限制 |
| Swift KLineWindow | 旧周期上限 | 5000真实滚动窗口 |
| Swift older / WebKit handler / HTTP fetchOlder | 300每页、5根最小、8964查询深度 | 保留单页边界；去掉永久exhausted和日期截断，严格身份/时间检查 |
| Vela bridge getBars | to<first，仅被动接收 | 修复to==first且数量不足；near-left20触发官方setMarket({bars})；不改变首屏 |
| Vela official cache | BarStore按合约+周期，时间戳去重，无明确5000上限 | 不改上游缓存架构；主图主动请求深度5000，实时增量按官方depth-only裁剪；内部cache不是展示容量 |
| Vela backfill | history:complete、history:progress | 复用，记录实际加载数量，不把请求深度当完成数量 |
| 服务端 SDK live serial | 1200 | 保留，避免所有订阅常驻5000根；超过1200由history/归档供给 |
| 服务端 HTTP/SSE count | 5–500 | 保留，首屏200 |
| 服务端 /v1/history | 5–300每页；depth 500–8964 | 16个300页加首屏200兼容；无需改生产参数 |
| SQLite Archive.read | 按合约周期及before过滤、LIMIT count | 无总条数截断；需现场归档真实覆盖 |
| 旧生产基线 KLINE_DISK_HISTORY_LENGTH | 8964 | 超过5000；仅历史源码快照，非当前部署证明 |
| ColdHistory.load | 单次最多366自然日、单worker、有界排队 | 不扩大SDK冷查资源或改变错误语义；可能因真实归档、历史授权和较长周期不足300返回503；不能保证每种合约5000 |
| 通用次级行情 | 1200、最多5次HTTP页；Pivot独立1200日线 | 不动，属于独立跨周期指标输入，不是主图分页限制 |
| 离线公式/回测 | 8964 | 不动，独立运行边界 |
| 服务端周期白名单 | 仓库含1分钟至周线、不含2592000 | 月线不擅自增加或合成，需真实网关能力确认 |

## 验收边界
隔离 V8 真桥接源代码+模拟 Vela/Node API 适配已通过。真实 bundle、Swift编译、服务器测试均等待CI实际结果。生产实际进程代码和归档不得由仓库推定；需核查运行中的8765服务并顺序查询16页，确认身份、严格递减before、唯一时间戳及实际总数。若返回503应记录响应及停止，不能伪造、跳过缺页或宣布已到源数据终点。常规历史查询可能正常填充既有缓存；不修改配置、不重启、不部署。
