"""Ensure the frozen trade client cannot revert to local business policies."""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
view = (root / "App/Views/CloudTradingAccountView.swift").read_text()
wire = (root / "App/Models/TradeWireV1.swift").read_text()
policy = (root / "App/Models/TradeQuotePolicy.swift").read_text()
for name in ("premium", "openingMargin", "referenceOpeningCapacity", "totalCloseCapacity",
             "closeCapacity", "confirmedWorkingDisplay", "accountSnapshotUsable",
             "isNormalSessionPause", "ticketWarning", "completeMoneyTotal"):
    assert not re.search(r"TradeQuotePolicy\." + name + r"\b", view), name
    assert not re.search(r"static func " + name + r"\b", policy), name
assert 'case priceStep = "price_step"' in wire
assert '["confirmation_id": id]' in wire
assert 'body: TradeWireV1.confirm(draft.id)' in view
assert 'body: TradeWireV1.login(record)' in view
assert 'body: TradeWireV1.cancel(id)' in view
assert 'data.supportsV1' in view
assert 'TradeKeychain.remember(record' in view
assert 'TradeKeychain.save(session' not in view
assert 'action: "order"' not in view
assert 'action: "funding"' not in view
assert 'session.submit(' not in view
for required in ('session.followSnapshots()', 'session.followTicket(ticketInput)',
                 'await followQuote(c, request: request)', 'await followHoldingQuotes(symbols)'):
    assert required in view, required
for retired in ('shouldPoll(', 'reconcileSoon(', 'mutationRefreshTask', 'lastPollStarted',
                'session.refresh()', 'warmHoldingQuotes(', 'refreshQuote('):
    assert retired not in view and retired not in policy, retired
print("TRADE_CLIENT_EVENT_ONLY_OK")
