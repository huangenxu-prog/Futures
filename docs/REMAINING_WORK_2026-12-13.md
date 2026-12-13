# 2026-12-13 剩余事项与交付收口（第107节）

基准：9b339e0fe525198a1d8410633da0e382dfbefcc1，rebuild/ipad-adaptive。用户要求继续并明确剩余问题。本轮复查实际源码、架构债务、总研发日志和CI；不为减少行数而改运行代码。以下为待办分类，不是完成率，不代表所有债务都属于缺陷。

|优先级（交付）|事项|已确认事实与后续结案条件|
|---|---|---|
|P0|A01–A06原生交互|四布局49077931711：iPad通过，iPhone失败；iPhone纯原生导航对照hiddenRoot false/true均无法物理边缘返回，应用推入页失败。旧详情日志另有入口、捏合、排行/日历返回等失败。用户要求暂缓，不恢复手势仲裁、不放宽验收。最终同一候选源码必须通过原生回归；实际真机验证另做。|
|P1|历史按需深度|serial_history.py CHART_DEPTH=5000是历史回溯兼容目标，非SDK最小值；VelaChartHost.swift older固定depth:10000是宿主请求目标，SDK MAX_DEPTH=10000是原生单序列上限；第93/98节已降低已知实时边界的首次需求，仍保留未知边界/完整回溯合同。需验证真实多页回溯、滑动、请求次数、峰值行数及旧客户端兼容后调整，不以较浅窗口冒充历史耗尽。|
|P1|订阅生命周期|InstrumentDetailView.swift keepNeighbors最多当前及相邻±1 host，非小Q原值；DirectChartFeed.swift已用Combine CurrentValueSubject和AnyCancellable、身份与首帧/增量衔接必要。需要真实测量活跃页、相邻host、WKWebView、SDK序列、合约切换和重连；不凭理论删预热、相邻页或有效传输衔接。|
|P1|剩余交易依赖|margin_preview.py期货TqScenario已接管且离线通过；期权卖方SELL原参考仍依赖私有OTG，未证实等价公开接口；bank_transfer_capability读取私有对象只用于能力诊断，未启用转账。close_capacity被snapshot实际用于SHFE/INE平今平昨展示，不是已取消的下单限制；现有账户/委托确认衔接与原始状态字段保留。真实银河权限、同步试算延迟和回报需独立验收。|
|P2|辅助缓存|ranking.py 128/300/3600、option_greeks.py 32/45具体容量/TTL无已证实参考；成功结果复用和有界缓存有项目设计及回归依据，移除会引入重复SDK登录或无界增长。核对原生查询缓存能力、行情日界和缓存命中/资源证据，不随意换数字。|
|P2|SSE与图表衔接|SSELineBuffer.swift已使用LaunchDarkly swift-eventsource 3.4.0的UTF8LineParser/EventParser，SSEFrameDecoder用JSONDecoder；MarketDataService.swift URLSession分别承载报价及K线串行delegate，保留认证、生命周期、必要传输隔离及诊断。剩余SSEConnectionRouter/TradeReconnectBackoff、Vela历史触发/绘图偏好是待语义审查项，不能将已有成熟组件使用误算为自研。|
|P2|全仓授权审计|继续核对运行路径、历史staging/部署脚本依赖、已登记债务及用户逐项决定。两个Vela外观补丁锁定、OHLC十字线为已授权显示，不删；回测、委托账本、已取消参数和手势仲裁禁止恢复。结案需明确每项保留依据/实际删除/用户待决定/设备验收，不以CI通过代替授权审计。|

最新已核实：第106节网关49080786953 job150975112353 2026-12-13T07:16:22.8245194Z 181 passed, 1 warning in 63.47s (0:01:03)；架构49080787005通过。第104节独立交易28项通过，第96节Vela双浏览器通过。四布局49077931711 iPad job150966136319通过，iPhone job150966136672失败；非最新源码全量客户端验收。没有真实银河权限、实际交易、生产部署、真机或性能量化证据。当前工作优先解决可证实的底层问题；不增加功能，不主动构建IPA或部署。

## 第108节更新：恢复原生交互整改

用户明确授权恢复A01–A06修复，不再暂缓。仍保留SwiftUI/UIKit/Vela原生职责，不恢复任何已删除手势，不放宽验收；先用同一模拟器同一真实边缘拖动对照独立纯UIKit导航栈，再定位实际App问题。最新离线候选尚未通过原生验收，不构建IPA或部署。
