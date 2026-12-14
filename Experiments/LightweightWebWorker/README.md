# Experimental Vela-inspired Lightweight Web Worker loop

Not part of the iOS build. No changes to official library bytes, existing Swift/Vela, market data or trade logic.
Uses the exact LightweightChartsIOS v5.2.0 JS asset (Git blob 83eb624abd19a1dd38584714f4bbd280d80abd67)
and the existing pinned PineTS 0.14.0 and session policy. A single browser Worker owns formula execution
and a presentation-only projection; structured clone returns compact chart points. The renderer remains on
the WebView main thread. Full/authoritative-tail input, one in-flight batch plus latest pending snapshot,
version fencing, explicit errors, real official series and viewport.

First experimental support: lines (with line break/step styles), histogram, exact OHLC-matched paint.
Gradients, labels, tables, absolute markers, drawings and other unsupported styles remain explicit.
No claim of complete BRT support, native iOS responsiveness, or a cure for PineTS 0.14.0 mutable array rollback.
Unverified custom Pine retains exact full replay. Execution budget unchanged. Do not switch the shipping app
until browser and actual iOS tests, full BRT rendering/accuracy and device performance acceptance pass.

Source inspirations: Vela v0.11.2 Scheduler and Vela-pinets v0.3.5 PineWorkerEngine. No upstream code copied.
