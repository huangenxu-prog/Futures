# Contract ranking candidate
Owner-approved entry: existing term structure screen, two analysis tabs.
Read-only GET /v1/ranking?symbol=CZCE.MA701&kind=LONG[&day=2026-12-07].
Uses TqSdk 3.10.6 query_symbol_ranking, isolated short-lived session, one in-flight query, bounded cache. No trade access, no polling.
Historical query is limited to one year for current listed contracts, exact day only. Missing changes remain null. Current page totals are for returned rows, not exchange-wide totals.
Production probe screenshot confirmed recent MA701 volume list, other lists still require verification.
This commit is a candidate: deployed market.py has an observed release baseline and must be independently compared before promotion. Do not overwrite the running market release with this branch wholesale. No service restart or IPA authorized by this change.
Further work: cross-list net position summary and trend after same-date completeness checks, live acceptance for all three ranking types, compile and device review.

## Follow-up
Multi-category requests coalesce by key and serialize with a bounded queue; summary compares only complete same-date top-20 long and short lists, no synthetic zero or date fallback. Official SDK calendar is used for explicit historical ranking dates with exact-date fallback if the calendar call fails. Net trend displays up to 20 valid published dates. K-line readiness was already implemented in market.py and serial_history.py; no redundant change. TqSdk 3.10.6 get_trading_status explicitly gates on tq_trading_status entitlement; do not use to reject real orders until verified. Historical main mappings and official backtest comparison need real account/data validation; no production trading changes.