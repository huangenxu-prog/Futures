#!/usr/bin/env python3
"""Deploy only the verified option adapter; no client or trade service changes."""
import fcntl
import hashlib
import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path
from urllib.parse import urlencode

UNIT = "qihui-rebuild-market.service"
TRADE = "qihui-trade.service"
BASES = {"57c59fbd52577411b76b63edccd1b3b675ec09cd","b5e8084f66c119519ed5de151f420bd13e92960b"}
TARGET = "a9f41a49697e8c1787ec9269322a2e0d36546403"
CANDIDATE = "\"\"\"Official TqSdk option discovery and asynchronous quote adapter.\n\nDemand-driven option subscriptions with generous session capacity.\nProtect existing work on measured memory pressure; no order operations.\n\"\"\"\nimport asyncio\nimport logging\nimport os\nimport re\nfrom pathlib import Path\n\nfrom quotes import finite\n\nDEFAULT_OPTION_CHAIN_CAPACITY = 1024\nMAX_OPTION_CHAIN_CAPACITY = 4096\nDEFAULT_MEMORY_RESERVE_MIB = 512\nOPTION_MEMORY_ENV = \"QIHUI_MARKET_OPTION_MEMORY_RESERVE_MIB\"\nLOG = logging.getLogger(\"uvicorn.error\")\nOPTION_CAPACITY_ENV = \"QIHUI_MARKET_MAX_OPTION_CHAINS\"\n\ndef available_memory_kib():\n    try:\n        for line in Path(\"/proc/meminfo\").read_text().splitlines():\n            if line.startswith(\"MemAvailable:\"):\n                return int(line.split()[1])\n    except (OSError, ValueError, IndexError):\n        pass\n    return None\n\ndef option_underlying(symbol):\n    match = re.fullmatch(r\"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\\.[A-Za-z]+[0-9]{3,4})-?[CP]-?[0-9]+(?:\\.[0-9]+)?\",symbol)\n    return match.group(1) if match else None\n\ndef option_row(code, underlying, q):\n    side, strike = getattr(q,\"option_class\",None), getattr(q,\"strike_price\",None)\n    if (getattr(q,\"underlying_symbol\",None)!=underlying or getattr(q,\"expired\",True)\n            or side not in (\"CALL\",\"PUT\") or not finite(strike) or strike<=0):\n        return None\n    result=dict(code=code,side=side,strike=float(strike))\n    stamp=getattr(q,\"datetime\",None)\n    if isinstance(stamp,str) and stamp:\n        result[\"time\"]=stamp\n    fields={\"last\":\"last_price\",\"settlement\":\"pre_settlement\",\"opening\":\"open\",\n            \"bid\":\"bid_price1\",\"ask\":\"ask_price1\",\"volume\":\"volume\",\n            \"interest\":\"open_interest\",\"previousInterest\":\"pre_open_interest\",\n            \"highest\":\"highest\",\"lowest\":\"lowest\",\"bidVolume\":\"bid_volume1\",\n            \"askVolume\":\"ask_volume1\",\"priceTick\":\"price_tick\",\n            \"volumeMultiple\":\"volume_multiple\",\"upperLimit\":\"upper_limit\",\n            \"lowerLimit\":\"lower_limit\",\"expireEpoch\":\"expire_datetime\"}\n    for key,field in fields.items():\n        value=getattr(q,field,None)\n        if finite(value):\n            if key in (\"priceTick\",\"volumeMultiple\",\"upperLimit\",\"lowerLimit\",\"expireEpoch\") and value<=0:\n                continue\n            result[key]=float(value)/1e9 if key==\"expireEpoch\" and value>1e12 else float(value)\n    for key,field in ((\"openMinLimitVolume\",\"open_min_limit_order_volume\"),\n                      (\"openMaxLimitVolume\",\"open_max_limit_order_volume\"),\n                      (\"minLimitVolume\",\"min_limit_order_volume\"),\n                      (\"maxLimitVolume\",\"max_limit_order_volume\"),\n                      (\"dailyOpenLimit\",\"open_limit\")):\n        value=getattr(q,field,None)\n        if finite(value) and 0<value<=2147483647 and int(value)==value:\n            result[key]=int(value)\n    return result\n\nclass OptionBook:\n    # Only mutated on ASGI event loop.\n    def __init__(self, capacity=None):\n        if capacity is None:\n            capacity = int(os.environ.get(OPTION_CAPACITY_ENV, str(DEFAULT_OPTION_CHAIN_CAPACITY)))\n        if not isinstance(capacity, int) or not 1 <= capacity <= MAX_OPTION_CHAIN_CAPACITY:\n            raise ValueError(\"invalid option chain capacity\")\n        self.capacity=capacity\n        self.reserve_mib = int(os.environ.get(OPTION_MEMORY_ENV, str(DEFAULT_MEMORY_RESERVE_MIB)))\n        if self.reserve_mib < 0:\n            raise ValueError(\"invalid option memory reserve\")\n        self.pending=set()\n        self.rows={}\n        self.errors={}\n        self.event=asyncio.Event()\n\n    def notify(self):\n        old=self.event\n        self.event=asyncio.Event()\n        old.set()\n\n    def begin(self,underlying):\n        if underlying in self.pending:\n            return True\n        if len(self.pending)>=self.capacity:\n            LOG.warning(\"option_chain_capacity_reached count=%d capacity=%d\",len(self.pending),self.capacity)\n            return False\n        available = available_memory_kib()\n        if available is not None and available < self.reserve_mib * 1024:\n            LOG.warning(\"option_chain_memory_pressure available_MiB=%d reserve_MiB=%d\",available//1024,self.reserve_mib)\n            return False\n        self.pending.add(underlying)\n        self.errors.pop(underlying,None)\n        return True\n\n    def publish(self,underlying,rows):\n        if underlying not in self.pending:\n            return\n        if self.rows.get(underlying)!=rows:\n            if underlying not in self.rows:\n                LOG.info(\"option_chain_ready underlying=%s contracts=%d admitted=%d capacity=%d\",underlying,len(rows),len(self.pending),self.capacity)\n            self.rows[underlying]=rows\n            self.errors.pop(underlying,None)\n            self.notify()\n\n    def fail(self,underlying,reason):\n        self.rows.pop(underlying,None)\n        self.errors[underlying]=reason\n        self.notify()\n\n    def reset(self):\n        self.rows.clear()\n        self.pending.clear()\n        self.errors.clear()\n        self.notify()\n\nasync def collect_chain(api,book,underlying,send):\n    try:\n        codes=sorted(set(await api.query_options(underlying,expired=False)))\n        if any(option_underlying(s)!=underlying for s in codes):\n            raise RuntimeError(\"unsupported_chain\")\n        if not codes:\n            send(book.publish,underlying,[])\n            return\n        quotes = await api.get_quote_list(codes)\n        if len(quotes) != len(codes):\n            raise RuntimeError(\"incomplete_quote_batch\")\n        async with api.register_update_notify(quotes) as changes:\n            while True:\n                rows=[option_row(code,underlying,q) for code,q in zip(codes,quotes)]\n                if any(row is None for row in rows):\n                    send(book.fail,underlying,\"incomplete_chain\")\n                else:\n                    send(book.publish,underlying,sorted(rows,key=lambda row:(row[\"strike\"],row[\"side\"],row[\"code\"])))\n                await changes.recv()\n    except asyncio.CancelledError:\n        raise\n    except Exception as exc:\n        send(book.fail,underlying,type(exc).__name__)\n".encode("utf-8")
BACKUP = Path("/var/backups/qihui-option-capacity-wide-20261206")

