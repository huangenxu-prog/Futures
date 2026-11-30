# 期汇底层重建：独立验收分支（2026-11-30）
基准 4486d81521b5bc53f6227c9d4be8923615c3b678。App/、Vendor/、project.yml 完全冻结；生产服务及交易网关不动。
## 阶段1：行情试验服务
- 官方 TqSdk await get_kline_serial / create_task / register_update_notify；
  固定配置的试验订阅集合，HTTP 不创建、淘汰、重建 SDK 订阅。
- FastAPI 原生 SSE + Uvicorn；不继承旧 HTTPServer、SharedKlineHub 或 UnifiedKlineHub。
- SQLite 历史库只读；区分真实实时窗口与归档数据，禁止归档伪装实时。
- API 初步保持 /health、/v1/klines、/v1/history、/v1/stream/klines 的参数和成功负载。
- 当前为候选：没有报价、合约目录、动态主力管理、预热迁移、冷历史补齐或归档写入；
  固定订阅集合外返回503，归档不足返回503，不得直接替换现网。
- SSE 试验版发布完整窗口，不承诺吞吐/延迟；真实行情、断线新鲜度和一致性需验收。
- 依赖版本为试验版本，不改变生产环境；不得同时登录造成已有行情/交易会话断开。
- 不部署、不启动生产、不使用真实订单。现有历史数据库不修改。
## 运行
在独立 venv 安装 requirements.txt，配置 QIHUI_REBUILD_KEYS (JSON [[symbol,period],...])、
QIHUI_MARKET_ACCESS_KEY、TQ_AUTH_FILE、QIHUI_REBUILD_ARCHIVE。
在 server/rebuild/ 执行 uvicorn market:app_factory --factory --host 127.0.0.1 --port 18765 --workers 1。
只有在账号允许并发会话、隔离验收获准后启动真实 SDK。
## 后续验收
先 2 个合约 x 5 周期，再扩大；首帧、实时尾部、缺失合约、断网恢复、
连续切换、跨交易时段、期权与主力切换、历史分页逐根对拍。
其余行情接口必须完成后才可申请整体切换。
## 模块选型清单（未完成）
- 交易：TqKq/TqAccount、TqSim；评估 VeighNa OMS/RiskManager 的账户与状态兼容，禁止实盘验证下单。
- 指标：TA-Lib / MyTT，先逐根对拍，不能强行统一各平台 EMA/STD 等语义。
- 回测：TqBacktest 与 TqSim，验证历史权限、撮合、费用、合约规则及既有策略输出。
- 缠论：CZSC，核对用户定义及历史输出；无完整兼容证明不替换。
- 公式解释：无已验证的四平台完整替代；列为待用户决定的例外，暂不新增自研。
- 客户端：TradingChart、UIKit 保留；URLSession、GRDB 评估缓存适配；UI 完全冻结。
- Redis、VeighNa 整体框架暂不作为强制依赖，只有实际替代现有模块且验证收益后引入。
## 参考
https://doc.shinnytech.com/tqsdk/master/advanced/multi_strategy.html
https://fastapi.tiangolo.com/tutorial/server-sent-events/

## 阶段2：官方主力报价与 board API（候选）
- 同一 SDK 会话内使用官方异步 get_quote / register_update_notify。
- 官方 underlying_symbol 决定当前主力，切换期间清除旧主力；HTTP 不开新会话。
- 增加 /v1/main-contracts、/v1/product-quotes、/v1/stream/quotes。
- 报价仅覆盖试验配置的品种；保持现有 JSON 字段与估算资金语义。
- CZCE 四位年份别名限制近期交割年，防止跨十年误认。
- 仍缺完整目录、指定合约报价（交易相关安全校验）、期权、动态 K 线订阅、归档写入和冷历史补齐。
- 新代码未部署；离线测试不能替代官方账号真实连接和主力切换验收。
- 参考 https://doc.shinnytech.com/tqsdk/latest/advanced/multi_strategy.html
  及 https://doc.shinnytech.com/tqsdk/latest/quickstart.html 。

## 阶段3：官方合约目录与指定合约报价（候选）
- 使用官方 await query_quotes / query_symbol_info，六交易所未到期 FUTURE 合约，不维护手工品种表。
- 元数据分批获取且目录整体更新；数据不完整不覆盖原目录。
- 新增 /v1/catalog、/v1/contracts、/v1/quote；现有客户端成功响应字段不变。
- 合约目录可能仅有元数据，缺少的盘口价格不填造；指定合约报价只支持配置中的实时订阅，未知或未就绪返回503，不允许用主力报价替代。
- 目录覆盖范围不等于实时订阅范围。新主力K线自动切换、按需合约订阅、期权、冷历史补齐仍未完成。
- 不得把试验报价作为实盘交易验证数据；尚无真实账号/网络连接验收。
- 官方 API: https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.api.html

