/* Isolated experiment. NOT included in the app.
 * Derived from Vela v0.11.2 CoinbaseProvider.streamTicker (Apache-2.0):
 * https://github.com/LuxAlgo/Vela/blob/3f2e31d42d96a87a064eacecf33cca4c881669ad/src/data/providers/coinbase/CoinbaseProvider.ts#L346-L395
 * Owner-approved quote-driven forming candle. No scheduler, history store,
 * synthetic candle, SDK patch, trade access or renderer replacement.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory;
  else root.createFormingQuotePreview = factory;
})(globalThis, function createFormingQuotePreview({ symbol, onBar }) {
  // [项目设计·用户授权] First experiment is strictly the observed 15-minute
  // series. Other durations/session calendars need their own SDK evidence.
  const durationMs = 900000;
  let base, latestQuote, liveQuote;
  const belongs = (q, b) => q.time >= b.time && q.time < b.time + durationMs;

  // [官方·Vela CoinbaseProvider] Same-candle quote update and authoritative
  // re-seed: preserve streaming close/extremes; take open/volume/OI from Kline.
  function remember(q) {
    liveQuote = {
      close: q.price,
      high: Math.max(liveQuote?.high ?? q.price, q.price),
      low: Math.min(liveQuote?.low ?? q.price, q.price)
    };
  }
  function emit() {
    onBar(liveQuote ? {
      ...base,
      close: liveQuote.close,
      high: Math.max(base.high, liveQuote.high),
      low: Math.min(base.low, liveQuote.low)
    } : { ...base });
  }
  return {
    quote(q) {
      // Identity and exchange timestamp only; no local delay/window policy.
      if (q.symbol !== symbol || !Number.isFinite(q.time) || !Number.isFinite(q.price)) return;
      if (latestQuote && q.time < latestQuote.time) return;
      latestQuote = q;
      // Never fabricate the next candle or put a post-boundary quote into
      // the previous one. The next actual SDK forming bar unlocks the quote.
      if (!base || !belongs(q, base)) return;
      remember(q);
      emit();
    },
    kline({ symbol: source, period, closed = [], forming }) {
      if (source !== symbol || period !== 900 || !forming) return;
      // A source reset requires the official new-market/reload lifecycle.
      // This experiment takes ordered SDK frames, not a history reconciler.
      if (base && forming.time < base.time) throw new Error('SDK source reset: recreate provider');
      // Confirmed rows are never modified. Pass corrections before the new
      // forming row, so the next official indicator update sees the truth.
      for (const b of closed) onBar(b);
      if (!base || base.time !== forming.time) liveQuote = undefined;
      base = forming;
      if (latestQuote && belongs(latestQuote, base)) remember(latestQuote);
      emit();
    }
  };
});
