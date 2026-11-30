# Dual native renderer evaluation — implementation checkpoint
Pinned NativeKLineView 3c7688d and CandleKit 834f561 are the same author samples already tested on-device. This isolated branch does not change mature-stack/main, the production gateway, or pagination.
- Prepare both original dependencies via CI, preserving upstream renderers. NativeKLineView upstream demo calculation/serialization helpers are extracted into a generated adapter, without the demo UI or mock data.
- A native-only surface dispatches between the two engines and shares the host's data window.
- First checkpoint: built-in indicators, CandleKit drawings/history/crosshair, NativeKLineView original draw commands. Existing KLineChart remains on non-production preview paths until the full replacement is verified.
- Blocking follow-ups: NativeKLineView custom formula plots, selected candle/history callbacks, hollow/doji styling, per-indicator parameter/color controls, persistence and pagination gesture acceptance. CandleKit formula protocol and full catalog adapter also require completion. Do not promote this checkpoint to production or claim feature parity.

## Follow-up
Modern Swift compatibility aliases are patched only in the generated NativeKLineView package. Original gesture handlers forward timestamp selection and oldest-edge events; live data and drawing commands are applied in order on the UI thread. Native chart does not trigger CandleKit's formula/indicator calculation. CandleKit drawings are stored by symbol and period. Native formula rendering, doji/hollow style, native drawing persistence, independent full parameter editor and real-device verification remain open.

## Native formula and appearance candidate
The native renderer's existing HTKLineDrawProtocol now receives timestamp-aligned host formula data, reusing its native coordinate mapping and drawing helpers. Overlay formulas render over price; the native single sub-indicator slot may select one custom sub formula instead of a native sub indicator. Native hollow-up/doji appearance is adapted in the original candle drawing method. CandleKit uses its own formula protocol. No custom gesture or extra pane architecture. Build/device acceptance still pending; CandleKit doji, full independent parameter editing, native drawing persistence remain pending.

## Parameter and color adaptation
CandleKit's public initializer is unlabeled (fixed prior CI compile error). Each renderer has its own stored native parameters and six-color indicator palette, accessible from the existing indicator settings button. NativeKLineView uses the author example's indicator computations with configurable defaults; CandleKit uses its native parameter catalog. Upstream Apache-2.0 and MIT license texts are included in the packaged app. Pending: build, native drawings, CandleKit doji, device tests.

## Drawing persistence and doji styling
NativeKLineView stores completed upstream drawing objects in timestamp/price coordinates, keyed by contract and period. CandleKit doji color uses a narrowly scoped optional native style property and its original normal/reveal batching. Native codec skips unchanged chart inputs; it is never instantiated by CandleKit. Both native renderers remain mutually exclusive. Build and real-device acceptance are required; the patches are not evidence of runtime success.
