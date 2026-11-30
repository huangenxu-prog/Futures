"""Offline production trade safety checks. No SDK, no actual orders, no production writes."""
import hashlib
import io
import json
import pathlib
import queue
import tempfile
import threading
from types import SimpleNamespace as Obj
from unittest.mock import Mock, patch

p = pathlib.Path("/root/tq_test/server/trade_gateway.py")
raw = p.read_bytes()
assert hashlib.sha256(raw).hexdigest() == "6105c5bd36449cc4892ccb2021f11b16031f04d71d553394637323c892815051", "Production source changed"
g = {"__name__": "offline_trade_audit", "__file__": str(p)}
exec(compile(raw, str(p), "exec"), g)
passed = failed = 0

def check(name, fn):
    global passed, failed
    try:
        assert fn(), "unexpected result"
        passed += 1
        print("PASS", name, flush=True)
    except Exception as exc:
        failed += 1
        print("FAIL", name, type(exc).__name__, flush=True)

body = dict(id="a"*32, symbol="CZCE.SR701", direction="BUY", offset="OPEN", quantity=1, price=5000)
payload = g["validate_order"](body)

def rejected(**changes):
    try:
        g["validate_order"](dict(body, **changes))
    except (ValueError, TypeError, OverflowError):
        return True
    return False

def handler(action, value, token="test"):
    raw = json.dumps(value).encode()
    return Obj(path=g["PREFIX"] + action, headers={"Content-Length":str(len(raw)), "Authorization":"Bearer "+token}, rfile=io.BytesIO(raw), authorized=lambda: True, reply=Mock())

def session():
    return Obj(mode="simulation", seen={}, submitted=set(), ledger_namespace=lambda:"offline", stop=threading.Event(), token="test", inflight=0, commands=queue.Queue(), read=lambda:{})

def invalid_login():
    h=handler("login", None)
    g["Handler"].handle_request(h,"POST")
    return h.reply.call_args.args[0] == 400

def unknown_position():
    data=g["snapshot"](Obj(balance=1, available=1), {"CZCE.SR701":Obj(pos_long=float("nan"),pos_short=0)})
    return data is None

def fractional_position():
    data=g["snapshot"](Obj(balance=1, available=1), {"CZCE.SR701":Obj(pos_long=1.5,pos_short=0)})
    return data is None

def unknown_sdk_order():
    s=session()
    api=Mock()
    api.insert_order.side_effect=TimeoutError()
    try:
        g["Session"].submit_order(s,api,{},payload)
    except TimeoutError:
        pass
    prior=Obj()
    result=g["Session"].submit_order(s,api,{payload[0]:prior},payload)
    return result != 200 and api.insert_order.call_count == 1

def unstarted_timeout():
    s=session()
    h=handler("order",body)
    e=Mock()
    e.wait.return_value=False
    with patch.dict(g, {"SESSION":s}), patch.object(g["threading"],"Event",return_value=e):
        g["Handler"].handle_request(h,"POST")
    return h.reply.call_args.args[0]==503 and (s.commands.empty() or s.commands.queue[0][2].is_set() is True)

def duplicate_success():
    s=session()
    api=Mock()
    a=g["Session"].submit_order(s,api,{},payload)
    b=g["Session"].submit_order(s,api,{},payload)
    return a==b==200 and api.insert_order.call_count==1

def restart_intent():
    s=session()
    api=Mock()
    with tempfile.TemporaryDirectory() as d:
        ledger=g["OrderIntentLedger"](str(pathlib.Path(d)/"offline.db"))
        with patch.dict(g,{"ORDER_LEDGER":ledger}):
            a=g["Session"].submit_order(s,api,{},payload)
            b=g["Session"].submit_order(session(),api,{},payload)
            c=g["Session"].submit_order(session(),api,{},payload[:-1]+(5001.,))
    return a==200 and b==503 and c==409 and api.insert_order.call_count==1

def live_blocked():
    s=session()
    s.mode="live_readonly"
    api=Mock()
    return g["Session"].submit_order(s,api,{},payload)==403 and not api.insert_order.called

def direction_matrix():
    api=Mock()
    s=session()
    for i,(direction,offset) in enumerate((("BUY","OPEN"),("SELL","OPEN"),("BUY","CLOSE"),("SELL","CLOSE"),("BUY","CLOSETODAY"),("SELL","CLOSETODAY"))):
        b=dict(body,id=format(i+1,"032x"),symbol="SHFE.ag2702",direction=direction,offset=offset)
        pl=g["validate_order"](b)
        if g["Session"].submit_order(s,api,{},pl)!=200:
            return False
        if api.insert_order.call_args.kwargs!=dict(symbol=b["symbol"],direction=direction,offset=offset,volume=1,limit_price=5000.,order_id=b["id"]):
            return False
    return api.insert_order.call_count==6

check("valid_order", lambda: payload[1:] == ("CZCE.SR701","BUY","OPEN",1,5000.))
check("fractional_order_quantity",lambda:rejected(quantity=1.5))
check("boolean_order_quantity",lambda:rejected(quantity=True))
check("invalid_price",lambda:rejected(price=float("inf")))
check("invalid_close_today",lambda:rejected(offset="CLOSETODAY"))
check("filled_state",lambda:g["order_state"]("FINISHED",1,0,"",None,"")=="FILLED")
check("unknown_terminal_cause",lambda:g["order_state"]("FINISHED",1,1,"",None,"")=="FINISHED")
check("partial_cancel",lambda:g["order_state"]("FINISHED",3,1,"撤单成功",False,"X")=="PARTIAL_CANCELED")
check("same_id_no_resubmit",duplicate_success)
check("restart_no_replay",restart_intent)
check("live_readonly_blocks_submission",live_blocked)
check("direction_offset_forwarding",direction_matrix)
check("malformed_login_returns_400",invalid_login)
check("unknown_position_not_flat",unknown_position)
check("fractional_position_not_truncated",fractional_position)
check("uncertain_order_not_success_from_placeholder",unknown_sdk_order)
check("unstarted_timeout_not_left_executable",unstarted_timeout)
print("SUMMARY",passed,"passed",failed,"failed")
raise SystemExit(1 if failed else 0)
