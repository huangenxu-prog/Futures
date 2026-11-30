# 期汇成熟技术重建：运行路径与验收交接

开发分支：rebuild/mature-stack。以实际 HEAD 为准。历史生产切换脚本是特定基线的补丁，不是通用安装工具。

## 当前运行入口（源码审计）

| 模块 | 当前实现 | 说明 |
|---|---|---|
| 行情 | server/rebuild/market.py，TqSdk + FastAPI SSE + Uvicorn | 官方会话、目录、报价、K线；业务订阅与缓存协调保留 |
| 模拟交易 | server/rebuild/production_trade.py，FastAPI/Pydantic + TqKq | 复用 server/trade_gateway.py 的会话、意图账本、撤单与状态适配；不把旧 HTTPServer 当作运行入口 |
| SSE | App/ThirdParty/LDSSE + SSELineBuffer.swift | LaunchDarkly 3.4.0 解析；URLSession 仍承担网络生命周期 |
| 客户端缓存 | MarketSnapshotStore.swift + GRDB 7.12.0 | 可重建缓存；服务器快照权威 |
| 自定义公式、组合指标、附加均线 | FormulaProgram -> LuaFormulaRuntime -> 官方 Lua 5.4.9 / TA-Lib 0.6.4 | 不存在旧 Swift 解释器回退；旧手写语法需人工翻译 |
| 固定内置 MA/EMA/WMA/BOLL/MACD/RSI/VOL | TradingChart 0.1.3 自带指标 | 已有成熟图表依赖，保留其原有渲染与指标接口，不声称这些指标已转为 TA-Lib |
| KDJ/ATR/SAR | FuturesIndicatorMath + TA-Lib | KDJ 保留指标定义及种子适配，ATR/SAR 使用官方标准 |
| 回测 | FuturesBacktest 信号适配 -> /v1/backtest/run -> Backtrader 1.9.78.123 | 无手机本地撮合回退；服务端独立工作进程 |
| 缠论、猎杀、分页、图表渲染 | 原冻结实现 | 不改 |

旧代码文件留在历史仓库中不等于仍有运行入口。不要删除交易安全适配或成熟 TradingChart，仅为了减少文件数量。四平台原生导入不再支持；外部公式需人工转换成 Lua。

## 已观察的自动化证据

- 024682d：iOS Device IPA 46365091718 成功；组合指标及附加均线直接走 Lua。
- 22265265：离线 46365442625 成功；删除旧解释器。IPA 46365442552 当时仍处于归档阶段，须核对最终结论。
- 6e32f0d8：性能 46365475911 成功。8964 根 K 线 P95 双 EMA 2.17ms，MACD 3.23ms，复杂指标 3.79ms。仅 macOS CI 计算，不代表手机首帧或网络性能。
- 1319907：离线 46365751707 成功，68 个重建用例和43个交易安全用例；191 个客户端文件基准通过；Backtrader 合成 worker 结果 10056。

## 部署及验收边界

独立验收主机使用 server/rebuild/ops/deploy.sh、market.env.example、sim.env.example、accept_market.py、accept_backtest.py 和 rollback.sh。通用脚本不得覆盖已提升的生产 unit。生产市场 Backtrader 路由应按实际运行源码、unit override、依赖、进程及 SDK 会话基线核对；历史 promote_backtrader_20261130.py 仅匹配它声明的版本，不能盲目复用。不得启动重复 SDK 会话或发出真实委托。

1. 先记录现网只读证据（运行版本、服务状态、SDK会话、数据库身份及已确认委托）；不打印密钥。
2. 确认候选服务实际部署版本与脚本要求一致，完成合成回测 HTTP 验收及匿名请求拒绝。
3. 确认真机 IPA 对应已成功的构建与客户端网关配置；真实行情100次切换、首帧、SSE尾部、重连、主力/期权覆盖及历史分页逐项验收。
4. 模拟交易的登录、查询、撤单与持仓一致性另由用户批准的隔离环境验证；不得把模拟结果当成实盘验收。
5. 保留上一已验证运行版本、原账本和历史库；回滚方案须匹配实际生产配置，禁止自动重放不确定订单。

## 明确限制

- Lua 沙箱约束内存、指令、原语调用与输出，不开放系统库；用户脚本仍可按索引读取传入的完整 K 线数组。任意脚本不自动保证无未来数据泄漏；回测前需审核公式及做前缀一致性检查。已测试的 EMA/指标前缀一致性不能推广到任意脚本。
- 标准 EMA 暖机与旧版本有差异。500 根默认回测暖机不保证任意动态长周期充分；缺失决策输入会拒绝回测。
- 回测属于 OHLC 模拟，非交易所逐笔历史或实盘撮合；真实行情、云模拟及手机体验不由离线 CI 签收。
- Lua 当前支持数值输出与实线/虚线/点线/柱线，不支持旧解释器全部绘图指令。

## 跳K专项：删除首帧多来源合并
- 白糖5/15/30/60/120分钟及日线实测 HTTP/SSE 各200根，1194根共同已收盘K线零字段差异；不证明所有时段/合约均一致。
- 详情页仅活跃页面开启SSE，首次完整窗口到达才显示；删除邻页HTTP预览、HTTP补载、旧窗口并集与保留前缀逻辑。新激活清空上次窗口，连接代际隔离。完整窗口精确替换，同时间戳delta更新末根，较新delta按服务器200根窗口追加；拒绝未握手delta及倒退时间戳。历史分页仍独立；缓存仅写入，不参与详情首帧。
- 相邻页切换前可能暂时无图，须真机验证延迟、跳K及分页流畅度。图表时间轴映射、TradingChart、布局、分页架构、缠论、猎杀不变。现有服务器SSE协议无变更，不需部署。

## 完整窗口正式切换候选
- 用户批准正式环境市场服务切换。删除 server/rebuild/market.py 的 candle_frame 增量生成器，SSE 每个变化事件完整发送 SDK 窗口及 period。详情页不接受单根增量、不合并，只校验后赋值完整窗口。历史分页、图表映射和交易不改。全窗传输增加带宽；真机延迟及跳K待验收。
- 专用 promote_full_window_20261130.py 只接受 market.py Git blob 9b31d2b 的生产基线，验证新源哈希，复制现有 release，仅替换 market.py，保留回测依赖。仅重启市场服务，核对交易 PID 不变、行情预热及 HTTP/SSE 已收盘对拍，失败自动回滚 unit override。实际部署由服务器 sudo 执行；旧市场版本不一致时拒绝。
