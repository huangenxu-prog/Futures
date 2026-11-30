# 期汇成熟技术重建：运行路径与验收交接

**以下为阶段历史记录；当前架构、构建与验收以 [单引擎交接清单](SINGLE_ENGINE_ACCEPTANCE.md) 为准。**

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

## 最新授权：移除缠论、猎杀及重复实现
- 9a032bb 删除 ChanStructure.swift、StructureIndicators.swift 及指标枚举和测试依赖。旧指标设置只解码仍存在的选项。之前冻结缠论/猎杀的要求已由用户明确撤销。
- 分时图直接使用 SSE 完整500根分钟窗口；取消手机缓存、HTTP分钟快照、历史补载与时间戳合并。保留原分时布局、当前交易时段显示和标注为估算/样本的均价；需后续用天勤官方交易日与均价数据替代。500根可能不足最长交易时段，不推断缺失分钟。
- 后续只采用已确认存在、满足现有功能的天勤或第三方接口。必要协议适配与UI不属于重复引擎；不得新增未授权功能。旧生产版本是否完成完整窗口切换尚未获得用户执行证据。

## 删除客户端旧模拟撮合
- PaperLedger、PaperOrder、PaperPosition、PaperFill 及相关状态/虚拟手续费、保证金、资金与盈亏计算全部删除。保留 PaperContract 与期权描述及界面操作名称。实际交易账户、订单、成交与持仓仍使用 TqSdk/TqKq 云端数据；不改交易网关或已存在真实委托。回归检查禁止旧本地撮合类型重新进入 App。

## 减少历史行情与手机缓存重复路径
- 详情页不再写入无读取者的手机 K 线缓存。HTTP fetch 删除 mergeCached/localOnly/readyOnly 客户端分支，期权、期限结构与回测最近窗口读取服务端完整 live 响应，不与手机历史合并。GRDB 组件及 DEBUG 分页 fixture 尚保留，不能计为已彻底删除的模块。
- /v1/history 先取包含请求边界的完整 TqSdk 滚动序列页面，无法满足时使用完整归档页，缺失时走配置的官方历史接口，不再将 live、归档和下载三种窗口混合。数据库内部旧/新归档合并暂保留，不能在未验证专业历史账号权限及完整历史覆盖前直接删除，否则可能破坏现有历史分页与回测。
- 官方说明：https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.api.html 和 https://doc.shinnytech.com/tqsdk/latest/profession.html 。滚动序列最大10000根；按日期历史查询依赖专业版权限。现有订阅长度1200保持不变。本批未部署正式环境，须先核对完整窗口版本部署结果，再针对实际运行源码发布历史改动。

## 删除无调用的手机行情缓存模块
- 删除 MarketSnapshotStore.swift、MarketDataService 的缓存 API、缓存专项测试、GRDB 构建依赖。保留服务器 SQLite 历史归档和现有用户设置；没有删除设备旧缓存文件或用户数据。DEBUG 分页测试从完整 SSE 消息形状获得确定性测试数据，不再依赖生产缓存；Release 不包含测试数据入口。

## 交易状态：仅使用天勤官方字段
- 删除基于撤单文案关键词、GFD、空消息、交易所编号和模拟模式推断 CANCELED/PARTIAL_CANCELED 的规则。服务端仅使用 status、volume_orign、volume_left、is_dead、is_error 映射现有展示状态；FINISHED 不推断原因。原始 last_msg 保留。UI 原委托信息行显示已结束及原始状态信息（若有），无需改变布局或交易指令。
- 官方说明：https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.objs.html 与 https://doc.shinnytech.com/tqsdk/latest/usage/trade.html 。撤单量在无法确认原因时不可推断。意图账本与会话流程本批未改变，未触发真实订单或部署。