## 阶段4：有界按需K线订阅（候选）
- 标准库 SimpleQueue 作为线程边界；SDK 线程使用官方 create_task，ASGI 线程只登记需求。
- 经官方目录验证的合约可按需添加周期；并发请求同一序列只创建一个订阅。
- 已就绪的序列不淘汰，达到试验上限明确返回503，不以任何手机请求触发整个SDK会话重建。
- 真实断线后恢复已登记的集合；HTTP/SSE 等待首帧至多2秒（不是实际速度保证）。
- 试验上限128，尚无已验证的官方单序列退订能力，长期容量、全自选预热策略仍是上线阻塞项。
- 当前仅对期货目录开放动态注册，未完成期权、冷历史、真实行情和长期压力验收。
- 新增并发10个同键请求、达到容量后旧序列保留、会话计数不变的离线测试。

## 阶段5：期权链和精确期权报价（候选）
- 官方异步 query_options/get_quote，使用 SDK 自身事件通知更新期权链。
- 保留 /v1/options 和 /v1/option-quote 成功字段，核对真实标的、方向、行权价与到期状态。
- 不虚构缺失盘口或用其他合约替换；郑商所别名保持请求身份。
- 试验阶段每会话最多两个期权链、每链最多512个合约；失败链保留容量直到真实会话重建，尚无生产级退订/轮转方案。
- 期权K线、动态期权范围、全量品种、长期容量及真实 SDK 联调仍未完成。不开放交易。
- 上一阶段动态订阅离线 CI 已通过（46347919645）。

## 阶段6：独立 SQLite 持久化与官方历史导入
- 原生产 SQLite 始终只读；新增独立试验库，SQLite WAL、主键去重、事务 UPSERT。
- 实时 SDK 窗口只持久化已结束的K线，形成中的最后一根不写入；新K线出现时保存。
- 读取只合并存在交集的窗口，不将两个不相连的窗口伪装连续历史。
- 独立 import_history.py 调用官方 get_kline_data_series，按明确时间段导入；不从实时请求启动下载，不自动购买专业版。
- 官方历史下载仅限专业版，实际账号权限未验证；现阶段冷历史自动补载未完成，缓存不足仍返回503。
- 启动新增环境变量 QIHUI_REBUILD_PILOT_ARCHIVE，必须与生产库不同。
- 真实行情持续写入性能、旧库实际索引、SDK 历史字段与权限、断线恢复均待实机验证。
- 期权上一轮 CI 46348095027 已通过。
- 官方文档 https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.api.html

## 阶段7：交易只读候选服务
- 历史阶段两个 CI 已通过：46348324229、46348363247。
- TqSim 为默认账户，TqKq 云模拟必须显式确认隔离会话；不导入 TqAccount。
- 直接使用 SDK get_account/get_position/get_order/get_trade；不重建撮合、资金账本或 OMS。
- FastAPI + Pydantic 数据模型仅做现有快照 JSON 字段映射；保留 SDK 原始订单状态及不确定标志。
- 试验 API 使用独立认证头，read_only，simulation_orders=false；无 login/order/cancel 路由，不是生产协议的完整替换。
- 无真实账号联调，无提交任何模拟或实际订单。旧交易服务、旧防重复提交与平仓保护保持原样。
- 尚未实现原客户端登录、平今平昨容量、撤单状态证据、资金核对、模拟委托验收与持久化防重放。
- VeighNa TqSdk 插件是数据服务接口，未证实能替代现有 TqKq/TqAccount 交易接入，不引入额外 OMS 桥接。
- 独立试验命令（需要合法隔离会话、独立密钥）：在 server/rebuild/ 中
  uvicorn trade:app_factory --factory --host 127.0.0.1 --port 18766 --workers 1
- 环境变量 QIHUI_TRADE_PILOT_KEY、TQ_AUTH_FILE；默认 local_sim，cloud_sim 需 QIHUI_TRADE_PILOT_ALLOW_CLOUD=1。
- 真实 SDK 快照完整性、静默行情下的快照时效和断线语义需实测，不能生产部署。
- 官方 https://doc.shinnytech.com/tqsdk/latest/usage/trade.html

