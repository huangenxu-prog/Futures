"""Local/private server. No broker account, order route or external writes."""
import argparse
import json
import math
import re
from decimal import Decimal
import os
import subprocess
import threading
from datetime import date, datetime, time, timedelta
from zoneinfo import ZoneInfo
from collections import Counter
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from time import perf_counter
from urllib.request import Request, build_opener, HTTPRedirectHandler, ProxyHandler
from urllib.parse import urlencode, urlsplit, parse_qs

HERE=Path(__file__).resolve().parent
SYMBOL="DCE.v2705"
PERIOD=900
LIMIT=1500
MAX_BODY=320_000
LOCK=threading.BoundedSemaphore(1)

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*_args,**_kwargs):
        return None

def market_key():
    folder=os.environ.get("CREDENTIALS_DIRECTORY")
    if folder:
        return (Path(folder)/"market-key").read_text().strip()
    return os.environ.get("QIHUI_MARKET_ACCESS_KEY","")

PRODUCT=re.compile(r"(?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]{1,5}\Z")
CONTRACT=re.compile(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]{1,5})[0-9]{3,4}\Z")
PVC=dict(code=SYMBOL,priceTick=1.0,volumeMultiple=5,name="聚氯乙烯")
def request_market(path,params=None,accept="application/json"):
    token=market_key()
    if not token: raise ValueError("未配置只读天勤行情入口。")
    query="?"+urlencode(params) if params else ""
    req=Request("http://127.0.0.1:8765"+path+query,headers={
        "X-Qihui-Market-Access":token,"Accept-Encoding":"identity","Accept":accept})
    return build_opener(ProxyHandler({}),NoRedirect()).open(req,timeout=20)
def catalog(path,params=None):
    try:
        with request_market(path,params) as r:
            data=json.loads(r.read(1_500_001))
            if isinstance(data,list) and len(data)<=10000:return data
    except (OSError,ValueError):
        pass
    raise ValueError("天勤合约目录暂不可用。")
def products():
    return [dict(id=row["id"],name=str(row.get("name") or row["id"])[:80])
            for row in catalog("/v1/catalog") if isinstance(row,dict)
            and isinstance(row.get("id"),str) and PRODUCT.fullmatch(row["id"])]
def contracts(product):
    if not isinstance(product,str) or not PRODUCT.fullmatch(product):raise ValueError("品种代码无效。")
    out=[]
    for row in catalog("/v1/contracts",{"product":product}):
        if not isinstance(row,dict):continue
        code,tick,mult,month=(row.get(k) for k in ("code","priceTick","volumeMultiple","month"))
        m=CONTRACT.fullmatch(code) if isinstance(code,str) else None
        if not m or m.group(1)!=product or type(tick) not in (int,float) or not 0.000001<=tick<=10000 or type(mult) not in (int,float) or not 1<=mult<=100000 or int(mult)!=mult:continue
        if not isinstance(month,str) or not re.fullmatch(r"[0-9]{2}(0[1-9]|1[0-2])",month) or not month.endswith(code[len(product):]):continue
        out.append(dict(code=product+month,month=month,priceTick=tick,volumeMultiple=int(mult)))
    return sorted(out,key=lambda r:r["month"])
def symbol_spec(symbol):
    m=CONTRACT.fullmatch(symbol) if isinstance(symbol,str) else None
    if not m:raise ValueError("请选择有效的交割合约。")
    for row in contracts(m.group(1)):
        if row["code"]==symbol:return row
    raise ValueError("找不到这个交割月的合约规格，未运行回测。")
def load_gateway(symbol=SYMBOL):
    try:
        with request_market("/v1/stream/klines",dict(symbol=symbol,period=PERIOD,count=LIMIT,intraday="false",delta="true"),"text/event-stream") as res:
            total=0
            for _ in range(128):
                line=res.readline(MAX_BODY+1)
                total+=len(line)
                if not line or total>MAX_BODY*2:
                    break
                if not line.startswith(b"data:"):
                    continue
                frame=json.loads(line[5:])
                bars=frame.get("bars")
                if frame.get("symbol")!=symbol or frame.get("period")!=PERIOD or not isinstance(bars,list) or len(bars)<2:
                    continue
                # Exclude latest, whose close status is not guaranteed.
                return {"symbol":symbol,"period":PERIOD,"bars":[[b[k] for k in ("time","open","high","low","close","volume")] for b in bars[:-1]]}
    except (OSError, ValueError, KeyError, TypeError):
        raise ValueError("只读行情暂不可用，请稍后再试或上传样本。") from None
    raise ValueError("只读行情没有返回有效 K 线快照。")