## 图表序列更新使用 TradingChart 原生能力
- 删除自研 KlineCorrectionPolicy 及其判定分支，完整 SDK 窗口由 ChartSeries 正规化，原生 prepend 保留更早历史；原生 upsert 的结果与完整窗口一致时直接 update，否则 setSeries 原生替换。测试直接编译现有 TradingChartCore 源码，覆盖滚动、新末根及前根修正。TradingChart 源码本身未改。
- 当前图表为连续日期轴，没有原生非交易时段压缩能力；为保持无休市空白的交互体验，TradingSessionAxis 暂保留。官方 Tick.average 与 get_trading_calendar 可用于分时数据改造，尚未接入；不把估算均价宣称为官方均价。未部署正式环境。

## 清理无调用旧状态策略
- 全量扫描当前 App 61 个 Swift 文件，CloudOrderState 与 OpenCandleQuotePolicy 均仅在自身定义处出现，独立测试之外无调用。删除两份源码和专属测试，更新冻结清单和构建检查。现有交易展示及报价、SSE 行情路径不变。
- 分时均价尚未切换：官方 Tick.average 是对应 Tick 时刻的当日均价，不可用当前均价伪造历史曲线；滚动 Tick 数据最多10000条，完整历史 Tick 查询需要专业版。官方日历接口与现有分钟序列的实际联调仍待完成。保留现有明确标注的估算均价和日界判定，不新增猜测算法。

## 市场快照单一来源
- /v1/klines 删除 archive 回退：只返回当前 TqSdk 完整序列。local/ready_only 保留为兼容现有运维验收的即时只读查询参数，无就绪数据返回503，不自动建立订阅，也不再从磁盘补旧行情。/v1/history 继续承担历史翻页。
- Snapshots 不再保留完整 latest 备用窗口；断开后仅记录每合约周期末根时间戳以维持已有时间单调性检查，不保存或回放旧快照。测试验证归档有数据而实时未就绪时仍返回503、历史接口可用、实时与兼容即时查询一致。
- 行情任务本身已使用 TqSdk get_kline_serial、register_update_notify、create_task 和 wait_update。ASGI 与 SDK 跨线程使用 Python 标准 queue，尚未找到可直接替代现有订阅桥接并保留全部合约功能的官方组件。未删除正在使用的调度桥接；未改变服务器部署。

## 历史分页客户端精简
- `/v1/history` 已按时间升序返回严格早于 before 的非空完整页。客户端删除二次排序、字典去重、历史重试深度状态及旧 retry_after_seconds 协议；仅验证页身份与顺序。回测使用 Swift Array 前置标准操作，图表继续 TradingChart 原生 prependHistory。原有历史根数和时间限制不变。
- 服务端专业历史接口自身已有 SDK 下载缓存，是否具备所需权限未核实；现有 SQLite 历史归档仍保留，以免删除既有历史覆盖。无生产部署。

## 历史归档 SQL 精简
- 删除 Python combine_page、双页字典去重与排序；SQLite 以只读 ATTACH、CTE、JOIN、UNION ALL 和 ORDER BY 执行原归档选择规则。保留已有重叠时新库优先、不重叠时较新页优先的规则，保留既有两个数据库与覆盖，不进行生产数据迁移。
- TqSdk Account.close_profit 是账户级当日平仓盈亏；Trade 文档未提供逐笔期货平仓盈亏。逐笔估算目前是现有业务功能，尚无等价官方字段，暂保留。不增加交易安全功能或更改交易指令。

## 移除已停用的交易定时重启策略
- 删除硬编码 restart_enabled=False 的固定时刻重启入口、北京时间时刻计算、SQLite 重启槽去重及相应测试。旧 simulation/live_readonly 入口保留现有会话行为；FastAPI 生产入口不受影响，TqSdk 仍负责在线重连。既有重启记录文件不做磁盘删除。
- 仍保留在 SDK 会话已终止后的显式配置恢复，以及 HTTP 指令身份与 SQLite 意图账本；未发现 TqSdk 为 HTTP 调用者提供跨进程持久化请求重放语义的等价接口。未新增任何交易功能，未部署生产环境。

