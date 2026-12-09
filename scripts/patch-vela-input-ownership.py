#!/usr/bin/env python3
"""Expose Vela's existing input ownership to the iOS host; no gesture math."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
if json.loads((root / "package.json").read_text())["version"] != "0.10.20":
    raise SystemExit("Unexpected Vela package version")
path = root / "src/renderers/native/core/InputController.ts"
source = path.read_text()
edits = [
    ("        this.region = this.regionAt(x, y);\n        this.verticalPan = false;",
     "        this.region = this.regionAt(x, y);\n        this.publishQihuiInputRegion();\n        this.verticalPan = false;"),
    ("                this.region = 'crosshair';\n                this.deps.onPointerMove(x, y);",
     "                this.region = 'crosshair';\n                this.publishQihuiInputRegion();\n                this.deps.onPointerMove(x, y);"),
    ("            this.region = 'axis-sheet';\n            this.moved = true;",
     "            this.region = 'axis-sheet';\n            this.publishQihuiInputRegion();\n            this.moved = true;"),
    ("        this.region = 'pinch';\n        this.dragging = true;",
     "        this.region = 'pinch';\n        this.publishQihuiInputRegion();\n        this.dragging = true;"),
    ("    private cancelLongPress(): void {",
     "    // Read-only host notification: region is chosen by Vela, not the host.\n"
     "    private publishQihuiInputRegion(): void {\n"
     "        if (typeof CustomEvent !== 'undefined')\n"
     "            this.el?.dispatchEvent?.(new CustomEvent('qihui-input-region', { bubbles: true, detail: this.region }));\n"
     "    }\n\n"
     "    private cancelLongPress(): void {"),
]
for old, new in edits:
    if source.count(old) != 1:
        raise SystemExit("Unexpected input source anchor: " + old)
    source = source.replace(old, new, 1)
path.write_text(source)
