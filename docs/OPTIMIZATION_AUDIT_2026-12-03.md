# 期汇 2.1 成熟组件集成审计：2026-12-03

基准 `8eb215aba65620df9c9d66faec8061f3af79b13a`，唯一分支 rebuild/pinets-pilot。只在已获授权的 A02/A04/A06 最小修改；不新增自研架构，不升级依赖，不动交易/分页/UI/服务器/指标计算。未获真机或生产网关访问，不宣告全量验收。

## A01 图表传输（检测，无产品改动）

VelaChartHost.swift 44–51、255–277：完整 window.map(VelaBar.init) 与 JSONEncoder；bridge.js 375–385：遍历完整数组。保留完整 SDK 窗口、明确身份和修正机制。Linux 容器 Swift -O，合成逐分钟数据，完整 VelaPayload（无研究指标/绘图文档，整数价格、有效持仓量）；200个编码样本（20次预热）；Node 22 解析+OI映射+差异扫描1000样本（200次预热）。这不是 iPhone/WebKit/实盘采样，不包括 UI、JS bridge IPC、Pine 执行、实际渲染或服务器耗时。

| K线数 | JSON字节 | Swift map P95 ms | JSONEncoder P95 ms | Node parse P95 ms | Node map/diff P95 ms |
|---:|---:|---:|---:|---:|---:|
|200|21683|0.0010|0.9381|0.0841|0.0611|
|500|53783|0.0020|2.0801|0.2689|0.0932|
|800|85883|0.0030|3.2885|0.3456|0.3885|
|1500|160925|0.0065|6.1479|0.5418|0.4515|

确认传输规模线性增加；不足以证明真机瓶颈。真机使用 Instruments Time Profiler 观察 JSONEncoder/跨进程调用，并结合现有 SSE_FIRST、行情日志定位；未获实测数据，不改增量协议或缓存。

## A02 OPI重复刷新（已修改）

锁定 Vela 7ba0aaff958d25386c2f6fb5ebdcd6c247c43f66 的 EngineOrchestrator.ts:1854–1950：applyBar 对末根/新增调用 notifySessionsBars/pokeNative/onBars；reviseClosedBar 不通知原生指标。bridge 的 equal 不含 closeInterest，因此不能移除全部显式 OPI 补刷。现补刷只跳过已使用当前持仓量映射完成 emit 的调用；原生回调及历史、持仓量独立修正 fallback 保留。使用既有映射引用，不另建数据缓存、计算引擎或调度器。测试 FakeChart 模拟上述上游同步调用；旧桥接配新增回归用例在累计发射4 vs 3失败；候选通过整套 bridge-test（V8 adapter，不是正式 Node/真机）。待正式 CI 与真机确认。单次普通末根/新K线已测发射2→1；不外推整机性能提升。若异常，单独还原 bridge/test 至基准。

## A03 WebKit/Worker（检测）

InstrumentDetailView.swift:201–217 保留当前和最多2个邻页控制器；VelaChartHost.swift:71–84 停止非活动行情订阅，231–236 cancelSecondary/removeScriptMessageHandler/stopLoading；bridge.js:297–309 切换时 chart.destroy、重新注册原生 worker；secondaryTasks/streams 有取消机制。静态证据不保证 WebContent 进程立即释放，不能宣告无泄漏。20次/100次切换和退出后的 WebContent 数量、footprint、Pine Worker 生命周期，用 Apple Instruments Allocations/Leaks/Activity Monitor 同场景采样；本环境无 iPhone/Xcode，未执行。无产品改动，不建资源池。

## A04 首页行情更新（已修改）

ContentView.swift applyContracts：只跳过 merged 与 contracts 完全相等的状态写入。合并规则、身份持久化、accepted 收到行情通知（含等值通知）保留，交易接收机制不受影响。预期少一次无效状态写入；SwiftUI 可能已有内部去重，实际渲染及耗电收益待 Instruments，不承诺幅度。回滚该单行保护。

## A05 交易轮询（核查，无产品改动）

CloudTradingAccountView.swift:194–204、380–414、656–715、1416–1515：普通账户快照每次完成后等待1秒，选中精确报价及开仓预估2秒，持仓8秒；快照防重入、操作后限时快速刷新、持仓查询排除选中合约及近期缓存。SSE 价格与 HTTP 精确报价元数据（涨跌停、限仓、最小最大下单量等）并不等价；资金预估来自独立接口。不能证实删除请求仍保证真实状态/字段完整。保持全部交易代码、资金及保证金。无真实账户访问、模拟环境端到端未执行。

## A06 性能诊断（已修改）

KlineDiagnostics.swift:127–197：显示链路只记录前120000个前台间隔，资源前2000次约5秒前台样本，事件前12000；报告现在明确未保留的间隔数、采样口径与 App 单进程 CPU/footprint 范围（独立 WebKit WebContent/networking 不计入）。帧间隔不等于实际渲染 FPS。采样频率/容量、手动入口和原先性能行为不变。长期资源采样结合 Instruments；不增加自研统计器或后台采样。

## A07 分页（定位，不改）

精确基准 run 46935670969/job 143656568171，第101行首次 verify(0) 调用失败：bottomGap=9.6666663pt，允许7.3333335pt。实际断言在 verify，footerFrame 取指标参数设置按钮可访问性框；容差=footerFrame.height/2+1，反推可访问框高12.6667pt。VelaChartHost toolbar 设置按钮视觉 frame 34×32；若图标可访问性框居中，则(32−12.6667)/2=9.6667pt，与实测完全吻合。强烈支持测试测到了图标而非外层工具栏，但未核实外层实际 frame 或真机，不能断定。保持原断言和分页源码；下一步对照 Xcode UI 层级与真实容器边界，必要时单独授权增加测试容器定位。

## A08 网络稳定性（验收，无产品改动）

基准 run 46935670923：Verify immediate SSE line parsing、Verify direct live chart delivery、Verify parallel cached-history and SSE merge、Verify bounded live window、Verify exchange-time trade quote integrity 全通过。MarketDataService.swift:346–429 按序解码、取消清理；InstrumentDetailView.swift:375–411 流身份检查与指数退避，ContentView 共享报价有重连。候选完整 CI 待核实。物理 Wi-Fi/蜂窝、锁屏、网关断线补齐、真实交易时段未执行；真机20次断网恢复，验证旧连接无残留、合约/周期不串、最新已收盘数据对账，不改架构。

## A09 独立专项

见 BACKTRADER_ENTRY_BAR_AUDIT_2026-12-03.md。不在性能补丁中修改 broker 或策略。

## 变更/验收边界

产品文件仅 ChartAssets/Vela/bridge.js、App/ContentView.swift、App/Models/KlineDiagnostics.swift；测试 Experiments/VelaDemo/bridge-test.cjs；其余仅文档及现有冻结基准哈希更新。未升级 Vela、PineTS、SDK、WebKit/SwiftUI、Backtrader，不改 UI、交易、服务器、预热、K线数据规则。实际候选 IPA、真机及生产验收尚待核实。回滚点为基准 SHA，保留 main/test。
