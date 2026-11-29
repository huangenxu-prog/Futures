"""Fail on undeclared client changes; never replace source or change a running app."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
manifest = json.loads((ROOT / "docs/client-baseline.json").read_text())
expected = manifest["files"]
tracked = subprocess.check_output(
    ["git", "ls-files", "-z", "--", "App", "Vendor"], cwd=ROOT
).decode("utf-8").split("\0")
actual = {p for p in tracked if p}
missing = sorted(set(expected) - actual)
added = sorted(actual - set(expected))
changed = []
for path in sorted(set(expected) & actual):
    file = ROOT / path
    if not file.is_file():
        missing.append(path)
        continue
    data = file.read_bytes()
    sha = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
    if sha != expected[path]:
        changed.append(path)
for kind, items in (("missing", missing), ("added", added), ("changed", changed)):
    for path in items:
        print(f"{kind}: {path}")
if missing or added or changed:
    print("Client baseline mismatch. Review each change, record its reason and tests, "
          "and update only approved manifest entries; do not restore source automatically.", file=sys.stderr)
    sys.exit(1)
print(f"Client baseline verified: {len(expected)} tracked files")
