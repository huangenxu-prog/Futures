"""Candidate-only offline reproduction. No SDK connection, no production writes."""
import ast
import asyncio
import hashlib
import io
import json
import os
import pathlib
import re
import threading
import time
from typing import Union, List
from types import SimpleNamespace as Obj
from unittest.mock import Mock

P = pathlib.Path("/root/tq_test/server/market_gateway.py")
raw = P.read_bytes()
assert hashlib.sha256(raw).hexdigest() == "1e0edb50fd9a2ff49265eba0fd11dd0cfc4a2f33a586b4e501c974c0e9c0f8bf", "production changed"
source = raw.decode()
changes = [["def quote_symbol(symbol):\n    \"\"\"Continuous chart for a product, exact chart for a delivery month.\"\"\"","def normalize_market_symbol(symbol):\n    \"\"\"Accept recent YYMM CZCE aliases, retaining the SDK's YMM identity.\n\n    Never collapse a distant historical decade into a current contract.\n    Other exchanges, product codes and canonical SDK codes are unchanged.\n    \"\"\"\n    match = re.fullmatch(r\"(CZCE\\.[A-Z]+)([0-9]{4})(-?[CP]-?[0-9]+(?:\\.[0-9]+)?)?\", symbol or \"\")\n    if not match:\n        return symbol\n    product, yymm, suffix = match.groups()\n    year, month = 2000 + int(yymm[:2]), int(yymm[2:])\n    now_year = time.gmtime(time.time() + 8 * 3600).tm_year\n    if not 1 <= month <= 12 or not now_year - 1 <= year <= now_year + 2:\n        raise ValueError(\"ambiguous or invalid CZCE delivery month\")\n    return product + yymm[1:] + (suffix or \"\")\n\n\ndef quote_symbol(symbol):\n    \"\"\"Continuous chart for a product, exact chart for a delivery month.\"\"\"\n    symbol = normalize_market_symbol(symbol)"],["    underlying = option_underlying_code(symbol)\n    return supported_product(contract_product(underlying or symbol))","    try:\n        symbol = normalize_market_symbol(symbol)\n    except ValueError:\n        return False\n    underlying = option_underlying_code(symbol)\n    return supported_product(contract_product(underlying or symbol))"],["            # Validate against already resolved, genuine contract identifiers.\n","            try:\n                symbols = list(dict.fromkeys(normalize_market_symbol(s) for s in symbols))\n            except ValueError:\n                self.reply(400, {\"error\": \"invalid_warm_symbols\"})\n                return\n            # Validate against already resolved, genuine contract identifiers.\n"],["                bars = read_history(symbol, period, count)","                bars = read_history(normalize_market_symbol(symbol), period, count)"],["                self.reply(200, exact_contract_quote(symbol))","                self.reply(200, exact_contract_quote(normalize_market_symbol(symbol)))"],["                self.reply(200, exact_option_quote(params.get(\"symbol\", [\"\"])[0], params.get(\"underlying\", [\"\"])[0]))","                self.reply(200, exact_option_quote(normalize_market_symbol(params.get(\"symbol\", [\"\"])[0]), normalize_market_symbol(params.get(\"underlying\", [\"\"])[0])))"],["                chain = option_chain(code)","                chain = option_chain(normalize_market_symbol(code))"],["        self.sdk_sessions = 0\n        self.sdk_subscriptions = 0","        self.sdk_sessions = 0\n        self.sdk_subscriptions = 0\n        self.missing_symbols = {}"],["        key = (quote_symbol(symbol), period)\n        with self.condition:\n            if key not in self.entries:\n                if (self.max_series > 32","        key = (quote_symbol(symbol), period)\n        with self.condition:\n            if self._missing_locked(key[0]):\n                raise KlineCapacityError(\"kline_subscription_limit\")\n            if key not in self.entries:\n                if (self.max_series > 32"],["    def _publish_sdk(self, key, bars, generation, received_at=None):","    def _missing_locked(self, symbol):\n        now = time.monotonic()\n        for code, until in list(self.missing_symbols.items()):\n            if until <= now:\n                del self.missing_symbols[code]\n        return symbol in self.missing_symbols\n\n    def _drop_missing_symbol(self, exc):\n        # Match only the SDK explicit missing-single-symbol message. Never\n        # discard subscriptions because of transport, timeout or auth errors.\n        with self.condition:\n            symbols = {key[0] for key in self.entries}\n            for symbol in symbols:\n                if str(exc) != \"代码 %s 不存在, 请检查合约代码是否填写正确\" % [symbol]:\n                    continue\n                self._missing_locked(symbol)\n                if len(self.missing_symbols) >= self.max_series:\n                    del self.missing_symbols[min(self.missing_symbols, key=self.missing_symbols.get)]\n                self.missing_symbols[symbol] = time.monotonic() + 300\n                for key in list(self.entries):\n                    if key[0] == symbol:\n                        del self.entries[key]\n                        self.ready_generation.pop(key, None)\n                self.condition.notify_all()\n                print(\"QIHUI_KLINE_MISSING_SYMBOL\", symbol, flush=True)\n                return True\n        return False\n\n    def _publish_sdk(self, key, bars, generation, received_at=None):"],["            for symbol in dict.fromkeys(symbols):\n                added = False\n                for period in FAVORITE_WARM_PERIODS:\n                    if len(self.entries) >= limit:","            for symbol in dict.fromkeys(symbols):\n                if self._missing_locked(quote_symbol(symbol)):\n                    continue\n                added = False\n                for period in FAVORITE_WARM_PERIODS:\n                    if len(self.entries) >= limit:"],["                print(\"统一K线连接异常:\", type(exc).__name__, flush=True)\n","                self._drop_missing_symbol(exc)\n                print(\"统一K线连接异常:\", type(exc).__name__, flush=True)\n"]]
candidate = source
for old, new in changes:
    assert candidate.count(old) == 1, "anchor mismatch"
    candidate = candidate.replace(old, new, 1)
