# Post-533 quality batch 6 — Greeks numerical verification

Baseline efd55051a7ebb37ad6999f4ba64f3ec119f8bce1. Batch 5 compile 48052626270 passed, edge-return UI run 48052626322 pending at audit time.

Reviewed pinned upstream TqSdk 3.10.6, commit 4ca1760a9d5908d4ff4e55606ed98ad27be829a1:
- https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/tafunc.py : _get_t_series uses 360-day annualization; get_theta, get_vega, get_rho return annual/unit derivatives.
- https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/objs_not_entity.py : TqOptionGreeksDataFrame uses latest option and underlying prices, option quote timestamp and expiry, optional implied volatility, and upstream Greek functions.
- https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py : query_option_greeks creates this dataframe; it does not rescale the Greeks.

Existing production conversion (theta /360, vega /100, rho /100) is consistent with pinned SDK source. No changes to production formula, rate, quote selection, timestamps, refresh cadence, limits or cache. Add 12 offline cases (CALL/PUT, three strike/expiry/volatility combinations, explicit and implied volatility). Invoke the real pinned SDK API/dataframe calculation with synthetic quotes and no network, then actual production convert_records; compare all five outputs to finite differences of independently implemented scalar BS pricing. Tolerances apply to tests only, not live prices or runtime. CI still required; installed server SDK live samples and quote-time alignment remain unverified. No IPA or deployment.
