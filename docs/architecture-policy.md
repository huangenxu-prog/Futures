# 期汇架构边界及清理债务

生效基准：c87ccf28eef278bef220d8a200703314899d7866。本次只建立规则，不宣称业务清理完成。
适用研发分支：rebuild/ipad-adaptive。合并或迁移到其他分支前必须同时迁移规则及 CI，并重新验收。

## 2026-12-13 双图表引擎授权（rebuild/native-chart-dual）

用户明确允许官方 CandleKit 进入正式 App 构建，与 Vela 并列为获准图表组件；此条仅替代旧的 Vela-only 限制及禁止并列引擎的一般规则中针对这两套官方组件的部分。允许通过官方 API 及必要适配接入，不授权恢复旧 PineCandleKitAdapter、其他退役引擎、自研图表内核或新增上游补丁。原有 PineTS、TqSdk、架构债务、界面冻结及生产部署限制不变。门禁以 check-chart-engines.py 为准，旧脚本路径作为兼容入口。允许构建依赖不等于已完成正式宿主、BRT 或 IPA 验收。

## 组件职责

| 能力 | 唯一优先实现 | 期汇允许承担 |
|---|---|---|
| 行情、交易、持仓、委托、成交、希腊值 | TqSdk | SDK 对象到 HTTP/SSE 转换、明确的业务操作 |
| K 线渲染、内置指标、缩放、拖动、十字线、画线 | Vela | 参数、数据转换、官方事件接入、持久化 |
| 自定义指标 | PineTS | 脚本输入、输出映射 |
| 导航、滚动、原生手势 | SwiftUI/UIKit | 原生识别后业务回调 |
| HTTP、SSE | FastAPI、URLSession / EventSource | 鉴权、消息格式、必要连接衔接 |
| 存储 | SQLite、UserDefaults | 数据模型和用户偏好 |

## 禁止恢复
- 自研系统返回手势、导航代理接管、Vela 输入仲裁及相关源码补丁。
  - 2026-12-13 用户明确要求恢复期货详情页及盈亏日历右滑返回。仅此两页允许以 SwiftUI 的 UIGestureRecognizerRepresentable 接入 UIKit UIScreenEdgePanGestureRecognizer（左边缘、单触点、识别结束调用既有 dismiss），不恢复交互式导航代理、全屏横滑判断、图表触点仲裁或其他旧手势实现。检查器仅对 InstrumentDetailView.swift 内三个精确原生声明例外，其他禁项仍有效；实际原生边缘测试、近边缘拖动及缩放必须验证。此例外不授权其他页面或新业务功能。
- 已淘汰的图表/公式执行引擎及旧资产。
- 任何已经清理的专业实现、历史残留或上游补丁，不得因优化、兼容、重构、分支合并重新出现。
- 不得新增相同专业职责的并行引擎，或在 SDK 官方结果之上无必要地重新计算。

## 已有技术债（仅登记，不授权扩展）
| 范围 | 当前代码对象 | 处理方向 |
|---|---|---|
| 图表应用层 | installHistoryPaging、installImmersiveDrawingPolicy、paneContact、restorePaneWeights | 核对官方事件、历史及绘图接口；最小衔接 |
| 图表外观上游修改 | 两个现有 directional-candles / adaptive-axis 补丁 | 暂时锁定，不能新增、修改或恢复已删除补丁；用户认可视觉不变 |
| 行情中间层 | ValidatedSerialWindow、ArchiveWriter、RecoveryBackoff、WakeQueue、main_warm_batch、VerifiedWindows、SerialHistory、ColdHistory | 复核真实用途，优先 TqSdk、SQLite |
| SSE | SSEConnectionRouter、SSEFrameDecoder、TradeReconnectBackoff | 核查完整 EventSource 兼容性 |
| 实盘交易 | close_capacity、MarginPreview、_send_pack、funding_projection、futuresFundingPreview、optionFundingPreview、outside_scheduled_session、TradeFeedbackTracker | 使用 SDK 公共接口，核验实际语义后由用户决定；不擅改生产 |

