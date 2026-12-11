# 财经日历阶段三：官方日程与国内交易日历

- USDA 官方 WASDE 页（https://www.usda.gov/about-usda/general-information/staff-offices/office-chief-economist/commodity-markets/wasde-report）：2026、2027 全年日程已核对，纽约当地12:00按 IANA 时区转换为北京时间，跨日和夏令时正确处理。官方日程是截至2026-12-11的静态核对快照，并非自动同步；实际公布值留空。MPOB 首页 https://bepi.mpob.gov.my/ 公布下一期为2027-01-11；只写入该日期，不臆造后续或精确分钟。需要定期复核官方日程。
- TqSdk 官方源码 https://github.com/shinnytech/tqsdk-python/blob/master/tqsdk/calendar.py 使用 https://files.shinnytech.com/shinny_chinese_holiday.json；复用同一上游 JSON，不额外创建 TqApi，不使用任何交易账户或凭证。按源表覆盖年份和周末逻辑计算国内交易日历，缺失年份显示 unknown。现阶段未验证此接口真实响应。
- 新接口 GET /v1/calendar/holidays?start=YYYY-MM-DD&end=YYYY-MM-DD，最多31天；响应含 coverage、fetched_at、scope=domestic_daytime_only、days（date、status、night_session）。night_session 一律 null；不能由交易日推断夜盘，海外交易所节假日及特殊夜盘安排仍需另行接入交易所公告。
- 产业报告 API 合并静态官方日程。WSCN coverage 保留原义，即 WSCN 当日抓取状态，不能当成官方报告覆盖率。优先官方日程，保留含实际数据的独立指标。未添加假新闻或预测值。
- 仍仅修改独立 server/calendar 和文档。新增7个离线测试，尚未执行；未部署、未改 App、未构建。服务器真实验收及 SwiftUI 接入是后续工作。
