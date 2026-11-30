# TA-Lib C 0.6.4 (partial source package)
Official upstream commit 43f9d5042ecc4bd367941846494ad907bf20ea50, tag v0.6.4: https://github.com/TA-Lib/ta-lib
Unmodified C sources and headers for SMA, WMA, EMA, MAX, MIN, SUM, ATR, TRANGE, SAR, MINUS_DM, VAR, STDDEV, DEMA, TEMA, MAXINDEX, MININDEX and initialization. Local SwiftPM manifest/module map only. Other TA-Lib functions are not linked. See LICENSE.

Qihui's thin C bridge only calls the pinned official internal EMA with arbitrary smoothing coefficient. Variance and standard deviation call the official TA_VAR and TA_STDDEV directly, without numerical compensation. The STDDEV source is byte-identical to upstream blob a799500cb08fb22d78a43c85d7ff81c94d11955c.