## 阶段8：官方 TqSim 交易执行候选
- 上一阶段只读交易 CI 46348601623 通过。
- sim_execution.py 使用 SDK insert_order/cancel_order，显式指定 TqSim；禁止云模拟及实盘账户执行。
- Pydantic 严格校验；SQLite 唯一键只记录请求意图，不计算资金、不撮合、不重复发送不确定请求。
- 请求进入 SDK 队列不是成交或撤单成功；真实状态以 SDK wait_update 后的官方对象为准。
- replay_trade.py 提供独立 TqBacktest 历史回放入口，要求明确隔离确认、历史日期和新账本。
- 新增离线测试：真实 TqSim 类型检查、模拟 SDK 调用参数、重复/冲突 ID、异常不重放、非活动委托拒撤。
- 未运行真实历史行情回放，未访问账户、未发送实际或云模拟订单。新服务仍无 HTTP 写路由。
- 生产网关防重复下单、平今平昨容量与撤单证据保持原样；尚未迁移完整客户端交易协议。
- 官方 https://doc.shinnytech.com/tqsdk/latest/usage/trade.html
  https://doc.shinnytech.com/tqsdk/latest/usage/backtest.html

## 阶段9：成熟数值指标库候选
- 上一阶段模拟执行 CI 46348953094 通过。
- 选用 TA-Lib Python 0.6.8（包含 C 库的 wheel）及 Pandas ewm（TqSdk 已使用 Pandas）。
- MA、WMA 直接调用 TA-Lib；EMA/SMA 使用 Pandas 一阶递推接口。缺值按连续有效段隔离，保持当前 Swift 初始化和缺值重置规则。
- 现有 LINE1=EMA(EMA(C,20),50)、LINE2=EMA(C,50) 作为独立对拍项目；不改变周期或初始化。
- ATR 的首根 H-L 及首 N 根种子与 TA-Lib 默认 ATR 不同，使用 TA-Lib TRANGE + Pandas ewm 做必要语义适配。
- 标准 MACD 仅作为第三方标准语义接口，不宣称与现有 TradingChart 或国内终端完全一致。
- 对拍测试是根据冻结 Swift 数值逻辑编写的独立标量参考，并非运行 Swift 原实现或通达信/文华/期货通终端逐根对拍。
- KDJ/SAR、复杂公式解析、HMA/DEMA/TEMA、平台语义、缠论与回测尚未迁移。
- MyTT 与 Pandas ewm 在 EMA 上一致；不为重复功能加入整个库。其余国内函数需逐项验收与许可核查。
- 未接入手机渲染路径，不新增远程指标 API，不引入手机实时请求延迟；需另行验证 iOS 本地成熟数值库集成方案。
- App、Vendor、project.yml 与生产服务均不变。
- 参考 https://github.com/TA-Lib/ta-lib-python/releases/tag/v0.6.8
  https://github.com/mpquant/MyTT/blob/main/MyTT.py

## 阶段10：扩展指标与官方回测候选
- 基础指标 CI 46349245879 已通过。
- HMA、DEMA、TEMA 采用既有 TA-Lib/Pandas 原语组合，保留期汇初始化；Wilder 使用满窗均值种子及 Pandas ewm。
- HHV/LLV/SUM 使用 TA-Lib，STD/VAR 的总体与样本口径需保持区别，本阶段提供 rolling_std。缺值窗口不填补。
- 新增独立 backtest.py：TqBacktest + TqSim + TargetPosTask，输入已确认K线时间及目标净持仓；只在下一根形成后执行，不跳过错过的信号、不重复处理时间、不使用真实账户。
- SDK 原生 tqsdk_stat 作为回测统计来源；最终空仓目标必须明确输入且实际达成，未完成则拒绝报告。
- 现有 OHLC 回测含用户指定费率、滑点、风险预算、保本、同根止损优先、结构退出等特殊规则。官方回放成交机制不同；当前候选仅为已确认信号的历史回放，未替代 Swift FuturesBacktest.run，不能宣传结果等价。
- 尚无真实 SDK 回放验收，公式到信号适配、风险与费用模型、端末强平、回撤统计口径、完整策略一致性均待验证。
- App/、Vendor/、project.yml、生产服务不动。
- 官方 https://doc.shinnytech.com/tqsdk/latest/usage/backtest.html
  https://doc.shinnytech.com/tqsdk/latest/reference/tqsdk.lib.html

## 阶段11：冻结客户端的自选预热、连续合约和期权图表
- 起点 6bc09fd，Actions 46349572241 成功，本地基线 55 项通过。
- GET /v1/cache/warm 接受客户端每批 1–16 个交割月合约，整批验证后向共享会话登记五个既有周期，预留两个交互名额，重复提示不占新名额。
- 品种图表使用官方 KQ.m@ 连续序列；期权图表先检查官方期权链再登记。HTTP 和 SSE 使用同一个规范键；响应保留手机请求的合约名。
- 覆盖预热幂等、未知合约拒绝、期权精确匹配、郑商所别名及容量预留。仍需隔离账号验证真实 SDK 和真机首帧。