def bars_for(payload):
    source=payload.get("source")
    symbol=payload.get("symbol",SYMBOL)
    spec=PVC
    if source=="upload":
        d=payload.get("dataset")
    elif source=="local":
        file=os.environ.get("QIHUI_BACKTEST_DATA")
        if not file:
            raise ValueError("没有配置本地样本，请上传行情文件。")
        with open(file,"rb") as f:
            d=json.loads(f.read(MAX_BODY+1))
    elif source=="gateway":
        if symbol!=SYMBOL:spec=symbol_spec(symbol)
        d=load_gateway(symbol)
    else:
        raise ValueError("请选择行情来源。")
    if not isinstance(d,dict) or d.get("symbol")!=symbol or d.get("period")!=PERIOD:
        raise ValueError("行情合约或周期与请求不一致。")
    if source!="gateway" and symbol!=SYMBOL:raise ValueError("非默认合约须从天勤只读行情获取规格和 K 线。")
    tick=spec["priceTick"]
    rs=d.get("bars")
    if not isinstance(rs,list) or not 102<=len(rs)<=LIMIT:
        raise ValueError("需要 102 到 1500 根按时间升序的 K 线。")
    last=0
    for r in rs:
        if not isinstance(r,list) or len(r)!=6 or any(type(x) not in (int,float) or not 0<=x<=10**15 for x in r):
            raise ValueError("K 线必须是 [秒级时间,开,高,低,收,量]。")
        t,o,h,l,c,v=r
        if type(t) is not int or not 1_600_000_000<=t<=1_990_000_000 or t%PERIOD or (last and t-last<PERIOD) or not 0<l<=min(o,c)<=max(o,c)<=h<=10000000 or int(v)!=v or any(abs(x/tick-round(x/tick))>0.00001 for x in (o,h,l,c)):
            raise ValueError("K 线时间、价格或成交量无效。")
        last=t
    return source,rs,spec

def ranged_int(params,key):
    v=params.get(key)
    if type(v) is not int or not 1<=v<=1000:
        raise ValueError("止盈、止损须为 1 至 1000 跳的整数。")
    return v

def prepare(payload, *, fit=None):
    import engine
    if not isinstance(payload,dict):
        raise ValueError("请求格式错误。")
    direction=payload.get("direction","both")
    if direction not in engine.DIRECTIONS:raise ValueError("交易方向必须是双向、只做多或只做空")
    start,end=[date.fromisoformat(payload[k]).isoformat() if isinstance(payload.get(k),str) and payload[k] else None for k in ("start","end")]
    if start and end and start>end:
        raise ValueError("开始日期不能晚于结束日期。")
    fee=payload.get("fee")
    if type(fee) not in (int,float) or not 0<=fee<=1000 or round(fee,2)!=fee:
        raise ValueError("手续费须为 0 至 1000 元，最多两位小数。")
    source,rows,spec=bars_for(payload)
    symbol=spec["code"]; tick=spec["priceTick"]; mult=spec["volumeMultiple"]
    dates=[engine.stamp(r[0])[:10] for r in rows]
    if start and (start<dates[0] or start>dates[-1]) or end and (end<dates[0] or end>dates[-1]):
        raise ValueError(f"所选日期超出本次历史数据范围（{dates[0]} 至 {dates[-1]}）。")
    start_i=next((i for i,d in enumerate(dates) if not start or d>=start),len(rows))
    end_i=next((i for i,d in enumerate(dates) if end and d>end),len(rows))
    if fit is not None:
        first, boundary, first_monday = fit
        start_i=next((i for i,r in enumerate(rows) if r[0]>=first.timestamp()),len(rows))
        end_i=next((i for i,r in enumerate(rows) if r[0]>=boundary.timestamp()),len(rows))
        starts=[session_time(first_monday+timedelta(weeks=w,days=-3),21).timestamp() for w in range(4)]
        weeks={max(w for w,t in enumerate(starts) if t<=r[0]) for r in rows[start_i:end_i]}
        if start_i<100 or weeks!={0,1,2,3}:
            raise ValueError("历史数据不足：需要完整覆盖四个交易周及至少 100 根预热 K 线。")
    eligible=max(start_i,100)
    if eligible+2>=end_i:
        raise ValueError("指标预热后可用 K 线太少。请扩大日期范围或提供更早的历史数据。")
    rows=rows[:end_i]
    raw=json.dumps({"bars":rows,"symbol":symbol,"tick":tick,"multiplier":mult},separators=(",",":"))
    result=subprocess.run(["node","signals.cjs"],input=raw,text=True,capture_output=True,cwd=HERE/"pine",timeout=22,check=True)
    signals={int(i):s for i,s in json.loads(result.stdout).items()}
    return source,rows,symbol,tick,mult,fee,direction,start_i,eligible,signals

