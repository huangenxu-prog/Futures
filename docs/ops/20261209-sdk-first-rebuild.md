# SDK-first market and trading rebuild — 2026-12-09

Branch: rebuild/pinets-pilot. No production deployment or live order tests.

## Reviewed upstream
MiniBT Desk source pinned at https://github.com/MiniBtMaster/minibt/tree/d751af369fe773f5c68e1ecfd102a4e1957f861f (MIT, copyright 2025 owen9527). Reviewed minibt/desk/trading.py, accounts.py, feeds.py. No upstream code vendored in this batch.
- Adopt the SDK-first architectural pattern (explicit user order parameters, official insert_order/cancel_order, SDK-owned account/position/order entities).
- Do not import trading.py wholesale: market_price falls back to position average; modify_order initiates replacement without proving old-order cancellation; poll_orders treats FINISHED as fill without sufficient terminal-state distinction; TypeError fallback can retry a mutation. Close-plan logic can default unknown position fields to zero and silently split quantities.
- Do not import accounts.py wholesale: unknown fields can become zero, retrieval errors become empty records, and output tables are truncated by limit. Qihui must preserve authoritative unknowns and full records.
- Do not import feeds.py: it monkey-patches wait_update and accesses SDK private members. Existing Qihui official get_kline_serial/register_update_notify loop is retained.

## Delivered in this batch
Opt-in SSE same-candle deltas; full frames on first connection, new candle, historical correction or metadata change. Existing intraday-average stream remains full. Native-to-WebKit same-candle delta acknowledgement; existing Vela/PineTS libraries unchanged. Trade command dispatch prioritizes queued order/cancel commands over read-only commands while preserving mutation FIFO; remove redundant account-wide projection at admission and before quote acquisition. Queue, owner, durable-ledger and SDK-call timings in existing audit log; timing is not broker acknowledgement or exchange latency. Existing persistent idempotency, account generation, exact confirmed order parameters, and official SDK calls unchanged.

## Not delivered / verification gates
No full MiniBT replacement: upstream behaviors listed above fail the real-order safety requirements. No change to margin-provider private dependencies, independent order feedback stream, startup cache policy, historical depth or live push frequency. No measured device performance claim. Candidate must pass canonical market, Vela numerical, UI regression and Galaxy live-contract tests; deployed compatibility and actual live latency require separate controlled acceptance. No automatic production deployment.
