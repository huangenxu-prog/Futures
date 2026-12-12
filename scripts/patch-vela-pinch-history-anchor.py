#!/usr/bin/env python3
"""Keep Vela's active pinch anchored when same-series history indices shift."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
if json.loads((root / "package.json").read_text())["version"] != "0.10.20":
    raise SystemExit("Unexpected Vela version")

def edit(path, old, new):
    p = root / path
    s = p.read_text()
    if s.count(old) != 1:
        raise SystemExit(f"Unexpected source anchor: {path}: {old}")
    p.write_text(s.replace(old, new, 1))

edit("src/renderers/native/core/InputController.ts",
     "    /** Track both fingers: distance ratio zooms, the live midpoint pans (anchor pinned under it). */",
     """    /** Same-series prepend/trim changes logical indices, not the touched candle. */
    shiftHistoryAnchor(shift: number): void {
        if (this.dragging && this.region === 'pinch') this.pinchAnchorLogical += shift;
    }

    /** Track both fingers: distance ratio zooms, the live midpoint pans (anchor pinned under it). */""")
edit("src/renderers/native/NativeRenderer.ts",
     "                this.zoomAnchorLogical += shift;",
     """                this.zoomAnchorLogical += shift;
                this.input?.shiftHistoryAnchor(shift);""")
edit("test/input-touch.test.ts",
     "    return { deps, el, tap, wobbleTap, outAndBackTap, touchDrag, mouseDrag };",
     "    return { deps, el, tap, wobbleTap, outAndBackTap, touchDrag, mouseDrag, cs, ctl };")
p = root / "test/input-touch.test.ts"
with p.open("a") as f:
    f.write("""
describe('Qihui same-series history during a native pinch', () => {
    it.each([1000, -50])('keeps the midpoint anchored when indices shift by %i', (shift) => {
        const { cs, ctl, deps, el } = touchHarness();
        const bars = Array.from({ length: 200 }, (_, i) => (i + 1001) * 1000);
        cs.setBars(bars);
        cs.setViewport({ barSpacing: 10, rightOffset: 2 });
        deps.apply.mockImplementation(vp => cs.setViewport(vp));
        const touch = (type: string, pointerId: number, clientX: number, timeStamp: number) =>
            el.fire(type, { button: 0, pointerId, pointerType: 'touch', clientX, clientY: 100, timeStamp });
        const anchor = cs.xToLogical(400);
        touch('pointerdown', 1, 300, 100);
        touch('pointerdown', 2, 500, 101);
        // The renderer's preserveView path changes indices but keeps the newest candle.
        cs.setBars(shift > 0
            ? [...Array.from({ length: shift }, (_, i) => (i + 1) * 1000), ...bars]
            : bars.slice(-shift));
        ctl.shiftHistoryAnchor(shift);
        touch('pointermove', 1, 350, 120);
        touch('pointermove', 2, 450, 121);
        expect(cs.getViewport().barSpacing).toBeCloseTo(5);
        expect(cs.xToLogical(400)).toBeCloseTo(anchor + shift);
        touch('pointerup', 1, 350, 140);
        touch('pointerup', 2, 450, 141);
        ctl.detach();
    });
});
""")
