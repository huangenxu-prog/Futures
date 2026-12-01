# Opening funding preview — simulation only

SDK 3.10.6 api.py::_get_margin_rate uses OTG pre_insert_order (OPEN,
volume=1, limit_price=0); cleanup uses empty instrument_id. We use this
read-only message on the existing SDK owner thread, with unique preview
IDs and no nested wait_update. Option support and unique IDs still need
real TqKq verification. No real order/cancel, guessed margin, or quote.margin fallback.

POST /v1/trade/funding {"symbol":"DCE.p2701-C-8000"} requires existing
access and bearer headers. It returns one-lot buy/sell amounts and ages,
null while unavailable. Only TqKq on SDK 3.10.6 enables queries.
Results expire in 20 seconds. This is nominal opening cost, not net
margin after hedge/portfolio offsets.

Acceptance: deploy both gateway files together after offline CI.
Compare a futures contract, CALL and PUT with official QuickTrade
one-lot amounts, then N=4. Check private trade audit events
funding_preview_result. Do not place orders for this test.
Unknown values remain --. Rollback both gateway files; older gateway
returns 404 without preventing other client functions.