def run(payload):
    import engine
    if not isinstance(payload,dict):raise ValueError("请求格式错误。")
    stop,target=[ranged_int(payload,key) for key in ("stop","target")]
    exit_mode=get_exit_mode(payload)
    source,rows,symbol,tick,mult,fee,direction,start_i,eligible,signals=prepare(payload)
    if min(r[3] for r in rows)<=stop*tick:raise ValueError("止损距离超出历史价格范围。")
    results=[engine.run(rows,signals,stop,target,fee,eligible,p,symbol=symbol,tick=tick,multiplier=mult,direction=direction,exit_mode=exit_mode) for p in (False,True)]
    relevant=set()
    for result in results:
        for t in result["trades"]:
            # Bound the chart to 16 bars around entry and exit, even for long holding periods.
            for center in (t["entry_bar"],t["exit_bar"]):
                relevant.update(range(max(0,center-3),min(len(rows),center+4)))
    return dict(exit_rule="stop-target-or-reverse-v1",exit_mode=exit_mode,direction=direction,symbol=symbol,period=PERIOD,tick=tick,multiplier=mult,source=source,bars=len(rows)-start_i,stop=stop,target=target,fee=fee,
                eligible_from=engine.stamp(rows[eligible][0]), start=engine.stamp(rows[start_i][0]),end=engine.stamp(rows[-1][0]),
                results=results,candles={str(i): rows[i][:5] for i in sorted(relevant)})

PARAM_GRID=((20,80),(20,120),(30,100),(30,150),(40,100),(40,150),
            (50,100),(50,150),(50,200),(70,150),(70,200))

