# 当前单引擎版本：交接与验收清单

本文件优先于早期阶段记录。仅开发分支 rebuild/mature-stack；未批准部署生产，不连接实际交易账号。

## 已验证的候选基线
- 服务端源码：69eabc16552f4c00377691785a91bbc03a785c54，离线 CI 46400778672、wire CI 46400778719 均成功。
- server/rebuild/ops/release-candidate.json 固定该次服务端树的文件哈希；不是现网清单。原 production-release.json 及历史定点切换脚本保持不变。
- 已成功归档的早期单引擎客户端 13748cb（IPA 46399379723）不是当前完整交付版本。必须核对新 IPA 对应提交、指标测试及真实引擎回放。69eabc1 的 IPA 46400778628 已成功，70bbda4 的实际 KLineChart 回放 46399722873 已成功：500 根、37 帧、18 次尾部更新、2 个外部指标、官方注册表 27 种指标/16 种画线，实际创建各一种成功。更新的打包工作流仍待验证。
- 依赖：TqSdk 3.10.6、FastAPI 0.135.1、Uvicorn 范围 >=0.34,<1、Backtrader 1.9.78.123、KLineChart 10.1.1、Lua 5.4.9、TA-Lib 0.6.4。Python 间接依赖未全部锁定，不能声称完全可复现。

## 运行入口
- 行情 server/rebuild/market.py；历史 SQLite + SDK，SSE 完整窗口。
- 模拟交易 server/rebuild/production_trade.py + server/trade_gateway.py；TqKq 原生状态，无自研意图账本和自动补单。独立隔离模拟服务 ios_sim 与正式模拟入口不同。
- 图表 KLineChart 单引擎本地 WKWebView；删除 TradingChart、虚拟时间轴及旧画线迁移。公式通过 Lua/TA-Lib；旧图表设置已授权重置。现有 UIKit 分页仍需真机验证。
- 回测 server/rebuild/backtest_worker.py，Backtrader Broker；OHLC 不是逐笔成交。

## 后续执行顺序
1. 先核对最新 CI、IPA 和实际模拟器回放。不得把源码通过等同于真机通过。
2. 生产主机只读运行 production_preflight.py，核查实际运行源码、unit override、端口、SDK 会话和数据库身份。不得复用历史定点 promote 脚本，除非实际基线严格相符。
3. 独立主机使用 deploy.sh market / sim 分别暂存；检查 market.env.example / sim.env.example，独立凭据和归档，禁止覆盖现网 unit。独立端口 18765/18766，仅回环监听；HTTPS 需另外配置，用户尚未提供地址及证书。
4. 独立 HTTPS 网关可用后，手动触发 iOS Device IPA，填写 acceptance_gateway（只允许 HTTPS origin）；默认仍为项目内地址。下载前核对 artifact 的 source-commit.txt 和 gateway-origin.txt。没有独立网关时，不把正式地址的 IPA 当隔离验收。注意 acceptance_gateway 仅覆盖行情/回测请求；交易地址仍由 App 的独立已保存设置决定，市场访问密钥仍使用现有 Keychain 项。因此隔离测试前必须配置专用行情密钥和明确独立的模拟交易地址/凭据，不能沿用生产密钥或会话；未确认交易隔离时仅验收图表，不登录或下单。新增归档资源逐文件比对及 KLineChart SHA256 证据。
5. 行情 accept_market.py --symbols <已验证合约> --periods 300 900 1800 3600 7200；accept_backtest.py --port 18765 检查认证及合成回测。另验证真实行情权限、历史分页、分时覆盖、主力与期权、重连及容量。100次回环延迟阈值不代表手机延迟。
6. 真机：不同合约/周期、连续上下滑20次、真实时间、最新K线、历史前翻、缩放、十字光标、红空心绿实心白十字星、官方指标及画线、Lua 双 EMA 和 TA-Lib 输出，重启后新偏好是否保存。先使用模拟账户；不触发真实委托。
7. 独立服务失败可用 rollback.sh；实际生产回滚必须根据只读证据生成专用方案，保留原 unit override、源码、依赖及数据库。不自动重放订单。

## 尚未满足的交付条件
更新后的打包工作流、实际 HTTPS 验收地址、SDK 账号权限、生产版本基线、真实行情/模拟交易/性能/真机均需核验。本轮没有执行服务器命令。旧文档中的 TradingChart、旧账本、GRDB 等历史描述不得作为当前运行架构依据。

## 真机容量故障
正式行情已切换至 69eabc1。真机八个合约 503 pilot_capacity_reached，服务端 128/128，RSS 515248 KiB，可用内存 2690 MiB。修复为有界可配置容量与独立预热上限，部署建议先 640/128，按需而非一次性订阅。不是官方 SDK 退订或长期无限容量方案；实际资源和 SDK 权限须持续验证。交易切换暂停直到行情验收。

## 全主力预热授权
用户确认 1024 容量、534 主力预热预算、单行情 SDK 会话、1200 根/序列。新增可选 QIHUI_MARKET_WARM_ALL_MAIN=1：只用官方主力报价和已验证目录，30m/15m/5m/60m/120m/日线，按周期优先、每秒最多新增6序列，Linux 可用内存低于1GiB时暂停自动预热。已订阅序列不回收；预算包含自动预热已认领的序列，主力轮换会消耗预算，不承诺无限覆盖。全主力模式下自选预热接口不另占额度，直接交互仍可按需订阅。默认配置仍128且不开全主力，以免无意扩大其他部署。需实际验证内存、CPU、完整覆盖及接口时延。