def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)

def digest(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()

def prop(unit, name):
    return subprocess.check_output(["systemctl","show",unit,"--property="+name,"--value"],
                                   text=True, timeout=10).strip()

def runtime():
    pid = int(prop(UNIT,"MainPID") or 0)
    require(pid > 0 and prop(UNIT,"ActiveState") == "active", "market_not_active")
    proc = Path("/proc") / str(pid)
    args = (proc/"cmdline").read_bytes().rstrip(b"\0").decode().split("\0")
    require("market:app_factory" in args and "8765" in args, "unexpected_market_runtime")
    root = (Path(args[args.index("--app-dir")+1]) if "--app-dir" in args
            else Path(os.readlink(proc/"cwd"))).resolve()
    require(root.is_relative_to(Path("/opt/qihui-rebuild/releases")), "unexpected_release_path")
    path = root/"options.py"
    require(path.is_file() and not path.is_symlink(), "option_adapter_not_regular")
    env = dict(x.split(b"=",1) for x in (proc/"environ").read_bytes().split(b"\0") if b"=" in x)
    return pid, root, args[0], env

def get(access,path,params=None):
    url = "http://127.0.0.1:8765"+path
    if params:
        url += "?"+urlencode(params)
    req = urllib.request.Request(url, headers={"X-Qihui-Market-Access":access})
    with urllib.request.urlopen(req,timeout=12) as response:
        return json.load(response)

def available_kib():
    return int(next(x.split()[1] for x in Path("/proc/meminfo").read_text().splitlines()
                    if x.startswith("MemAvailable:")))

def atomic(path,data,mode,uid,gid):
    fd,name = tempfile.mkstemp(prefix=".option-capacity-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as handle:
            os.fchmod(handle.fileno(),mode)
            os.fchown(handle.fileno(),uid,gid)
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(name,path)
    finally:
        if os.path.exists(name):
            os.unlink(name)

def restart():
    subprocess.run(["systemctl","restart",UNIT],check=True,timeout=120,
                   stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)

def ready(access, root):
    deadline = time.monotonic()+180
    while time.monotonic()<deadline:
        try:
            _, actual, _, _ = runtime()
            h = get(access,"/health")
            if actual==root and h["kline_cache"]["ready"]>0 and h["catalog"]["contracts"]>0 and h["quote_feed"]["products"]>0:
                return
        except Exception:
            pass
        time.sleep(2)
    raise RuntimeError("market_readiness_failed")

def restore(path, access, root):
    meta = json.loads((BACKUP/"manifest.json").read_text())
    require(str(root)==meta["root"],"rollback_root_changed")
    old=(BACKUP/"options.py").read_bytes()
    require(digest(old)==meta["base"] and meta["base"] in BASES,"backup_hash_mismatch")
    atomic(path,old,meta["mode"],meta["uid"],meta["gid"])
    restart()
    ready(access,root)
    print("ROLLBACK_OK",flush=True)

def main():
    require(os.geteuid()==0,"run_as_root")
    require(sys.argv[1:] in ([],["--rollback"]),"invalid_arguments")
    lock=os.open("/run/lock/qihui-option-capacity.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    pid,root,python,env=runtime()
    access=env[b"QIHUI_MARKET_ACCESS_KEY"].decode()
    path=root/"options.py"
    if sys.argv[1:]:
        require(digest(path.read_bytes())==TARGET,"rollback_target_changed")
        restore(path,access,root)
        return
    old=path.read_bytes()
    base=digest(old)
    require(base in BASES,"baseline_mismatch_no_changes")
    require(digest(CANDIDATE)==TARGET,"candidate_hash_mismatch")
    require(not BACKUP.exists(),"backup_exists_no_changes")
    cap=int(env.get(b"QIHUI_MARKET_MAX_OPTION_CHAINS",b"1024"))
    reserve=int(env.get(b"QIHUI_MARKET_OPTION_MEMORY_RESERVE_MIB",b"512"))
    require(3<=cap<=4096 and reserve>=0,"unexpected_option_capacity_override")
    require(available_kib()>=max(512,reserve)*1024,"available_memory_below_reserve")
    ready(access,root)
    trade_pid=prop(TRADE,"MainPID")
    require(int(trade_pid or 0)>0,"trade_not_active")
    with tempfile.TemporaryDirectory(prefix="qihui-option-test-") as tmp:
        temp=Path(tmp)/"options.py"
        temp.write_bytes(CANDIDATE)
        # Import candidate with production dependencies; never connect to SDK.
        test_env=os.environ.copy()
        test_env["PYTHONPATH"]=tmp+os.pathsep+str(root)
        test_env["PYTHONDONTWRITEBYTECODE"]="1"
        test_env["QIHUI_MARKET_MAX_OPTION_CHAINS"]=str(cap)
        test_env["QIHUI_MARKET_OPTION_MEMORY_RESERVE_MIB"]=str(reserve)
        check="import options; options.available_memory_kib=lambda: None; from options import OptionBook; b=OptionBook(); assert b.capacity=="+str(cap)+"; assert all(b.begin(str(i)) for i in range(b.capacity)); assert not b.begin('overflow'); b.reset(); assert b.begin('new')"
        subprocess.run([python,"-c",check],cwd=tmp,env=test_env,check=True,timeout=20,
                       stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    p2,r2,_,_=runtime()
    require((p2,r2)==(pid,root) and digest(path.read_bytes())==base,"runtime_changed_no_changes")
    st=path.stat()
    meta=dict(root=str(root),base=base,mode=stat.S_IMODE(st.st_mode),uid=st.st_uid,gid=st.st_gid)
    BACKUP.mkdir(mode=0o700)
    atomic(BACKUP/"options.py",old,0o600,0,0)
    atomic(BACKUP/"manifest.json",json.dumps(meta).encode(),0o600,0,0)
    print("PREFLIGHT_OK", "capacity",cap, "available_MiB",available_kib()//1024,flush=True)
    try:
        atomic(path,CANDIDATE,meta["mode"],meta["uid"],meta["gid"])
        restart()
        ready(access,root)
        for symbol in ("CZCE.MA701","CZCE.SR701","DCE.m2701"):
            deadline=time.monotonic()+45
            while True:
                try:
                    rows=get(access,"/v1/options",{"symbol":symbol})
                    if isinstance(rows,list) and rows and all(row.get("code") and row.get("side") in ("CALL","PUT") for row in rows):
                        print("OPTION_CHAIN_OK",symbol,len(rows),"available_MiB",available_kib()//1024,flush=True)
                        break
                except Exception:
                    pass
                if time.monotonic()>=deadline:
                    raise RuntimeError("option_chain_not_verified:"+symbol)
                time.sleep(2)
        require(prop(TRADE,"MainPID")==trade_pid,"trade_pid_changed")
        require(available_kib()>=max(512,reserve)*1024,"post_deploy_memory_below_reserve")
        print("DEPLOY_OK", "capacity",cap,"available_MiB",available_kib()//1024,"trade_pid_unchanged",flush=True)
    except BaseException:
        print("DEPLOY_FAILED",flush=True)
        restore(path,access,root)
        raise RuntimeError("deployment_rolled_back") from None

if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("STOP",str(exc) if isinstance(exc,RuntimeError) else type(exc).__name__,flush=True)
        sys.exit(1)