def optimize(payload):
    import engine
    if not isinstance(payload,dict) or payload.get("source")!="gateway":raise ValueError("参数测算只支持天勤历史行情。")
    baseline=(50,100) if "stop" not in payload and "target" not in payload else tuple(ranged_int(payload,k) for k in ("stop","target"))
    _,rows,symbol,tick,mult,fee,direction,_,eligible,signals=prepare(payload)
    count=len(rows)-eligible
    pivot=eligible+int(count*.67)
    # Split at a date change nearest the target, and start the validation run flat.
    dates=[engine.stamp(r[0])[:10] for r in rows]
    boundaries=[i for i in range(eligible+300,len(rows)-150) if dates[i]!=dates[i-1]]
    cut=min(boundaries,key=lambda i:abs(i-pivot)) if boundaries else pivot
    out=dict(symbol=symbol,direction=direction,accepted=False,reason="",candidate=None,
             train_bars=cut-eligible,validation_bars=len(rows)-cut,
             validation_start=engine.stamp(rows[cut][0]),baseline_stop=baseline[0],baseline_target=baseline[1])
    def decline(reason):
        out["reason"]=reason
        return out
    if cut-eligible<300 or len(rows)-cut<150 or len(set(dates[eligible:cut]))<12 or len(set(dates[cut:]))<6:
        return decline("可用历史太短，暂不推荐。")
    if min(r[3] for r in rows)<=baseline[0]*tick:raise ValueError("基准止损超出历史价格范围。")
    elapsed=perf_counter()
    def both_paths(params, end, eligible_from):
        metrics=[]
        if min(r[3] for r in rows[:end])<=params[0]*tick:return []
        for high in (False,True):
            if perf_counter()-elapsed>20:raise RuntimeError("optimization time limit")
            sim=engine.run(rows[:end],signals,*params,fee,eligible_from,high,
                           symbol=symbol,tick=tick,multiplier=mult,direction=direction)
            value=peak=dd=0
            trades=sim["trades"]
            daily={}
            for trade in trades:
                stress_pnl=trade["net"]-2*tick*mult
                value+=stress_pnl;peak=max(peak,value);dd=max(dd,peak-value)
                d=dates[trade["exit_bar"]]
                daily[d]=daily.get(d,0)+stress_pnl
            metrics.append((value,dd,len(trades),len(daily),value-max(daily.values(),default=0),sim["net_CNY"]))
        return metrics
    # Include the current/natural reference; only training data rank candidates.
    candidates=[]
    for params in dict.fromkeys((baseline,*PARAM_GRID)):
        m=both_paths(params,cut,eligible)
        if m and all(x[0]>0 and x[2]>=12 and x[3]>=6 for x in m):
            candidates.append(((min(x[0] for x in m),-max(x[1] for x in m),params==baseline),params))
    if not candidates:return decline("筛选段没有交易笔数和扣费收益都达标的组合。")
    pick=max(candidates)[1]
    if pick==baseline:return decline("筛选段没有找到比当前基准更好的组合。")
    # Test just the preselected candidate and baseline; do not shop the validation data.
    trial=both_paths(pick,len(rows),cut);ref=both_paths(baseline,len(rows),cut)
    if not trial or not all(a[2]>=6 and a[3]>=4 and b[2]>=6 and a[4]>0 and a[0]>b[0] and a[1]<=b[1] for a,b in zip(trial,ref)):
        return decline("候选在后段验证未通过，暂不推荐。")
    out.update(accepted=True,reason="后段两种 K 线路径均通过。金额已扣手续费，并额外按开平各 1 跳扣减；未改变模拟成交价。",
               candidate=dict(stop=pick[0],target=pick[1],validation_net=round(min(a[0] for a in trial),2),
                              validation_drawdown=round(max(a[1] for a in trial),2),validation_trades=min(a[2] for a in trial),
                              baseline_net=round(min(a[0] for a in ref),2)))
    return out

GRID_TARGETS=(30,50,80,100,120,150,180,200,220,250,280,300)
GRID53=tuple((s,t) for s,m in ((20,30),(30,50),(40,80),(50,80),(60,80)) for t in GRID_TARGETS if t>=m)
assert len(GRID53)==len(set(GRID53))==53
GRID_TTL=1800
GRID_JOBS={}
GRID_GUARD=threading.Lock()