债务清单来自当前仓库审查，部分只有条件使用或未发现正式调用。生产服务器实际部署尚未核验。存在某项代码不代表该项已确认故障。

## CI 执行方式与不可逾越的边界
- 每次本分支 push、目标为本分支的 PR、手动运行，执行 architecture-boundaries.yml；无路径过滤。
- 检查器扫描 Git 中的运行代码、准备脚本及上游补丁；测试、文档、历史归档不作为运行代码计数。
- 明确禁止符号和路径零容忍；已有债务按文件及符号计数，与固定基准及前一提交比较，只能减少不能增加，不能迁移至新文件；逐一检查推送中的 first-parent 提交。
- 两个现有外观补丁仅允许原样保留或删除，不允许改写、增加、恢复。
- CI 自测试覆盖删除、复活、移位、禁止符号、禁止补丁及文档/测试排除。
- 最终 IPA 的同一源码必须同时通过架构、四布局及详情页回归检查，不以其他提交通过代替。
- 检查器是静态回归门槛，不是任意算法的语义证明；不能仅凭检查通过认定新代码没有重复实现。
- 修改本规则、检查器、例外、工作流需要用户明确批准。仅有仓库内文件与 CI 不构成无法绕过的 GitHub 分支保护；分支规则或外部审核须由仓库所有者另行设置。

## 用户逐项清理决定
- A01（2026-12-13，明确同意彻底删除）：移除 NativeFuturesIndicatorMath / FuturesIndicatorMath、对应专用数值测试及 CI/基准调用。实时图表仍由 Vela / PineTS 实现；默认回测均线算法不属于本项，暂不修改。保留既有架构检查中的禁止恢复计数。功能验收以本次提交 CI 为准。

- A02（2026-12-13，明确同意彻底删除）：移除未发现正式调用的 CompletedKlineCache 及专用测试；保留其余协议校验、窗口逻辑、Vela 数据层和服务端历史归档。架构 CI 禁止该已登记符号恢复。

- A03（2026-12-13，用户明确同意）：删除未发现正式调用的 KlineCorrectionPolicy；保留 TqSdk 原生变化通知和 Vela 数据更新，保留正在使用的协议身份校验及其他待逐项决定的窗口逻辑。架构 CI 禁止恢复已登记的自研修正策略。

- A04–A07（2026-12-13，用户明确授权批量删除无调用或可直接接管的实现）：删除 KlineStreamWindow、仅复盘路径的 KLineWindow / ChartHistoryBudget 与未调用请求常量；复盘保留完整快照输入，Vela 负责数据窗口。删除旧首页、自选触摸控制、旧自选页、旧行组件、未调用的 StrategyCenterView 包装；保留 Favorites 模型原有语义、正式 LightMarketView 与回测页。删除未启用的逐笔平仓盈亏估算 ClosedProfitTracker / close_profit_points 及其废弃数据库创建、读写代码，不删除服务器历史数据库，不改正式委托账本或官方账户盈亏。保留现行协议校验及有效回归测试。

- 2026-12-13 用户新决定：回测功能整体删除，不再替换回测计算引擎。删除 Swift 回测模块、回测 API 及 Backtrader/TqBacktest 专用运行代码、依赖和专用测试；实时 PineTS/Vela 指标、交易、历史行情和盈亏日历保留。历史部署记录不改写；生产服务未部署，旧发布清单不得用于新版本。

- B06（2026-12-13，用户授权执行）：移除主副图触点跟踪，仅使用 Vela 官方 pane:changed 事件和 panes.list() 读取高度；保留用户偏好保存及恢复，排除结构变化和程序恢复。

- D06（2026-12-13，用户授权执行）：将保证金展示改为现有服务端试算结果的结构化传输，删除客户端中文金额解析及重复计算。保留服务端旧字段供旧版客户端使用；未升级的服务端缺失新字段时，新客户端明确展示不可用，不自行补算。新客户端发布前需要配套网关部署与实际验收，禁止冒充已部署。