## 阶段12：iOS 实时图表增量协议
- 阶段11 提交 6fe0ab9，本地 56 项通过。
- SSE 连接首帧发送完整窗口；单根更新或严格连续的单根滚动发送客户端现有的 bar 字段。较早修订、合并通知跨多根等情形发送全窗，重连重新发送首帧。客户端原有合并与 TradingChart 绘制流程保持一致。

## 阶段13：官方目录驱动报价订阅
- 阶段12 b1e5295，本地 57 项通过。完整目录确认后，同一 SDK 线程按目录差集维护各品种主力监听。目录刷新失败保留上次完整目录。
- 直接打开某交割月报价不再依赖先打开它的 K 线。合约验证后登记独立有界报价需求，重复请求去重，断开重建时恢复。未就绪返回 503，不能用主力替代。报价槽和 K 线槽分别计数。
- 仍需实测全品种订阅启动、换月与长时间 SDK 资源占用。

## 阶段构建与隔离验收
- 阶段13 c615bbd，本地 58 项通过，客户端基线 152 个文件哈希一致。
- 重建分支沿用 iOS Device IPA 工作流、原有策略与图表 Swift 测试和打包方式。仅服务端更新不重复触发 IPA。该包沿用冻结客户端默认地址，不能作为已接入隔离行情服务的证明。隔离验收需要在签名前将包内 Info.plist 的 QIHUI_API_BASE_URL 设为实际隔离 HTTPS 地址，并确认真机信任证书、服务端与客户端行情访问配置匹配。交易服务地址单独管理，此阶段只验收行情。
- 隔离环境使用本机 18765、单 Uvicorn worker、独立 SDK 会话、历史源库只读副本与新 WAL 库。停止隔离进程并恢复原客户端包即可结束试验；不迁移或回写旧库，不切换生产反向代理。

## 阶段14：100 次图表切换的进程内网关集成验收
- test_market_switches.py 通过真实 TCP、Uvicorn、FastAPI、采集线程、异步监听任务及独立 WAL 写入运行。上游为可重复的 SDK 测试替身。四合约、五周期、每序列 1200 根，HTTP 每次读取并校验 200 根。20 个序列全部就绪后再交叉切换 100 次。每个序列只登记一次，采集会话创建一次。
- 本地 Python 3.12 全套 59 项通过。100 次暖请求（含 HTTP、JSON 解码和结果校验）P50 47.90 ms、P95 52.56 ms、最大 91.32 ms。测试机器、上游和网络均不同于腾讯云和手机，尚不能签收线上 100 ms 或真机 1 秒。
- 前三次阶段 CI 分别为 46350120804、46350230962、46350338683，均成功。IPA 工作流提交 b8f02ec。
- 运行：在 server/rebuild 执行 python -m pytest -qs test_market_switches.py。阶段交接继续以本分支实际 HEAD 为准。

## 阶段15：期权链和空归档环境
- 阶段14 10ec40a。期权链改为官方可等待的 get_quote_list 批量订阅，数量不匹配拒绝发布。
- 未拷入旧历史库的隔离环境可以直接分页读取独立 WAL，读取不会创建原库。已有源库损坏或读取异常仍报错。

## 阶段16：会话级故障注入
- 阶段15 3d734c2，本地 60 项通过。100 次循环切换后，让 SDK 测试替身的 wait_update 抛出连接异常，要求先清空就绪集，再用第二个会话逐一恢复全部 20 个动态序列。逐个合约检查恢复前后的尾条，恢复前后每个键各建立一次。该测试通过，未模拟真实交易所停盘、网络分区或 SDK 内部静默重连。

## 阶段17：指定合约首次请求
- 冷报价请求在已验证合约的事件上等待最多两秒，首包到达即可响应；共用订阅，其他合约的更新不会唤醒该请求。重连清除等待者，读取前复核目录身份。
- 会话恢复阶段 87f56b0 的 CI 46350805371 通过。冻结客户端 IPA 的 CI 46350371540 通过；Actions 产物 15346410748，ZIP SHA256 为 8633e888a21283ff01833708f4b0e12bc585fa0ea7fe167b63ea6b1cbd078402，已下载校验。

