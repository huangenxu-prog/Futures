"""Read-only WSCN calendar adapter. Not imported by market or trading gateways."""
import json
from datetime import date, datetime, time, timedelta
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Asia/Shanghai")
SOURCE = "wscn"
URL = "https://api-one-wscn.awtmt.com/apiv1/finance/macrodatas"
INDUSTRY_WORDS = (
    "USDA", "WASDE", "MPOB", "SPPOMA", "CFTC", "EIA", "IEA", "LME",
    "Mysteel", "Conab", "On-Call", "欧佩克", "铁矿到港量",
    "铁矿石库存", "铁矿石发货量", "建材产量和库存", "燃料油库存",
    "沙钢调价", "官方原油售价", "钻井数", "供需报告",
    "棕榈油产量", "棕榈油月报"
)

def value(v):
    return "" if v is None else str(v).strip()

def classify(item):
    title = value(item.get("title")).casefold()
    kind = item.get("calendar_type")
    if any(word.casefold() in title for word in INDUSTRY_WORDS):
        return "industry"
    if kind == "FD":
        return "economic"
    if kind == "FE" and any(word in title for word in (
        "利率决议", "议息会议", "货币政策", "央行行长", "美联储主席",
        "美联储公布", "欧洲央行公布", "国民经济运行情况", "财政政策"
    )):
        return "economic"
    # An upstream headline containing 休市 is not an authoritative holiday.
    return "other"

def normalize(item):
    if not isinstance(item, dict):
        raise ValueError("invalid event")
    if item.get("deleted_at"):
        return None
    event_id = value(item.get("id"))
    title = value(item.get("title"))
    if not event_id or not title:
        raise ValueError("missing event identity or title")
    dt = datetime.fromtimestamp(int(item["public_date"]), TZ)
    raw_time = dt.strftime("%H:%M")
    kind = item.get("calendar_type")
    # FE at 00:00 or 12:02 may be upstream placeholder times.
    # Keep raw timestamps for diagnosis; don't use them for reminders.
    time_known = not (kind == "FE" and raw_time in ("00:00", "12:02"))
    return {
        "id": SOURCE + ":" + event_id,
        "source": SOURCE,
        "date": dt.date().isoformat(),
        "time": raw_time if time_known else None,
        "raw_timestamp": int(item["public_date"]),
        "category": classify(item),
        "source_type": value(kind),
        "title": title,
        "country": value(item.get("country")),
        "country_code": value(item.get("country_id")),
        "importance": item.get("importance"),
        "previous": value(item.get("previous")),
        "revised": value(item.get("revised")),
        "forecast": value(item.get("forecast")),
        "actual": value(item.get("actual")),
        "unit": value(item.get("unit")),
        "assets": [v.strip() for v in value(item.get("assets")).split(",") if v.strip()],
        "description": value(item.get("foresight")),
    }

def parse(payload, day):
    items = payload["data"]["items"]
    if not isinstance(items, list):
        raise ValueError("invalid calendar response")
    result = {}
    for item in items:
        row = normalize(item)
        if row is not None and row["date"] == day.isoformat():
            result[row["id"]] = row
    return sorted(result.values(), key=lambda x: (x["raw_timestamp"], x["id"]))

def fetch_day(day):
    start = datetime.combine(day, time.min, TZ)
    end = start + timedelta(days=1)
    query = urlencode({"start": int(start.timestamp()), "end": int(end.timestamp())})
    request = Request(URL + "?" + query, headers={
        "User-Agent": "Mozilla/5.0", "Accept": "application/json",
    })
    with urlopen(request, timeout=10) as response:
        data = response.read(4 * 1024 * 1024 + 1)
    if len(data) > 4 * 1024 * 1024:
        raise ValueError("calendar response exceeds size limit")
    return parse(json.loads(data), day)

if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("date", type=date.fromisoformat)
    args = parser.parse_args()
    print(json.dumps(fetch_day(args.date), ensure_ascii=False, indent=2))
