"""Localhost-only controller. The only upstream connection is the existing read-only market stream."""
import hashlib,json,logging,math,os,subprocess,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request,build_opener,ProxyHandler,HTTPRedirectHandler
from engine import Desk,Error,DEFAULT_SPECS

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
        params=urlencode(dict(symbol=symbol,period=period,count=1500,intraday="false",delta="true"))
        req=Request("http://127.0.0.1:8765/v1/stream/klines?"+params,headers={"X-Qihui-Market-Access":self.key,"Accept-Encoding":"identity","Accept":"text/event-stream"})
        with build_opener(ProxyHandler({}),NoRedirect()).open(req,timeout=32) as res:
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
                    self.desk.observe(symbol,period,latest[0],closed,latest[4],latest[5],signal)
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
            if self.path!="/api/state":return self.out(404,{"error":"接口不存在"})
            return self.out(200,desk.state())
        def do_POST(self):
            if self.path not in {"/api/plans","/api/start","/api/pause","/api/terminate","/api/manual-close"}:return self.out(404,{"error":"接口不存在"})
            try:
                n=int(self.headers.get("Content-Length","0"))
                if not 2<=n<=12000 or self.headers.get_content_type()!="application/json":raise Error("请求格式不正确")
                payload=json.loads(self.rfile.read(n))
                if not isinstance(payload,dict):raise Error("请求格式不正确")
                verb=self.path.rsplit("/",1)[-1]
                if verb=="plans":result=desk.plan(payload)
                elif verb=="manual-close":result=desk.close_manually(payload.get("symbol"))
                elif payload:raise Error("操作不接受附加参数")
                else:result=desk.action(verb)
                self.out(200,result)
            except Error as e:self.out(422,{"error":str(e)})
            except (ValueError,TypeError,TimeoutError):self.out(400,{"error":"请求格式不正确"})
    class Web(ThreadingHTTPServer):daemon_threads=True
    return Web(("127.0.0.1",port),Handler)

if __name__=="__main__":
    specs=json.loads(os.environ.get("QH_PAPER_SPECS","null")) or DEFAULT_SPECS
    for symbol,spec in specs.items():
        if not isinstance(symbol,str) or set(spec)!={"tick","multiplier"} or any(type(v) not in (int,float) or not 0<v<100000 for v in spec.values()):raise Error("无效合约规格")
    desk=Desk(os.environ.get("QH_PAPER_STATE","paper-state.json"),specs)
    if os.environ.get("QH_PAPER_FEED")=="1":
        folder=os.environ.get("CREDENTIALS_DIRECTORY")
        key=(Path(folder)/"market-key").read_text().strip() if folder else os.environ.get("QIHUI_MARKET_ACCESS_KEY","")
        if not key:raise Error("没有只读行情凭据")
        feed=Feed(desk,key,os.environ.get("QH_PINE_ASSETS","/opt/qihui-backtest-pwa/pine"))
        threading.Thread(target=feed.run,daemon=True).start()
    handle(desk,int(os.environ.get("QH_PAPER_PORT","8097"))).serve_forever()