## 移除交易后台重复对账扫描
- 删除每30秒全量读取 SQLite 历史委托意图并与 SDK 当前订单列表比对的诊断扫描、未被交易客户端使用的 order_reconciliation 响应字段及 reconcile_snapshot 方法。实际提交/重试仍通过原有订单 ID、SDK get_order 与 SQLite 唯一身份记录，未改变命令执行路径，不新增功能。
- 分时历史均价的官方数据来源已确认是 Tick.average；完整历史覆盖及账号权限仍未实测，不能据此替换整条分钟均价曲线。尚未部署生产。

## 分时交易日归属由 SDK 负责
- 60秒 SSE 增加 trading_day、session_start、session_complete，由已锁定的 TqSdk 3.10.6 自身 `_get_trading_day_from_timestamp` 计算，删除 Swift 18点/周末日界算法。SDK 私有函数并非稳定公开接口，当前锁定版本使用并通过专项测试；升级时必须复核。它只处理18点和周末，不识别法定节假日；公开 get_trading_calendar 只提供日期是否开市，完整假日归属尚未接入。分时均价依然是明确标注的估算，未宣称官方均价。新客户端分时页依赖新服务端元数据，须先部署匹配服务端；其他周期 SSE 不变。

## 分时均价使用天勤 Tick.average
- 60秒行情订阅附加官方 get_tick_serial(data_length=10000)，使用 pandas groupby().last() 选取每分钟最后一笔有效官方日均价。SSE averages 与 bars 一一对应；删除 Swift close*volume 自研估算。没有 Tick 覆盖的分钟返回 null，不外推、不拼接、不伪造，原价线保持完整；现有均价标签显示官方均价/均价不全/均价缺失，原布局不变。
- 仅限已订阅的分钟序列，新增官方 Tick 订阅可能增加内存与网络负载；滚动最多10000条，不能保证全天均价。完整历史 Tick 需要专业版，尚未验证真实账户和服务器性能。新服务端需与新版客户端匹配，未部署。

## Tick 均价订阅按分时页请求启动
- 普通1分钟K线不再自动启动10000条 Tick 订阅。已有分时页 SSE 请求携带 intraday=true，服务端仅在该请求通过现有分钟序列校验后向 SDK 线程提交 Tick 请求。沿用 SDK 异步订阅、同一 SDK 会话和标准队列；每个合约在 SDK 线程只建立一次，普通K线 SSE 不再附带均价，也不因均价独立变化重复发送数据。
- SDK 公开接口未提供独立释放 Tick 序列的方法，已访问的分时合约 Tick 序列仍驻留至 SDK 会话关闭；真实内存与全天覆盖待实测。客户端与服务端必须配套部署。未部署生产。

## 删除 TA-Lib 方差自研补偿
- Swift VAR 直接调用官方 TA_VAR，Lua STD 直接调用官方 TA_STDDEV；删除 QH_CENTERED_VAR 逐窗口中心化与专属 O(N×P) 工作量计数。不修改官方数学内核。原高价低波动精度专项测试改为与官方输出逐值一致，普通数值测试保留。
- 待讨论缺陷：官方 VAR 对高绝对价格、小波动可能发生浮点消减误差，旧自研补偿已按用户要求删除，不引入替代补偿。QH_EMA_ALPHA 仍仅封装官方 TA_INT_EMA 的显式 alpha，用于已有 M/N 指标语义；不是独立算法。

## 补齐官方 STDDEV 链接组件
- 385eb85 离线及 IPA 链接失败：裁剪的 CTALib 原来未编入 TA_STDDEV。本次增加同一锁定上游提交的原始 ta_STDDEV.c，Git blob 与上游完全一致：a799500cb08fb22d78a43c85d7ff81c94d11955c。依赖的 INT_VAR 已存在。无恢复自研补偿、无修改官方算法。

