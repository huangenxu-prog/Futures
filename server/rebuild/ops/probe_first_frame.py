#!/usr/bin/env python3
"""Read-only production market first-frame benchmark. No new subscription,
no SDK login, no restart, no secret output. Only probe SSE for ready keys."""
import hashlib
import http.client
import json
import os
from pathlib import Path
import statistics
import subprocess
import time
from urllib.parse import urlencode

UNIT = "qihui-rebuild-market.service"
PERIODS = (60, 300, 900, 1800, 3600, 7200, 86400)
PRODUCTS = ("CZCE.MA", "GFEX.lc", "SHFE.ag", "DCE.p", "DCE.m", "CFFEX.IM")
def pid():
    return int(subprocess.check_output(["systemctl","show",UNIT,"-p","MainPID","--value"],text=True).strip())
def runtime():
    p = pid()
    if p <= 0:
        raise RuntimeError("market_not_running")
    proc = Path("/proc") / str(p)
    env = dict(x.split(b"=",1) for x in (proc/"environ").read_bytes().split(b"\0") if b"=" in x)
    args = (proc/"cmdline").read_bytes().decode().strip("\0").split("\0")
    port = int(args[args.index("--port")+1])
    if port != 8765:
        raise RuntimeError("unexpected_port")
    app = Path(args[args.index("--app-dir")+1])
    data = (app/"market.py").read_bytes()
    blob = hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
    return p, port, env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii"), blob

def request(port,key,path,params=None,sse=False,conn=None):
    owned=conn is None
    if owned: conn=http.client.HTTPConnection("127.0.0.1",port,timeout=5)
    started=time.perf_counter()
    try:
        conn.request("GET",path+("?" + urlencode(params) if params else ""),headers={
            "X-Qihui-Market-Access":key,"Accept":"text/event-stream" if sse else "application/json",
            "Accept-Encoding":"identity"})
        r=conn.getresponse()
        header=(time.perf_counter()-started)*1000
        if r.status!=200:
            r.read()
            return {"status":r.status,"header_ms":round(header,2)},None
        if sse:
            # Complete SSE event, not merely response headers or first byte.
            lines=[]
            while True:
                line=r.readline(1024*1024)
                if not line: raise ValueError("incomplete_event")
                if line.startswith(b"data:"): lines.append(line[5:].strip())
                elif not line.strip() and lines: break
            raw=b"\n".join(lines)
        else:
            raw=r.read()
        delivered=(time.perf_counter()-started)*1000
        obj=json.loads(raw)
        decoded=(time.perf_counter()-started)*1000
        return {"status":200,"header_ms":round(header,2),"body_ms":round(delivered,2),
                "json_ms":round(decoded-delivered,2),"bytes":len(raw)},obj
    except Exception as exc:
        return {"error":type(exc).__name__},None
    finally:
        if owned:conn.close()

def window(obj,symbol,period):
    if not isinstance(obj,dict) or obj.get("symbol")!=symbol or obj.get("period")!=period:
        raise ValueError("wrong_identity")
    bars=obj.get("bars",[])
    stamps=[b["time"] for b in bars]
    if not stamps or stamps!=sorted(set(stamps)):
        raise ValueError("invalid_window")
    return bars

def summary(samples):
    if not samples:return {}
    s=sorted(samples)
    return {"n":len(s),"p50_ms":round(statistics.median(s),2),
            "p95_ms":round(s[max(0,(95*len(s)+99)//100-1)],2),"max_ms":round(s[-1],2)}

def main():
    p,port,key,blob=runtime()
    def get(path,params=None,sse=False,conn=None):
        return request(port,key,path,params,sse,conn)
    _,health=get("/health")
    _,board=get("/v1/main-contracts")
    if not isinstance(health,dict) or not isinstance(board,dict):
        raise RuntimeError("health_or_catalog_unavailable")
    print(json.dumps({"phase":"before","pid":p,"market_blob":blob,
        "kline_cache":health.get("kline_cache"),"quote_feed":health.get("quote_feed")}),flush=True)
    selected=[]
    for product in PRODUCTS:
        row=board.get(product)
        if isinstance(row,dict) and isinstance(row.get("code"),str):
            selected.append(row["code"])
    if not selected:raise RuntimeError("no_main_contracts")
    totals={"http":[],"sse":[],"history":[]}
    ready_by_period={str(n):{"ready":0,"checked":0} for n in PERIODS}
    mismatches=0
    for symbol in selected:
        for period in PERIODS:
            query={"symbol":symbol,"period":period,"count":200}
            timing,snapshot=get("/v1/klines",dict(query,local=1,ready_only=1))
            state=ready_by_period[str(period)]
            state["checked"]+=1
            row={"symbol":symbol,"period":period,"http":timing}
            if timing.get("status")==200:
                state["ready"]+=1
                try:
                    a=window(snapshot,symbol,period)
                    if snapshot.get("source")!="live":raise ValueError("not_live")
                    totals["http"].append(timing["body_ms"])
                    timing,b=get("/v1/stream/klines",query,sse=True)
                    row["sse"]=timing
                    if timing.get("status")==200:
                        b=window(b,symbol,period)
                        totals["sse"].append(timing["body_ms"])
                        x={v["time"]:v for v in a[:-1]}
                        y={v["time"]:v for v in b[:-1]}
                        common=x.keys() & y.keys()
                        row["closed_overlap"]=len(common)
                        row["closed_differences"]=sum(x[t]!=y[t] for t in common)
                        mismatches+=row["closed_differences"]
                        # Only query a known complete history page within
                        # the already-ready SDK window; no cold history request.
                        if len(b)>=100:
                            timing,h=get("/v1/history",dict(symbol=symbol,period=period,before=b[-20]["time"],count=50))
                            row["history"]=timing
                            if timing.get("status")==200:
                                h=window(h,symbol,period)
                                totals["history"].append(timing["body_ms"])
                                row["history_match"]=h==b[-70:-20]
                except (ValueError,KeyError,TypeError) as exc:
                    row["validation_error"]=str(exc)
            print(json.dumps(row),flush=True)
    _,final=get("/health")
    print(json.dumps({"phase":"summary","pid_unchanged":p==pid(),"ready_by_period":ready_by_period,
        "latency":{k:summary(v) for k,v in totals.items()},"closed_differences":mismatches,
        "kline_cache_after":final.get("kline_cache") if isinstance(final,dict) else None,
        "note":"local loopback only; ready-only misses are not cold-start timings; closed corrections may occur during live trading"}),flush=True)
if __name__=="__main__":
    try:main()
    except Exception as exc:
        print(json.dumps({"error":type(exc).__name__}),flush=True)
        raise SystemExit(1)
