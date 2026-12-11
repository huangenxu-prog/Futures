# 财经日历独立服务（阶段二）

本次新增 SQLite 按自然日缓存、独立 loopback HTTP 只读服务、独立 refresh CLI、systemd 服务/定时器样例、离线测试。没有改行情、交易、App 或原有反向代理配置。HTTP 读取绝不访问上游。当天目标刷新间隔5分钟；昨天及未来6小时；较早历史24小时。失败保留最后成功快照并标记 stale；未获取日期标记 unavailable，而不是伪造空日程。覆盖范围为过去30天（另含今天）和未来14天；首次启动只在 refresh 执行时获取。系统定时器为上次任务结束后5分钟，刷新周期是目标而非实时保证。

安装前在仓库根目录执行：

    python3 -m unittest discover -s server/calendar -p 'test_*.py' -v

本地独立验证（不同终端）：

    python3 server/calendar/calendar_service.py --db /tmp/qihui-calendar-test.sqlite3 refresh
    python3 server/calendar/calendar_service.py --db /tmp/qihui-calendar-test.sqlite3 serve --port 8774
    curl -fsS http://127.0.0.1:8774/v1/calendar/health
    D=$(TZ=Asia/Shanghai date +%F); curl -fsS "http://127.0.0.1:8774/v1/calendar/events?start=$D&end=$D&category=economic"

生产 unit 样例放在 ops 目录；需先核查端口空闲、Python >=3.9、同名 DynamicUser 和共享 StateDirectory 的权限；两个 service 都使用 User=qihui-calendar。尚未安装或启动任何 unit，公网代理和访问控制待部署时根据现有配置核对。不要把本服务直接暴露公网。

API: GET /v1/calendar/events?start=YYYY-MM-DD&end=YYYY-MM-DD&category=economic 或 industry。响应含 version、timezone、source、category、start、end、coverage（日期、状态、最后成功时间 Unix 秒）、events。交易假期不在当前 API 内，待官方日历数据接入；不得用空数据假装已确认开市。未添加 USDA/MPOB 官方补充数据，未改 SwiftUI，未构建 IPA。测试代码已添加但尚未执行。