- B10（2026-12-13，用户授权执行）：删除期权页 Swift Canvas 蜡烛、坐标轴及 DragGesture；两个行情图复用现有 VelaSurface，使用官方 renderer.onClick / onCrosshairMove / setExternalCrosshair 做时间联动。无对应真实 K 线时不显示错误选中值；两图实际缺口、手势、外观与联动仍需设备验收。同步修复残余的旧 drawingInput 测试断言，不恢复旧仲裁消息。

- D06 后续清理：客户端不再解码旧 funding_text，移除唯一无调用的 openingFundingText；服务端暂保留旧字段供已安装客户端使用。当前阶段只做源码清理，禁止主动触发 IPA 构建或生产部署。

- D01/D02（2026-12-13，用户要求按最短 SDK 链路执行，并复核 12-07 已填决策清单 T17/T18/T19 均为取消）：删除 live_cutover 自研委托意图持久化、内存 seen/submitted 及对账；SDK 原生委托集合为唯一订单状态来源，既有订单仅按 SDK 字段读取，不重发。移除下单路径仅供日志的可平数量重复检查，显示仍保留。原生产环境变量仅定位盈亏日历/审计目录；不创建、不读取、不删除旧委托数据库。重要：SDK 未明确保证跨进程且委托尚未出现在 SDK 集合时的幂等性，取消自研账本后不具备该保障；客户端不得自动重发交易指令。历史发布脚本锁定旧提交，保持历史证据。未部署，须离线及未来生产验收。

- T20/C09（2026-12-13）：根据 12-07 明确取消的撤单状态限制，授权后的撤单命令直接调用 TqSdk cancel_order，SDK/柜台决定结果；HTTP 接收并非撤单成功，原账户会话验证、维护状态及官方回报显示不变。首页直接使用网关已组装的订阅范围快照，不再用旧价格覆盖 SDK 当前缺失或重置的数据。保留范围外的导航身份/现有数据、网络重连和用户原有页面。待离线验证及最终客户端验收。

- 2026-12-13 回测残留复查：删除独立 TqBacktest/TqSim 历史交易回放入口、其专属模拟执行适配及测试，架构规则禁止恢复；这三项没有现行 live_cutover 调用。旧 TqKq staging 网关、旧部署记录及其测试仍是单独历史路径，尚未核实所有旧发布脚本依赖与服务器实际入口，暂不冒称已经删除。禁止把 TqSim 行情连接占位对象误判为用户模拟下单功能。

- D08 及 T09/T18 残留复查（2026-12-13）：live_cutover 仅支持实盘；删除 order_state 内恒为 false 的模拟成交/撤单推断分支及其无用参数，实盘官方状态与消息显示规则不变。删除已经无任何读取者的 LAST_LOGIN 与 AUTO_RECOVERY_PAUSED 状态及设置点，不改变现行登录、退出、SDK 内部重连或用户交易指令。保留旧 staging 网关的独立历史代码，待依赖核实。当前不构建 IPA、不部署。

- C05/C09 后续清理（2026-12-13）：每品种单一 SDK 生产者按 ASGI 接收顺序发布当前报价；删除服务端行情板自行以时间字符串倒退为由拒绝 SDK 当前快照的策略，保留产品身份验证、相同消息去重及订阅增量传输。回归用例验证 SDK 当前报价（包括时间回退）如实到达 HTTP 接口。不新增行情修正或补偿策略。未部署或主动构建。

- B05（2026-12-13）：删除额外 drawingEditOwner 状态变量与手工维护，历史加载的画线状态判断直接读取 Vela 官方 drawings.getTool/getMode 与 renderer.get('drawingsInteractive')。保留用户明确需要的画线工具切换、文档保存及浏览/编辑模式，不修改触摸仲裁或 Vela 补丁。尚待实际客户端回归；当前不主动构建。
