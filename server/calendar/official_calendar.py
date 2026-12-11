"""Verified report schedules and TqSdk's upstream Chinese holiday table.

No TqApi session is opened. Dates beyond the source's last covered year
are unknown, not implicitly open. Holiday status is daytime calendar only.
"""
import json
from datetime import date, datetime, time
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

from wscn_calendar import TZ

USDA_URL = "https://www.usda.gov/about-usda/general-information/staff-offices/office-chief-economist/commodity-markets/wasde-report"
MPOB_URL = "https://bepi.mpob.gov.my/"
HOLIDAY_URL = "https://files.shinnytech.com/shinny_chinese_holiday.json"
# Official schedule as checked 2026-12-11. These are US Eastern local dates.
WASDE = {
    2026: (12, 10, 10, 9, 12, 11, 10, 12, 11, 9, 10, 10),
    2027: (12, 10, 10, 9, 12, 11, 9, 12, 10, 8, 10, 10),
}
CHECKED = "2026-12-11"

def report_event(source, local_day, title, country, code, source_url, dt=None):
    if dt is not None:
        dt = dt.astimezone(TZ)
    display_day = dt.date() if dt else local_day
    return {
        "id": f"{source}:{local_day}", "source": source,
        "date": display_day.isoformat(), "time": dt.strftime("%H:%M") if dt else None,
        "raw_timestamp": int(dt.timestamp()) if dt else None,
        "category": "industry", "source_type": "official_schedule",
        "title": title, "country": country, "country_code": code,
        "importance": None, "previous": "", "revised": "", "forecast": "", "actual": "",
        "unit": "", "assets": ["cmd"],
        "description": f"官方发布日程（核对日期 {CHECKED}）。日程可能调整，以原公告为准。",
        "source_url": source_url, "verified_on": CHECKED,
    }

def official_events(start, end):
    rows = []
    for year, month_days in WASDE.items():
        for month, day in enumerate(month_days, 1):
            local_day = date(year, month, day)
            dt = datetime.combine(local_day, time(12), ZoneInfo("America/New_York"))
            rows.append(report_event("usda", local_day, "USDA月度供需报告（WASDE）",
                                     "美国", "US", USDA_URL, dt))
    # MPOB gives the next release date on its homepage. Do not extrapolate
    # dates from its usual 10th-of-month rule or assert an exact minute.
    rows.append(report_event("mpob", date(2027, 1, 11), "MPOB棕榈油月报",
                             "马来西亚", "MY", MPOB_URL))
    return [row for row in rows if start.isoformat() <= row["date"] <= end.isoformat()]

def merge_reports(rows, start, end):
    result = list(rows)
    for official in official_events(start, end):
        def same_report(row):
            if row["date"] != official["date"]:
                return False
            title = row["title"].casefold()
            if official["source"] == "usda":
                return "wasde" in title or ("usda" in title and "供需" in title)
            return "mpob" in title and any(word in title for word in ("月报", "库存", "产量", "供需"))
        # Prefer a source-backed release schedule, but preserve any actual
        # numeric data in independently published indicator rows.
        result = [row for row in result if not (
            same_report(row) and row.get("source_type") == "FE"
            and not any(row.get(k) for k in ("previous", "forecast", "actual"))
        )]
        result.append(official)
    return result

def parse_holidays(payload):
    if not isinstance(payload, list) or not payload:
        raise ValueError("empty or invalid holiday table")
    if any(not isinstance(item, str) for item in payload):
        raise ValueError("non-string holiday")
    dates = sorted(set(date.fromisoformat(item) for item in payload))
    years = {d.year for d in dates}
    if years != set(range(dates[0].year, dates[-1].year + 1)):
        raise ValueError("holiday table has missing years")
    return [d.isoformat() for d in dates]

def fetch_holidays():
    req = Request(HOLIDAY_URL, headers={"Accept": "application/json", "User-Agent": "Mozilla/5.0"})
    with urlopen(req, timeout=15) as response:
        raw = response.read(1024 * 1024 + 1)
    if len(raw) > 1024 * 1024:
        raise ValueError("holiday payload too large")
    return parse_holidays(json.loads(raw))

def holiday_status(day, holiday_dates):
    if not holiday_dates:
        return "unknown"
    year = day.year
    if not int(holiday_dates[0][:4]) <= year <= int(holiday_dates[-1][:4]):
        return "unknown"
    if day.isoformat() in holiday_dates:
        return "holiday"
    if day.weekday() >= 5:
        return "weekend"
    return "trading"
