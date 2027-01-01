#!/usr/bin/env python3
"""Owner-approved mobile price-axis shortcut to Vela's existing horizontal zoom."""
from pathlib import Path
import subprocess
import sys
root = Path(sys.argv[1]).resolve()
if subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip() != '7486fe6bc1c99915ac10620d491eab029b211fbc':
    raise SystemExit('Unexpected Vela revision')
file = root / 'src/renderers/native/core/InputController.ts'
s = file.read_text()
def replace(old,new):
    global s
    if s.count(old) != 1:
        raise SystemExit('Unexpected Vela source: '+old[:100])
    s = s.replace(old,new,1)
# Keep desktop mouse and wheel behaviour; on iPhone a price-axis press must not
# freeze the price range. Existing plot paging, separator, pinch and tap paths stay owned by Vela.
replace("        if (this.region === 'price') this.deps.beginPriceScale(x, y);", "        if (this.region === 'price') {\n            if (e.pointerType !== 'touch') this.deps.beginPriceScale(x, y);\n        }")
# Factor the existing native time-axis formula without changing its behaviour.
replace('    private readonly onMove = (e: PointerEvent): void => {', '''    /** Existing Vela time-axis zoom, anchored at the current right edge.
     *  Owner 2026-12-31: the mobile price-axis vertical drag is a second entrance
     *  to exactly this operation, not a manual vertical-price-window transform.
     */
    private scaleTimeAxisBy(delta: number): void {
        const barSpacing = clampBarSpacing(this.startBarSpacing * Math.exp(-delta * TIME_SCALE_K));
        this.deps.apply({ barSpacing, rightOffset: this.startRightOffset });
    }

    private readonly onMove = (e: PointerEvent): void => {''')
replace('''                    this.region = 'price';
                    this.deps.beginPriceScale(this.startX, this.startY);
                    this.deps.priceScaleBy(dy);''','''                    this.region = 'price';
                    this.deps.resetPriceScale(this.startX, this.startY);
                    this.scaleTimeAxisBy(dy);''')
replace('''            if (this.region === 'price') {
                if (Math.abs(y - this.startY) > slop) this.moved = true;
                this.deps.priceScaleBy(y - this.startY);
            } else if (this.region === 'separator') {''','''            if (this.region === 'price') {
                if (e.pointerType === 'touch') {
                    if (!this.moved && Math.abs(y - this.startY) > slop) {
                        this.moved = true;
                        this.deps.resetPriceScale(this.startX, this.startY);
                    }
                    if (this.moved) this.scaleTimeAxisBy(y - this.startY);
                } else {
                    if (Math.abs(y - this.startY) > slop) this.moved = true;
                    this.deps.priceScaleBy(y - this.startY);
                }
            } else if (this.region === 'separator') {''')
replace('''                const barSpacing = clampBarSpacing(this.startBarSpacing * Math.exp((this.startX - x) * TIME_SCALE_K));
                this.deps.apply({ barSpacing, rightOffset: this.startRightOffset });''','''                this.scaleTimeAxisBy(x - this.startX);''')
replace('''            // A coalesced release can be the first move. Restore the native axis-scale path.
            if (this.region === 'page-pending' && Math.hypot(dx, dy) > TOUCH_SLOP && Math.abs(dy) >= 0.8 * Math.abs(dx)) {
                this.deps.beginPriceScale(this.startX, this.startY);
                this.deps.priceScaleBy(dy);''','''            // A coalesced release can be the first move. Use the same native viewport zoom.
            if (this.region === 'page-pending' && Math.hypot(dx, dy) > TOUCH_SLOP && Math.abs(dy) >= 0.8 * Math.abs(dx)) {
                this.deps.resetPriceScale(this.startX, this.startY);
                this.scaleTimeAxisBy(dy);''')
# A final touch location may be coalesced even after a drag. Match the last visible
# viewport to that location, keeping double-taps and horizontal actions unchanged.
replace('''        // Click/tap-hood of this release. A mouse uses the latched travel (`moved`)''','''        if (this.dragging && wasTouch && this.region === 'price' && this.moved) {
            this.scaleTimeAxisBy(y - this.startY);
            this.lastTapT = 0;
        }
        // Click/tap-hood of this release. A mouse uses the latched travel (`moved`)''')
file.write_text(s)
