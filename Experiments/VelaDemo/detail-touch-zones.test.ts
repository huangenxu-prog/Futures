import { describe, it, expect, vi, afterEach } from 'vitest';
import { InputController, type InputControllerDeps } from '../src/renderers/native/core/InputController';
import { CoordinateSystem } from '../src/renderers/native/core/CoordinateSystem';

function harness(mode: 'study' | null = 'study', enabled = true) {
    const cs = new CoordinateSystem();
    cs.setSize(300, 300, 1);
    cs.setBars([1000, 2000, 3000, 4000, 5000]);
    cs.setViewport({ barSpacing: 10, rightOffset: 2 });
    const deps = {
        getCoords: () => cs, apply: vi.fn(), zoomTo: vi.fn(), fling: vi.fn(),
        onPointerMove: vi.fn(), onClick: vi.fn(), beginPriceScale: vi.fn(),
        priceScaleBy: vi.fn(), beginPricePan: () => false, pricePanBy: vi.fn(),
        resetPriceScale: vi.fn(), dataDblClick: vi.fn(),
        paneSeparatorAt: (y: number, hit = 4) => Math.abs(y - 180) <= hit,
        beginPaneResize: vi.fn(), paneResizeBy: vi.fn(), endPaneResize: vi.fn(),
        resetPaneSize: vi.fn(), resetView: vi.fn(),
        qihuiDetailGestures: () => enabled,
        qihuiPageMode: (y: number) => y > 180 ? mode : null,
        qihuiPage: vi.fn(),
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
describe('Qihui native touch-zone ownership', () => {
    it('study vertical swipes page in both directions without panning or flinging', () => {
        const {deps, swipe} = harness();
        swipe(100, 260, 40, -70);
        swipe(100, 210, 40, 70);
        expect(deps.qihuiPage.mock.calls).toEqual([[1], [-1]]);
        expect(deps.apply).toHaveBeenCalledTimes(2); // freeze only
        expect(deps.fling).not.toHaveBeenCalled();
    });
    it('main still pans, but horizontal or short study swipes neither pan nor page', () => {
        const {deps, swipe} = harness();
        swipe(100, 150, 100, 0);
        expect(deps.apply.mock.calls.length).toBeGreaterThan(1);
        deps.apply.mockClear();
        deps.fling.mockClear();
        swipe(100, 240, 100, 20);
        swipe(100, 240, 0, -39);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        expect(deps.apply).toHaveBeenCalledTimes(2); // freeze only, no pan
        expect(deps.fling).not.toHaveBeenCalled();
    });
    it('study paging accepts shorter and wider diagonal swipes but not horizontal swipes', () => {
        const {deps, swipe} = harness();
        swipe(100, 240, 50, -40);
        swipe(100, 240, -50, 40);
        swipe(100, 240, 51, 40);
        swipe(100, 240, 100, 0);
        expect(deps.qihuiPage.mock.calls).toEqual([[1], [-1]]);
        expect(deps.apply).toHaveBeenCalledTimes(4);
        expect(deps.fling).not.toHaveBeenCalled();
    });
    it('no study pane: vertical swipes from anywhere never page', () => {
        const {deps, swipe} = harness(null);
        swipe(100, 250, 30, -70);
        swipe(100, 290, 50, -110);
        swipe(100, 80, 0, 170);
        swipe(100, 150, 0, -130);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
    });
    it('separator has a wider touch hit zone but requires the native 350ms hold', () => {
        vi.useFakeTimers();
        const {deps, fire} = harness();
        fire('pointerdown', 100, 190);
        fire('pointermove', 100, 230, 30);
        vi.advanceTimersByTime(400);
        fire('pointerup', 100, 230, 430);
        expect(deps.beginPaneResize).not.toHaveBeenCalled();
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        fire('pointerdown', 100, 190, 500);
        vi.advanceTimersByTime(350);
        expect(deps.beginPaneResize).toHaveBeenCalledWith(190, 12);
        fire('pointermove', 100, 220, 900);
        fire('pointerup', 100, 220, 920);
        expect(deps.paneResizeBy).toHaveBeenCalledWith(30);
        expect(deps.endPaneResize).toHaveBeenCalledTimes(1);
        expect(deps.qihuiPage).not.toHaveBeenCalled();
    });
    it('crosshair hold, cancel, two-finger pinch and disabled mode never page', () => {
        vi.useFakeTimers();
        const {deps, fire} = harness();
        fire('pointerdown', 100, 250);
        vi.advanceTimersByTime(350);
        fire('pointermove', 100, 100, 400);
        fire('pointerup', 100, 100, 420);
        expect(deps.onPointerMove).toHaveBeenCalledWith(100, 250);
        fire('pointerdown', 100, 250, 500);
        fire('pointermove', 100, 150, 530);
        fire('pointercancel', 100, 150, 550);
        fire('pointerdown', 100, 250, 600);
        fire('pointermove', 100, 210, 620);
        fire('pointerdown', 200, 250, 640, 2);
        fire('pointermove', 220, 230, 660, 2);
        fire('pointerup', 220, 230, 680, 2);
        deps.apply.mockClear();
        fire('pointermove', 155, 140, 690);
        fire('pointerup', 155, 140, 700);
        expect(deps.apply).not.toHaveBeenCalled(); // surviving study finger must not pan
        expect(deps.qihuiPage).not.toHaveBeenCalled();
        const normal = harness('study', false);
        normal.swipe(100, 260, 0, -100);
        expect(normal.deps.qihuiPage).not.toHaveBeenCalled();
    });
    it('disabled resize never grabs a separator', () => {
        vi.useFakeTimers();
        const {ctl, deps, fire} = harness();
        ctl.paneResize = false;
        fire('pointerdown', 100, 190);
        vi.advanceTimersByTime(400);
        fire('pointerup', 100, 190, 450);
        expect(deps.beginPaneResize).not.toHaveBeenCalled();
    });
});
