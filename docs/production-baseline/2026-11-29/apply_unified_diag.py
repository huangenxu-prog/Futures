"""Owner-authorized production diagnostic, not a deployment or restart script.
Only apply to the exact verified original SHA256; no SDK imports or execution.
"""
import hashlib
import os
import stat
import tempfile
from pathlib import Path

SOURCE = Path("/root/tq_test/server/market_gateway.py")
BACKUP = SOURCE.with_name("market_gateway.py.pre-unified-diag-20261129")
ORIGINAL_SHA256 = "9e2dda765e4bb515bf75f4d927adb284ec50be0e860ee86115729cd5e9675908"
ANCHOR = "                print(\"统一K线连接异常:\", type(exc).__name__, flush=True)\n"
EXTRA = "                # Diagnostic only: never emit exception text, source lines or arbitrary locals.\n                try:\n                    stack = []\n                    failed_key = None\n                    tb = exc.__traceback__\n                    while tb is not None:\n                        frame = tb.tb_frame\n                        name = frame.f_code.co_name\n                        stack.append([os.path.basename(frame.f_code.co_filename), name, tb.tb_lineno])\n                        if name in (\"_install_pending\", \"_refresh_serial\"):\n                            item = frame.f_locals.get(\"key\")\n                            if (isinstance(item, tuple) and len(item) == 2\n                                    and isinstance(item[0], str)\n                                    and re.fullmatch(r\"[A-Za-z0-9@._-]{1,64}\", item[0])\n                                    and type(item[1]) is int and item[1] in PERIODS):\n                                failed_key = list(item)\n                        tb = tb.tb_next\n                    msg = str(exc).lower()\n                    words = (\"不存在\", \"无效\", \"错误\", \"订阅\", \"权限\", \"限制\", \"数量\",\n                             \"合约\", \"行情\", \"超时\", \"超过\", \"上限\", \"免费\", \"账户\",\n                             \"不支持\", \"认证\", \"登录\", \"连接\", \"断开\", \"拒绝\",\n                             \"timeout\", \"limit\", \"permission\", \"invalid\", \"not found\",\n                             \"not supported\", \"unauthorized\", \"connection\", \"closed\")\n                    print(\"QIHUI_UNIFIED_DIAG \" + json.dumps({\n                        \"type\": type(exc).__name__, \"reason_tags\": [w for w in words if w in msg],\n                        \"stack\": stack[-16:], \"failed_key\": failed_key,\n                        \"installed\": len(installed), \"tracked\": len(self.entries)\n                    }, ensure_ascii=False), flush=True)\n                except Exception:\n                    pass\n"

def digest(raw):
    return hashlib.sha256(raw).hexdigest()

def patched(raw):
    if digest(raw) != ORIGINAL_SHA256:
        raise SystemExit("STOP: production source SHA256 changed")
    old = ANCHOR.encode("utf-8")
    if raw.count(old) != 1:
        raise SystemExit("STOP: diagnostic anchor is not unique")
    new = raw.replace(old, old + EXTRA.encode("utf-8"), 1)
    compile(new, str(SOURCE), "exec")
    return new

def main():
    raw = SOURCE.read_bytes()
    new = patched(raw)
    st = SOURCE.stat()
    if SOURCE.is_symlink() or not stat.S_ISREG(st.st_mode):
        raise SystemExit("STOP: unexpected file type")
    # Exclusive backup, never overwrite a prior backup.
    with BACKUP.open("xb") as f:
        f.write(raw)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(BACKUP, 0o600)
    if digest(BACKUP.read_bytes()) != ORIGINAL_SHA256:
        raise SystemExit("STOP: backup verification failed")
    fd, name = tempfile.mkstemp(prefix=".qihui-diag-", dir=str(SOURCE.parent))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(new)
            f.flush()
            os.fsync(f.fileno())
            os.fchown(f.fileno(), st.st_uid, st.st_gid)
            os.fchmod(f.fileno(), stat.S_IMODE(st.st_mode))
        if SOURCE.read_bytes() != raw:
            raise SystemExit("STOP: source changed while preparing patch")
        os.replace(name, SOURCE)
    finally:
        if os.path.exists(name):
            os.unlink(name)
    if SOURCE.read_bytes() != new:
        raise SystemExit("STOP: patched file verification failed")
    print("PATCH_OK", digest(new))
    print("BACKUP", BACKUP)
    print("No service restart performed. Owner must restart separately.")

if __name__ == "__main__":
    main()