def grid53(payload, progress):
    import engine
    if not isinstance(payload,dict) or payload.get('source')!='gateway':
        raise ValueError('53 组测算只支持天勤历史行情。')
    baseline=(50,100) if 'stop' not in payload and 'target' not in payload else tuple(ranged_int(payload,k) for k in ('stop','target'))
    _,bars,symbol,tick,mult,fee,direction,_,eligible,signals=prepare(payload)
    if min(b[3] for b in bars)<=max(stop for stop,_ in GRID53)*tick:
        raise ValueError('历史价格不能覆盖全部 53 组的止损距离，未输出不完整排名。')
    dates=[engine.stamp(b[0])[:10] for b in bars]
    pivot=eligible+int((len(bars)-eligible)*.67)
    boundaries=[i for i in range(eligible+300,len(bars)-149) if dates[i]!=dates[i-1]]
    valid_split=bool(boundaries)
    cut=min(boundaries,key=lambda i:abs(i-pivot)) if valid_split else pivot
    valid_split=valid_split and len(set(dates[eligible:cut]))>=12 and len(set(dates[cut:]))>=6
    elapsed=perf_counter()
    friction=2*tick*mult
    timelines={}
    def simulate(pair,end,start):
        paths=[]
        if (end,start) not in timelines:
            timelines[end,start]=(bars[:end],{i:s for i,s in signals.items() if start<=i<end})
        window,labels=timelines[end,start]
        for high in (False,True):
            if perf_counter()-elapsed>125:raise RuntimeError('grid53 time limit')
            sim=engine.run(window,labels,*pair,fee,start,high,symbol=symbol,tick=tick,multiplier=mult,direction=direction)
            net=peak=dd=early=stress=stress_peak=stress_dd=0.0
            daily={}
            for trade in sim['trades']:
                n=trade['net']; i=trade['exit_bar']
                net+=n; peak=max(peak,net); dd=max(dd,peak-net)
                if i<cut:early+=n
                x=n-friction; stress+=x; stress_peak=max(stress_peak,stress); stress_dd=max(stress_dd,stress_peak-stress)
                daily[dates[i]]=daily.get(dates[i],0.0)+x
            paths.append(dict(net=net,dd=dd,n=sim['closed'],early=early,late=net-early,stress=stress,
                              stress_dd=stress_dd,days=len(daily),stress_ex_best=stress-max(daily.values(),default=0)))
        return paths
    rows=[]; training=[]
    for j,pair in enumerate(GRID53,1):
        paths=simulate(pair,len(bars),eligible)
        p=min(paths,key=lambda x:(x['net'],-x['dd']))
        rows.append(dict(stop=pair[0],target=pair[1],net=round(p['net'],2),drawdown=round(max(x['dd'] for x in paths),2),
                         trades=p['n'],early=round(p['early'],2),late=round(p['late'],2),stress=round(min(x['stress'] for x in paths),2),
                         pathdiff=round(abs(paths[0]['net']-paths[1]['net']),2)))
        if valid_split:
            train=simulate(pair,cut,eligible)
            if all(x['stress']>0 and x['n']>=12 and x['days']>=6 for x in train):
                training.append(((min(x['stress']-x['stress_dd'] for x in train),
                                  min(x['stress'] for x in train),pair==baseline,-pair[0],-pair[1]),pair))
        progress(j)
    rows.sort(key=lambda r:(-r['net'],r['drawdown'],r['stop'],r['target']))
    for j,r in enumerate(rows,1):r['rank']=j
    out=dict(symbol=symbol,direction=direction,rows=rows,candidate=None,reason='',train_bars=cut-eligible,
             validation_bars=len(bars)-cut,validation_start=engine.stamp(bars[cut][0]),
             baseline_stop=baseline[0],baseline_target=baseline[1],fee=fee,stress_ticks_per_side=1,segment_basis='full-run-exit-bar')
    def finish(reason):
        out['reason']=reason
        return out
    if not valid_split:return finish('历史不足以做独立后段验证，仅显示全区间排名。')
    if not training:return finish('筛选段没有组合同时通过交易笔数、交易日和扣费收益门槛。上方仍是完整测算的前 10。')
    pick=max(training)[1]
    if pick==baseline:return finish('筛选段最优组合就是当前基准，未建议替换。')
    if min(b[3] for b in bars)<=baseline[0]*tick:return finish('基准止损超出历史价格范围，无法独立对照。')
    trial=simulate(pick,len(bars),cut)
    ref=simulate(baseline,len(bars),cut)
    if not all(a['n']>=6 and a['days']>=4 and b['n']>=6 and a['stress_ex_best']>0
               and a['stress']>b['stress'] and a['stress_dd']<=b['stress_dd'] for a,b in zip(trial,ref)):
        return finish('筛选得到的候选未通过后段验证，不标推荐。')
    out['candidate']=dict(stop=pick[0],target=pick[1],validation_net=round(min(x['stress'] for x in trial),2),
                          validation_drawdown=round(max(x['stress_dd'] for x in trial),2),validation_trades=min(x['n'] for x in trial),
                          baseline_net=round(min(x['stress'] for x in ref),2))
    return finish('候选通过两种 K 线路径的后段验证。验证账面另扣开平各一跳。')

def grid_prune(now):
    for key,(state,finished) in list(GRID_JOBS.items()):
        if finished is not None and now-finished>=GRID_TTL:del GRID_JOBS[key]

def grid_status(key):
    if not isinstance(key,str) or not re.fullmatch(r'[0-9a-f]{32}',key):return None
    with GRID_GUARD:
        grid_prune(perf_counter())
        job=GRID_JOBS.get(key)
        return dict(job[0]) if job else None

def grid_start(payload):
    if not isinstance(payload,dict) or payload.get('source')!='gateway':
        raise ValueError('53 组测算只支持天勤历史行情。')
    return start_rank_job(lambda progress:grid53(payload,progress),len(GRID53))

