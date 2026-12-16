#!/usr/bin/env python3
"""Expose a read-only native viewport metric through Vela's existing renderer.get port."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
assert subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip() == "8368a670215bd1f1f6d3f86c24803d9c5af63456"
path = root / "src/renderers/native/NativeRenderer.ts"
source = path.read_text()
anchor = "    readFeature(key: string): unknown {\n        switch (key) {\n"
assert source.count(anchor) == 1
# Read-only; deliberately not a writable renderer feature. No input/viewport mutations.
source = source.replace(anchor, anchor + "            case 'qihuiViewportMetrics': return { width: this.coords.width, pitch: this.coords.pxPerBar() };\n")
path.write_text(source)
print("VELA_READ_ONLY_VIEWPORT_METRICS_OK")
