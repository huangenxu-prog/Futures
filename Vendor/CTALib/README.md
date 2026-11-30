# TA-Lib C 0.6.4 (partial source package)
Official upstream commit 43f9d5042ecc4bd367941846494ad907bf20ea50, tag v0.6.4: https://github.com/TA-Lib/ta-lib
Unmodified C sources and headers for SMA, WMA, EMA, MAX, MIN, SUM, ATR, TRANGE, SAR, MINUS_DM and initialization. Local SwiftPM manifest/module map only. Other TA-Lib functions are not linked. See LICENSE.

Additional official functions: VAR, MAXINDEX, MININDEX. Qihui's thin C bridge uses the pinned upstream internal EMA with arbitrary smoothing coefficient and calls official VAR on independently centered windows; the bridge is not upstream source. The variance adapter trades additional native computation for numerical stability. No alternate old indicator implementation is retained.