def start_rank_job(runner,total):
    import secrets
    if not LOCK.acquire(blocking=False):return None
    key=secrets.token_hex(16)
    initial=dict(id=key,status='running',completed=0,total=total)
    with GRID_GUARD:
        grid_prune(perf_counter())
        while len(GRID_JOBS)>=16:del GRID_JOBS[next(iter(GRID_JOBS))]
        GRID_JOBS[key]=(dict(initial),None)
    def progress(n):
        with GRID_GUARD:GRID_JOBS[key][0]['completed']=n
    def worker():
        state=dict(status='failed',error='组合测算执行失败，没有生成完整结果。')
        try:
            result=runner(progress)
            state=dict(status='done',result=result)
        except ValueError as exc:
            if not isinstance(exc,json.JSONDecodeError):state['error']=str(exc)
        except Exception:
            import traceback
            traceback.print_exc()
        finally:
            with GRID_GUARD:
                st,_=GRID_JOBS[key]; st.update(state); GRID_JOBS[key]=(st,perf_counter())
                LOCK.release()
    try:
        threading.Thread(target=worker,daemon=True,name='grid53-worker').start()
    except RuntimeError:
        with GRID_GUARD:del GRID_JOBS[key]
        LOCK.release()
        raise
    return initial

FIT_TZ=ZoneInfo("Asia/Shanghai")
FITS={}

def get_exit_mode(payload):
    import engine
    mode=payload.get("exit_mode","reverse")
    if mode not in engine.EXIT_MODES:raise ValueError("退出模式无效。")
    return mode

def session_time(day,hour):
    return datetime.combine(day,time(hour),tzinfo=FIT_TZ)

def fit_window(value, now=None):
    now=now or datetime.now(FIT_TZ)
    if value is not None and not isinstance(value,str):
        raise ValueError("开始日期无效。")
    requested=date.fromisoformat(value) if value else None
    use_now=requested is None or requested>now.date()
    anchor=now.date() if use_now else requested
    monday=anchor-timedelta(days=anchor.weekday())
    # Only complete trading weeks strictly before an explicit evaluation date.
    friday=monday+timedelta(days=4)
    if anchor>friday or (use_now and now>=session_time(friday,15)):
        monday+=timedelta(weeks=1)
    first_monday=monday-timedelta(weeks=4)
    return session_time(first_monday-timedelta(days=3),21), session_time(monday-timedelta(days=3),15), first_monday

def label_excursions(bars, signals, eligible, direction, tick):
    selected={"both":(-1,1),"long":(1,),"short":(-1,)}[direction]
    entry=None
    for i in range(eligible+1,len(bars)):
        price=bars[i][1]
        sign=signals.get(i-1)
        if entry is not None and sign in (-1,1) and sign!=entry[0]:
            side,initial,high,low=entry
            # Measure only through the bar that confirmed the opposite label.
            # The next open and its wick belong to the next leg.
            favorable,adverse=(high-initial,initial-low) if side==1 else (initial-low,high-initial)
            if side in selected:yield round(favorable/tick),round(adverse/tick)
            entry=None
        if entry is None and sign in (-1,1):entry=(sign,price,price,price)
        if entry is not None:
            side,initial,high,low=entry
            entry=(side,initial,max(high,bars[i][2]),min(low,bars[i][3]))
    # The final confirmed label can end a leg without a next open. It cannot
    # open a new leg; an unclosed final leg never enters the distribution.
    if entry is not None and signals.get(len(bars)-1)==-entry[0]:
        side,initial,high,low=entry
        favorable,adverse=(high-initial,initial-low) if side==1 else (initial-low,high-initial)
        if side in selected:yield round(favorable/tick),round(adverse/tick)

def excursion_candidates(values,current,limit):
    ordered=sorted(values)
    picks={max(1,min(limit,ordered[math.ceil(len(ordered)*q)-1])) for q in (.25,.5,.75,.9)} if ordered else set()
    if ordered:
        center=max(1,min(limit,ordered[math.ceil(len(ordered)*.5)-1]))
        step=max(1,round(center*.10))
        picks.update((max(1,center-step),min(limit,center+step)))
    if current is not None:picks.add(current)
    return sorted(picks)

