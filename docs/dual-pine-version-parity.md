# Dual-engine PineTS parity gate (2026-12-13)

The deployed Vela addon is `@luxalgo/vela-pinets@0.3.5`. Its upstream tag
`v0.3.5` resolves to `95936d46dcd432b4d90f0a944b22d971a01eadcd` and its
lockfile pins PineTS 0.13.1. The worker build bundles PineTS rather than
using the app's independent JavaScriptCore runtime. The latter is pinned
to 0.14.0. This verifies source dependency divergence; the actual npm
worker bundle must also be independently confirmed.

Do not assume equal results merely because both use PineTS. The newly
added version differential compares the exact dependency releases with
the same synthetic closed/unfinished/revised bars, with LINE1, ROC and
existing MACD, trend stop, fills and original BRT fixtures. It compares
timestamps, values, colors, gradient data and drawing payloads, and fails
on differences requiring investigation. It is not a substitute for
actual Vela worker and Swift host parity with identical history, parameters,
symbol metadata, closing boundaries and live updates.

No runtime version or formula algorithm was changed. Do not upgrade the
stable Vela bundle or downgrade the standalone runtime without establishing
compatibility and the approved release scope.
