#!/usr/bin/env python3
"""Synthetic Backtrader acceptance; no market subscription or trading orders."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import urllib.error
import urllib.request

def fixture():
    closes = [100, 100, 103, 106, 110, 109, 109]
    bars = [dict(time=1700000000+i*60,open=c,high=c+1,low=c-1,close=c,volume=10)
            for i,c in enumerate(closes)]
    return dict(bars=bars, signals=[dict(long=i==1) for i in range(len(bars))],
                parameters=dict(initial=10000,multiplier=10,tick=1,marginRate=.1,
                                feePerSide=2,slippageTicks=0,lots=1,stopRisk=100,
                                targetR=0,ignoreMargin=True),startIndex=1)

def validate(result):
    if result.get("engine") != "Backtrader" or abs(result["final"]-10056)>1e-7:
        raise RuntimeError("backtest fixture mismatch")

def offline(worker,body):
    env={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONUTF8":"1",
         "OPENBLAS_NUM_THREADS":"1","OMP_NUM_THREADS":"1","MKL_NUM_THREADS":"1"}
    r=subprocess.run([sys.executable,str(Path(worker).resolve())],input=body,
                     stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=env,timeout=30,check=True)
    validate(json.loads(r.stdout))

def http(port,body):
    key=os.environ["QIHUI_MARKET_ACCESS_KEY"]
    url=f"http://127.0.0.1:{port}/v1/backtest/run"
    def request(data,auth):
        headers={"Content-Type":"application/json"}
        if auth: headers["X-Qihui-Market-Access"]=key
        try:
            with urllib.request.urlopen(urllib.request.Request(url,data=data,headers=headers),timeout=125) as r:
                return r.status,json.load(r)
        except urllib.error.HTTPError as exc:
            return exc.code,None
    status,_=request(body,False)
    if status!=403: raise RuntimeError(f"unexpected unauthenticated status {status}")
    status,result=request(body,True)
    if status!=200: raise RuntimeError(f"backtest HTTP {status}")
    validate(result)
    status,_=request(b"{}",True)
    if status!=422: raise RuntimeError(f"unexpected invalid payload status {status}")

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline-worker")
    parser.add_argument("--port",type=int,default=18765)
    args=parser.parse_args()
    body=json.dumps(fixture(),separators=(",",":")).encode()
    if args.offline_worker: offline(args.offline_worker,body)
    else: http(args.port,body)
    print("BACKTRADER_ACCEPTANCE_OK final=10056")
