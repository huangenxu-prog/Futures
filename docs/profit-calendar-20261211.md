# 盈亏日历：独立账本阶段（2026-12-11）

用户确认：点击交易账户当日盈亏进入独立月历；红盈利、绿亏损、灰零、空白无记录；本月、本年、盈利天数、亏损天数；右滑返回。只保存账户维度每交易日一条净盈亏，不保存任何合约、成交或持仓明细。服务端私有 SQLite，金额整数分，按交易日与认证账户作用域唯一。临时值覆盖更新，官方结算值优先，缺失不填零。月年合计当前只统计已结算记录，临时值单独标识。

TqSdk 3.10.6 文档新增 get_settlement_info(trading_day=YYYYMMDD) 及 parse_settlement_info；官方明确不建议与交易接口同时使用。源码：https://github.com/shinnytech/tqsdk-python/blob/master/tqsdk/lib/settlement_info_parser.py 。解析输出含 trading_day、account.account_id、currency、realized_profit、mtm_profit、commission。当前采用与交易页一致的期货盯市扣费口径，不声称已覆盖完整期权权益变动、交割等其他资金调整。入出金不计盈利。正式接入前需验证实际服务器 SDK 版本、银河结算单格式与账户身份、金额口径及结算查询时机。禁止直接用北京时间自然日归属夜盘，禁止在实时交易会话查询结算单。不得在公开仓库保存真实账户号、金额、结算单或数据库。

本阶段仅新增独立账本与测试，无任何实盘调用、数据库部署、App 修改或构建。离线测试命令：python3 -m unittest discover -s server/profit -p 'test_*.py' -v。测试尚未执行。后续独立接入经过认证的只读接口、非交易时间结算获取及原生月历页面；不影响财经日历开发。
