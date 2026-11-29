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
changes = [["    underlying = option_underlying_code(symbol)\n    return supported_product(contract_product(underlying or symbol))","    underlying = option_underlying_code(symbol)\n    exact = underlying or symbol\n    if exact.startswith(\"CZCE.\") and not re.fullmatch(r\"CZCE\\.[A-Z]+[0-9]{3}\", exact):\n        return False\n    return supported_product(contract_product(exact))"],["        self.sdk_sessions = 0\n        self.sdk_subscriptions = 0","        self.sdk_sessions = 0\n        self.sdk_subscriptions = 0\n        self.missing_symbols = {}"],["        key = (quote_symbol(symbol), period)\n        with self.condition:\n            if key not in self.entries:\n                if (self.max_series > 32","        key = (quote_symbol(symbol), period)\n        with self.condition:\n            if self._missing_locked(key[0]):\n                raise KlineCapacityError(\"kline_subscription_limit\")\n            if key not in self.entries:\n                if (self.max_series > 32"],["    def _publish_sdk(self, key, bars, generation, received_at=None):","    def _missing_locked(self, symbol):\n        now = time.monotonic()\n        for code, until in list(self.missing_symbols.items()):\n            if until <= now:\n                del self.missing_symbols[code]\n        return symbol in self.missing_symbols\n\n    def _drop_missing_symbol(self, exc):\n        # Match only the SDK explicit missing-single-symbol message. Never\n        # discard subscriptions because of transport, timeout or auth errors.\n        with self.condition:\n            symbols = {key[0] for key in self.entries}\n            for symbol in symbols:\n                if str(exc) != \"代码 %s 不存在, 请检查合约代码是否填写正确\" % [symbol]:\n                    continue\n                self._missing_locked(symbol)\n                if len(self.missing_symbols) >= self.max_series:\n                    del self.missing_symbols[min(self.missing_symbols, key=self.missing_symbols.get)]\n                self.missing_symbols[symbol] = time.monotonic() + 300\n                for key in list(self.entries):\n                    if key[0] == symbol:\n                        del self.entries[key]\n                        self.ready_generation.pop(key, None)\n                self.condition.notify_all()\n                print(\"QIHUI_KLINE_MISSING_SYMBOL\", symbol, flush=True)\n                return True\n        return False\n\n    def _publish_sdk(self, key, bars, generation, received_at=None):"],["            for symbol in dict.fromkeys(symbols):\n                added = False\n                for period in FAVORITE_WARM_PERIODS:\n                    if len(self.entries) >= limit:","            for symbol in dict.fromkeys(symbols):\n                if self._missing_locked(quote_symbol(symbol)):\n                    continue\n                added = False\n                for period in FAVORITE_WARM_PERIODS:\n                    if len(self.entries) >= limit:"],["                print(\"统一K线连接异常:\", type(exc).__name__, flush=True)\n","                self._drop_missing_symbol(exc)\n                print(\"统一K线连接异常:\", type(exc).__name__, flush=True)\n"]]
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
    nodes=[x for x in tree.body if isinstance(x,ast.FunctionDef) and x.name in ("contract_product","quote_symbol","option_underlying_code","supported_symbol")]
    base=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="SharedKlineHub")
    nodes += [x for x in base.body if isinstance(x,ast.FunctionDef) and x.name in ("_install_pending","release")]
    g=dict(re=re,json=json,os=os,threading=threading,math=__import__("math"),time=Obj(monotonic=time.monotonic,time=time.time,sleep=lambda _: (_ for _ in ()).throw(Halt())),AUTH_PATH="fake",open=lambda *a,**kw:io.StringIO('{"username":"fake","password":"fake"}'),TqAuth=Mock(),KLINE_HISTORY_LENGTH=1200,UNIFIED_MAX_SERIES=128,PERIODS={900},FAVORITE_WARM_PERIODS=(900,),supported_product=lambda p:p in ("CZCE.SR","DCE.m"),reclaim_sdk_memory=lambda _:None,KlineCapacityError=KlineCapacityError,favorite_warm_memory_ok=lambda:True)
    exec(compile(ast.Module(body=nodes,type_ignores=[]),"gateway_methods","exec"),g)
    g["SharedKlineHub"]=type("SharedKlineHub",(),{"_install_pending":g["_install_pending"],"release":g["release"]})
    cls=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="UnifiedKlineHub")
    exec(compile(ast.Module(body=[cls],type_ignores=[]),"gateway_unified","exec"),g)
    return g

def fixture(g):
    h=object.__new__(g["UnifiedKlineHub"])
    h.condition=threading.Condition()
    h.entries={(s,900):dict(listeners=0,waiters=0,used=0) for s in (good,bad,other)}
    h.ready_generation={}
    h.missing_symbols={}
    h.max_series=128
    h.generation=0
    h.connected=False
    h.error=None
    h.sdk_sessions=h.sdk_subscriptions=0
    h.start=lambda:None
    return h

def run_once(g,h):
    api=Mock()
    def serial(symbol,period,**kw):
        if symbol==bad:
            raise Exception(error)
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
assert not g["supported_symbol"](bad)
assert not g["supported_symbol"]("CZCE.SR2701C5000")
assert g["supported_symbol"](good) and g["supported_symbol"]("CZCE.SR701C5000")
assert g["supported_symbol"](other) and g["supported_symbol"]("CZCE.SR")
print("PASS valid symbols retained / malformed CZCE futures and options rejected",flush=True)
h=fixture(g)
first=run_once(g,h)
assert bad in first and (bad,900) not in h.entries and (good,900) in h.entries and (other,900) in h.entries
second=run_once(g,h)
assert set(second)=={good,other}
print("PASS missing contract removed; healthy contracts resubscribed",flush=True)
try:
    h.reserve(bad,900)
except KlineCapacityError:
    pass
else:
    raise AssertionError("quarantined symbol re-admitted")
assert h.warm_symbols([bad])==0
print("PASS repeat reserve and warm blocked",flush=True)
before=dict(h.entries)
assert not h._drop_missing_symbol(TimeoutError("network timeout"))
assert not h._drop_missing_symbol(Exception("permission denied"))
assert before==h.entries
print("PASS transient/permission errors do not discard contracts",flush=True)
h.missing_symbols[bad]=time.monotonic()-1
with h.condition:
    assert not h._missing_locked(bad)
print("PASS quarantine expires",flush=True)
print("SUMMARY 7 passed 0 failed",flush=True)
