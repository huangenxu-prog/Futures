# Lightweight 5.4 私人设备预览验收

执行代码 7d5703ad0ce4142c32370056a850f45a69640db8。回滚到 0a561ad92d816804bb0de447e6238cdcccb45db3。仅 rebuild/lightweight-preview，生产、交易、公式与默认引擎保持原状。构建请求和签名版本以后续日志为准。

## 实际复用

- Vela 3f2e31d42d96a87a064eacecf33cca4c881669ad 的 DrawingSceneRenderer.render、priceRange 直接负责对象绘制与价格范围。保留 paintTable、closeRuns、InputController、Animator 和已有手动画线的 DrawingPainter/ShapePainter 链路。Vela 的 IndicatorDrawingSlices 依赖 SceneGraph、独立坐标和缓存画布，未整体引入。使用 Lightweight series primitive 分层，不能逐个交错所有指标 z 层。
- Canvas2dBackend.drawFill 为私有方法，依赖 PaneNode、IndicatorModel 和 CoordinateSystem。仅移植左端取色、相邻四边形和渐变复用。两端必须有有效锚点并且行号相邻。普通 line 可连接相邻有效值，linebr 和 steplinebr 遇缺失行断开。未宣称所有 fillgaps、跨空值配置与 TradingView 一致。
- Vela-pinets 1b37857e77c0d879dbd81e3f17d967ec214f16b1 的 toLines/toBoxes/toLabels/toPolylines/toLinefills、IdentityMap 为独立转换函数，不加载其运行时。vela-objects.js 是未压缩 esbuild 0.25.12 IIFE，入口导出上述函数，global-name VelaObjects，@luxalgo/vela/plugin 别名为上述 Vela 的 src/core/model/identity.ts。许可随应用 Vela/licenses/Vela-PineTS-AGPL.txt。计算仍由 SHA256 固定的 PineTS 0.14.0 完成。Lightweight 核心 SHA256 c46c8cf0ece6dbb2c827220ac3c4f530b839766b3f87ec604c6e4a4587f48cbd。
- 原 InputController 的间距倍率经适配器传入。最小间距时直接给官方时间轴首尾逻辑索引。无抽样、独立坐标或第二张图。5.4.0 npm 包缺 NOTICE 时使用对应官方 Git 标签原文。

## 离线兼容性

使用准备好的 Web Worker 目录执行 node scripts/lightweight-preview-matrix.cjs <目录>。393×800 Chromium，模拟 15 分钟 OHLCV。从 380 根开始，更新末根、前补 100 根，核验时间锚点，缩放到全范围并验证首尾和价格轴包含 40、160。通过表示 PineTS 返回模型、无 unsupported 报告、有正确窗格的系列、更新回补与范围断言通过。没有逐像素金标准，颜色列说明已有样本及检查边界。前 13 项使用代表性 Pine 表达式，最后四项用仓库原始 fixtures。设备私有自编指标未包含在仓库。

|项目|计算|渲染与位置|色彩及图形证据|更新、平移、缩放、回补|
|---|---|---|---|---|
|SMA|通过|主图|黄线，未比色|通过|
|EMA|通过|主图|黄线，另有独立回放|通过|
|WMA|通过|主图|黄线，未比色|通过|
|HMA|通过|主图|黄线，未比色|通过|
|DEMA|ta.dema 不存在|未运行|未验|未验|
|TEMA|ta.tema 不存在|未运行|未验|未验|
|RMA|通过|主图|黄线，未比色|通过|
|BOLL|通过|主图|三线，未比色|通过|
|RSI|通过|副图|单线，未比色|通过|
|ATR|通过|副图|单线，未比色|通过|
|ROC|通过|副图|另有独立回放|通过|
|SAR|通过|主图|圆点，未比色|通过|
|VOL|通过|主图附属轴|红绿柱，另验隔离轴|通过|
|MACD|通过|副图|四系列，另验字符及标签修正|通过|
|fills|通过|主图|区域和渐变，非像素比对|通过|
|trend-stop|通过|主图|圆点、买卖标签、柱色，未逐像素验|通过|
|BRT|通过|主图|观察到青红语义色、渐变与彩色文字，另验 30 个表格单元、断线段数|通过|
|ADX|现有 Swift 入口无映射|提示暂未适配|未验|未验|
|VPVR|同上|未适配|未验|未验|
|Pivot Points|同上|未适配|未验|未验|

矩阵整体因 DEMA/TEMA 返回 1，保留原始失败。未新增算法替代。KDJ、OPI 已被原入口排除。真实设备安装的个人脚本仍需独立测试。纯绘图副图没有可用系列、无对应交易时间的 bar_time、非零 offset 等走不支持提示。对象只支持对应模型字段，不承诺任意 Pine 版本、对象提示框、任意绘制顺序、全套文本格式或任意动态样式。跨语言冷回放验证数值与传输，双方共用投影，因此不能单独证明绘图语义。

## 手势和性能

- node scripts/lightweight-pinch-check.cjs <目录> 在 DPR 3 模拟 8 次双指，交替抬起，切约消息 0，单指纵滑对照 1，左缘切约消息 0。30 分钟 3000 根，缩小前两轮跨度约 442、3000，最终时间 1700000000 至 1705398200，价格范围 40 至 160。单指边缘是否返回由 UIKit 处理，此测试不证明返回成功。
- 30 分钟 3000 根四均线连续改变视口 30 轮，两次动画回调中位 33 ms。另在 15 分钟 3000 根、每组 40 次改变视口的 Chromium CDP 抽样中，0 / 1 / 4 / 7 指标的单次动画回调中位约 17 / 19 / 22 / 28 ms，七指标首次 P95 62 ms。主页面强制 GC 后堆占用 4.85 / 5.95 / 9.19 / 14.54 MB。两次移除后 7.94 / 8.03 MB，既有增量基线有保留，不能据此排除泄漏。未含 Worker、GPU、进程总占用。内存抽样用同目录脚本 lightweight-heap-check.cjs。
- Chromium 18a95a34 上 BRT 3000 根首次计算约 3657 ms，投影约 105 ms。早一轮 f288a7e2 首算约 4441 ms，20 次更新合并后末值精确，最长帧间隔约 117 ms。5 秒预算和密集视图卡顿仍有风险。以上为合成数据与共享执行环境，不能推算真机帧率。
- 用户验收需覆盖 iPhone 左缘先落指再双指、缩放后抬指顺序、单指左缘返回、纵向切约、横拖、十字线、画线编辑、副图高度、自动和手动价格轴、15/30 分钟实盘回补与高低点、BRT 断带和颜色，以及长期内存和热量。仓库既有架构审计 DEBT-01、NAV-01 未通过，未放宽检查，预览不作正式验收。
