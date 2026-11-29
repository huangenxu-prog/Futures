"""Owner-authorized single simulation gateway deployment. No order requests."""
import ast
import base64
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
MARKET = "qihui-gateway.service"
SOURCE = Path("/root/tq_test/server/trade_gateway.py")
BACKUP = SOURCE.with_name("trade_gateway.py.pre-cancel-20261129")
OLD = "d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c"
NEW = "23279522cd878d473982e95986a82c40a36ca114384d658dc210a50a0f092a0e"
BLOB = "a0e7c58726533333686bdaffdda1c579b59c2877"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def prop(unit, name):
    return subprocess.check_output(["systemctl", "show", unit, "-p", name, "--value"],
                                   text=True).strip()


def service(action):
    subprocess.run(["systemctl", action, UNIT], check=True)


def pid(unit):
    return int(prop(unit, "MainPID"))


def verify_running(expected, previous_pid):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        current = pid(UNIT)
        if current > 0 and current != previous_pid and prop(UNIT, "ActiveState") == "active":
            try:
                with urllib.request.urlopen("http://127.0.0.1:8766/v1/trade/snapshot", timeout=2):
                    pass
            except urllib.error.HTTPError as exc:
                if exc.code == 403 and sha(SOURCE.read_bytes()) == expected:
                    time.sleep(1)
                    if pid(UNIT) == current and prop(UNIT, "ActiveState") == "active":
                        return current
            except OSError:
                pass
        time.sleep(0.5)
    raise RuntimeError("service_health_failed")


def atomic_write(data, metadata):
    fd, name = tempfile.mkstemp(prefix=".trade-cancel-", dir=SOURCE.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fchown(f.fileno(), metadata.st_uid, metadata.st_gid)
            os.fchmod(f.fileno(), stat.S_IMODE(metadata.st_mode))
            os.fsync(f.fileno())
        os.replace(name, SOURCE)
        dfd = os.open(SOURCE.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def clean_stop():
    service("stop")
    if pid(UNIT) != 0 or prop(UNIT, "ActiveState") != "inactive":
        raise RuntimeError("service_not_stopped")
    if prop(UNIT, "Result") != "success" or prop(UNIT, "ExecMainStatus") != "0":
        raise RuntimeError("stop_not_graceful")


def main():
    if os.geteuid() != 0:
        raise RuntimeError("root_required")
    lock = os.open("/run/lock/qihui-trade-cancel-deploy.lock",
                   os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    current = pid(UNIT)
    market = pid(MARKET)
    if current <= 0 or market <= 0 or prop(UNIT, "ActiveState") != "active":
        raise RuntimeError("unexpected_service_state")
    env = Path(f"/proc/{current}/environ").read_bytes().split(b"\0")
    mode = next((x.split(b"=", 1)[1] for x in env
                 if x.startswith(b"QIHUI_TRADE_MODE=")), b"simulation")
    del env
    if mode != b"simulation":
        raise RuntimeError("not_simulation")
    meta = SOURCE.lstat()
    if not stat.S_ISREG(meta.st_mode):
        raise RuntimeError("source_not_regular")
    original = SOURCE.read_bytes()
    if sha(original) != OLD:
        raise RuntimeError("source_hash_mismatch")
    url = "https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/" + BLOB
    with urllib.request.urlopen(url, timeout=20) as response:
        candidate = base64.b64decode(json.load(response)["content"])
    git_hash = hashlib.sha1(("blob " + str(len(candidate)) + "\0").encode() + candidate).hexdigest()
    if git_hash != BLOB or sha(candidate) != NEW:
        raise RuntimeError("candidate_hash_mismatch")
    compile(candidate, str(SOURCE), "exec")
    def unchanged(data):
        return [ast.dump(n, include_attributes=False) for n in ast.parse(data).body
                if not (isinstance(n, ast.FunctionDef)
                        and n.name in ("order_state", "order_row"))]
    if unchanged(original) != unchanged(candidate):
        raise RuntimeError("unexpected_ast_change")
    if BACKUP.exists() or BACKUP.is_symlink():
        raise RuntimeError("backup_already_exists")
    with BACKUP.open("xb") as f:
        f.write(original)
        f.flush()
        os.fchown(f.fileno(), meta.st_uid, meta.st_gid)
        os.fchmod(f.fileno(), stat.S_IMODE(meta.st_mode))
        os.fsync(f.fileno())
    if sha(BACKUP.read_bytes()) != OLD:
        raise RuntimeError("backup_hash_mismatch")
    print("BACKUP_OK", str(BACKUP), flush=True)
    if pid(UNIT) != current or sha(SOURCE.read_bytes()) != OLD:
        raise RuntimeError("pre_stop_state_changed")
    try:
        clean_stop()
    except Exception:
        # No source change occurred. Do not force kill or restart uncertain
        # active/failed processes. Report state for owner review.
        print("STOP_FAILED", prop(UNIT, "ActiveState"), flush=True)
        raise
    print("DRAINED_STOP_OK", current, flush=True)
    try:
        if sha(SOURCE.read_bytes()) != OLD:
            raise RuntimeError("source_changed_after_stop")
        atomic_write(candidate, meta)
        service("start")
        new_pid = verify_running(NEW, current)
    except Exception as exc:
        print("DEPLOY_FAILED", type(exc).__name__, flush=True)
        # Roll back only when the candidate is ours and any running
        # replacement process has stopped cleanly.
        digest = sha(SOURCE.read_bytes())
        if digest not in (OLD, NEW):
            raise RuntimeError("unknown_source_no_rollback")
        if pid(UNIT) > 0:
            clean_stop()
        elif prop(UNIT, "ActiveState") not in ("inactive", "failed"):
            raise RuntimeError("uncertain_service_no_rollback")
        if digest == NEW:
            atomic_write(BACKUP.read_bytes(), meta)
        service("start")
        restored = verify_running(OLD, current)
        print("ROLLBACK_OK", restored, OLD, flush=True)
        raise SystemExit(1)
    print("DEPLOY_OK", json.dumps({"old_pid": current, "new_pid": new_pid,
          "sha256": NEW, "market_pid_before": market,
          "market_pid_after": pid(MARKET), "market_unchanged": pid(MARKET) == market,
          "snapshot_without_access": 403, "mode": "simulation"}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR", type(exc).__name__, str(exc) if isinstance(exc, RuntimeError) else "", flush=True)
        raise SystemExit(1)
