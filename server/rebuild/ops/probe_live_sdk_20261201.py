#!/usr/bin/env python3
"""Owner-run market-only diagnostic; exact observed source guard, no new SDK session."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import urllib.request

UNIT="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
ROOT=Path("/opt/qihui-rebuild/releases")
DROP=Path("/etc/systemd/system")/(UNIT+".d")/"95-authoritative-preview.conf"
BASELINE="be025a404482c6334fe967814e5c53fc818e0055"
TARGET=("CZCE.MA701",900)
DEST=ROOT/("live-alignment-probe-"+BASELINE[:12])
BACKUP=ROOT/("live-alignment-probe-"+BASELINE[:12]+".previous.conf")

def patch(s):
    def replace(old,new):
        nonlocal s
        if s.count(old)!=1:
            raise RuntimeError("nonunique source anchor")
        s=s.replace(old,new,1)
    replace("            send(store.session)\n            async def watch_averages",
            """            send(store.session)
            # Temporary read-only probe for one existing subscription.
            probe = {"serial": None, "phase": "await_serial", "notifications": 0,
                     "refreshes": 0, "published": None, "archive_ms": None,
                     "started": None, "next": 0.0}
            probe_key = ("CZCE.MA701", 900)
            def probe_log(record):
                # This callback executes on the same ASGI loop as store.publish.
                rows = store.rows.get(probe_key) or ()
                record["http_tail"] = rows[-1] if rows else None
                print("KLINE_PROBE "+json.dumps(record,allow_nan=False),flush=True)
            async def watch_averages""")
    replace("                    serial = await api.get_kline_serial(key[0], duration_seconds=key[1], data_length=1200)\n                    async def refresh():",
            """                    serial = await api.get_kline_serial(key[0], duration_seconds=key[1], data_length=1200)
                    target = key == probe_key
                    if target:
                        probe["serial"] = serial
                        probe["started"] = time.monotonic()
                        probe["phase"] = "register_notify"
                    async def refresh():""")
    replace("                        nonlocal saved_tail\n                        if not api.is_serial_ready(serial):",
            """                        nonlocal saved_tail
                        if target:
                            probe["refreshes"] += 1
                            probe["phase"] = "refresh"
                        if not api.is_serial_ready(serial):""")
    replace("                        bars = convert(serial)\n                        send(store.publish, key, bars)",
            """                        bars = convert(serial)
                        if target:
                            probe["published"] = bars[-1] if bars else None
                            probe["phase"] = "send_publish"
                        send(store.publish, key, bars)""")
    replace("                                await asyncio.to_thread(archive.save,key,bars[:-1])\n                                saved_tail=bars[-1][\"time\"]",
            """                                if target:
                                    probe["phase"] = "archive_wait"
                                    archive_started = time.monotonic()
                                await asyncio.to_thread(archive.save,key,bars[:-1])
                                if target:
                                    probe["archive_ms"] = round((time.monotonic()-archive_started)*1000)
                                saved_tail=bars[-1]["time"]""")
    replace("                    async with api.register_update_notify(serial) as updates:\n                        await refresh()\n                        async for _ in updates:\n                            await refresh()",
            """                    async with api.register_update_notify(serial) as updates:
                        await refresh()
                        if target: probe["phase"] = "wait_notify"
                        async for _ in updates:
                            if target: probe["notifications"] += 1
                            await refresh()
                            if target: probe["phase"] = "wait_notify" """)
    replace("                api.wait_update(deadline=time.time() + 0.5)",
            """                api.wait_update(deadline=time.time() + 0.5)
                # Observe SDK-owned DataFrame directly on its owner thread.
                now = time.monotonic()
                if (probe["serial"] is not None and
                        now-probe["started"] < 240 and now >= probe["next"]):
                    probe["next"] = now+2
                    try:
                        row = probe["serial"].iloc[-1]
                        raw = {}
                        for field in ("datetime","open","high","low","close","volume","close_oi"):
                            value = float(row[field])
                            raw[field] = value if math.isfinite(value) else None
                        record = {k:v for k,v in probe.items() if k not in ("serial","started","next")}
                        record["sdk_tail"] = raw
                        record["elapsed"] = round(now-probe["started"],2)
                        record["sdk_is_changing"] = bool(api.is_changing(probe["serial"]))
                        send(probe_log,record)
                    except Exception as exc:
                        print("KLINE_PROBE_ERROR "+type(exc).__name__,flush=True)""")
    compile(s,"market.py","exec")
    return s

def prop(unit,key):
    return subprocess.check_output(["systemctl","show",unit,"-p",key,"--value"],text=True,timeout=10).strip()
def pid(unit):
    return int(prop(unit,"MainPID") or "0")
def active(unit):
    return prop(unit,"ActiveState")=="active"
def appdir(p):
    args=Path("/proc",str(p),"cmdline").read_bytes().decode().split("\0")
    if "--app-dir" not in args or "--port" not in args or args[args.index("--port")+1]!="8765":
        raise RuntimeError("unexpected market command")
    return Path(args[args.index("--app-dir")+1]).resolve()
def blob(data):
    return hashlib.sha1(("blob %d\0"%len(data)).encode()+data).hexdigest()
def atomic(path,data):
    tmp=path.with_name(path.name+".probe-new")
    with tmp.open("xb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp,0o644)
    os.replace(tmp,path)
def restart():
    subprocess.run(["systemctl","daemon-reload"],check=True,timeout=30)
    subprocess.run(["systemctl","restart",UNIT],check=True,timeout=90)
def key_for(p):
    prefix=b"QIHUI_MARKET_ACCESS_KEY="
    return next((x[len(prefix):].decode("ascii") for x in Path("/proc",str(p),"environ").read_bytes().split(b"\0") if x.startswith(prefix)),"")
def health(key):
    req=urllib.request.Request("http://127.0.0.1:8765/health",headers={"X-Qihui-Market-Access":key})
    with urllib.request.urlopen(req,timeout=4) as r:
        return json.load(r)["kline_cache"]
def main():
    if os.geteuid()!=0:
        raise RuntimeError("root required")
    import fcntl
    lock=os.open("/run/lock/qihui-market-probe.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    oldpid,tradepid=pid(UNIT),pid(TRADE)
    if not active(UNIT) or oldpid<=0 or not active(TRADE) or tradepid<=0:
        raise RuntimeError("unexpected service state")
    root=appdir(oldpid)
    if sys.argv[1:]==["--rollback"]:
        if root!=DEST or not BACKUP.is_file():
            raise RuntimeError("probe not active")
        atomic(DROP,BACKUP.read_bytes())
        restart()
        print("ROLLBACK_OK",pid(UNIT),"trade_unchanged",pid(TRADE)==tradepid,flush=True)
        return
    if sys.argv[1:]!=["--apply"]:
        raise RuntimeError("explicit --apply or --rollback required")
    if root.parent!=ROOT.resolve() or root==DEST or not DROP.is_file():
        raise RuntimeError("unexpected release layout")
    raw=(root/"market.py").read_bytes()
    if blob(raw)!=BASELINE:
        raise RuntimeError("source baseline mismatch")
    old=DROP.read_bytes()
    if old.count(str(root).encode())!=1 or DEST.exists() or BACKUP.exists():
        raise RuntimeError("unexpected override or previous probe")
    key=key_for(oldpid)
    before=health(key)
    if before.get("mode")!="official-async-pilot" or before.get("sdk_sessions")!=1:
        raise RuntimeError("unexpected runtime")
    data=patch(raw.decode()).encode()
    # Stage the existing release; do not modify its files or the databases.
    staging=DEST.with_name(DEST.name+".staging")
    shutil.copytree(root,staging,symlinks=True)
    if (staging/"market.py").is_symlink():
        raise RuntimeError("unexpected source symlink")
    (staging/"market.py").write_bytes(data)
    os.rename(staging,DEST)
    with BACKUP.open("xb") as f:
        f.write(old)
    os.chmod(BACKUP,0o600)
    if pid(UNIT)!=oldpid or pid(TRADE)!=tradepid or DROP.read_bytes()!=old:
        raise RuntimeError("service changed")
    started=time.time()
    print("PROBE_PREPARED",blob(data),"previous_ready",before.get("ready"),flush=True)
    try:
        atomic(DROP,old.replace(str(root).encode(),str(DEST).encode()))
        restart()
        deadline=time.monotonic()+150
        while time.monotonic()<deadline:
            try:
                p=pid(UNIT)
                h=health(key)
                if active(UNIT) and p>0 and appdir(p)==DEST and h.get("sdk_sessions")==1 and h.get("ready",0)>0 and pid(TRADE)==tradepid:
                    print("PROBE_ACTIVE",p,"trade_unchanged",True,"ready",h.get("ready"),flush=True)
                    break
            except Exception:
                pass
            time.sleep(2)
        else:
            raise RuntimeError("probe readiness failed")
    except Exception:
        atomic(DROP,old)
        restart()
        print("PROBE_STARTUP_ROLLED_BACK",flush=True)
        raise
    # Do not treat a quiet market or absence of data as a successful repair.
    seen=set()
    until=time.monotonic()+35
    while time.monotonic()<until:
        output=subprocess.check_output(["journalctl","-u",UNIT,"--since","@"+str(int(started)),"-o","cat","--no-pager"],text=True,timeout=10)
        for line in output.splitlines():
            if line.startswith(("KLINE_PROBE ","KLINE_PROBE_ERROR ")) and line not in seen:
                seen.add(line)
                print(line,flush=True)
        time.sleep(2)
    print("PROBE_COMPLETE",len(seen),"trade_unchanged",pid(TRADE)==tradepid,flush=True)
    print("Probe logs stop after 240s for the selected series; rollback available with --rollback.",flush=True)

if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("PROBE_ERROR",type(exc).__name__,flush=True)
        sys.exit(2)