def distribution(payload):
    import secrets
    if not isinstance(payload,dict) or payload.get("source")!="gateway":
        raise ValueError("分布仅支持天勤历史行情。")
    fit=fit_window(payload.get("start"))
    first,boundary,_=fit
    requested={k:ranged_int(payload,k) if k in payload else None for k in ("stop","target")}
    prepared=prepare({k:v for k,v in payload.items() if k not in ("start","end")},fit=fit)
    _,bars,symbol,tick,mult,fee,direction,start_i,eligible,signals=prepared
    legs=list(label_excursions(bars,signals,eligible,direction,tick))
    if not legs:raise ValueError("拟合窗口内没有符合所选方向的完整信号段。")
    adverse=Counter(a for _,a in legs); favorable=Counter(f for f,_ in legs)
    stop_cap=min(1000,math.ceil(min(b[3] for b in bars)/tick)-1)
    if stop_cap<1 or (requested["stop"] is not None and requested["stop"]>stop_cap):
        raise ValueError("当前止损超出拟合期价格范围。")
    stops=excursion_candidates([a for _,a in legs],requested["stop"],stop_cap)
    targets=excursion_candidates([f for f,_ in legs],requested["target"],1000)
    key=secrets.token_hex(16)
    start=first.isoformat(); end=boundary.isoformat()
    with GRID_GUARD:
        now=perf_counter()
        for k in tuple(FITS):
            if FITS[k][0]<=now:del FITS[k]
        while len(FITS)>=8:del FITS[next(iter(FITS))]
        FITS[key]=(now+GRID_TTL,prepared,tuple(stops),tuple(targets),start,end,requested["stop"],requested["target"])
    bands=sorted({20,30,40,50,60,80,100,120,150,180,200,*stops,*targets})
    return dict(id=key,symbol=symbol,direction=direction,start=start,end=end,sample_count=len(legs),
                rows=[dict(ticks=n,favorable=sum(c for a,c in favorable.items() if a>=n),
                           adverse=sum(c for a,c in adverse.items() if a>=n)) for n in bands],
                stop_candidates=stops,target_candidates=targets)

def rank_distribution(fit,mode,progress):
    import engine
    _,prepared,stops,targets,start,end,baseline_stop,baseline_target=fit
    _,bars,symbol,tick,mult,fee,direction,_,eligible,signals=prepared
    began=perf_counter(); cut=(eligible+len(bars))//2; out=[]
    def metrics(stop,target,high):
        if perf_counter()-began>150:raise RuntimeError("distribution rank time limit")
        sim=engine.run(bars,signals,stop,target,fee,eligible,high,symbol=symbol,tick=tick,multiplier=mult,
                       direction=direction,exit_mode=mode)
        net=peak=dd=early=0.0
        for t in sim["trades"]:
            net+=t["net"]; peak=max(peak,net); dd=max(dd,peak-net)
            if t["exit_bar"]<cut:early+=t["net"]
        return net,dd,early,sim["closed"],net-2*tick*mult*sim["closed"]
    for stop in stops:
        for target in targets:
            paths=[metrics(stop,target,high) for high in (False,True)]
            net,_,early,n,_=min(paths,key=lambda r:(r[0],-r[1]))
            out.append(dict(stop=stop,target=target,net=round(net,2),drawdown=round(max(p[1] for p in paths),2),
                            trades=n,early=round(early,2),late=round(net-early,2),
                            stress=round(min(p[4] for p in paths),2),pathdiff=round(abs(paths[0][0]-paths[1][0]),2)))
            progress(len(out))
    out.sort(key=lambda r:(-r["stress"],r["drawdown"],-r["net"],r["stop"],r["target"]))
    for n,r in enumerate(out,1):r["rank"]=n
    return dict(symbol=symbol,direction=direction,exit_mode=mode,rows=out,candidate=None,
                reason="按拟合期每边加 1 跳后的净盈亏排序；回撤为已平仓回撤。没有样本外验证，不推荐参数。",
                start=start,end=end,train_bars=len(bars)-eligible,validation_bars=0,validation_start="",fee=fee,baseline_stop=baseline_stop,baseline_target=baseline_target,accepted=False)

