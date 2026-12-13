# 期汇 Futures

个人使用的原生 iOS 期货行情、图表、指标与交易客户端。

## 当前开发入口

- **唯一授权研发分支：`rebuild/ipad-adaptive`**（[当前分支](https://github.com/huangenxu-prog/Futures/tree/rebuild/ipad-adaptive)）。
- [当前开发基准](docs/CURRENT_DEVELOPMENT.md)、[统一研发日志](docs/DEVELOPMENT_LOG.md)、[架构及用户授权](docs/architecture-policy.md)、[研发纪律](AGENTS.md)。每轮开发前核对实际远程 HEAD；历史分支与文档版本不作为新研发依据。
- 现阶段仅做源码精简和必要验证，未经用户授权不构建 IPA、不部署、不真实交易。已安装版本、生产部署和仓库源码不得混同。

## 当前架构

TqSdk 行情与交易、Vela 图表与内置指标、PineTS 自定义指标、SwiftUI/UIKit 原生交互。期汇只保留必要接口衔接和用户指定的功能。回测已删除；历史架构、构建及部署资料保留在研发记录中。账户密钥不得写入源码。
