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
assert 'body: TradeWireV1.confirm(draft.id)' not in view
assert 'body: TradeWireV1.login(record)' in view
assert 'body: TradeWireV1.cancel(id)' in view
assert 'data.supportsV1' in view
assert 'TradeKeychain.remember(record' in view
assert 'TradeKeychain.save(session' not in view
assert 'action: "order"' not in view
assert 'action: "funding"' not in view
assert 'session.submit(' not in view
for required in ('session.followSnapshots()', 'session.followTicket(previewTicketInput)',
                 'await followQuote(c, request: request)'):
    assert required in view, required
for retired in ('shouldPoll(', 'reconcileSoon(', 'mutationRefreshTask', 'lastPollStarted',
                'session.refresh()', 'warmHoldingQuotes(', 'refreshQuote('):
    assert retired not in view and retired not in policy, retired
# Static regressions: asynchronous result ownership and recovery gates.
# These complement compilation, not a simulated device network test.
# Owner 2026-12-15: foreground login only from saved authorized credentials.
assert view.count("await session.recover(address: address)") == 1
assert view.count("await session.recover(address: address, automatic: true)") == 1
assert view.count("await connectDefault()") == 1
assert "guard scenePhase == .active, !feedbackLayoutProbe else { return }" in view
assert "else if !showConnectionSettings {" in view
recovery = view.split("func recover(",1)[1].split("var actionMessage",1)[0]
assert "guard !busy, !signedIn, !recovering, !Task.isCancelled" in recovery
assert "guard !manualLogout, !loginRejected, !automaticRecoveryAttempted" in recovery
assert "let saved = TradeKeychain.saved(address), saved.complete" in recovery
assert "!saved.manuallyLoggedOut" in recovery
assert recovery.index("automaticRecoveryAttempted = true") < recovery.index("await login(address: address, record: record)")
assert recovery.count("await login(") == 1
assert "if data.snapshot_ready { automaticRecoveryAttempted = false }" in view
assert "if case .replaced = reason {" in view
assert "stopped.manuallyLoggedOut = true" in view
assert "record.manuallyLoggedOut = true" in view
assert "func beginForegroundRecovery()" in view
assert "交易连接中断，正在重连。" in view
assert "交易连接已断开，请手动重新登录。" not in view
assert "var canTrade: Bool { signedIn && endpoint != nil && token != nil }" in view
assert not __import__("re").search(r"\bmutating\b", view)
for method, next_method in (("func submitOpen(", "func cancel(_ id:"),
                            ("func cancel(_ id:", "private let http:")):
    body = view.split(method,1)[1].split(next_method,1)[0]
    assert "let current = generation" in body
    assert body.count("guard generation == current, signedIn else { return }") == 2
