import { describe, it, expect, vi, afterEach } from 'vitest';
import { InputController, type InputControllerDeps } from '../src/renderers/native/core/InputController';
import { CoordinateSystem } from '../src/renderers/native/core/CoordinateSystem';

function harness(enabled = true, immersiveIndicators = false) {
    const cs = new CoordinateSystem();
    cs.setSize(300, 300, 1);
    cs.setBars([1000, 2000, 3000, 4000, 5000]);
    cs.setViewport({ barSpacing: 10, rightOffset: 2 });
    const deps = {
        getCoords: () => cs, apply: vi.fn(), zoomTo: vi.fn(), fling: vi.fn(),
        onPointerMove: vi.fn(), onClick: vi.fn(), onAxisLongPress: vi.fn(), beginPriceScale: vi.fn(),
        priceScaleBy: vi.fn(), beginPricePan: () => false, pricePanBy: vi.fn(),
        resetPriceScale: vi.fn(), dataDblClick: vi.fn(),
        paneSeparatorAt: (y: number, hit = 4) => Math.abs(y - 180) <= hit,
        beginPaneResize: vi.fn(), paneResizeBy: vi.fn(), endPaneResize: vi.fn(),
        resetPaneSize: vi.fn(), resetView: vi.fn(),
        qihuiDetailGestures: () => enabled,
        qihuiPage: vi.fn(),
        qihuiPlotContact: vi.fn(),
        qihuiTradeEntry: vi.fn(),
        qihuiIndicatorMenu: vi.fn((x: number, y: number) => enabled && immersiveIndicators && x > cs.width && y >= 0 && y <= cs.height),
    } satisfies InputControllerDeps;
    const handlers = new Map<string, (e: unknown) => void>();
    const el = {
        addEventListener: (t: string, f: (e: unknown) => void) => handlers.set(t, f),
        removeEventListener: () => {}, getBoundingClientRect: () => ({left: 0, top: 0}),
        style: { setProperty() {} }, setPointerCapture() {}, releasePointerCapture() {},
    };
    const ctl = new InputController(deps);
    ctl.attach(el as unknown as HTMLElement);
    function fire(t: string, x: number, y: number, stamp = 0, id = 1, pointerType = 'touch') {
        handlers.get(t)?.({button: 0, pointerId: id, pointerType, clientX: x, clientY: y, timeStamp: stamp});
    }
    function swipe(x: number, y: number, dx: number, dy: number) {
        fire('pointerdown', x, y);
        fire('pointermove', x + dx / 2, y + dy / 2, 30);
        fire('pointermove', x + dx, y + dy, 60);
        fire('pointerup', x + dx, y + dy, 80);
    }
    return {ctl, deps, fire, swipe};
}
afterEach(() => vi.useRealTimers());
describe('Qihui right-axis touch-zone ownership', () => {
    it('right price axis scales both directions throughout main and study heights, never pages', () => {
        const {deps, swipe} = harness();
        swipe(320, 80, 0, -60);
        swipe(320, 80, 0, 60);
        swipe(320, 250, 0, -60);
        swipe(320, 210, 0, 60);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        expect(deps.beginPriceScale).toHaveBeenCalledTimes(4);
        expect(deps.priceScaleBy).toHaveBeenCalledWith(-60);
        expect(deps.priceScaleBy).toHaveBeenCalledWith(60);
        expect(deps.fling).not.toHaveBeenCalled();
    });
    it('plots preserve horizontal pan and hand vertical paging to UIKit without changing viewport', () => {
        const {deps, swipe} = harness();
        swipe(100, 80, 100, 0);
        swipe(100, 250, 100, 0);
        expect(deps.apply.mock.calls.length).toBeGreaterThan(2);
        deps.apply.mockClear();
        deps.fling.mockClear();
        swipe(100, 250, 0, -70);
        swipe(100, 80, 0, 70);
        expect(deps.qihuiPlotContact).toHaveBeenCalledWith(100,250);
        expect(deps.qihuiPlotContact).toHaveBeenCalledWith(100,80);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        expect(deps.apply.mock.calls).toHaveLength(2);
        expect(deps.fling).not.toHaveBeenCalled();
    });
    it('axis scales vertical diagonal swipes, retains horizontal action and takes priority at divider', () => {
        const {deps, swipe} = harness();
        swipe(320, 180, -50, -40);
        swipe(320, 180, -50, 40);
        swipe(320, 180, -51, 40);
        swipe(320, 100, -100, 0);
        swipe(320, 100, 0, 39);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        expect(deps.beginPaneResize).not.toHaveBeenCalled();
        expect(deps.priceScaleBy).toHaveBeenCalledWith(-40);
        expect(deps.priceScaleBy).toHaveBeenCalledWith(40);
    });
    it('only deliberate leftward touch beginning on the right axis opens trade', () => {
        const {deps, swipe, fire} = harness();
        swipe(320, 80, -60, 0);
        swipe(320, 250, -60, 8);
        expect(deps.qihuiTradeEntry).toHaveBeenCalledTimes(2);
        swipe(320, 80, 60, 0);
        swipe(320, 80, -39, 0);
        swipe(320, 80, -60, 39);
        swipe(100, 80, -60, 0);
        swipe(100, 250, -60, 0);
        swipe(320, 80, -45, -50);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        fire('pointerdown', 320, 80, 1000);
        fire('pointermove', 260, 80, 1020);
        fire('pointercancel', 260, 80, 1040);
        fire('pointerdown', 320, 80, 1100);
        fire('pointermove', 260, 80, 1120);
        fire('pointerdown', 280, 80, 1130, 2);
        fire('pointerup', 280, 80, 1140, 2);
        fire('pointerup', 260, 80, 1160);
        expect(deps.qihuiTradeEntry).toHaveBeenCalledTimes(2);
        const disabled = harness(false);
        disabled.swipe(320, 80, -60, 0);
        expect(disabled.deps.qihuiTradeEntry).not.toHaveBeenCalled();
    });
    it('native clean axis double tap opens settings only in immersive detail', () => {
        for (const immersive of [false, true]) {
            const {deps, fire} = harness(true, immersive);
            const tap = (x: number, stamp: number) => {
                fire('pointerdown', x, 80, stamp);
                fire('pointerup', x, 80, stamp + 20);
            };
            tap(320, 1000);
            expect(deps.qihuiIndicatorMenu).not.toHaveBeenCalled();
            tap(320, 1180);
            expect(deps.qihuiIndicatorMenu).toHaveBeenCalledTimes(1);
            expect(deps.resetPriceScale).toHaveBeenCalledTimes(immersive ? 0 : 1);
            expect(deps.qihuiTradeEntry).not.toHaveBeenCalled();
            expect(deps.qihuiPage).not.toHaveBeenCalled();
            tap(100, 2000);
            tap(100, 2180);
            expect(deps.dataDblClick).toHaveBeenCalledTimes(1);
            expect(deps.qihuiIndicatorMenu).toHaveBeenCalledTimes(1);
        }
    });
    it('divider drags immediately within 12px, without paging or long hold', () => {
        const {deps, fire} = harness();
        fire('pointerdown', 100, 190);
        expect(deps.beginPaneResize).toHaveBeenCalledWith(190, 12);
        fire('pointermove', 100, 230, 30);
        expect(deps.paneResizeBy).toHaveBeenCalledWith(40);
        fire('pointerup', 100, 230, 60);
        expect(deps.endPaneResize).toHaveBeenCalledTimes(1);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
    });
    it('axis long press and native plot crosshair remain, cancelled and multitouch axis swipes never page', () => {
        vi.useFakeTimers();
        const {deps, fire} = harness();
        fire('pointerdown', 320, 80);
        vi.advanceTimersByTime(350);
        expect(deps.onAxisLongPress).toHaveBeenCalledWith('price',320,80);
        fire('pointerup', 320, 80, 400);
        fire('pointerdown', 100, 250, 500);
        vi.advanceTimersByTime(350);
        expect(deps.onPointerMove).toHaveBeenCalledWith(100,250);
        fire('pointerup', 100, 250, 900);
        fire('pointerdown', 320, 80, 1000);
        fire('pointermove', 320, 150, 1030);
        fire('pointercancel', 320, 150, 1050);
        fire('pointerdown', 320, 80, 1100);
        fire('pointermove', 320, 140, 1120);
        fire('pointerdown', 280, 80, 1140, 2);
        fire('pointerup', 280, 80, 1160, 2);
        fire('pointerup', 320, 150, 1180);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        expect(deps.priceScaleBy).toHaveBeenCalled();
    });
    it('disabled detail mode keeps native axis scale; disabled resize never grabs separator', () => {
        const normal = harness(false);
        normal.swipe(320, 80, 0, 70);
        expect(normal.deps.priceScaleBy).toHaveBeenCalled();
        expect(normal.deps.qihuiPage).not.toHaveBeenCalled();
        const {ctl, deps, fire} = harness();
        ctl.paneResize = false;
        fire('pointerdown', 100, 190);
        fire('pointermove', 100, 230, 30);
        fire('pointerup', 100, 230, 60);
        expect(deps.beginPaneResize).not.toHaveBeenCalled();
        expect(deps.qihuiPage).not.toHaveBeenCalled();
    });
});
