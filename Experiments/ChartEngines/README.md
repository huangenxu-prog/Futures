# 期汇独立图表试验
生产分支基准 df8584b；不修改 App、Vendor、正式 project.yml 或服务器。两个独立 bundle ID，可并存。使用 pinned TradingView Lightweight Charts 5.3.0 / KLineChart 10.1.1 核心 JS + 同一 WKWebView 宿主（本轮没有使用 TradingView 官方 Swift wrapper，以控制变量）。构建时从 npm 取得本地资源，运行不联网。TradingView logo 与 attribution 保留。
相同合成 1200 根 5m K 线（不是交易所数据），比较连续和休市跨段像素间距、20次换合约、100次尾根更新及跨日追加；结果由 WKWebView 回传写入 Documents/chart-pilot.json。双 requestAnimationFrame 只是近似调度时延，不是 GPU 或触摸延迟。用户可手动缩放/滑动/十字光标。尚未接入正式行情、Lua指标、绘图、分页或完整界面；不得视为正式替换。后续需与原生 TradingChart 同设备对照、验证历史追加与绘图/指标/手势/内存，才决定正式迁移。
