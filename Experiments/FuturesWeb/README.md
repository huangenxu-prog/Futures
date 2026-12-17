# 期汇 Web 独立候选

仅详情页。搜索真实合约；固定 5/15/30/60 分钟、日线；默认 15 分钟。文华默认配色；主图 K线+BRT，副图 MACD，无成交量（包括报价栏）、均线、自选、交易、期权、画线、参数设置、历史回补。固定 SDK 1500 根，默认可视 200 根。现有 App、服务端、构建资源和交易均不改。

## 构建与部署（尚未执行）
1. 仓库根目录执行已有 `bash scripts/prepare-vela.sh`，生成锁定 Vela/PineTS 资源及许可。不得另造图表引擎。
2. 指定实际手机上使用的完整 BRT 文件：`BRT_SOURCE=/absolute/path/BRT.pine bash Experiments/FuturesWeb/build.sh`。默认输出 /tmp/qihui-web-dist。仓库 uptrick-brt.pine 仅是测试旧版，不能冒充现行三行面板。
3. nginx.example.conf 只是已有 HTTPS 站点的接入示意；由用户批准后核对实际配置、权限、SDK 行情 key 和访问路径。只代理四个只读接口。不可把行情密钥写入网页。无需新数据库、交易端口或新 SDK 会话。
4. 实测 Chromium、WebKit：合约搜索、五周期、1500/短历史首帧、当前/新根、断线重连、切换隔离、BRT 与原 App 数值及图形一致、MACD 火焰样式（现为现有原生 MACD 文华默认输入，火焰外观尚未验真）、缩放/十字线、无交易/画线/其他指标入口、访问鉴权和双端带宽。未完成前不称可交付。
