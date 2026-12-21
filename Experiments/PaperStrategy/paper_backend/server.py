"""Localhost-only controller. The only upstream connection is the existing read-only market stream."""
import hashlib,json,logging,math,os,re,subprocess,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlencode,urlsplit,parse_qs
from urllib.request import Request,build_opener,ProxyHandler,HTTPRedirectHandler
from engine import Desk,Error

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None

PIN={"pinets.js":"0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259","brt.pine":"3a8e1561ca6a0ba478b219ab35f1cd290c8a53ee22d040e0ae5f1c0863f086d3","offline-runtime.js":"377885dee386ed598ab5608175d57350e83f5497f22a6942c648853b290563a9"}
HERE=Path(__file__).resolve().parent
MAX=950_000

def bar(b):
    row=[b[k] for k in ("time","open","high","low","close","volume")]
    t,o,h,l,c,v=row
    if type(t) is not int or not 1_600_000_000<=t<=1_990_000_000 or any(type(x) not in (int,float) or not math.isfinite(x) for x in row[1:]) or not 0<l<=min(o,c)<=max(o,c)<=h or v<0:raise Error("行情格式无效")
    return row

# Exact delivery-month lookup through the same official catalogue used by historical replay.
CONTRACT=re.compile(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]{1,5})([0-9]{2}(?:0[1-9]|1[0-2]))")
def market_get(key,path,params,accept,timeout):
    req=Request("http://127.0.0.1:8765"+path+"?"+urlencode(params),headers={
        "X-Qihui-Market-Access":key,"Accept-Encoding":"identity","Accept":accept})
    return build_opener(ProxyHandler({}),NoRedirect()).open(req,timeout=timeout)

def contract_spec(key,symbol,fetch=market_get):
    m=CONTRACT.fullmatch(symbol) if isinstance(symbol,str) else None
    if not m:raise Error("请选择具体交割月份，不支持主连代码")
    product,month=m.groups()
    try:
        with fetch(key,"/v1/contracts",{"product":product},"application/json",4) as res:
            data=json.loads(res.read(1500001))
        if not isinstance(data,list) or len(data)>10000:raise ValueError()
    except (OSError,ValueError,TypeError):
        raise Error("天勤合约目录暂不可用，未启用此合约") from None
    codes={symbol,product+month[-3:]} if product.startswith("CZCE.") else {symbol}
    specs=set()
    for row in data:
        if not isinstance(row,dict) or not isinstance(row.get("code"),str) or row["code"] not in codes or row.get("month")!=month:continue
        tick,mult=row.get("priceTick"),row.get("volumeMultiple")
        if type(tick) in (int,float) and 0.000001<=tick<=10000 and type(mult) in (int,float) and 1<=mult<=100000 and int(mult)==mult:
            specs.add((tick,int(mult)))
    if len(specs)!=1:raise Error("找不到此交割月唯一有效的合约规格")
    tick,mult=specs.pop()
    return {"tick":tick,"multiplier":mult}

class Feed:
    def __init__(self,desk,key,assets):
        self.desk=desk;self.key=key;self.assets=Path(assets)
        for name,h in PIN.items():
            if hashlib.sha256((self.assets/name).read_bytes()).hexdigest()!=h:raise Error("固定 BRT 资源校验未通过")

    def brt(self,rows,symbol,period):
        spec=self.desk.specs[symbol]
        payload=dict(symbol=symbol,period=period,tick=spec["tick"],pointvalue=spec["multiplier"],bars=rows)
        raw=subprocess.check_output(["node",str(HERE/"signals.cjs"),str(self.assets)],input=json.dumps(payload).encode(),stderr=subprocess.DEVNULL,cwd=HERE,timeout=16)
        signal=json.loads(raw)["signal"]
        if type(signal) is not int or signal not in (-1,0,1):raise Error("策略输出无效")
        return signal

    def frames(self,symbol,period,stop):
        params=dict(symbol=symbol,period=period,count=1500,intraday="false",delta="true")
        with market_get(self.key,"/v1/stream/klines",params,"text/event-stream",32) as res:
            while not stop.is_set():
                line=res.readline(MAX+1)
                if not line or len(line)>MAX:return
                if not line.startswith(b"data:"):continue
                part=json.loads(line[5:])
                if part.get("symbol")==symbol and part.get("period")==period:yield part

    def watch(self,symbol,period,stop):
        while not stop.is_set():
            self.desk.invalidate_market(symbol)
            rows=[];confirmed_at=None
            try:
                for part in self.frames(symbol,period,stop):
                    if stop.is_set():break
                    signal=0
                    if isinstance(part.get("bars"),list):
                        rows=[bar(b) for b in part["bars"]]
                        if not 110<=len(rows)<=1500 or any(y[0]<=x[0] for x,y in zip(rows,rows[1:])):raise Error("历史快照无效")
                        # Snapshot seeds history only; first use/reconnect never replays a signal.
                        confirmed_at=rows[-2][0]
                        continue
                    if not rows or "bar" not in part:continue
                    latest=bar(part["bar"])
                    if latest[0]<rows[-1][0]:continue
                    previous=rows[-1] if latest[0]==rows[-1][0] else None
                    new_low=latest[3] if previous is None or latest[3]<previous[3] else None
                    new_high=latest[2] if previous is None or latest[2]>previous[2] else None
                    if latest[0]==rows[-1][0]:
                        rows[-1]=latest
                    else:
                        rows=(rows+[latest])[-1500:]
                    closed=rows[-2][0]
                    if not 0<=self.desk.clock()-latest[0]<period+90:
                        confirmed_at=closed
                        continue
                    if closed!=confirmed_at:
                        signal=self.brt(rows[:-1],symbol,period)
                        confirmed_at=closed
                    self.desk.observe(symbol,period,latest[0],closed,latest[4],latest[5],signal,new_low=new_low,new_high=new_high,bar_price_range=(latest[3],latest[2]))
            except Exception as e:logging.warning("read-only feed unavailable for %s: %s",symbol,type(e).__name__)
            finally:self.desk.invalidate_market(symbol)
            stop.wait(4)

    def run(self):
        workers={}
        while True:
            desired={(p["symbol"],p["period"]) for p in self.desk.watch_plans()}
            for key,(stop,thread) in list(workers.items()):
                if key not in desired:stop.set()
                if not thread.is_alive():workers.pop(key)
            for key in desired-workers.keys():
                if any(k[0]==key[0] for k in workers):continue
                stop=threading.Event();thread=threading.Thread(target=self.watch,args=(*key,stop),daemon=True)
                workers[key]=(stop,thread);thread.start()
            time.sleep(1)