compile(candidate, "market_candidate", "exec")
print("CANDIDATE_SHA256", hashlib.sha256(candidate.encode()).hexdigest(), flush=True)

# Execute the actual installed SDK method with a synthetic absent instrument.
# Do not import TqSdk or establish a session.
sdk = pathlib.Path("/root/tq_test/.venv/lib/python3.12/site-packages/tqsdk/api.py")
sdk_ast = ast.parse(sdk.read_text())
method = next(x for c in sdk_ast.body if isinstance(c,ast.ClassDef) and c.name=="TqApi" for x in c.body if isinstance(x,ast.AsyncFunctionDef) and x.name=="_ensure_symbol_async")
ns = {"Union":Union,"List":List}
exec(compile(ast.Module(body=[method],type_ignores=[]),"sdk_method","exec"),ns)
bad = "CZCE.SR2701"
good = "CZCE.SR701"
other = "DCE.m2701"
try:
    asyncio.run(ns["_ensure_symbol_async"](Obj(_data={"quotes":{}},_stock=False),[bad]))
except Exception as exc:
    assert type(exc) is Exception
    error = str(exc)
else:
    raise AssertionError("SDK absent instrument did not raise")
assert error == "代码 %s 不存在, 请检查合约代码是否填写正确" % [bad]
print("PASS sdk_missing_symbol_exception (synthetic metadata)",flush=True)

class Halt(BaseException):
    pass

class KlineCapacityError(Exception):
    pass

def load(text):
    tree=ast.parse(text)
    nodes=[x for x in tree.body if isinstance(x,ast.FunctionDef) and x.name in ("contract_product","normalize_market_symbol","quote_symbol","option_underlying_code","supported_symbol")]
    base=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="SharedKlineHub")
    nodes += [x for x in base.body if isinstance(x,ast.FunctionDef) and x.name in ("_install_pending","release")]
    g=dict(re=re,json=json,os=os,threading=threading,math=__import__("math"),time=Obj(monotonic=time.monotonic,time=time.time,gmtime=time.gmtime,sleep=lambda _: (_ for _ in ()).throw(Halt())),AUTH_PATH="fake",open=lambda *a,**kw:io.StringIO('{"username":"fake","password":"fake"}'),TqAuth=Mock(),KLINE_HISTORY_LENGTH=1200,UNIFIED_MAX_SERIES=128,PERIODS={900},FAVORITE_WARM_PERIODS=(900,),supported_product=lambda p:p in ("CZCE.SR","DCE.m"),reclaim_sdk_memory=lambda _:None,KlineCapacityError=KlineCapacityError,favorite_warm_memory_ok=lambda:True)
    exec(compile(ast.Module(body=nodes,type_ignores=[]),"gateway_methods","exec"),g)
    g["SharedKlineHub"]=type("SharedKlineHub",(),{"_install_pending":g["_install_pending"],"release":g["release"]})
    cls=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="UnifiedKlineHub")
    exec(compile(ast.Module(body=[cls],type_ignores=[]),"gateway_unified","exec"),g)
    return g

def fixture(g, missing=bad):
    h=object.__new__(g["UnifiedKlineHub"])
    h.condition=threading.Condition()
    h.entries={(s,900):dict(listeners=0,waiters=0,used=0) for s in (good,missing,other)}
    h.ready_generation={}
    h.missing_symbols={}
    h.max_series=128
    h.generation=0
    h.connected=False
    h.error=None
    h.sdk_sessions=h.sdk_subscriptions=0
    h.start=lambda:None
    return h

def run_once(g,h,missing=bad):
    api=Mock()
    def serial(symbol,period,**kw):
        if symbol==missing:
            raise Exception("代码 %s 不存在, 请检查合约代码是否填写正确" % [missing])
        return Obj()
    api.get_kline_serial.side_effect=serial
    api.wait_update.side_effect=Halt()
    g["TqApi"]=Mock(return_value=api)
    try:
        h.run()
    except Halt:
        pass
    return [c.args[0] for c in api.get_kline_serial.call_args_list]