install = view.split("private func install(",1)[1].split("func recover(",1)[0]
assert "if feedbackScope != scope {" in install
assert install.index("if feedbackScope != scope {") < install.index("feedbackTracker = TradeFeedbackTracker()") < install.index("feedbackScope = scope")
expiry = view.split("private func expireSession(",1)[1].split("func followSnapshots()",1)[0]
assert "feedbackTracker =" not in expiry and "feedbackScope = nil" not in expiry
logout = view.split("func logout()",1)[1].split("private func request(",1)[0]
assert "feedbackScope = nil" in logout and "feedbackTracker = TradeFeedbackTracker()" in logout
submission = view.split("func submitOpen(",1)[1].split("func cancel(_ id:",1)[0]
assert "feedbackTracker.trackOrder(intent.id)" in submission
assert submission.count("if feedbackTracker.waitingForOrderFeedback(intent.id)") == 2
cancel = view.split("func cancel(_ id:",1)[1].split("private let http:",1)[0]
assert "feedbackTracker.trackCancel(id)" in cancel
assert cancel.count("if feedbackTracker.waitingForCancel(id)") == 2
assert "reconcileOrders(data.orders ?? [])" in view and "feedbackTracker.reconcile(rows)" in view
assert 'events(path: "orders", fields: nil)' in view and "if !separateOrderFeedback { reconcile(data) }" in view
# Owner 2026-12-18: only a native trade reconnect with unresolved orders
# may reuse the existing feedback banner. No raw SDK notices or trade actions.
assert "if let notice = reply.tradeReconnectNotice { showFeedback(notice) }" in view
assert "reply.sdk_notifications" not in view and "userFacingContent" not in view
assert 'code == 2019112902' in wire and 'conn_id?.hasPrefix("td_")' in wire
assert '$0.state_text == "待确认"' in wire
# Snapshot stream ownership and stale-state invalidation, not a network simulation.
stream = view.split("func followSnapshots()",1)[1].split("func followTicket(",1)[0]
assert stream.index("snapshotStreamRun = run") < stream.index("snapshot = nil; latencyMS = nil") < stream.index("while !Task.isCancelled")
assert "if snapshotStreamRun == run && generation == current {" in stream
assert "guard snapshotStreamRun == run, generation == current else" in stream
assert "guard !Task.isCancelled, generation == current, snapshotStreamRun == run else" in stream
snapshot_follow = stream.split("private func followOrderFeedback(",1)[0]
failure = snapshot_follow.split("} catch {",1)[1]
assert "if let failure = error as? CloudTradeError, failure.isSessionExpiry {" in failure
assert failure.count("expireSession(") == 1
transient = failure.split("expireSession(failure)",1)[1].split("return\n                }",1)[1]
assert "snapshot = nil; latencyMS = nil" in transient
assert "retry.failureDelay()" in transient
assert "expireSession(" not in transient and "login(" not in transient and "request(" not in transient
assert "guard canTrade, generation == intent.generation" in submission
assert "guard signedIn, let url = endpoint, let token else" in cancel
for veto in ("snapshotUsable", "potentiallyOpen", "!busy", "order_submission_enabled"):
    assert veto not in cancel, veto
step = view.split("private func stepPrice(",1)[1].split("private func choose(",1)[0]
# Price editing is local; the SDK decides the confirmed instruction.
assert "session." not in step and "Task {" not in step
assert "NSDecimalRound" in step and "selectedPrice =" in step
ticket = view.split("private var currentTicket:",1)[1].split("private func effectivePrice(",1)[0]
assert "loadedTicketKey == ticketKey" in ticket and "tradeTicket?.symbol == selected?.symbol" in ticket
gate = view.split("private func validOrder(",1)[1].split("private var priceInput:",1)[0]
assert "session.canTrade" in gate and "effectivePrice" in gate and "currentTicket" not in gate
assert "guard !Task.isCancelled, ticketKey == key, session.signedIn" in view
# Exact quote streams must enforce the same response identity contract
# as the corresponding HTTP endpoints, before invoking any subscriber.
market = (root / "App/Models/MarketDataService.swift").read_text()
for method, next_method, quote_type in (
    ("static func streamContractQuote(", "static func streamOptionQuote(", "ContractQuote"),
    ("static func streamOptionQuote(", "static func streamQuotes(", "OptionQuote"),
):
    body = market.split(method,1)[1].split(next_method,1)[0]
    assert f"validate: {{ (quote: {quote_type}) in" in body
    assert "quote.code == symbol" in body
    assert "}, onEvent: onEvent)" in body
events = market.split("private static func events<",1)[1].split("static func streamContractQuote(",1)[0]
assert events.index("guard validate?(value) ?? true") < events.index("onEvent(value)")
# Owner 2026-12-15: native SSE transport only, no application-owned frame FIFO.
for retired in ("AsyncThrowingStream", "SSEConnectionRouter", "SSEEventReceiver", "OperationQueue(", "MainActor.run"):
    assert retired not in market, retired