def handle(desk,port=8097):
    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup();self.request.settimeout(15)
        def out(self,code,value):
            wire=json.dumps(value,ensure_ascii=False,allow_nan=False,separators=(",",":")).encode()
            self.send_response(code);self.send_header("Content-Type","application/json; charset=utf-8");self.send_header("Cache-Control","no-store");self.send_header("Content-Length",str(len(wire)));self.end_headers();self.wfile.write(wire)
        def do_GET(self):
            if self.path=="/api/state":return self.out(200,desk.state())
            try:
                url=urlsplit(self.path)
                if url.path!="/api/closed-trades":return self.out(404,{"error":"接口不存在"})
                query=parse_qs(url.query,keep_blank_values=True,max_num_fields=2)
                if any(k not in {"symbol","before"} or len(v)!=1 for k,v in query.items()):raise ValueError()
                symbol=query.get("symbol",[None])[0]
                raw=query.get("before",[None])[0]
                if symbol is not None and not CONTRACT.fullmatch(symbol):raise ValueError()
                if raw is not None and (not symbol or not re.fullmatch(r"[0-9]{1,12}",raw)):raise ValueError()
                return self.out(200,desk.closed_trades(symbol,int(raw) if raw is not None else None))
            except ValueError:
                return self.out(400,{"error":"合约或翻页参数无效"})
        def do_POST(self):
            path,_,required=self.path.partition("?")
            if required and (sorted(required.split("&")) not in (["require_direction=1"],["require_exit_mode=1"],["require_direction=1","require_exit_mode=1"]) or path not in {"/api/plan-batch","/api/start","/api/start-contract","/api/resume-contract"}):return self.out(404,{"error":"接口不存在"})
            if path not in {"/api/plans","/api/plan-batch","/api/start","/api/pause","/api/terminate","/api/terminate-contract","/api/start-contract","/api/remove-contract","/api/pause-contract","/api/resume-contract","/api/manual-close"}:return self.out(404,{"error":"接口不存在"})
            try:
                n=int(self.headers.get("Content-Length","0"))
                if not 2<=n<=12000 or self.headers.get_content_type()!="application/json":raise Error("请求格式不正确")
                payload=json.loads(self.rfile.read(n))
                if not isinstance(payload,dict):raise Error("请求格式不正确")
                verb=path.rsplit("/",1)[-1]
                if verb=="plans":result=desk.plan(payload)
                elif verb=="plan-batch":result=desk.plan_batch(payload.get("plans"))
                elif verb=="start-contract":result=desk.start_contract(payload)
                elif verb=="remove-contract":result=desk.remove_contract(payload.get("symbol"))
                elif verb in ("pause-contract","resume-contract"):result=desk.pause_contract(payload.get("symbol"),verb=="pause-contract")
                elif verb=="terminate-contract":result=desk.terminate_contract(payload.get("symbol"))
                elif verb=="manual-close":result=desk.close_manually(payload.get("symbol"))
                elif payload:raise Error("操作不接受附加参数")
                else:result=desk.action(verb)
                self.out(200,result)
            except Error as e:self.out(422,{"error":str(e)})
            except (ValueError,TypeError,TimeoutError):self.out(400,{"error":"请求格式不正确"})
    class Web(ThreadingHTTPServer):daemon_threads=True
    return Web(("127.0.0.1",port),Handler)

if __name__=="__main__":
    state=os.environ.get("QH_PAPER_STATE","paper-state.json")
    if os.environ.get("QH_PAPER_FEED")=="1":
        folder=os.environ.get("CREDENTIALS_DIRECTORY")
        key=(Path(folder)/"market-key").read_text().strip() if folder else os.environ.get("QIHUI_MARKET_ACCESS_KEY","")
        if not key:raise Error("没有只读行情凭据")
        desk=Desk(state,resolve=lambda symbol:contract_spec(key,symbol))
        feed=Feed(desk,key,os.environ.get("QH_PINE_ASSETS","/opt/qihui-backtest-pwa/pine"))
        threading.Thread(target=feed.run,daemon=True).start()
    else:
        desk=Desk(state,specs={},resolve=lambda _symbol: None)
    handle(desk,int(os.environ.get("QH_PAPER_PORT","8097"))).serve_forever()
