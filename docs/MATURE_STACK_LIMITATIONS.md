# 成熟组件替换后待讨论事项
本清单按用户要求仅记录，不开发补偿方案。未经过真实环境验证的情况不写成已确认故障。

| 模块 | 已知限制或待核实事项 | 当前处理 |
|---|---|---|
| TA-Lib VAR / STDDEV | 高价格、低波动下可能出现浮点消减误差 | 使用官方输出，不再中心化补偿 |
| TqSdk 分时均价 | 滚动 Tick 最大 10000 条；历史全天覆盖不保证 | 用户明确选择 A：保留官方 Tick.average，缺失留空且均价线断开；不补算、不插值。待生产实测覆盖率。 |
| TqSdk Tick 订阅 | 未找到公开的独立释放序列接口 | 记录会话驻留与实际资源消耗，待生产实测 |
| TqSdk 交易日 | 当前固定版本内部日期归属函数只处理18点和周末，不覆盖法定节假日；私有接口升级需复核 | 使用现有 SDK 函数，暂不研发补偿 |
| TqSdk 历史查询 | 专业版权限和真实数据覆盖未确认 | 用户选择 A，保留现有 SQLite 归档与官方查询，待生产验证 |
| TradingChart | 当前使用日期横轴，未找到原生休市压缩接口 | 用户明确选择 A：保留 TradingSessionAxis，冻结图表与交互，不因局部适配更换图表引擎 |
| TqSdk 交易 | 未找到跨 HTTP 进程重启的持久化请求身份接口、逐笔期货平仓盈亏字段 | 保留已有必要适配，待逐项讨论 |
| 真机、服务器 | 离线通过不等于生产验收 | 配套部署后测试，不预判结果 |
| 独立 TqBacktest 历史回放候选 | 与当前 Backtrader OHLC 回测语义不同，未接入正式 iOS 回测页面 | 保留官方能力验证入口，待讨论是否需要继续保留 |
| Lua 公式绘图 | 当前仅支持 plot 折线、虚线、点线和柱状图；旧解释器的特殊线段、文字信号等未接入 | 不编写补偿性绘图引擎；待讨论 |

## 剩余应用层代码（本轮不重写、不盲删）
以下不是已证实的上游 Bug。只记录现行实现及尚无经验证的直接替代，后续由用户逐项决定。保留既有必要适配与业务语义，不宣称已实现零自研。

| 剩余项 | 现行文件/职责 | 暂时保留的原因 |
|---|---|---|
| SDK 与 HTTP 桥接 | server/rebuild/market.py、quotes.py、catalog.py、options.py、production_trade.py；server/trade_gateway.py 的 Session | TqSdk 对象和异步订阅与现有 iOS JSON/SSE 协议之间需要适配；未发现可原样使用的官方同协议网关 |
| 合约代码、目录及期权标的映射 | quotes.product_for、options.option_underlying、catalog.meta_row | 已使用 SDK 官方目录与期权查询；现有合约输入格式及 JSON 字段仍需映射 |
| 资金沉淀、资金流向估算 | quotes.board_row | 用户明确选择 A：删除现行服务端估算和客户端展示，不使用替代估算；保留 SDK 持仓及保证金字段。历史回退版本不修改。 |
| 历史数据归档 | history.Archive、cold_history.ColdHistory | 用户明确选择 A：保留天勤＋SQLite 现有历史归档与查询适配，不自行扩展。生产验证历史权益、覆盖及查询速度。 |
| 委托身份与成交状态 | 原 trade_gateway.OrderIntentLedger、Session；TradeQuotePolicy.PendingBook | 用户明确选择 B：删除自研持久化和内存意图账本、客户端待确认锁；SDK 委托集合与 order_id 为唯一委托来源。未验证 SDK 跨重启幂等；不自动重发，升级前核对待确认委托。旧数据库/Keychain 数据不销毁。 |
| 逐笔平仓盈亏 | 原 trade_gateway.ClosedProfitTracker、close_profit_points | 用户明确选择 A：删除估算、附加订阅、数据库读写及成交列表估算列；保留官方账户平仓盈亏与成交。历史表不删除。 |
| SDK 会话退出与恢复（交易网关） | 原 trade_gateway.RecoverySupervisor；保留 drain_session、SDK Session | 用户明确选择 B：删除会话终止后的自动重登监督器及退避；SDK 内部网络重连交由 SDK。可选配置仅在进程启动时登录一次，SDK 会话彻底终止后须明确重新登录；不重放交易请求。保留维护排空与官方 SDK 关闭。真实断网与重登尚待验收。 |
| 旧运行入口 | 原 server/market_gateway.py、旧 HTTP 模拟入口、已封存的旧部署脚本 | 用户选择 B：删除旧行情入口、旧预热脚本、已封存旧部署脚本及重复模拟交易路由；历史版本仍在 Git。用户随后确认实盘尚未对接，旧实盘只读 HTTP 入口亦删除。保留当前 FastAPI 行情/模拟入口、共享 SDK Session、现有固定版本回滚证据与部署脚本。实盘 SDK 适配候选不是已对接功能，也没有可运行的实盘 HTTP 入口；本轮不开发实盘。服务器现状未复核，不执行删除或部署。 |
| 图表坐标与交互 | TradingSessionAxis、DirectChartFeed、ProfessionalChartHost、KlineStartupMerge | 现有图表/分页/复盘体验需保留，均非新的行情源或独立撮合算法；不改 TradingChart 上游 |
| 国内指标组合及脚本 ABI | FuturesIndicatorMath.kdj、qh_lua_formula.c、qihui_talib_bridge.c、FormulaComposition | 官方 TA-Lib 数值原语与 Lua 运行时已接入；KDJ、HMA、DMA、REF、CROSS、国内 SMA 及自定义序列绘图的现行语义未发现可直接等价替代的完整 API |
| 回测策略业务条件 | ohlc_backtest.py Strategy、FuturesBacktest.swift | Backtrader 原生 broker 负责撮合/手续费/盈亏；用户参数、开平仓信号与止损止盈策略仍是应用业务规则，不将其误称为独立撮合引擎 |
| 验收、诊断 | KlineDiagnostics、SSEReceiveTrace、现有验收脚本 | 原有验收所需，生产性能及真机尚未验证；暂不改变采样机制或新增诊断 |

## 验证边界
- 审计依据：rebuild/mature-stack 的 7e1a9828ebfcc52e365d36a4fb80ee6e81f69a03。
- 离线 CI 46380301063 已成功；最近一次改变客户端源码的 f17884ab21133074e27f1e6aeac57747dbe00201 的 IPA 46379721369 已成功。7e1a982 只删除服务端依赖并更新部署脚本，不改变客户端源码。
- 历史分时协议、官方均价与新客户端必须匹配；生产服务真实版本、账户权限、实盘只读、内存/时延、真机均未在这一轮验收。不得将 CI 成功视作上线完成。