## 独立部署、环境变量、验收及回滚（阶段18）
- 固定仅隔离行情服务。Linux/systemd、Python 3.11+、venv、flock；部署脚本在干净重建分支上以 root 运行。脚本创建自己的 /opt/qihui-rebuild 和 qihui-rebuild-market.service，不调用生产服务，不发布外网入口。
- 在独立主机执行：
  1. bash server/rebuild/ops/deploy.sh；从当前提交的 Git 树安装不可变 release 和专属 venv，只暂存，不启动。
  2. 创建 /etc/qihui-rebuild（root:root 0700），按 ops/market.env.example 写 market.env，权限 0600。QIHUI_REBUILD_KEYS 为预热交割月与秒周期的 JSON 数组，QIHUI_MARKET_ACCESS_KEY 至少 32 位 ASCII 且匹配客户端，QIHUI_REBUILD_ARCHIVE 指向有只读权限的离线副本（可不存在），QIHUI_REBUILD_PILOT_ARCHIVE 指向 /var/lib/qihui-rebuild 内的新库。tq-auth.json 仅包含 username、password，0600。systemd LoadCredential 在启动时注入 TQ_AUTH_FILE，无需将密码放入命令行。
  3. 确认测试账号可用后 systemctl restart qihui-rebuild-market.service，然后 systemctl is-active qihui-rebuild-market.service。独立服务只绑定 127.0.0.1:18765。手机联调时另设隔离 HTTPS，不调整现网转发。严禁把此服务的接口用于实盘校验。
  4. 在该主机受保护的 shell 中导出匹配的 QIHUI_MARKET_ACCESS_KEY，然后 python3 server/rebuild/ops/accept_market.py --symbols DCE.m2701 SHFE.rb2701（替换为当时真实挂牌合约）。脚本发出 100 次切换、核验响应身份/时间顺序和 SDK 会话数，打印 P50/P95/max；任意超 100 ms 或会话重建时非零退出。测试的是服务器接口，首屏与跳 K 需要另在手机录像核对。
  5. 回滚用 bash server/rebuild/ops/rollback.sh；有上一版时恢复上个独立 release 与 unit 并启动；首次安装时仅停止。保留独立历史库。生产的反向代理、服务及历史库均不参与本流程。将来若修改试验库的不兼容 schema，需额外做离线备份迁移，当前部署无此迁移。
- 离线校验脚本语法、验收 CLI。未执行目标机器部署。市场阶段17 f6befe7 本地 61 项通过。

## 阶段19：冻结客户端的模拟交易协议
- 阶段18 d0e03c9。新增 FastAPI/Pydantic 模拟交易适配，供现有 iOS 的 X-Qihui-Access、Bearer token、login/snapshot/order/cancel/logout 使用。行情服务与交易服务分开，单 worker。
- 实际交易适配固定为 TqKq 云模拟。复用现有已验证的期汇账户映射、SDK 单线程会话、SQLite 意图账本、撤单状态证据及平今平昨容量字段。未导入新的撮合、资金账本或 VeighNa OMS。已有 TqSim 与只读候选入口仍可分别离线测试。模拟下单和撤单收到本地受理时明确返回 broker_acknowledged=false；未知状态不自动重放。
- 默认关闭；另用 bash server/rebuild/ops/deploy.sh sim，配置 /etc/qihui-rebuild/sim.env（参考 sim.env.example，0600），启用仅针对隔离模拟账户，systemctl restart qihui-rebuild-sim.service。独立端口 18766、目录 /opt/qihui-rebuild-sim 和 /var/lib/qihui-rebuild-sim。回滚用 bash server/rebuild/ops/rollback.sh sim。行情部署不启动交易。SDK 线程失效后旧 bearer 失效，客户端重新登录、按官方快照和已有意图账本对账；未引入自动重发。
- 现有 SDK 业务适配将缺失或不足的平仓容量标为警示并交给模拟柜台裁定；未更改其既有口径。新增 HTTP 验证包含失败认证、模式、非法手数、登录/快照/下单/撤单/退出。全部使用测试替身，不调用任何账户。云模拟实际订单回报、部分成交与断线需后续隔离验收。

## 阶段20：历史分页自动补载
- 模拟协议阶段 6eed96f，本地重建 62 项及既有交易安全 43 项通过。
- /v1/history 先查询只读来源、独立 WAL 和共享实时窗口。仍不足且配置了独立历史权限时，由单线程持有自己的 TqApi，执行官方 get_kline_data_series。相同在途分页合并、最多 4 个不同在途请求、HTTP 等待上限 25 秒。已完成记录落入 WAL，后续访问不再请求 SDK。时间范围每次最多 366 天，不把不完整窗口误判为上市边界。
- 实时行情线程不执行同步历史下载。此功能选配：历史账号需支持 tq_dl 和独立会话。用 systemctl edit qihui-rebuild-market.service 在 [Service] 中添加 LoadCredential=history-auth.json:/etc/qihui-rebuild/history-auth.json，凭据文件同前，重启仅该隔离服务。非 systemd 环境设置 QIHUI_REBUILD_HISTORY_AUTH_FILE。未配置时保留只读历史及已有实时窗口，返回明确的不可用状态。
- /v1/history 的 HTTP 并发、官方接口参数、独立 SDK 线程、历史库写入/复用、关闭均有离线回归。未验证真实账号的数据完整度和下载时延。

