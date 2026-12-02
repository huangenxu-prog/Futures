# 期汇 Futures

个人使用的原生 iOS 期货行情、图表、指标、回测与交易客户端。

## 当前开发入口

- **唯一活动开发分支：`rebuild/pinets-pilot`**（[进入当前分支](https://github.com/huangenxu-prog/Futures/tree/rebuild/pinets-pilot)）。
- [当前版本、分支与全局审计](https://github.com/huangenxu-prog/Futures/blob/rebuild/pinets-pilot/docs/CURRENT_DEVELOPMENT.md)。
- [持续更新的开发日志](https://github.com/huangenxu-prog/Futures/blob/rebuild/pinets-pilot/docs/DEVELOPMENT_LOG.md)。
- 最新已成功产品构建：2.410 / 509.1，[IPA 46795354668](https://github.com/huangenxu-prog/Futures/actions/runs/46795354668)，源码 `11ecf81b0290a50245ebc98a88363fd96c94c37e`。后续查看实际最新日志及 Actions；不使用旧分支重新构建。
- main 为历史正式基准，旧 test 与其他实验分支冻结。不要将旧引擎或未验收交易实现整套合入。正式合并须通过回归与真机验收。

## 当前架构

SwiftUI/UIKit，Vela/PineTS 单图表及公式引擎，Backtrader OHLC 回测，TqSdk 行情与模拟交易网关。服务器部署须核对真实运行指纹；实盘目前只读。账户密钥不得写入源码。

历史 [Architecture](docs/ARCHITECTURE.md) 仅保留早期设计，不是当前交接指南。
