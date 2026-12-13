"""Frozen trade client v1 projection and ticket policy, independent of HTTP/SDK threads."""
from datetime import datetime, timezone, timedelta
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import math
import re
import secrets

TZ = timezone(timedelta(hours=8))
SYMBOL = re.compile(r"(SHFE|INE|DCE|CZCE|GFEX|CFFEX)\.[A-Za-z]+[0-9]{3,4}([CP][0-9]+(?:\.[0-9]+)?|-[CP]-[0-9]+(?:\.[0-9]+)?)?")
ACTIONS = {"open_long": ("BUY","OPEN"), "open_short": ("SELL","OPEN"),
           "close_long": ("SELL","CLOSE"), "close_short": ("BUY","CLOSE")}
MODE_TEXT = {"opponent":"对手价","queued":"排队价","latest":"最新价","limit":"限价"}

def finite(value):
    if isinstance(value, bool):
        return None
    try:
        n = float(value)
        return n if math.isfinite(n) else None
    except (ValueError, TypeError, OverflowError):
        return None

def positive(value):
    n = finite(value)
    return n if n is not None and n > 0 else None

def qty(text):
    # Syntax validation only. SDK/exchange decides admissible quantities.
    if not isinstance(text, str) or not re.fullmatch(r"[0-9]+", text):
        return None
    try:
        n = int(text)
        return n if n > 0 else None
    except ValueError:
        return None

def price_string(price):
    return format(Decimal(str(price)), "f")

def action_text(direction, offset, symbol=""):
    if direction not in ("BUY", "SELL"):
        return "--"
    labels = {"OPEN": "开", "CLOSETODAY": "平今",
              "CLOSE": "平昨" if symbol.startswith(("SHFE.", "INE.")) else "平"}
    label = labels.get(offset)
    return ("买" if direction == "BUY" else "卖") + label if label is not None else "--"

def project_order(row):
    r = dict(row)
    q, left = r["quantity"], r["remaining"]
    valid = 0 < q and 0 <= left <= q
    state = r.get("display_state") or "UNKNOWN"
    terminal = (r["status"] == "FINISHED" or r.get("is_dead") is True
                or (valid and left == q and r.get("is_error") is True))
    working = valid and not terminal and r["status"] == "ALIVE" and left > 0
    if not valid:
        state = "UNKNOWN"
    elif state == "ALIVE" and (not working or left != q or r.get("is_online") is not True or r.get("is_error") is True):
        state = "UNKNOWN"
    elif state == "PARTIAL" and (not working or not 0 < left < q or r.get("is_error") is True):
        state = "UNKNOWN"
    elif state == "FILLED" and (not terminal or left != 0):
        state = "UNKNOWN"
    elif state == "CANCELED" and (not terminal or left != q):
        state = "UNKNOWN"
    elif state == "PARTIAL_CANCELED" and (not terminal or not 0 < left < q):
        state = "UNKNOWN"
    filled = q-left if valid else None
    canceled = left if valid and state in ("CANCELED","PARTIAL_CANCELED") else 0 if valid and state in ("FILLED","ALIVE","PARTIAL") else None
    label = {"ALIVE":"未成","PARTIAL":"部分成交","FILLED":"已成","CANCELED":"已撤",
             "PARTIAL_CANCELED":"部成部撤","REJECTED":"废单","FINISHED":"已结束"}.get(state,"已结束" if terminal else "待确认")
    msg = " ".join(r.get("message","").split())
    prefix = {"ALIVE":"挂单通知","PARTIAL":"部分成交","FILLED":"成交通知",
              "CANCELED":"撤单通知","PARTIAL_CANCELED":"撤单通知"}.get(state)
    count = filled if state in ("FILLED","PARTIAL") else canceled if state in ("CANCELED","PARTIAL_CANCELED") else q
    feedback = f"{prefix},合约:{r['symbol']},手数:{count}" if prefix and count is not None else f"委托：{r['symbol']} {label}" + (f" · {msg}" if msg else "")
    r.update(terminal=terminal, potentiallyOpen=working, state_text=label, action_text=action_text(r["direction"],r["offset"],r["symbol"]),
             filled_quantity=filled, canceled_quantity=canceled, rejection_reason=msg if msg and state in ("REJECTED","FINISHED") else None,
             feedback_key=f"{r['id']}|{state}|{filled}|{canceled}|{msg}", feedback_text=feedback, feedback_notice=bool(prefix))
    return r

