"""Read-only identity and effective configuration audit for the market gateway.

No credentials, environment dump, source contents, trades, or restart operations.
The on-disk fingerprint is not a proof of the bytes loaded by a running process.
Run locally on the gateway host: sudo python3 server/inspect_market_baseline.py
"""
import hashlib
import json
from pathlib import Path
import subprocess
from urllib.request import urlopen

SOURCE = Path("/root/tq_test/server/market_gateway.py")
SERVICE = "qihui-gateway.service"
KNOWN_BLOBS = {
    "c4c4f65d7e469a536a302df4e4250da533ba9c48": "repository-old-split-hub",
    "7c441664c4c3a33a789ada857c16d3dc993659cd": "historical-unified-candidate-af5def8",
    "56d3431326867bc942b445481a14e6174b9897d9": "historical-first-frame-candidate-3fa15c2",
}
ENV_KEYS = ("QIHUI_UNIFIED_KLINES", "QIHUI_UNIFIED_MAX_SERIES", "QIHUI_PORT")
HEALTH_KEYS = ("mode", "data_length", "history_length", "max_live_series",
               "max_memory_series", "tracked", "ready", "pending_history",
               "disk_enabled", "connected")


def source_identity(data):
    blob = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
    return {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(),
            "git_blob": blob, "known_source": KNOWN_BLOBS.get(blob, "unmatched")}


def selected_environment(raw):
    # Only accept numeric/boolean configuration values; never print arbitrary text.
    result = {key: None for key in ENV_KEYS}
    for item in raw.split(b"\0"):
        key, sep, value = item.partition(b"=")
        if not sep:
            continue
        for name in ENV_KEYS:
            if key == name.encode():
                result[name] = value.decode("ascii") if value.isdigit() and len(value) <= 8 else "invalid"
    return result


def selected_health(data):
    cache = data.get("kline_cache", {})
    if not isinstance(cache, dict):
        cache = {}
    result = {}
    for key in HEALTH_KEYS:
        value = cache.get(key)
        if key == "mode":
            result[key] = value if value in ("unified-sdk", "split", "legacy") else None
        else:
            result[key] = value if type(value) in (int, bool) else None
    return {"ok": data.get("ok") is True, "kline_cache": result}


def main_pid():
    pid = int(subprocess.check_output(
        ["systemctl", "show", "-p", "MainPID", "--value", SERVICE],
        text=True, timeout=5).strip())
    if pid <= 0:
        raise RuntimeError("market gateway is not running")
    return pid


def collect():
    pid = main_pid()
    proc = Path("/proc") / str(pid)
    source = SOURCE.resolve(strict=True)
    args = (proc / "cmdline").read_bytes().split(b"\0")
    cwd = (proc / "cwd").resolve()
    if not any((cwd / a.decode("utf-8", errors="replace")).resolve() == source
               for a in args if a.endswith(b".py")):
        raise RuntimeError("MainPID does not point to the expected gateway source")
    before = source_identity(source.read_bytes())
    env = selected_environment((proc / "environ").read_bytes())
    port = env["QIHUI_PORT"] if env["QIHUI_PORT"] is not None else "8765"
    if not port.isdigit() or not 1 <= int(port) <= 65535:
        raise RuntimeError("invalid gateway port")
    with urlopen("http://127.0.0.1:" + port + "/health", timeout=5) as response:
        health = selected_health(json.load(response))
    if main_pid() != pid or source_identity(source.read_bytes()) != before:
        raise RuntimeError("gateway PID or source changed during audit; repeat")
    return {"pid": pid, "on_disk_source": before, "effective_environment": env,
            "health": health, "loaded_bytes_verified": False}


if __name__ == "__main__":
    print(json.dumps(collect(), ensure_ascii=False, indent=2, sort_keys=True))