## 阶段21：生产首帧一致性（服务端）
- 已获准切换旧行情服务；部署 b4503011，100次真实服务器暖缓存请求 p50 5.58ms、p95 7.03ms、max 8.30ms，1 SDK 会话；手机仍有首帧跳动。
- 实际白糖900秒归档与实时均200根，重叠199根且差异0，归档缺最后一根；修复只读副本 WAL 读取失败（DELETE 日志模式）。新写库继续 WAL。
- /v1/klines?local=1 优先已就绪 SDK 快照；ready_only=1 冷序列明确503，不新增订阅；source=live/archive 区分来源。SSE 不变。测试覆盖冷、暖及断开。尚不能解决旧手机磁盘缓存，下一阶段修正客户端数据装载，不改 UI。

## 阶段22：首帧权威快照客户端数据路径（无 UI 变更）
- 真机录像显示休市时旧K线价格被新快照覆盖；原时间戳无条件并集会保留权威窗口中不存在的旧时间戳，日志出现首帧数量增长。不能将全部跳动归因于同一机制。
- 新进入合约/周期时不先渲染未验证磁盘快照。相邻页只从 ready_only=1 且 source=live 的服务端响应预览；冷页沿用原加载状态，活跃页直接等待 SSE。此取舍消除旧缓存闪现，但冷首屏可能等网络。
- 首帧全窗按权威时间区间替换，只有存在重叠才保留早期前缀；拒绝旧窗口内残余时间戳及尾部之后旧数据。HTTP 与 SSE 并发合并仍以最新 SSE 为先；相同数组不发布。保留分页、TradingChart、布局、颜色、手势、指标等原代码。
- 仅允许 App/Models/KlineStartupMerge.swift、App/Models/MarketDataService.swift、App/Views/InstrumentDetailView.swift 的明确数据路径改动；更新这三项客户端基线哈希，其他冻结路径保持基准。增加 Swift 权威窗口回归，需构建及真机验收。必须先部署阶段21服务端，再验收新IPA。

## 阶段23：替换自研 SSE 协议解析
- 生产环境阶段21已通过实际24组预热验证，SDK会话1。阶段22 IPA构建成功，仍待手机安装验收。
- 选用 LaunchDarkly swift-eventsource 3.4.0 原版 UTF8LineParser / EventParser / Types，直接纳入客户端编译，保留许可证。只替换协议解析，自研逐行提取器不再运行；按标准空行分隔完整事件，支持跨字节 UTF-8、CRLF、多行 data 和心跳。
- 不引入上游网络连接管理：保留 Apple URLSession、禁止重定向、原有退避重连及按序 JSON 解码，以免泄漏网关密钥或改变重连交互。新适配层不重新实现 SSE 语法。无 UI、动画、分页或操作变化。
- 更新独立 Swift SSE 测试和冻结文件清单，待 CI 与真机验收。此阶段不需要重启服务器。

## 阶段24：客户端缓存 GRDB 替换
- 固定 GRDB.swift 7.12.0，实际接入 MarketDataService 的缓存读写，删除旧逐合约 JSON 文件读写路径，不导入旧缓存。新库仅为可重建行情缓存，不作为权威首帧，不涉及交易账本或自选设置。
- GRDB DatabaseQueue / DatabaseMigrator / SQLite 事务负责连接、串行化、迁移和原子更新。以合约原始字符串与周期为主键，每个快照保留现有 MarketBar Codable 结构；拒绝逆序、重复或倒退尾部写入，最多256组最近写入快照。写入仍在原后台队列；缓存故障不阻断行情。
- 新增使用实际 GRDB 的独立 Swift 持久化测试，覆盖同时间修订、键隔离、拒绝倒退、重开数据库和容量限制；两个 iOS 工作流运行该测试后打包。project.yml 仅允许精确依赖增量，冻结 UI、分页、动画及操作不变。
- 上一轮 LaunchDarkly 解析器专项 Swift 测试和服务端 CI 已成功。当前 GRDB 集成仍需构建与真机验收，不需服务端更新。

