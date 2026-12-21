#!/usr/bin/env python3
"""Owner-run, exact-base update of the realized calendar only."""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

UNIT = "qihui-trade.service"
SOURCE = "13acbaa7cc24b8d5399ac2034d7fbbbc24ca9645"
ROOT = Path("/opt/qihui-rebuild/releases/e6cfb9a0d47cef0b41ccbc324d17eae5ff252a81")
BASE = "https://raw.githubusercontent.com/huangenxu-prog/Futures/" + SOURCE + "/"
FILES = {
    'server/rebuild/live_cutover/production_trade.py': ('da2ba126339e3dfaea663681d1de5b46931cf01563f46ee27022be48aa0e1cb6', '3476c94df0fad3b17488dfaefb3c70a062baa7708581a7de20dc9a86ac729d6c'),
    'server/rebuild/live_cutover/trade_gateway.py': ('f26c33c4392aba3ebd0ccdd30f7a754b74586a65e7b5c4e8f6db731ec43ea96e', '7a4144b12f1ce327da31e728ce3089a4d45a4b1f8d312c14d2e236dd791f1ab0'),
    'server/profit/snapshot_capture.py': ('ba4c2a844bc49eac5f102af7402bd4017f52fc374b469377f7bfa9fdb39ee406', 'f1967bffa62c129098c37278c9d2a13097c0c938f9e3667c4985b6ee8fc724db'),
    'server/profit/close_calendar.py': (None, 'e18f64d9ebb7ba5ec831c88abe159aa60d177ba06034f80485918d7ba06d2dd5'),
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def call(*args):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60).stdout.strip()


def runtime():
    pid = int(call("systemctl", "show", UNIT, "-p", "MainPID", "--value"))
    if pid <= 0:
        raise RuntimeError("TRADE_SERVICE_NOT_RUNNING")
    proc = Path("/proc") / str(pid)
    args = proc.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if ("--app-dir" not in args or "server.rebuild.live_cutover.production_trade:app_factory" not in args
            or Path(args[args.index("--app-dir") + 1]).resolve() != ROOT):
        raise RuntimeError("LIVE_RELEASE_CHANGED")
    env = dict(part.split(b"=", 1) for part in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in part)
    return pid, env[b"QIHUI_TRADE_ACCESS_KEY"].decode("ascii")


def request(key, route):
    req = urllib.request.Request("http://127.0.0.1:8766/v1/trade/" + route, headers={"X-Qihui-Access": key})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(req, timeout=4) as f:
            return f.status, json.load(f)
    except urllib.error.HTTPError as e:
        return e.code, None


def require_idle(key):
    code, data = request(key, "health")
    if code != 200 or not data or data.get("mode") != "live" or data.get("session_active") is not False or data.get("maintenance") is not False:
        raise RuntimeError("LOG_OUT_TRADE_ACCOUNT_FIRST")


def originals():
    values = {}
    for name, (old, _) in FILES.items():
        dest = ROOT / name
        if dest.is_symlink() or dest.parent.resolve() != dest.parent:
            raise RuntimeError("SYMLINK_NOT_ALLOWED")
        present = dest.is_file()
        if dest.exists() and not present:
            raise RuntimeError("INVALID_FILE_TYPE")
        raw = dest.read_bytes() if present else None
        if (sha(raw) if present else None) != old:
            raise RuntimeError("LIVE_FILE_CHANGED " + name)
        values[name] = raw
    return values


def download(name, expected):
    for origin in (BASE, f"https://cdn.jsdelivr.net/gh/huangenxu-prog/Futures@{SOURCE}/"):
        try:
            with urllib.request.urlopen(origin + name, timeout=8) as f:
                data = f.read(1024 * 1024)
            if sha(data) == expected:
                compile(data, name, "exec")
                return data
        except (OSError, SyntaxError):
            pass
    raise RuntimeError("PINNED_DOWNLOAD_FAILED " + name)


def write(dest, data, metadata):
    with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=".qh-cal-", delete=False) as f:
        path = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fchown(f.fileno(), metadata.st_uid, metadata.st_gid)
            os.fchmod(f.fileno(), stat.S_IMODE(metadata.st_mode))
            os.fsync(f.fileno())
            os.replace(path, dest)
        finally:
            path.unlink(missing_ok=True)


def verify(expect_new):
    year = datetime.date.today().year
    for _ in range(20):
        try:
            _, key = runtime()
            require_idle(key)
            status, _ = request(key, f"profit-calendar?year={year}")
            if status == 401:
                status, _ = request(key, f"profit-calendar?year={year}&basis=unsupported_test_only")
                if status == (400 if expect_new else 401):
                    return
        except (OSError, RuntimeError, ValueError, KeyError, subprocess.SubprocessError):
            pass
        time.sleep(1)
    raise RuntimeError("POST_RESTART_HEALTH_OR_ROUTE_FAILED")


def apply():
    pid, key = runtime()
    require_idle(key)
    old = originals()
    new = {name: download(name, pin) for name, (_, pin) in FILES.items()}
    metadata = {name: (ROOT / (name if raw is not None else "server/profit/snapshot_capture.py")).stat()
                for name, raw in old.items()}
    backup = Path(tempfile.mkdtemp(prefix="qihui-realized-calendar-", dir="/var/backups"))
    for name, raw in old.items():
        if raw is not None:
            dst = backup / name
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, dst)
    print("QH_CAL_BACKUP", backup, flush=True)
    if runtime()[0] != pid or originals() != old:
        raise RuntimeError("LIVE_BASE_CHANGED_DURING_PREP")
    require_idle(key)
    # Only the owner runs this with no positions or working orders, after logout.
    # Market service, trade settings, account data and nginx are never touched.
    call("systemctl", "stop", UNIT)
    try:
        for name, data in new.items():
            write(ROOT / name, data, metadata[name])
        call("systemctl", "start", UNIT)
        verify(True)
    except (Exception, KeyboardInterrupt) as exc:
        try:
            call("systemctl", "stop", UNIT)
            for name, raw in old.items():
                if raw is None:
                    (ROOT / name).unlink(missing_ok=True)
                else:
                    write(ROOT / name, raw, metadata[name])
            call("systemctl", "start", UNIT)
            verify(False)
        except (Exception, KeyboardInterrupt) as rollback:
            raise RuntimeError("ROLLBACK_NEEDS_ATTENTION " + str(backup)) from rollback
        raise RuntimeError("UPDATE_FAILED_ROLLED_BACK") from exc
    print("QH_CAL_UPDATE_OK", SOURCE, flush=True)
    print("QH_CAL_CHECK server health and anonymous route; next legitimate close fill verifies account data.", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true", required=True)
    parser.parse_args()
    if os.geteuid() != 0:
        raise RuntimeError("ROOT_REQUIRED")
    with open("/run/lock/qihui-profit-deploy.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        apply()


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.SubprocessError) as e:
        # Never echo subprocess stdout, environment, credentials, or account IDs.
        if type(e) is RuntimeError:
            raise SystemExit("QH_CAL_STOP " + str(e))
        raise SystemExit("QH_CAL_STOP " + type(e).__name__)
