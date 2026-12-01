#!/usr/bin/env python3
"""Bounded loopback startup latency audit. At most one new SDK series."""
import hashlib
import http.client
import json
from pathlib import Path
import subprocess
import time
from urllib.parse import urlencode

UNIT="qihui-rebuild-market.service"
SYMBOL="CZCE.MA701"
PERIODS=(900,300,1800,3600,7200,86400,60)

def emit(tag,obj):
    print(tag,json.dumps(obj,ensure_ascii=False,separators=(",",":")),flush=True)

def pid():
    return int(subprocess.check_output(["systemctl","show",UNIT,"-p","MainPID","--value"],text=True).strip())

def main():
    p=pid()
    assert p>0
    proc=Path("/proc")/str(p)
    env=(proc/"environ").read_bytes().split(b"\0")
    prefix=b"QIHUI_MARKET_ACCESS_KEY="
    key=next(x[len(prefix):].decode("ascii") for x in env if x.startswith(prefix))
    del env
    args=(proc/"cmdline").read_bytes().decode().split("\0")
    assert args[args.index("--port")+1]=="8765"
    source=Path(args[args.index("--app-dir")+1])/"market.py"
    emit("RUNTIME",{"pid":p,"sha256":hashlib.sha256(source.read_bytes()).hexdigest()})

    def req(path,params=None,sse=False):
        conn=http.client.HTTPConnection("127.0.0.1",8765,timeout=8)
        start=time.monotonic()
        try:
            conn.request("GET",path+("?" + urlencode(params) if params else ""),headers={
                "X-Qihui-Market-Access":key,"Accept":"text/event-stream" if sse else "application/json",
                "Accept-Encoding":"identity"})
            r=conn.getresponse()
            header=round((time.monotonic()-start)*1000,2)
            if sse and r.status==200:
                lines=[]
                while True:
                    line=r.readline(1024*1024)
                    if not line: raise EOFError()
                    if line.startswith(b"data:"): lines.append(line[5:].strip())
                    elif not line.strip() and lines: break
                raw=b"\n".join(lines)
            else:
                raw=r.read()
            complete=round((time.monotonic()-start)*1000,2)
            data=json.loads(raw)
            return {"status":r.status,"header_ms":header,"body_ms":complete,"bytes":len(raw)},data
        except Exception as e:
            return {"error":type(e).__name__,"elapsed_ms":round((time.monotonic()-start)*1000,2)},None
        finally:
            conn.close()

    def query(period):
        return dict(symbol=SYMBOL,period=period,count=200)

    def valid(data,period):
        return isinstance(data,dict) and data.get("symbol")==SYMBOL and data.get("period")==period and bool(data.get("bars"))

    _,h=req("/health")
    before=h["kline_cache"]
    emit("BEFORE",before)
    hot=[]
    cold=[]
    for period in PERIODS:
        timing,data=req("/v1/klines",dict(query(period),local=1,ready_only=1))
        emit("READY_ONLY",dict(period=period,**timing))
        if timing.get("status")==200 and valid(data,period):
            hot.append(period)
        elif timing.get("status")==503:
            cold.append(period)
    if hot:
        period=hot[0]
        for _ in range(3):
            timing,data=req("/v1/stream/klines",query(period),True)
            emit("HOT_FIRST",dict(period=period,valid=valid(data,period),**timing))
    else:
        emit("NO_HOT",{})
    if cold:
        # Only one new subscription; retries reuse that same series.
        period=cold[0]
        start=time.monotonic()
        delay=1
        for attempt in range(1,5):
            timing,data=req("/v1/stream/klines",query(period),True)
            success=timing.get("status")==200 and valid(data,period)
            emit("COLD_ATTEMPT",dict(period=period,attempt=attempt,
                total_ms=round((time.monotonic()-start)*1000,2),valid=success,**timing))
            if success:
                timing,data=req("/v1/stream/klines",query(period),True)
                emit("SAME_SERIES_REOPEN",dict(period=period,valid=valid(data,period),**timing))
                break
            if attempt<4:
                time.sleep(delay)
                delay*=2
    else:
        emit("NO_COLD",{})
    _,h=req("/health")
    emit("AFTER",{"same_pid":pid()==p,"kline_cache":h.get("kline_cache") if h else None})

if __name__=="__main__":
    try:
        main()
    except Exception as e:
        emit("ERROR",{"type":type(e).__name__})
