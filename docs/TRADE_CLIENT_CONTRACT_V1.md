# 期汇交易客户端冻结契约 v1

状态：客户端迁移候选。须等服务端实现并完成契约联调后才能发布；525 版不是此协议的客户端。
目标：App 只输入、展示、发送用户事件、接收结果。交易规则、取价、保证金、盈亏、可开可平、委托状态和交易时段只在服务端/SDK 维护。现有行情网关不变。

## 1. 传输及兼容性

沿用 HTTPS、原 /v1/trade 路由、X-Qihui-Access 及 Bearer 会话令牌。禁止重定向、禁止缓存、禁止日志输出凭据。login 包含 username、password、broker_account、broker_password、mode=live。四项账户数据和网关访问密钥以一个 Keychain 记录原子保存，不配置于服务端环境。会话令牌仅保存在当前进程内存，不写入 Keychain；App 重启重新调用 login，服务端复用已匹配的会话。显式退出状态持久化，手动重新连接才恢复。旧分项记录仅允许设置页预填，不作为自动登录授权。响应统一 JSON；登录与快照必有 snapshot.protocol_version=1。旧版快照不能作为本客户端交易数据。v1 已发布字段名称、类型和语义不可改变；可追加客户端忽略的新字段。业务策略修改只部署服务端。

## 2. 账户快照

GET snapshot、POST login 返回 snapshot，原有 account、positions、orders、fills 等字段继续保留。
新增必需字段：
- protocol_version: 1；snapshot_ready: bool（服务器快照状态，不冒充经纪商连接证明）。
- account.risk_text: string（由 SDK 的 risk_ratio 转换显示，未知用 --，不能把保证金/权益自行当成风险率）。
- position_totals: {lots:int,closable:int|null,profit:number|null}，不可把缺失数据按零累加。
- positions 每行 closable_long/closable_short:int|null、default_quantity_long/default_quantity_short:int、profit_long_display/profit_short_display:number|null；由真实 SDK 持仓、冻结及已确认规则生成。
- held_symbols:[string]，working_orders:[Order]，fill_total:int|null；服务端提供排序及筛选后的列表。
- 每条 Order 增加 terminal:bool、potentiallyOpen:bool（挂单/可请求撤单）、state_text:string、action_text:string、filled_quantity:int|null、canceled_quantity:int|null、rejection_reason:string|null、feedback_key:string、feedback_text:string、feedback_notice:bool。反馈 key 对相同事件保持稳定，不因快照刷新而改变。SDK 状态不明时不要伪造成交或拒单；撤单必须由 SDK/柜台确认。
- 每条 Fill 增加 action_text:string。成交按服务器时间倒序。价格、手数、资金数值保持 JSON number/int 或 null，不发送 NaN/Inf。
- 账户、持仓、委托、成交、可平数量都按当前授权会话取数；不可跨资金账户共享快照。

## 3. 统一交易票据

POST ticket（只读）：所有输入字段采用 JSON string：symbol、price_mode(opponent/queued/latest/limit)、limit_price（用户输入字符串，允许空）、quantity（用户输入字符串）、holding_side(long/short/空)、change_basis(open/settlement)。服务端负责解析、行情选择、交易时段、交易规则和业务反馈。
返回 {ticket:{symbol, buy, sell, close_long, close_short, close_sides, preferred_close_side, buy_capacity_text, sell_capacity_text, funding_text, quote_warning, notices, limit_notices, can_step_price, quote_change, quote_change_text}}。
buy/sell/close_long/close_short 各为 {title:string, price:number|null, enabled:bool}；close_sides:[long/short]；preferred_close_side:string|null；capacity/funding/quote_change_text:string；quote_warning:string|null；notices/limit_notices:[string]；can_step_price:bool；quote_change:number|null。
价格模式、交易按钮文案、平仓候选、可开数量、保证金/权利金显示均由服务端生成。未知保证金或额度显示 --/—，不假造参考值，不将预估当作柜台可交易额度，不增加人为手数或保证金限制。
POST price_step：ticket 同样参数加 delta("-1"/"1")，服务端返回 {limit_price:string}，只更新用户输入，不产生委托。

## 4. 准备与确认

POST prepare：ticket 参数加 action(open_long/open_short/close_long/close_short) 和 close_type（服务器给出的平今/平昨 key 或空，空代表请求服务器默认）。仅创建确认草稿，禁止 SDK insert_order。
返回 {draft:{id,order_id,symbol,price_text,action_text,can_confirm,notices,close_types,close_type}}。id 为服务端不可预测的确认凭证；order_id 为稳定委托幂等编号；price_text/action_text 是准确的最终确认内容，notices:[string]；close_types:[{key:string,title:string}]；close_type:string|null；can_confirm:bool。服务器记录 immutable symbol/direction/offset/quantity/price、账户/会话绑定、确认有效期；修改平仓分类必须生成新草稿。未确认或过期的草稿不下单。
POST confirm：仅 {confirmation_id:string}。服务器校验当前账户、令牌、原草稿内容和幂等性，将完全相同的已确认指令交给 SDK，禁止重取价格后悄悄变价。服务端并发/重复确认必须得到同一委托结果；使用持久化意图记录防重放，结果未知不自动重下。返回 {message:string}；该消息只表示网关处理结果，不能冒充柜台成交。客户端只通过快照跟踪 order_id。
POST cancel：保留 {id:string}。由服务器检查归属、当前委托和 SDK 撤单回报。
客户端不调用旧 /order 直接拼装委托、不调用旧 /funding 本地计算金额。服务端上线后应停用绕过 prepare/confirm 的旧路径。

## 5. 冻结及验收

客户端仅保留 UI、编辑手数、手势、页面选择、数字格式化、网络请求与缓存/连接状态、Keychain、用户确认和按 server id 追踪反馈。服务端响应是唯一交易业务标准。行情图表、指标、其他页面不在本次改造范围。UI 缓存行情仅展示，不作为实际委托价格依据。
未实现协议或协议错误时 App 不允许发送旧版委托。必须测试 v1 fixture 解码、空字段、不兼容版本、四项登录凭据、平今平昨、期货与期权、价格步进、准备不下单、重复确认、确认价格不变、跨会话拒绝、断线恢复、状态回报以及界面截图对比。客户端需真机验收后冻结。后续仅在 UI/交互、用户明确新增功能或不可避免的兼容性/安全缺陷时调整客户端。

## 6. 客户端代码冻结检查

`App/Models/TradeWireV1.swift` 集中定义 v1 DTO、路由及请求字段。`scripts/TradeWireV1SelfTest.swift` 通过固定数据测试协议解码、未知字段、null、旧版拒绝、确认事件、凭据原子结构；`scripts/check-trade-client-v1.py` 防止重新引入本地交易算法。客户端保留网络轮询、行情展示缓存及时间顺序校验，不承担交易时段判断。真实服务端联调另行执行，不允许以客户端 fixture 代替真实柜台验收。
