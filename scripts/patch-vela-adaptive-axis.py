#!/usr/bin/env python3
"""Qihui compact chart: adaptive shared price gutter on reviewed Vela v0.10.20."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
if json.loads((root / "package.json").read_text())["version"] != "0.10.20":
    raise SystemExit("Unexpected Vela package version")
path = root / "src/renderers/native/NativeRenderer.ts"
source = path.read_text()
edits = json.loads(r'''[
  [
    "import { PriceAxisTickSource } from './chrome/priceAxisTicks';",
    "import { PriceAxisTickSource } from './chrome/priceAxisTicks';\nimport { countdownText, formatCountdown } from './chrome/countdown';\nimport { clockCorrection } from '../../core/util/wall-clock';"
  ],
  [
    "    private rightAxisW = RIGHT_AXIS_W; // total right-gutter width (master column + merged-scale columns)",
    "    private rightAxisW = RIGHT_AXIS_W; // total right-gutter width (master column + merged-scale columns)\n    private qihuiMasterAxisW = RIGHT_AXIS_W;"
  ],
  [
    "        const w = RIGHT_AXIS_W + AXIS_COL_W * this.maxOwnScaleColumns();",
    "        const merged = this.maxOwnScaleColumns();\n        const w = merged === 0 && this.mountContainer?.closest('.qihui-detail')\n            ? this.qihuiMasterAxisW : RIGHT_AXIS_W + AXIS_COL_W * merged;"
  ],
  [
    "    // ── indicators ──\n\n    /**",
    "    // Qihui compact detail only. Measure the exact formatted labels using the\n    // chrome canvas font; all ordinary panes share ONE gutter. Merged own-scale\n    // columns retain upstream geometry and hit testing unchanged.\n    private measureQihuiAxisWidth(): void {\n        if (!this.mountContainer?.closest('.qihui-detail') || this.maxOwnScaleColumns() !== 0 ||\n            this.coords.barCount === 0 || this.coords.width <= 1) return;\n        const ctx = this.chromeCanvas.getContext('2d');\n        if (!ctx) return;\n        const font = `${this.scene.style.fontSize}px ${this.theme.fontFamily}`;\n        ctx.save();\n        let required = 36;\n        const measure = (text: string, major = false): void => {\n            if (!text) return;\n            ctx.font = major ? `600 ${font}` : font;\n            // Axis ticks start at +6; chips use +1 and 8px total padding.\n            // Leave a small additional outer-edge breathing space.\n            required = Math.max(required, ctx.measureText(text).width + 12);\n        };\n        try {\n            for (const pane of this.scene.orderedPanes()) {\n                if (pane.collapsed || pane.bounds.height <= 0) continue;\n                const pct = percentScaleFor(this.scene, pane);\n                const height = pane.bounds.height;\n                if (this.scene.showAxisLabels) {\n                    for (const t of this.priceAxisTicks.ticksFor(this.scene, pane, this.coords)) measure(t.label, t.major === true);\n                    for (const band of pane.axisBands ?? []) measure(band.label);\n                }\n                // Reserve the crosshair's actual formatting, not just nice round\n                // tick labels: fractional or negative values may be longer.\n                const { min, max } = pane.scale;\n                for (const fraction of [0, 0.13, 0.37, 0.73, 0.91, 1]) {\n                    const v = min + (max - min) * fraction;\n                    if (Number.isFinite(v)) measure(formatAxisValue(pane.scale, height, v, pct, this.scene.priceMintick, pane.axisFormat, this.scene.format, 'crosshair'));\n                }\n                if (pane.kind === 'price') {\n                    const last = this.bars[this.bars.length - 1];\n                    if (last && this.scene.showPriceLabel) {\n                        measure(formatAxisValue(pane.scale, height, last.close, pct, this.scene.priceMintick, undefined, this.scene.format, 'lastPrice'));\n                    }\n                    if (last && this.scene.showCountdown && !this.scene.variableDuration &&\n                        countdownText(last.time, this.coords.barInterval, clockCorrection.now(), this.scene.format) !== null) {\n                        measure(formatCountdown(this.coords.barInterval, this.scene.format));\n                    }\n                }\n            }\n        } finally {\n            ctx.restore();\n        }\n        // Four-pixel buckets and an eight-pixel shrink threshold avoid axis\n        // oscillation on ordinary ticks. Never shrink during a gesture/hover.\n        const fullW = this.coords.width + this.rightAxisW;\n        const next = Math.min(Math.max(1, Math.floor(fullW - 80)), Math.ceil(required / 4) * 4);\n        if (next === this.rightAxisW ||\n            (next < this.rightAxisW && (this.rightAxisW - next < 8 || this.animator.active || this.scene.crosshair))) return;\n        this.qihuiMasterAxisW = next;\n        this.rightAxisW = next;\n        this.publishGutters();\n        // The canvas bitmap dimensions have NOT changed. Update the shared\n        // coordinate transform directly instead of recursively calling syncSize.\n        this.coords.setSize(Math.max(1, fullW - next), this.coords.height, this.coords.dpr);\n        this.scene.crosshair = null;\n        this.layoutPanes();\n        this.computeScales();\n        this.stampScaleInvert();\n    }\n\n    // ── indicators ──\n\n    /**"
  ],
  [
    "        this.stampScaleInvert(); // flip axes (if inverted) before any layer reads pane.scale",
    "        this.stampScaleInvert(); // flip axes (if inverted) before any layer reads pane.scale\n        this.measureQihuiAxisWidth();"
  ]
]''')
for old, new in edits:
    if source.count(old) != 1:
        raise SystemExit("Unexpected Vela axis source anchor: " + old[:100])
    source = source.replace(old, new, 1)
path.write_text(source)
print("VELA_ADAPTIVE_PRICE_AXIS_SOURCE_PATCH_OK")