## 阶段25：iOS 本地 TA-Lib 数值核心
- 官方 TA-Lib C v0.6.4 固定提交 43f9d5042ecc4bd367941846494ad907bf20ea50；不修改上游 C 算法。本地 SwiftPM 子集，保留许可证。
- FormulaEngine 实际调用 TA_SMA/WMA/EMA/MAX/MIN/SUM，HMA/DEMA/TEMA 复用原语；固定周期布尔计数用 SUM。保留用户双均线定义，首值 EMA 使用常量前缀交给库计算；固定窗口周期边界采用20,000，与图表最大计算根数一致；超限返回无值。无第二套通用数值算法。
- 尚未替换中国 SMA 任意 M/N、文华渐进 EMA、Wilder、动态窗口、稳定方差、HHVBARS/LLVBARS 距离及 KDJ/ATR/SAR。不宣称全部指标已替换。新增真实 C 库链接测试及双均线逐根对拍；iOS 构建待验证。
- UI、动画、TradingChart、分页不变。GRDB 上轮 IPA及CI均已成功；此阶段不重启服务器。

## 阶段26：删除自研 ATR / SAR / KDJ 数值内核
- 用户明确优先成熟算法，旧数值实现冲突时不保留。新增同一官方 TA-Lib 0.6.4 的 ATR/TRANGE/SAR/MINUS_DM 原版 C 源码；FuturesIndicatorMath.atr/sar 直接调用 TA_ATR/TA_SAR，移除旧循环。ATR 暖机改用官方前 N 根无输出，SAR 初始方向、反转、加速因子遵循官方算法；数值可能与旧版不同，不更改绘制及参数界面。
- KDJ 的最高最低和 K/D 平滑使用同一 TA-Lib MAX/MIN/EMA，删除旧单调队列及递推实现，保留国内 KDJ 指标组成及 J=3K-2D（无标准 TA-Lib KDJ）。更新实际链接测试，保持末根更新不影响前面输出的检查。
- 上阶段 C 核心/公式/策略专项测试已通过，GRDB IPA已通过。阶段26待完整构建和真机验收。无需服务器变更。公式解释及其他平台特有算法尚非全面替换。

## 阶段27：继续删除通用自研数值计算
- 官方 TA-Lib 0.6.4 增加原版 VAR/MAXINDEX/MININDEX。FormulaEngine 固定周期 HHVBARS/LLVBARS 采用官方索引，重复最高最低值的并列选择以库的规则为准。
- 原滚动方差双栈、固定极值位置队列、中国 SMA 固定系数循环、Wilder 循环移除。STD/VAR 使用官方 VAR；独立窗口居中避免大数小波动精度损失，按原用户公式定义转换总体/样本口径。居中增加计算量，需真机确认，增加20,000根/500周期计时测试但不设未经验证的性能阈值。
- Wilder 和任意固定 M/N 使用官方内部 EMA 核心 TA_INT_EMA，通过固定版本 C 适配桥传入系数，均值种子由官方 SMA 提供。上游源码不修改；桥仅做数据输入/输出适配。文华渐进 EMA、动态 DMA、动态周期极值、公式解析/交易/回测/缠论仍未全面替换。界面、动画、分页、操作不变；无服务器变更。
- 阶段26 TA-Lib、公式、ATR/SAR/KDJ 专项 Swift 测试已成功；本阶段仍需CI和真机验收。

## 阶段28：正式模拟交易 HTTP 网关替换
- 新 production_trade.py 采用 FastAPI/Pydantic/Uvicorn，限定 TqKq 模拟模式，兼容原 iOS 五个交易路由和认证。原 BaseHTTPRequestHandler 不进入新运行路径；仍复用现有 SDK 会话、账户投影、持久化订单意图、撤单证据及维护排空逻辑，不声称替换这些业务适配。
- 保留生产数据库身份及自动登录/退出暂停/恢复机制；工厂要求原意图数据库存在，防止误建空账本。新健康接口需原交易访问密钥；不暴露密码或令牌。订单本地受理不代表柜台确认，禁止实盘写入。
- 新增真实 FastAPI HTTP 合约测试，全部模拟工作线程，不访问任何账户。生产切换前必须核对当前服务实际工作目录、账本、环境变量名称、停止超时及当前版本；禁止同时启动两个交易会话。CI 和服务器部署尚待验收。行情服务、实盘只读服务、客户端界面不动。

## 阶段29：成熟 OHLC 回测执行候选
- 正式模拟交易 FastAPI 切换已成功，原账本保留；实际重新登录仍待用户验证。
- 当前回测页面输入自定义样本根数、乘数、止损、费用、滑点等，不直接匹配 TqBacktest 官方历史时段和账户模型。本阶段使用 Backtrader 1.9.78.123 独立 OHLC 执行，官方 TqBacktest 保留为独立历史回放候选。Backtrader GPLv3+ 仅运行于独立服务端，不打包进 IPA；部署前核对授权义务。
- 新候选由 Backtrader Broker 处理撮合、委托、OCO、手续费、资金权益和已实现盈亏，用户策略规则仅作为订单适配。入场次根开盘、保护单从下一根有效、末根开盘退出、研究模式仍受现金约束，与旧逐K线计算口径不完全相同；不保证旧结果一致。新增无账户联网的原生引擎测试。当前未接入客户端或部署，不能称为正式替换完成。

