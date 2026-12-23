#!/usr/bin/env python3
"""Owner-approved Vela 0.11.4 detail touch zones; opt-in and native geometry only."""
import json
import subprocess
import sys
from pathlib import Path
root = Path(sys.argv[1]).resolve()
if subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip() != '7486fe6bc1c99915ac10620d491eab029b211fbc':
    raise SystemExit('Unexpected Vela revision')
edits = json.loads("{\"src/renderers/native/core/InputController.ts\":[[\"    paneSeparatorAt(y: number): boolean;\",\"    paneSeparatorAt(y: number, hitPx?: number): boolean;\\n    qihuiDetailGestures?(): boolean;\\n    qihuiPage?(direction: 1 | -1): void;\"],[\"    beginPaneResize(y: number): void;\",\"    beginPaneResize(y: number, hitPx?: number): void;\"],[\"type DragRegion = 'data' | 'price' | 'time' | 'separator' | 'drawing' | 'pinch' | 'crosshair' | 'axis-sheet';\",\"type DragRegion = 'data' | 'price' | 'time' | 'separator' | 'drawing' | 'pinch' | 'crosshair' | 'axis-sheet' | 'page-pending' | 'page' | 'page-cancelled';\"],[\"        const freeMatch = this.regionAt(x, y) === 'data' && matchesFreePan(this.freePan, e);\",\"        const coords = this.deps.getCoords();\\n        const qihuiDetail = e.pointerType === 'touch' && !!this.deps.qihuiDetailGestures?.();\\n        const qihuiRightAxis = qihuiDetail && x > coords.width && y >= 0 && y <= coords.height;\\n        const freeMatch = !qihuiRightAxis && this.regionAt(x, y) === 'data' && matchesFreePan(this.freePan, e);\"],[\"            if (this.touches.size === 1 && this.dragging && (this.region === 'data' || this.region === 'crosshair')) {\",\"            if (this.touches.size >= 1 && this.dragging && (this.region === 'page-pending' || this.region === 'page' || this.region === 'page-cancelled')) {\\n                this.touches.set(e.pointerId, { x, y });\\n                this.cancelLongPress();\\n                this.region = 'page-cancelled';\\n                this.capture(e.pointerId);\\n                return;\\n            }\\n            if (this.touches.size === 1 && this.dragging && (this.region === 'data' || this.region === 'crosshair')) {\"],[\"        if (e.button === 0 && this.drawings && this.deps.drawingsClaim?.(x, y)) {\",\"        if (!qihuiRightAxis && e.button === 0 && this.drawings && this.deps.drawingsClaim?.(x, y)) {\"],[\"        this.region = this.regionAt(x, y);\\n        this.verticalPan = false;\",\"        this.region = this.regionAt(x, y);\\n        // Right-axis paging wins at separator crossings; plot dividers drag immediately.\\n        if (qihuiRightAxis) this.region = 'page-pending';\\n        else if (qihuiDetail && this.paneResize && x <= coords.width && y <= coords.height && this.deps.paneSeparatorAt(y, 12)) this.region = 'separator';\\n        this.verticalPan = false;\"],[\"        else if (this.region === 'separator') this.deps.beginPaneResize(y);\",\"        else if (this.region === 'separator') this.deps.beginPaneResize(y, qihuiDetail ? 12 : undefined);\"],[\"        if (e.pointerType === 'touch' && (this.region === 'data' || this.region === 'price' || this.region === 'time')) {\",\"        if (e.pointerType === 'touch' && (this.region === 'data' || this.region === 'price' || this.region === 'time' || this.region === 'page-pending')) {\"],[\"    private startLongPress(x: number, y: number, region: 'data' | 'price' | 'time'): void {\",\"    private startLongPress(x: number, y: number, region: 'data' | 'price' | 'time' | 'page-pending'): void {\"],[\"            this.deps.onAxisLongPress?.(region, x, y);\",\"            this.deps.onAxisLongPress?.(region === 'page-pending' ? 'price' : region, x, y);\"],[\"        // Once a touch travels past the wobble slop it is a pan, not a nascent long-press.\",\"        if (this.dragging && e.pointerType === 'touch') {\\n            if (this.region === 'page' || this.region === 'page-cancelled') return;\\n            if (this.region === 'page-pending') {\\n                if (Math.hypot(x - this.startX, y - this.startY) <= TOUCH_SLOP) return;\\n                this.cancelLongPress();\\n                this.moved = true;\\n                this.region = 'page';\\n                return;\\n            }\\n        }\\n        // Once a touch travels past the wobble slop it is a pan, not a nascent long-press.\"],[\"        const wasTouch = e.pointerType === 'touch';\\n        // Click/tap-hood\",\"        const wasTouch = e.pointerType === 'touch';\\n        if (this.dragging && this.region === 'page-cancelled') {\\n            if (this.touches.size === 0) this.endGesture(e);\\n            this.lastTapT = 0;\\n            return;\\n        }\\n        if (this.dragging && (this.region === 'page' || this.region === 'page-pending')) {\\n            const dx = x - this.startX, dy = y - this.startY;\\n            // Classify by total release travel, even when WebKit coalesces move events.\\n            const accepted = Math.abs(dy) >= 40 && Math.abs(dy) >= 0.8 * Math.abs(dx);\\n            if (this.region === 'page' || Math.hypot(dx, dy) > TOUCH_SLOP) {\\n                this.endGesture(e);\\n                this.lastTapT = 0;\\n                if (accepted && this.deps.qihuiDetailGestures?.()) this.deps.qihuiPage?.(dy < 0 ? 1 : -1);\\n                return;\\n            }\\n            this.region = 'price'; // native clean-tap/double-tap reset; never a scale drag\\n        }\\n        // Click/tap-hood\"]],\"src/renderers/native/NativeRenderer.ts\":[[\"            paneSeparatorAt: (y) => this.paneSeparatorAt(y),\\n            beginPaneResize: (y) => this.beginPaneResize(y),\",\"            paneSeparatorAt: (y, hitPx) => this.paneSeparatorAt(y, hitPx),\\n            beginPaneResize: (y, hitPx) => this.beginPaneResize(y, hitPx),\\n            qihuiDetailGestures: () => !!container.closest('[data-qihui-detail-gestures=\\\"true\\\"]'),\\n            qihuiPage: (direction) => container.dispatchEvent(new CustomEvent('qihui:page', { detail: direction, bubbles: true })),\"],[\"    private paneSeparatorAt(y: number): boolean {\\n        return this.separatorPaneIndexAt(y) !== null;\",\"    private paneSeparatorAt(y: number, hitPx = SEPARATOR_HIT_PX): boolean {\\n        return this.separatorPaneIndexAt(y, hitPx) !== null;\"],[\"    private separatorPaneIndexAt(y: number): number | null {\",\"    private separatorPaneIndexAt(y: number, hitPx = SEPARATOR_HIT_PX): number | null {\"],[\"Math.abs(y - panes[i]!.bounds.top) <= SEPARATOR_HIT_PX\",\"Math.abs(y - panes[i]!.bounds.top) <= hitPx\"],[\"    private beginPaneResize(y: number): void {\\n        const i = this.separatorPaneIndexAt(y);\",\"    private beginPaneResize(y: number, hitPx = SEPARATOR_HIT_PX): void {\\n        const i = this.separatorPaneIndexAt(y, hitPx);\"]]}")
# [用户明确授权 2026-12-22] Extend the already-owned price-axis gesture:
# keep vertical classification unchanged; deliberate left release opens trade only.
edits["src/renderers/native/core/InputController.ts"].extend([
    ["    qihuiPage?(direction: 1 | -1): void;",
     "    qihuiPage?(direction: 1 | -1): void;\n    qihuiTradeEntry?(): void;"],
    ["                if (accepted && this.deps.qihuiDetailGestures?.()) this.deps.qihuiPage?.(dy < 0 ? 1 : -1);",
     "                if (this.deps.qihuiDetailGestures?.()) {\n"
     "                    if (accepted) this.deps.qihuiPage?.(dy < 0 ? 1 : -1);\n"
     "                    // Owner 2026-12-22: a deliberate leftward axis swipe opens the existing trade page.\n"
     "                    else if (dx <= -40 && -dx >= 1.6 * Math.abs(dy)) this.deps.qihuiTradeEntry?.();\n"
     "                }"],
])
edits["src/renderers/native/NativeRenderer.ts"].append([
    "            qihuiPage: (direction) => container.dispatchEvent(new CustomEvent('qihui:page', { detail: direction, bubbles: true })),",
    "            qihuiPage: (direction) => container.dispatchEvent(new CustomEvent('qihui:page', { detail: direction, bubbles: true })),\n"
    "            qihuiTradeEntry: () => container.dispatchEvent(new CustomEvent('qihui:trade-entry', { bubbles: true })),",
])
# Owner 2026-12-23: Vela retains its own double-tap pairing and price-axis
# hit test. The immersive right-axis double tap opens the app indicator panel.
edits["src/renderers/native/core/InputController.ts"].extend([
    ["    qihuiTradeEntry?(): void;", "    qihuiTradeEntry?(): void;\n    qihuiIndicatorMenu?(x: number, y: number): boolean;"],
    ["        if (region === 'price') this.deps.resetPriceScale(x, y);",
     "        if (region === 'price') {\n"
     "            if (!this.deps.qihuiIndicatorMenu?.(x, y)) this.deps.resetPriceScale(x, y);\n"
     "        }"],
])
edits["src/renderers/native/NativeRenderer.ts"].append([
    "            qihuiTradeEntry: () => container.dispatchEvent(new CustomEvent('qihui:trade-entry', { bubbles: true })),",
    "            qihuiTradeEntry: () => container.dispatchEvent(new CustomEvent('qihui:trade-entry', { bubbles: true })),\n"
    "            qihuiIndicatorMenu: (x, y) => {\n"
    "                if (x <= this.coords.width || y < 0 || y > this.coords.height || !container.closest('[data-qihui-indicator-entry=\\\"true\\\"]')) return false;\n"
    "                container.dispatchEvent(new CustomEvent('qihui:indicator-menu', { bubbles: true }));\n"
    "                return true;\n"
    "            },",
])
for rel, pairs in edits.items():
    path = root / rel
    source = path.read_text()
    for before, after in pairs:
        if source.count(before) != 1:
            raise SystemExit('Unexpected pinned Vela source: ' + rel + ': ' + before[:80])
        source = source.replace(before, after, 1)
    path.write_text(source)
print('VELA_DETAIL_TOUCH_ZONES_PATCH_OK')