def distribution_rank_start(payload):
    if not isinstance(payload,dict):raise ValueError("请求格式错误。")
    key=payload.get("id")
    if not isinstance(key,str) or not re.fullmatch(r"[0-9a-f]{32}",key):
        raise ValueError("分布标识无效。")
    mode=get_exit_mode(payload)
    with GRID_GUARD:
        fit=FITS.get(key)
        if fit is None or fit[0]<=perf_counter():
            FITS.pop(key,None)
            raise ValueError("分布已过期，请重新计算。")
    return start_rank_job(lambda progress:rank_distribution(fit,mode,progress),len(fit[2])*len(fit[3]))


class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kwargs):
        super().__init__(*args,directory=str(HERE/"web"),**kwargs)
    def response(self,status,obj):
        b=json.dumps(obj,ensure_ascii=False,allow_nan=False,separators=(",",":")).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("Content-Length",str(len(b)))
        self.end_headers()
        self.wfile.write(b)
    def do_GET(self):
        path=urlsplit(self.path)
        if path.path=="/api/grid53/status":
            try:key=parse_qs(path.query,max_num_fields=1).get("id",[""])[0]
            except ValueError:key=""
            state=grid_status(key)
            return self.response(200,state) if state is not None else self.response(404,{"error":"测算任务不存在或已过期。"})
        if path.path in ("/api/products","/api/contracts"):
            try:
                if path.path=="/api/products":data=products()
                else:data=contracts(parse_qs(path.query,max_num_fields=2).get("product",[""])[0])
                return self.response(200,data)
            except ValueError as e:return self.response(422,{"error":str(e)})
        if self.path=="/api/config":
            from engine import DIRECTIONS
            self.response(200,{"exit_rule":"stop-target-or-reverse-v1","supported_directions":list(DIRECTIONS),"optimizer_v1":True,"grid53_v1":True,"distribution_v1":True,"supported_exit_modes":["fixed","exit_only","reverse"],"local":bool(os.environ.get("QIHUI_BACKTEST_DATA")),"gateway":bool(market_key())})
        else:
            super().do_GET()
    def do_POST(self):
        if self.path not in {"/api/backtest","/api/optimize","/api/grid53/start","/api/distribution","/api/distribution/rank/start"}:
            return self.response(404,{"error":"接口不存在。"})
        if self.headers.get_content_type()!="application/json":
            return self.response(415,{"error":"请求须为 JSON。"})
        try:
            size=int(self.headers.get("Content-Length","0"))
        except ValueError:
            return self.response(400,{"error":"请求长度无效。"})
        if not 1<=size<=MAX_BODY:
            return self.response(413,{"error":"请求太大或没有数据。"})
        if self.path in ("/api/grid53/start","/api/distribution/rank/start"):
            try:
                self.connection.settimeout(12)
                params=json.loads(self.rfile.read(size))
                result=(grid_start if self.path=="/api/grid53/start" else distribution_rank_start)(params)
            except (ValueError,TimeoutError) as exc:
                detail=str(exc) if isinstance(exc,ValueError) and not isinstance(exc,json.JSONDecodeError) else "回测输入无效。"
                return self.response(422,{"error":detail})
            except RuntimeError:
                return self.response(500,{"error":"无法启动测算任务。"})
            if result is None:return self.response(429,{"error":"已有回测正在运行，请稍后重试。"})
            return self.response(202,result)
        if not LOCK.acquire(blocking=False):
            return self.response(429,{"error":"已有回测正在运行，请稍后重试。"})
        try:
            t=perf_counter()
            self.connection.settimeout(12)
            params=json.loads(self.rfile.read(size))
            output={"/api/optimize":optimize,"/api/backtest":run,"/api/distribution":distribution}[self.path](params)
            output["runtime_ms"]=round((perf_counter()-t)*1000)
            self.response(200,output)
        except (ValueError,TimeoutError) as e:
            self.response(422,{"error":"回测输入无效。" if isinstance(e,(TimeoutError,json.JSONDecodeError)) else str(e)})
        except (subprocess.SubprocessError,AssertionError,RuntimeError):
            self.response(500,{"error":"回测执行失败，没有生成有效结果。"})
        finally:
            LOCK.release()

if __name__=="__main__":
    ap=argparse.ArgumentParser()
    ap.add_argument("--port",type=int,default=8096)
    a=ap.parse_args()
    ThreadingHTTPServer(("127.0.0.1",a.port),Handler).serve_forever()
