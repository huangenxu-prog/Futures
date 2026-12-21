"""Owner-thread adapter for the existing close sender.

No scheduler or HTTP handler may call this directly with caller-supplied facts.
Not enabled in the production app factory.
"""
from dataclasses import dataclass
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

from server.rebuild.live_cutover.trade_gateway import validate_order


@dataclass(frozen=True)
class Admission:
    # Values exclusively from the existing SDK owner adapter.
    confirmed_session: bool
    verified_trading: bool
    can_close_exact_rule: bool
    has_working_close: bool | None


def timestamp_ns(value):
    if not isinstance(value, str):
        return None
    try:
        dt = datetime.fromisoformat(value)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=ZoneInfo("Asia/Shanghai"))
        diff = dt.astimezone(timezone.utc) - datetime(1970,1,1,tzinfo=timezone.utc)
        return (diff.days*86400+diff.seconds)*10**9+diff.microseconds*1000
    except (ValueError, OverflowError):
        return None


def process_owner_quote(dispatch, *, scope, rule_id, quote, now_ns,
                        admission, still_current, existing_submit):
    if not isinstance(admission, Admission) or admission.confirmed_session is not True:
        return None
    rule = dispatch.book.read(scope,rule_id)
    if rule is None or rule["state"] != "armed":
        return None
    symbol = getattr(quote,"instrument_id",None)
    if symbol != rule["symbol"]:
        return None
    quote_ns = timestamp_ns(getattr(quote,"datetime",None))
    if quote_ns is None:
        return None
    frame = dict(symbol=symbol,last_price=getattr(quote,"last_price",None),quote_ns=quote_ns,
                 now_ns=now_ns,trading=admission.verified_trading,connection_ready=admission.confirmed_session,
                 position_can_close=admission.can_close_exact_rule,existing_close=admission.has_working_close,
                 current_tick=getattr(quote,"price_tick",None),lower_limit=getattr(quote,"lower_limit",None),
                 upper_limit=getattr(quote,"upper_limit",None))
    def submit(order):
        payload = validate_order(order)
        # This is the existing serialized SDK owner submit callback, not the app HTTP route.
        status = existing_submit(payload)
        if status != 200:
            # No retries, including conflict, or when the response can be stale.
            raise RuntimeError("unconfirmed close")
    return dispatch.on_quote(scope,rule_id,frame,still_current=still_current,submit_close=submit)