## 阶段30：直接接管回测运行路径
- 上轮 Backtrader 原生 Broker 离线测试通过。删除手机端 FuturesBacktest.run 撮合循环及 Position 账本；保留公式信号转换与展示 DTO。原回测按钮和界面结构不变，使用现有市场 HTTPS 密钥发送闭合历史和信号至 POST /v1/backtest/run，无旧引擎回退。明确结果使用 Backtrader 标准撮合；更新原说明文字避免误导。
- FastAPI 端限制8MiB请求、单任务、120秒；独立子进程运行、断开或超时终止，不继承天勤认证环境。使用原市场进程仅路由，不新增SDK会话。实际 HTTP 子进程验收与客户端编解码测试；原 Swift 交易回测数值测试转为 Backtrader 原生 broker 测试。
- 注意：原始回测数据来自客户端闭合K线；不是认证交易所逐笔回放。保护单下一根起生效、末根开盘平仓、原页面不计手续费并使用研究保证金模式但仍受现金限制。回测候选与真实行情/模拟交易隔离。部署前需安装固定 Backtrader 依赖、验证市场服务；CI/真机仍待验收。

## 阶段31：单一公式语言，暂停缠论与猎杀
- 用户明确取消四平台语法兼容，后续由助手将外部公式人工翻译；不再继续自研多平台语法兼容或 Bison 候选。缠论、猎杀及其显示不动，CZSC 试验未进入分支。
- 选定 Lua 5.4.9（官方 SHA256 固定）作为唯一未来脚本语法，TA-Lib 为通用指标数值核心。新增独立 C ABI 候选及真实 Lua/TA-Lib 编译测试；不加载 Lua 标准库，文本脚本限定，限制 Lua 内存32MiB、约300万指令、128次数值调用、48条输出、20,000根K线。示例 plot('LINE1',EMA(EMA(C,20),50),'yellow',3)。EMA 使用 TA-Lib 标准暖机口径。缺值以 false 表示。现阶段六个数值原语，尚非完整指标 API。
- 本提交仅新增原生候选、测试与文档，未改变现有编辑器、公式执行路径、设置、缠论/猎杀或服务器。旧解析器在 Lua 实际接入并通过 IPA 验证后删除，不计划长期双引擎。禁止把本次候选宣称为已上线。

## 阶段32：Lua 接管手写公式及自定义回测
- 阶段31 原生 Lua/TA-Lib 专项测试已通过。新增 SwiftPM 与 Swift 调用桥，手写指标、原始编辑器校验及自定义回测统一使用 Lua；默认 EMA20/50 交叉策略改用 Lua，旧平台选择改成单一 Lua 标识，帮助和颜色插入按 Lua 语法。手写入口失败不回退旧解释器。用户原有非 Lua 手写公式须重新翻译，暂不自动迁移。
- 保持原编辑器布局/预览/按钮，取消平台与旧参数表选项。保留组合指标及附加均线的内部旧计算适配，下一阶段迁移后才能删除整个旧解析器；不声称所有旧代码已移除。Lua 目前支持六个 TA-Lib 原语及 CROSS，输出折线；预热估算暂为500根，不保证长周期充分。未提供旧绘图函数的全部能力。
- CI 验证固定 Lua 源码归档校验、C 沙箱、Swift 桥和 IPA。缠论/猎杀不改。无需服务端部署；本次待构建及真机验收。

## 阶段33：单一 Lua 引擎与部署交接（待最终验收）
- 用户明确要求不保留旧算法兼容入口；Lua 使用 TA-Lib 标准 EMA/DEMA/TEMA 暖机，组合指标、附加均线、回测信号均走 Lua；删除 Swift 解析与求值代码。旧手写公式需要人工翻译，不自动兼容。缠论、猎杀及界面结构冻结。
- 独立部署脚本补装固定 Backtrader 依赖、pip check、合成 worker 验收；已有 ready release 同样复核依赖。通用部署拒绝活跃或有 override 的 unit，通用回滚拒绝 override，防止覆盖已提升的市场服务。仅供隔离主机；已有生产环境不得执行此通用部署/回滚。
- 独立验收新增 `python3 server/rebuild/ops/accept_backtest.py --port 18765`，检查匿名拒绝、认证合成回测结果 10056、无效请求拒绝；不使用账户或真实行情。验收密钥仅从环境获取，不打印。
- 生产部署、真实行情、真机和整体性能仍待独立确认，不能仅凭离线通过认定上线。
