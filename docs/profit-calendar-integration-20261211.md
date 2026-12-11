# 盈亏日历阶段三：认证读取与官方结算单导入

本阶段完成客户端约定 GET /v1/trade/profit-calendar?year=YYYY 的服务端路由。沿用原交易认证，账户范围复用 Session.ledger_namespace()，数据库操作不占用 SDK admission lock，返回前核对同一认证会话。无下单、撤单、SDK查询或新增盘中轮询。数据库独立于委托意图账本，位于其同级目录 daily-profit.sqlite3，权限0600。

新增官方结算单离线导入命令（在项目根目录，以交易服务操作系统用户执行，路径须核对实际部署）：

    python3 -m server.profit.import_settlement --db /实际私有数据目录/daily-profit.sqlite3 --day YYYYMMDD < /私有目录/官方结算单.txt

账户号通过终端不回显输入；不保存原始结算单，不打印真实资金信息，不写入 Git。导入依赖安装版 TqSdk 官方 parse_settlement_info；不创建 TqApi。当前仅核对过上游 API 实现，服务器 SDK 版本和银河结算单数据仍待验证。自动取得结算单与自动记录尚未接通；不得把导入工具称为自动记账。后续在独立非交易场景验证官方获取能力，再设计自动采集；不能与实盘交易并发查询。现阶段也不把自然日或截图金额当已结算交易日。

新增认证及账户隔离测试。建议执行 python3 -m unittest discover -s server/profit -p 'test_daily_profit.py' -v 和 python3 -m pytest server/rebuild/test_profit_calendar.py server/rebuild/test_live_cutover.py。当前容器不能解析 raw.githubusercontent.com，尚未执行测试或部署。部署包需包含 server/profit 目录，不得只替换 production_trade.py。尚未构建 IPA。
