# Vela 0.11.3 正式升级（2026-12-15）

用户授权：“你就大胆点，搞到正式分支上去。” 正式分支 `rebuild/native-chart-dual`，回滚基准 `c49307031f7004cccae10e0a0c6a825861df1360`，上游 `8368a670215bd1f1f6d3f86c24803d9c5af63456`。候选CI [49457912973](https://github.com/huangenxu-prog/Futures/actions/runs/49457912973) 实际七补丁组合成功、完整测试3899通过、46失败（45项DOM探测、1项UI资源构建顺序）。此前86/86锚点匹配仅为预核对。

| 既有补丁 | 本次迁移 |
|---|---|
| directional-candles | 仅版本锁定；上游影线修复保留 |
| adaptive-axis | 版本锁定；ctx.canvas?.closest?.()兼容非DOM/模拟上下文；真实DOM行为不变 |
| touch-series-anchor | 仅版本/提交锁定；上游InputController未修复对应锚点 |
| crosshair-readout | 仅提交锁定，彩点和读数保留 |
| native-average-style | 仅提交锁定，均线美化保留 |
| native-indicator-review | 仅提交锁定，BOLL/RSI/SAR/Pivot保留 |
| detail-touch-zones | 仅版本/提交锁定，主副图触摸与分隔线保留 |

准备脚本先执行官方构建（包含官方UI资源），再运行全部上游及原期汇测试；不得忽略失败。架构门禁改用全部七个精确Git blob锁定，拒绝其他任何补丁变动、保留所有既有检查。既有App、行情、交易、服务器、PineTS addon 0.3.5/PineTS 0.14.0保持。实际App模拟器与官方内存、主题、绘制回归待验；真机十字星、报价与K线实时性不宣称已解决。新版官方功能不自动开放；本轮不构建IPA、不部署。