a=load(source)
old=fixture(a)
first=run_once(a,old)
a["release"](old,(bad,900),listener=True)
second=run_once(a,old)
assert bad in first and bad in second and (bad,900) in old.entries
assert a["supported_symbol"](bad)
print("PASS original repeats same invalid subscription",flush=True)

g=load(candidate)
assert g["supported_symbol"](bad) and g["supported_symbol"]("CZCE.SR2701C5000")
assert g["quote_symbol"](bad)==good==g["quote_symbol"](good)
assert g["quote_symbol"]("CZCE.SR2701C5000")=="CZCE.SR701C5000"
assert g["quote_symbol"](other)==other and g["quote_symbol"]("CZCE.SR")=="KQ.m@CZCE.SR"
assert not g["supported_symbol"]("CZCE.SR1701") and not g["supported_symbol"]("CZCE.SR2713")
print("PASS compatible futures/options aliases; other exchanges unchanged; ambiguous old decade rejected",flush=True)
h=fixture(g,missing="CZCE.SR712")
key=h.reserve(bad,900,listener=True)
assert key==(good,900) and (bad,900) not in h.entries
assert h.reserve(good,900,listener=True)==key and len(h.entries)==3
print("PASS alias and canonical share one subscription key",flush=True)
absent="CZCE.SR712"
first=run_once(g,h,absent)
assert absent in first and (absent,900) not in h.entries and (good,900) in h.entries and (other,900) in h.entries
second=run_once(g,h,absent)
assert set(second)=={good,other}
print("PASS explicitly missing contract removed; healthy contracts resubscribed",flush=True)
try:
    h.reserve(absent,900)
except KlineCapacityError:
    pass
else:
    raise AssertionError("quarantined symbol re-admitted")
assert h.warm_symbols([absent])==0
print("PASS repeat reserve and warm blocked for actual missing symbol",flush=True)
before=dict(h.entries)
assert not h._drop_missing_symbol(TimeoutError("network timeout"))
assert not h._drop_missing_symbol(Exception("permission denied"))
assert before==h.entries
print("PASS transient/permission errors do not discard contracts",flush=True)
h.missing_symbols[absent]=time.monotonic()-1
with h.condition:
    assert not h._missing_locked(absent)
print("PASS quarantine expires",flush=True)

# Check real Handler.handle_get using fake local reads, warm and SSE methods.
import sys
import urllib.parse
from unittest.mock import patch
tree=ast.parse(candidate)
handler=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="Handler")
method=next(x for x in handler.body if isinstance(x,ast.FunctionDef) and x.name=="handle_get")
hub=Obj(warm_symbols=Mock(return_value=1),status=lambda:{"pending_history":0},snapshot=Mock(return_value=[{"time":1}]))
g.update(urlsplit=urllib.parse.urlsplit,parse_qs=urllib.parse.parse_qs,market_authorized=lambda _:True,
         KLINE_HUB=hub,LIVE_QUOTES=Obj(current=lambda:{"CZCE.SR":{"code":good}}),DYNAMIC_QUOTE_LOCK=threading.Lock(),QUOTE_BATCH_CACHE={},
         historical_page=Mock(return_value=[{"time":1}]),exact_contract_quote=Mock(return_value={"code":good}),
         option_chain=Mock(return_value=[]),exact_option_quote=Mock(return_value={"code":"CZCE.SR701C5000"}))
exec(compile(ast.Module(body=[method],type_ignores=[]),"gateway_handler","exec"),g)
def request(path):
    obj=Obj(path=path,headers={},reply=Mock(),stream_bars=Mock())
    g["handle_get"](obj)
    return obj
read=Mock(return_value=[{"time":1}])
with patch.dict(sys.modules,{"local_history":Obj(read_history=read)}):
    obj=request("/v1/klines?symbol="+bad+"&period=900&count=200&local=1")
assert read.call_args.args==(good,900,200)
assert obj.reply.call_args.args[0]==200 and obj.reply.call_args.args[1]["symbol"]==bad
obj=request("/v1/stream/klines?symbol="+bad+"&period=900&count=200")
assert obj.stream_bars.call_args.args==(bad,900,200)
obj=request("/v1/cache/warm?symbol="+bad+"&symbol="+good)
assert obj.reply.call_args.args[0]==200 and hub.warm_symbols.call_args.args==([good],)
obj=request("/v1/history?symbol="+bad+"&period=900&before=100&count=200&depth=1100")
assert obj.reply.call_args.args[0]==200 and obj.reply.call_args.args[1]["symbol"]==bad
assert g["quote_symbol"](g["historical_page"].call_args.args[0])==good
request("/v1/quote?symbol="+bad)
assert g["exact_contract_quote"].call_args.args==(good,)
request("/v1/options?symbol="+bad)
assert g["option_chain"].call_args.args==(good,)
request("/v1/option-quote?symbol=CZCE.SR2701C5000&underlying="+bad)
assert g["exact_option_quote"].call_args.args==("CZCE.SR701C5000",good)
print("PASS HTTP history/local/SSE/warm/quote/options alias routing and K-line response identity",flush=True)
print("SUMMARY 9 passed 0 failed",flush=True)