def closable_capacity(p, side):
    held, frozen = p[side], p.get("frozen_"+side)
    # Contradictory frozen counts are unknown, not a confirmed zero.
    capacity = (held-frozen if 0 <= frozen <= held else None) if frozen is not None else (0 if held==0 else None)
    if p.get("split_close_capacity_supported") and held > 0:
        today, his = p.get("close_"+side+"_today"), p.get("close_"+side+"_his")
        if capacity is None or today is None or his is None or today+his != capacity:
            return None
    return capacity


def project_snapshot(data):
    if data is None:
        return None
    out = dict(data)
    a = dict(data["account"])
    risk = finite(a.get("risk_ratio"))
    a["risk_text"] = f"{risk:.2%}" if risk is not None else "--"
    out["account"] = a
    rows = []
    lots = 0
    closable = []
    profits = []
    for p in data["positions"]:
        p = dict(p)
        for side, other in (("long","short"),("short","long")):
            held = p[side]
            capacity = closable_capacity(p, side)
            profit = p.get("float_profit_"+side)
            if profit is None and p[other]==0 and held>0:
                profit = p.get("float_profit")
            p["closable_"+side] = capacity
            p["default_quantity_"+side] = max(1,capacity) if capacity is not None else 1
            p["profit_"+side+"_display"] = profit
            if held>0:
                lots += held
                closable.append(capacity)
                profits.append(profit)
        rows.append(p)
    out["positions"] = rows
    total_profit = finite(sum(profits)) if all(x is not None for x in profits) else None
    out["position_totals"] = {"lots":lots,"closable":sum(closable) if all(x is not None for x in closable) else None,"profit":total_profit}
    orders = [project_order(r) for r in data.get("orders",[])]
    out["orders"] = orders
    out["working_orders"] = [r for r in orders if r["potentiallyOpen"]]
    fills = sorted((dict(f,action_text=action_text(f["direction"],f["offset"],f["symbol"])) for f in data.get("fills",[])),
                   key=lambda f:(f["time_ns"],f["id"]),reverse=True)
    out["fills"] = fills
    out["fill_total"] = sum(f["quantity"] for f in fills)
    out["held_symbols"] = sorted({p["symbol"] for p in rows})
    out["protocol_version"] = 1
    age = data.get("snapshot_age_ms")
    out["snapshot_ready"] = age is not None and 0 <= age and not data.get("maintenance",False)
    return out

def matching_quote(q, symbol):
    # Preserve the explicit-limit policy when live data is unavailable, but
    # never derive a price or margin from a quote reporting another identity.
    identity = getattr(q,"instrument_id",None)
    return None if isinstance(identity,str) and identity and identity != symbol else q


def quote_price(q, mode, direction, limit):
    if mode == "limit":
        return finite(limit)
    if q is None:
        return None
    field = "last_price" if mode=="latest" else ("ask_price1" if (direction=="BUY")==(mode=="opponent") else "bid_price1")
    return positive(getattr(q,field,None))

def outside_scheduled_session(q, now):
    """Use SDK contract-specific day/night hours, not quote age.

    This is a conservative clock-window check, not proof of exchange status
    or holiday openings. Include a five-minute pre-open allowance for
    auctions. Missing/malformed schedules must not be labeled closed.
    SDK night sessions may end after 24:00 (e.g. 26:30).
    """
    schedule = getattr(q,"trading_time",None)
    def field(name):
        return schedule.get(name) if isinstance(schedule,dict) else getattr(schedule,name,None)
    day,night=field("day"),field("night")
    if not isinstance(day,(list,tuple)) or not day or not isinstance(night,(list,tuple)):
        return False
    def seconds(value):
        if not isinstance(value,str) or not re.fullmatch(r"[0-9]{2}:[0-9]{2}:[0-9]{2}",value):
            raise ValueError("invalid trading time")
        h,m,s=map(int,value.split(":"))
        if h>47 or m>59 or s>59:
            raise ValueError("invalid trading time")
        return h*3600+m*60+s
    intervals=[]
    try:
        for interval in (*day,*night):
            if not isinstance(interval,(list,tuple)) or len(interval)!=2:
                return False
            start,end=map(seconds,interval)
            if start>=86400 or end<=start or end-start>86400:
                return False
            intervals.append((start,end))
    except (TypeError,ValueError):
        return False
    clock=now.hour*3600+now.minute*60+now.second
    return not any(start-300<=clock+shift<end
                   for start,end in intervals for shift in (-86400,0,86400))


