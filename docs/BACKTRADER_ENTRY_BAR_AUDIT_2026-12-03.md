# A09 Backtrader 独立专项：入场当根K线保护订单

只读研究基准 `8eb215aba65620df9c9d66faec8061f3af79b13a`，与性能补丁隔离。不更改服务器、策略、业务规则、回测结果或 Backtrader 版本。依赖锁定 backtrader==1.9.78.123。当前环境未安装该版本且无法取得 wheel；没有运行新的 broker 回测，不虚构测试结果。

## 已确认源码

server/rebuild/ohlc_backtest.py:128–150 使用前一根信号、下一根开盘价估算风险并提交市价入场。182–217 在 notify_order 的 entry Completed 后创建 Stop/Limit OCO 保护单，注释明确下一根才生效。现有 test_ohlc_backtest.py 的 test_native_stop_executes_after_entry_bar 验证下一根触发，并非入场同根覆盖。普通 OHLC 无法确定盘中先触及哪个价位。当前结果 note 明确 protection next bar；与立即生效的用户风险口径可能不同，而非已证明 Backtrader bug。实际生产版本未核实。

## 官方能力核对

- https://www.backtrader.com/docu/order-creation-execution/order-creation-execution/ ：市价、止损、限价订单由原生 broker 匹配，按后续 bar 处理。
- https://www.backtrader.com/docu/order-creation-execution/bracket/bracket/ ：buy_bracket/sell_bracket 原生 parent/children，父单成交后激活子单并自动 OCO。
- https://github.com/mementum/backtrader/blob/master/backtrader/brokers/bbroker.py ：公开源码 _bracketize 把子单加入 _toactivate 队列，后续 broker next 周期激活；单纯换 bracket 不能假设同根保护已经解决。公开 master 源码不替代锁定 wheel 的实际运行验证。

## 待执行测试矩阵（独立纯合成数据，不接账户）

统一开盘100，显式 stopPrice 多头90/空头110，targetR=2，tick=1，multiplier=10，lots=1，feePerSide=0，slippageTicks=0，stopRisk=100，ignoreMargin=true。前一根产生信号，入场 bar open=100，后续无触及保护价。对照现有策略与原生 bracket。固定止损风险不保证跳空实际亏损上限。

| 场景 | 入场根 high/low 示例 | 验证目标 |
|---|---|---|
|多头当根止损|105/85|证明是否遗漏当根止损|
|空头当根止损|115/95|镜像验证|
|多头当根止盈|125/95|是否漏掉当根止盈|
|多头同根双触及|125/85|OHLC无法判断顺序，不虚构成交|
|下一根触及|下一根95/85|原有真实 broker 止损路径不回归|
|跳空及滑点|下一根开盘85|原生 broker 跳空、手续费、实际盈亏对账|
|反手、保本、期末|覆盖现有测试|保护单取消/仓位/费用/资金守恒|

推荐优先比较原生低周期/逐笔数据驱动的 broker（仅在真实细粒度数据可得、且不发生信号前视时）；数据不够时明确现行模型限制、报告歧义案例，不自研撮合/假定先触及顺序，也不擅自改变策略行为。需另行批准任何回测成交口径变更。当前保留原实现，未宣告修复。