# Owner approved native Data chunks for the B-arm diagnostic preview.
assert "transport.dataTask(with: request)" in events
assert "task.delegate = receiver" in events
assert "URLSessionDataDelegate" in events
assert "didReceive data: Data" in events
assert "try parser.append(data," in events
assert "DispatchQueue.main.sync" in events and "self.onEvent(value)" in events
assert "withTaskCancellationHandler" in events and "receiver.cancel(task)" in events
assert "task.cancel()" in events and "completionHandler(nil)" in events
assert "for try await byte in bytes" not in events
assert "transport.bytes(for: request)" not in events
# Feedback timeout applies equally to rejection, success and pending
# messages, while leaving the order tracker and record data untouched.
feedback = view.split("private func showFeedback(",1)[1].split("private func reconcile(",1)[0]
assert "feedbackTask?.cancel()" in feedback
assert "Task.sleep(for: .seconds(4))" in feedback
assert "guard !Task.isCancelled" in feedback
assert "self.actionMessage = nil" in feedback
assert "transient" not in feedback and "feedbackTracker" not in feedback.split("feedbackTask = Task",1)[1]
assert "showFeedback(order.feedback_text)" in view
assert "successNotice" not in view
records = view.split("private var recordsPanel:",1)[1].split("private func fixedRecords",1)[0]
# The production banner must hang from the fixed divider BELOW the
# record tabs, outside the flexible scrolling area. Preserve noninteractive
# feedback and the single authoritative notification path.
anchor = records.split('.accessibilityIdentifier("trade.record.tabs")',1)[1].split("GeometryReader { geometry in",1)[0]
assert "Divider()" in anchor and ".overlay(alignment: .topLeading)" in anchor
assert '.offset(y: 8)' in anchor
assert '.accessibilityIdentifier("trade.feedback.banner")' in anchor
assert "session.actionMessage" in anchor and ".allowsHitTesting(false)" in anchor
assert "session.actionMessage" not in records.split("GeometryReader { geometry in",1)[1]
assert view.count("let message = session.actionMessage")==1
# Display prices and change do not wait on a ticket round trip.
display = view.split("private func effectivePrice(",1)[1].split("private func priceText(",1)[0]
assert "currentTicket" not in display and "selected?.ask" in display and "selected?.bid" in display
change = view.split("private var quoteChange: Double?",1)[1].split("private var orderPanel:",1)[0]
assert "currentTicket" not in change and "last - reference" in change
assert 'limitPrice: priceMode == .limit ? selectedPrice : ""' in view
# A one-lot preview for blank quantity must never be order admission.
assert 'if selectedQuantityText.isEmpty { fields["quantity"] = "1" }' in view
assert "selectedQuantity > 0" in gate
close = view.split("private func beginClose(",1)[1].split("private func clearClose(",1)[0]
assert "selectedQuantity > 0" in close and "ConfirmedOpenIntent" in close
assert "selectedSDKPosition" not in close and "snapshotUsable" not in close
assert "previewTicketInput" not in close
# The opening dialog is local, but exact intent and account generation are frozen.
opening = view.split("private func tradeButton(",1)[1].split("private var canStepPrice:",1)[0]
assert "ConfirmedOpenIntent" in opening and "prepare(action:" not in opening
submission = view.split("func submitOpen(",1)[1].split("func cancel(_ id:",1)[0]
assert "generation == intent.generation" in submission
assert "feedbackTracker.trackOrder(intent.id)" in submission
assert "intent.isClose ? .submitClose : .submitOpen" in submission
assert "body: intent.fields" in submission and submission.count("try await request(")==1
for retired in ("func prepare(action:", "func confirm(_ draft:", "preparedDraft", "prepareGeneration", ".legacyPrepare", "action: .prepare", "action: .confirm"):
    assert retired not in view, retired
assert "snapshotUsable" not in submission and "order_submission_enabled" not in submission
for retired in ("followHoldingQuotes(", "recentTradeQuotes", "seedHoldingQuote(", "TradeQuotePolicy.accepts(", "qihuiLiveQuotes"):
    assert retired not in view, retired
assert "catch {" in submission and "request(" not in submission.split("catch {",1)[1]
print("TRADE_CLIENT_EVENT_ONLY_OK")

assert 'reply.session_error == "session_replaced"' in view
assert 'X-Qihui-Session-Reason' in view
assert 'failure.isSessionExpiry' in view
assert 'case .expired, .replaced: return true' in view
assert '交易账户已在其他终端登录' in view