## DEMA/TEMA 直接使用 TA-Lib
- Lua DEMA/TEMA 删除手工组合 2×EMA−EMA2 与 3×EMA−3×EMA2+EMA3，直接调用 TA_DEMA/TA_TEMA。同一锁定上游 0.6.4 原始 C 文件，Git blob 与上游一致；现有预热和缺失值测试保留。用户要求的双均线公式并非 DEMA/TEMA，未修改。未研发补偿、未部署。

## 清理服务端早期指标候选实现
- 删除 server/rebuild/indicators.py 及只针对该候选的 test_indicators.py。经检查现行 market、production_trade、ios_sim、backtest_http、backtest_worker、ohlc_backtest、backtest、catalog、quotes、options、history、cold_history 等运行路径均未引用该候选模块；正式公式和图表指标继续使用客户端 Lua/TA-Lib 与 TradingChart。保留正式 TA-Lib/Lua 自检及 Backtrader 测试；不修改指标语义和用户界面。
- Python TA-Lib 安装依赖暂保留，以便既有部署验收脚本继续运行，不因删除候选模块擅自修改生产依赖。历史文档保留过去验证记录。

## 删除早期只读交易候选网关
- 删除 server/rebuild/trade.py 与 test_trade.py。该模块是明确非生产的早期 TqSim/TqKq 只读验证，没有下单或撤单接口；现有隔离测试服务使用 ios_sim:app_factory，正式模拟交易使用 production_trade:app_factory 和共享 trade_gateway.py，均不引用此候选。现有正式模拟交易及实盘只读入口不修改，相关测试保留。
- TqBacktest/TargetPosTask 独立历史回放候选仍是官方能力验证入口，与 Backtrader OHLC 回测语义不同，本轮不删除或改造，列为待讨论事项。

## 统一隔离模拟交易与正式模拟交易 HTTP 入口
- 删除 ios_sim.py 内重复的 FastAPI 路由、Pydantic 模型、登录、快照、委托、撤单及会话关闭逻辑，隔离服务直接使用 production_trade.create_app。保留隔离环境独立访问密钥、状态目录、意图账本、审计文件、显式启用和禁止自动登录。正式模拟服务代码不变，实盘只读入口不变。测试保留共享正式协议专项测试，并验证隔离入口确实引用正式工厂且配置独立。
- 隔离环境随正式入口使用 snapshot_age_ms 而非旧 sdk_update_age_ms 判断请求快照；不新增补偿或交易规则。未部署服务器。

## 清理 Swift 旧公式数值封装
- 逐文件扫描 App 下全部 Swift 源码，TALibMath 的实际调用仅为 FuturesIndicatorMath 的 KDJ MAX/MIN/EMA 及 TA_Initialize（LuaFormulaRuntime 和 ATR/SAR 也使用初始化）。删除无调用的 Swift MA/WMA/SUM/VAR、最高最低索引与 smooth 封装及其独立测试。保留 KDJ 所需的既有 EMA 种子语义、官方源码、Lua 公式引擎和正式运行测试。无用户功能变化，无新增自研代码，无部署。

## 删除旧公式绘图不可达分支
- 核对全部客户端 Swift 文件，FormulaOutput 唯一运行时构造器为 LuaFormulaRuntime，只返回折线、虚线、点线和柱状图。移除旧 FormulaDrawing/FormulaSegment、legendOnly、fontSize 元数据及不可达渲染分支。保留实际 Lua plot 样式、数值缺失状态、TradingChart 其余原生绘图和 SAR 等信号。未改变运行中的界面与交互。旧公式特殊绘图能力已在迁移 Lua 时停止支持，登记待讨论，不新写实现。

## 修复旧绘图残留引用导致的 IPA 构建失败
- 994d156 离线测试通过，但 IPA 的 Backtrader 契约编译发现 FuturesBacktest 两处仍引用已删除的 FormulaOutput.drawing。现行 Lua 输出均为数值序列，删除两处无意义过滤；信号映射、条件、止损和回测请求均保持原逻辑。未新增算法。

