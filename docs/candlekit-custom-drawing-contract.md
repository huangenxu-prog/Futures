# CandleKit custom indicator drawing — owner-approved boundary (2026-12-13)

Source before this preparation: `53078e409974fdc36b3bc7841d357755fd7942e7`.
Owner authorizes the visual-only extension, not a replacement of the chart core.

- Keep TqSdk, server, order path, data delivery, native gestures, drawings, scale,
  crosshair and built-in indicator math unchanged.
- Existing shared saved formulas and PineTS output are authoritative. No reimplementation
  of BRT or a separate signal engine.
- Extension at the pinned upstream drawing dispatch only. Uses CandleKit's own clipped
  canvas, visible range, spacing and coordinate transforms; no custom viewport.
  Default indicators take the original drawing path.
- Retain exact output timestamps, values, per-bar colors and signal semantics.
  Missing or unsupported rendering must be explicit, never interpreted as a signal.
- This preparation commit adds only an isolated, digest-pinned hook and a compile/core
  test workflow. It does not link a modified package to the app or claim BRT parity.
- Before app activation: verify the pinned hook compile; build the shared drawing adapter
  against the actual BRT fixture; verify same symbol, timeframe, full warm-up data,
  parameter values, live candle revisions and timestamp-aligned numeric/signals against
  Vela. Test original gestures and built-in chart rendering. Then device preview,
  keeping Vela default. No production deployment.

Prior handoff patch is reference material, not a dependency on retired chart engines.