def quote_notices(q, now=None):
    if q is None:
        return ["行情暂不可用"]
    if getattr(q,"expired",False) is True:
        return ["合约已到期"]
    now = now or datetime.now(TZ)
    now = now.replace(tzinfo=TZ) if now.tzinfo is None else now.astimezone(TZ)
    if outside_scheduled_session(q,now):
        return ["当前非交易时间"]
    stamp = getattr(q,"datetime","")
    try:
        ts = datetime.fromisoformat(stamp[:26]).replace(tzinfo=TZ)
        age = (now-ts).total_seconds()
        if age < 0 or age >= 60:
            return ["报价非实时，请核对价格"]
    except (ValueError,TypeError,AttributeError):
        return ["报价时间未知，请核对价格"]
    return []

def quote_is_option(q, symbol):
    if q is not None and getattr(q,"ins_class",None) in ("OPTION","FUTURE_OPTION"):
        return True
    return bool(re.search(r"[0-9](?:[CP]|-[CP]-)[0-9]",symbol))

def funding_projection(data, q, opt, n, buy_price, sell_price, margins):
    """Display-only gross opening estimates; never admission rules.
    Futures use the user-approved SDK TqScenario one-lot reference at
    settlement; proportional price/quantity display follows the SDK model.
    The result may use SDK simulated fallback and is never a broker guarantee.
    """
    available = finite(data["account"].get("available"))
    mult = positive(getattr(q,"volume_multiple",None))
    settle = positive(getattr(q,"pre_settlement",None))
    reference,broker_sell = positive(margins.get("SCENARIO")),positive(margins.get("SELL"))
    def scaled(raw, price):
        if raw is None or price is None or settle is None or mult is None:
            return None
        # Price scaling of one official reference, not a separate margin-rate model.
        return positive(raw/settle*price)
    def total(per_lot):
        if per_lot is None or n is None:
            return None
        try:
            return positive(per_lot*n)
        except OverflowError:
            return None
    def capacity(per_lot):
        if available is None or per_lot is None:
            return "—"
        try:
            # Gross estimate before commissions, offsets, broker limits.
            return "约"+str(int(Decimal(str(max(0.,available)))//Decimal(str(per_lot))))
        except (InvalidOperation,ValueError,OverflowError):
            return "—"
    def amount(v):
        return f"{v:.2f}" if v is not None else "--"
    if opt:
        premium_per = positive(mult*buy_price) if mult is not None and buy_price is not None else None
        buy_total = total(premium_per)
        sell_total = total(broker_sell)
        # Option seller OTG support and price sensitivity are not established.
        # Raw returned pre-margin is a reference, not a validated capacity.
        parts = []
        if buy_total is not None:
            parts.append("权利金 "+amount(buy_total))
        if sell_total is not None:
            parts.append("卖参考 "+amount(sell_total))
        return (" / ".join(parts) if parts else "--",capacity(premium_per),"—",
                None, {"premium":amount(buy_total),"sellReference":amount(sell_total)})
    per_buy,per_sell = scaled(reference,buy_price),scaled(reference,sell_price)
    buy_total,sell_total = total(per_buy),total(per_sell)
    if buy_total is None and sell_total is None:
        funding = "--"
    elif buy_total is not None and sell_total is not None and round(buy_total,2)==round(sell_total,2):
        funding = "约"+amount(buy_total)+"元"
    else:
        funding = "约多"+amount(buy_total)+"/空"+amount(sell_total)
    # The app displays the more expensive side, as before. Reuse the original
    # unrounded SDK-derived estimates; never parse rounded display text.
    preview = None
    if per_buy is not None and per_sell is not None and buy_total is not None and sell_total is not None:
        worst = max(per_buy,per_sell)
        preview = {"margin":amount(worst),"capacity":capacity(worst),"total":amount(max(buy_total,sell_total))}
    return funding,capacity(per_buy),capacity(per_sell),preview,None

def ticket(data, q, fields, margins=None):
    symbol, mode = fields["symbol"],fields["price_mode"]
    matched = matching_quote(q,symbol)
    if q is not None and matched is None:
        margins = {}
    q = matched
    n = qty(fields["quantity"])
    pos = next((p for p in data["positions"] if p["symbol"]==symbol),{})
    sides = [s for s in ("long","short") if pos.get(s,0)>0]
    preferred = fields["holding_side"] if fields["holding_side"] in sides else sides[0] if len(sides)==1 else None
    opt = quote_is_option(q,symbol)
    notices = quote_notices(q)
    valid = n is not None and (q is not None or mode=="limit") and data.get("order_submission_enabled") is True
    def button(direction, title, enabled=True):
        price = quote_price(q,mode,direction,fields["limit_price"])
        return {"title":title,"price":price,"enabled":bool(valid and enabled and price is not None)}
    buy = button("BUY","加多" if preferred=="long" else "锁仓" if preferred=="short" else "买开" if opt else "买多")
    sell = button("SELL","加空" if preferred=="short" else "锁仓" if preferred=="long" else "卖开" if opt else "卖空")
    funding,buy_capacity,sell_capacity,futures_funding,option_funding = funding_projection(data,q,opt,n,buy["price"],sell["price"],margins or {})
    ref = positive(getattr(q,"open" if fields["change_basis"]=="open" else "pre_settlement",None))
    last = positive(getattr(q,"last_price",None))
    change = finite(last-ref) if last is not None and ref is not None else None
    pct = finite(change/ref*100) if change is not None else None
    limit_notices = []
    for attr, label, compare in (("open_min_limit_order_volume","最小开仓",lambda x:n<x),
                                  ("open_max_limit_order_volume","单笔最多开仓",lambda x:n>x)):
        v = positive(getattr(q,attr,None))
        if n is not None and v is not None and v.is_integer() and compare(v):
            limit_notices.append(f"{label} {int(v)}手")
    return {"symbol":symbol,"buy":buy,"sell":sell,
            "close_long":button("SELL","平多","long" in sides),"close_short":button("BUY","平空","short" in sides),
            "close_sides":sides,"preferred_close_side":preferred,"buy_capacity_text":buy_capacity,"sell_capacity_text":sell_capacity,
            "funding_text":funding,"futures_funding":futures_funding,"option_funding":option_funding,
            "quote_warning":notices[0] if notices else None,
            "notices":notices,"limit_notices":limit_notices,"can_step_price":positive(getattr(q,"price_tick",None)) is not None,
            "quote_change":change,"quote_change_text":f"{pct:+.2f}%" if pct is not None else "--"}

def step(q, fields):
    q = matching_quote(q,fields.get("symbol",""))
    tick = positive(getattr(q,"price_tick",None))
    base = positive(fields["limit_price"]) if fields["price_mode"]=="limit" else positive(getattr(q,"last_price",None))
    if tick is None or base is None:
        return None
    try:
        t = Decimal(str(tick))
        p = (Decimal(str(base))/t).to_integral_value(rounding=ROUND_HALF_UP)+Decimal(fields["delta"])
        result = p*t
        return format(result,"f") if result>0 and finite(result) is not None else None
    except (InvalidOperation,ValueError,OverflowError):
        return None

def prepare(data,q,fields):
    t = ticket(data,q,fields)
    action = fields["action"]
    side = "long" if action.endswith("long") else "short"
    direction, offset = ACTIONS[action]
    is_close = action.startswith("close")
    button = t[action] if is_close else t["buy" if side=="long" else "sell"]
    symbol, n, price = t["symbol"],qty(fields["quantity"]),button["price"]
    notices = list(t["notices"])
    types = []
    selected = None
    valid = button["enabled"]
    p = next((r for r in data["positions"] if r["symbol"]==symbol),{})
    if is_close:
        if symbol.startswith(("SHFE.","INE.")):
            types = [{"key":"his","title":"平昨"},{"key":"today","title":"平今"}]
            his, today = p.get("close_"+side+"_his"),p.get("close_"+side+"_today")
            selected = fields["close_type"] or ("today" if n is not None and his is not None and today is not None and his<n<=today else "his")
            if selected not in ("his","today"):
                valid = False
            offset = "CLOSETODAY" if selected=="today" else "CLOSE"
            capacity = today if selected=="today" else his
            if capacity is None:
                notices.append("分类可平量未知，以柜台回报为准")
        else:
            capacity = closable_capacity(p, side) if p else None
            if fields["close_type"]:
                valid = False
        if n is not None and capacity is not None and n>capacity:
            notices.append(f"可平{capacity}手，以柜台校验为准")
        # No extra local volume policy. The SDK/broker validates actual position.
    elif fields["close_type"]:
        valid = False
    oid = secrets.token_hex(16)
    draft_id = secrets.token_urlsafe(32)
    close_label = "平今" if offset=="CLOSETODAY" else "平昨" if selected=="his" else "平仓"
    label = ("买入" if direction=="BUY" else "卖出") + (close_label if is_close else "开仓")
    public = {"id":draft_id,"order_id":oid,"symbol":symbol,
              "price_text":MODE_TEXT[fields["price_mode"]]+"("+price_string(price)+")" if price is not None else "--",
              "action_text":label+f"，{n if n is not None else '--'}手","can_confirm":bool(valid),
              "notices":notices,"close_types":types,"close_type":selected}
    payload = (oid,symbol,direction,offset,n,price) if valid else None
    return public,payload