## 删除服务端已无调用的 Python TA-Lib 依赖
- 第20批删除服务端早期 indicators.py 后，现行行情、交易、Backtrader 和服务端测试均不再引用 talib。删除 rebuild/requirements.txt 中 TA-Lib==0.6.8 及当前通用隔离部署脚本的 import talib。客户端官方 C TA-Lib、Lua 与回测 Backtrader 完全不变。历史固定版本 cutover_market_20261130.py 仍下载旧锁定 requirements blob 并检查对应旧环境，保留其原样以便历史审计和回退，不用于此次新版本部署。

## 剩余自研与第三方限制统一登记
- 在 MATURE_STACK_LIMITATIONS.md 增加12类剩余应用层代码及保留原因，明确区分成熟核心、接口适配、业务规则、旧回退入口和待讨论模块。未发现等价成熟组件的部分不自行重写；不删除正在运行或回退可能依赖的旧入口。截止 7e1a982 离线 CI 46380301063 成功；客户端 f17884a 的 IPA 46379721369 成功。生产与真机仍待验收。本提交只更新审计文档。

## 第二阶段：跨语言实际响应契约测试
- 新增 Mature stack wire integration CI。Ubuntu 使用现行 FastAPI ASGI 路由、SDK 形状的离线样本、官方日归属函数、pandas Tick 均价及真实 Backtrader 子进程生成 HTTP/SSE 响应；macOS 直接编译生产 Swift 模型及 LaunchDarkly SSE 解析器，逐字节输入服务端 SSE，验证目录、主力、合约、期权、精确报价、K线/历史、分时缺失均价及回测输出。不是两个独立手写 JSON 样本。无真实 SDK 登录、无实际网络/真机、无生产代码变化。私有 HTTP KlineResponse 未直接调用，K线使用生产 CandlePush 解码与 source 字段检查。实际 CI 待确认。

## 第二阶段：交易跨语言协议验收
- 现行 FastAPI 模拟交易测试使用共享 trade_gateway.snapshot 生成完整 SDK 形状账户/持仓/委托/成交样本，并在独立 wire CI 导出实际 login、snapshot HTTP 响应。macOS 原样提取 CloudTradingAccountView.swift 中私有 CloudSnapshot/CloudReply 与现有 TradeQuotePolicy 编译，验证缺失字段、分仓可平量、挂单/部分成交/终结/全成/拒绝状态及原始消息。保留原有模拟登录、下单、撤单、退出测试；无真实交易、无生产代码修改。仅测试源码中实际解码类型，不是真机网络或 UI 自动化。

## 第二阶段：离线整体验收与生产只读预检
- a031a12 离线 CI 46381916892、跨语言 wire CI 46381916926 均成功。客户端未改生产源码；对应最新 IPA 仍以 Actions 实际结果为准。
- 新增 production-release.json 锁定已通过离线/跨语言测试的 13 个服务端运行文件及源提交。新增 production_preflight.py，仅查询三个现有 systemd 单元、运行目录、源 blob、配置是否存在、聚合 health，不打印访问密钥、账户、持仓或凭据。无写入、无重启、无登录或委托。实际服务器布局未知，需先核查输出再生成适配的统一切换与回滚步骤；旧固定补丁不直接复用。

## 第三阶段决定 1：资金沉淀与资金流向（A，删除）
- 用户明确选择 A。移除现行 quotes.board_row 的资金估算、Swift 两个报价模型中的估算字段以及详情统计行的“资金流”“沉淀”两列。保留成交、持仓、增仓、今开、昨结的原顺序、横滑方式、尺寸与其余界面；保留官方参考保证金和账户资金，不影响交易。测试确认即使 SDK 样本含保证金、持仓及昨结字段也不生成两项估算。旧回退服务与历史脚本不修改。上一份 production-release.json 是 a031a12 的已验证历史快照，不能作为此变更后的发布清单；待最新测试完成再重新锁定部署版本。

