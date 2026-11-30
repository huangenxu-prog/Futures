"""Deploy or roll back just the simulation gateway. Run beside trade_gateway.py."""
import argparse
import fcntl
import importlib.util
import os
from pathlib import Path
import stat


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("deploy", "rollback", "verify"))
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    helper = root.parent / "docs/production-baseline/2026-11-29/deploy_trade_cancel_20261129.py"
    spec = importlib.util.spec_from_file_location("trade_deploy", helper)
    ops = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ops)
    candidate = (root / "trade_gateway.py").read_bytes()
    digest = ops.sha(candidate)
    compile(candidate, "trade_gateway.py", "exec")
    source = ops.SOURCE
    backup = source.with_name("trade_gateway.py.before-revision-" + digest[:12])
    if os.geteuid() != 0 or source.resolve() == (root / "trade_gateway.py").resolve():
        raise SystemExit("Run as root from a separate release checkout")
    with open("/run/lock/qihui-trade-cancel-deploy.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        pid = ops.pid(ops.UNIT)
        if pid <= 0 or ops.prop(ops.UNIT, "ActiveState") != "active":
            raise SystemExit("Simulation service must be active")
        env = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
        if any(v.startswith(b"QIHUI_TRADE_MODE=") and v != b"QIHUI_TRADE_MODE=simulation" for v in env):
            raise SystemExit("Simulation only")
        meta = source.lstat()
        if not stat.S_ISREG(meta.st_mode):
            raise SystemExit("Unexpected service source")
        current = source.read_bytes()
        if args.action == "verify":
            print("verified", ops.verify_running(digest, 0))
            return
        if args.action == "deploy":
            if ops.sha(current) not in (ops.NEW, BASE_SHA):
                raise SystemExit("Unrecognized installed version")
            if backup.exists():
                if backup.is_symlink() or backup.read_bytes() != current:
                    raise SystemExit("Backup mismatch")
            else:
                with backup.open("xb") as dest:
                    dest.write(current)
                    dest.flush()
                    os.fsync(dest.fileno())
            target = candidate
        else:
            if current != candidate or backup.is_symlink():
                raise SystemExit("Unexpected installed version or backup")
            target = backup.read_bytes()
            if ops.sha(target) not in (ops.NEW, BASE_SHA):
                raise SystemExit("Unrecognized backup")
        ops.clean_stop()
        if source.read_bytes() != current:
            raise SystemExit("Installed source changed")
        try:
            ops.atomic_write(target, meta)
            ops.service("start")
            print(args.action, ops.verify_running(ops.sha(target), pid))
        except Exception:
            if ops.pid(ops.UNIT) > 0:
                ops.clean_stop()
            ops.atomic_write(current, meta)
            ops.service("start")
            ops.verify_running(ops.sha(current), pid)
            raise


BASE_SHA = "4adbd742793439a69b1f0f600f8a119dabf00ff5cc31ed6abc84325ac44bf40b"
if __name__ == "__main__":
    main()