## 第三阶段决定 2：逐笔平仓盈亏（A，删除）
- 用户明确选择 A。删除 close_profit_points、ClosedProfitTracker、会话中的估算及额外乘数订阅、OrderIntentLedger 中旧逐笔估算表创建/读取/写入；不 DROP 现有数据库表，不动 intents 表的逻辑及真实账户/委托/撤单/回测。成交列表去掉“估算平盈”列、合计及说明，保留官方成交记录、手数合计、账户平仓盈亏。离线测试验证官方账户 close_profit 与成交字段不变、旧数据库表不改写、新服务不生成估算字段；wire CI 继续用现行 Swift 模型。旧发布清单仅供历史核对，待本阶段决策与验证结束再锁定新版本。尚未部署。

## 第三阶段决定 3：分时均价（A，保留官方值）
- 用户明确选择 A。复核现行 market.minute_averages 按分钟选取最后有效的官方 Tick.average；SSE 缺失为 null；IntradayPane 对缺失值不补算，IntradayCanvas 遇 nil 将 active 置 false，下一个有效值重新 move，断开缺失区间。现行源码已符合要求，无需改生产代码或重复开发。待服务器真实行情测试实际覆盖率。
- 第一项 0dc2bf8 的离线、wire、IPA 均成功；第二项 5fb3d15 的离线 46384372793、wire 46384372783 均成功，IPA 46384372896 当前构建中。

## 第三阶段决定 4：历史 K 线存储（A，保留）
- 用户明确选择 A。保留现行 TqSdk 历史接口与 SQLite 归档、查询适配，不新增自研机制。不修改生产源码。实际账户权限、历史覆盖及查询速度仍待生产验收。
- 第二项 5fb3d15 的 IPA 46384372896 已成功；离线、wire、IPA 均通过。

## 第三阶段决定 5：休市时间压缩（A，保留）
- 用户明确选择 A。保留 TradingChart 与现行 TradingSessionAxis 坐标适配，不更换图表组件，不新增算法或修改交互。没有证据证明其他组件综合更适合现行冻结架构；不宣称不存在其他支持压缩时间轴的成熟方案。只记录决定，不修改生产源码。

## 第三阶段决定 6：委托意图账本（B，删除）
- 用户明确选择 B。删除服务端 OrderIntentLedger、seen/submitted、持久化重试/身份核对及当前 FastAPI/隔离/旧只读入口的账本初始化；SDK get_order 集合中已有 ID 返回冲突，新的 ID 直接交给 insert_order。保留单次请求、SDK 原生 ID、委托/成交回报、撤单及实盘只读约束，不自动重发、不新增替代账本。客户端删除 PendingIntent/PendingBook、Keychain pending 存取、解除锁定入口；保留当次委托状态提示及未确认时查官方列表的提示。旧数据库、Keychain 旧记录不删除，以便回退/核查。
- 已明确不再保证跨进程重启的请求幂等；SDK 未显示原 ID 时再手动下单可能重复成交。切换前必须在快期确认旧未确认委托，部署脚本不能直接套用旧账本前提。历史固定版本脚本不修改。实际服务器未部署，CI 待验证。

## 第八项：清理旧运行入口
- 用户选择 B。删除旧行情服务及其预热脚本、已禁用的历史部署入口和旧入口专项测试。历史代码可由 Git 提交 2d3f8200f9d8a777db0b22f56946a05ac50e49e9 取回；不改历史生产基线目录、不删除服务器文件或数据库。
- trade_gateway.py 保留共享 SDK Session、维护排空与实盘只读服务（8767）。旧模拟 HTTP 服务（8766）拒绝启动；实盘只读 Handler 不再含模拟命令排队分支。当前模拟服务仍为 production_trade FastAPI；交易队列超时、并发与校验测试转到现行入口。保留现行部署、回滚及固定版本审计工具，未部署。

- 补充：用户确认实盘尚未对接。删除剩余旧 HTTP Handler、HTTPServer 和运行 main，trade_gateway.py 仅为共享 SDK 模块，直接执行会拒绝启动。保留 SDK 底层只读约束测试与历史回滚证据，不新增实盘接口，不修改客户端或服务器。
