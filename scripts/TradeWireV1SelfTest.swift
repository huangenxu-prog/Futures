import Foundation
@main struct TradeWireV1SelfTest {
    static func main() throws {
        let decoder = JSONDecoder()
        func decode(_ json: [String:Any]) throws -> CloudReply {
            try decoder.decode(CloudReply.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let null = NSNull()
        let order: [String:Any] = [
            "id":"fixture-order", "symbol":"SHFE.rb2701", "direction":"BUY", "offset":"OPEN",
            "quantity":4, "remaining":2, "status":"ALIVE", "message":"fixture",
            "terminal":false, "potentiallyOpen":true, "state_text":"服务端状态",
            "action_text":"服务端开平", "filled_quantity":1, "canceled_quantity":null,
            "feedback_key":"stable", "feedback_text":"服务端回报", "feedback_notice":true
        ]
        let position: [String:Any] = [
            "symbol":"SHFE.rb2701", "long":3, "short":1, "frozen_long":1,
            "closable_long":1, "closable_short":null,
            "default_quantity_long":1, "default_quantity_short":1,
            "profit_long_display":null, "profit_short_display":2.5
        ]
        var snapshot: [String:Any] = [
            "protocol_version":1, "trade_mode":"live", "simulation_orders":false,
            "order_submission_enabled":true, "snapshot_ready":true,
            "account":["balance":1000,"margin":12,"risk_text":"服务器风险率"],
            "position_totals":["lots":4,"closable":null,"profit":null],
            "positions":[position],"orders":[order],"working_orders":[order],"fills":[],
            "held_symbols":["SHFE.rb2701"],"fill_total":0,
            "future_additive_field":["ignored":true]
        ]
        let login = try decode(["snapshot":snapshot,"token":"fixture-token"])
        guard let data = login.snapshot else { fatalError("snapshot missing") }
        precondition(data.supportsV1 && data.snapshot_ready)
        // Old gateways omit metadata; newer gateways provide SDK identities.
        precondition(data.instrument_metadata == nil)
        var withMetadata = snapshot
        withMetadata["instrument_metadata"] = [
            "DCE.m2701": ["ins_class": "FUTURE"],
            "DCE.m2701-C-3000": ["ins_class": "OPTION", "underlying": "DCE.m2701", "side": "CALL", "strike": 3000],
            "SHFE.rb2701P3000": ["ins_class": "FUTURE_OPTION", "underlying": "SHFE.rb2701", "side": "PUT", "strike": 3000],
            "incomplete": ["ins_class": "OPTION"]
        ] as [String: [String: Any]]
        let meta = try decode(["snapshot": withMetadata]).snapshot!.instrument_metadata!
        precondition(meta["DCE.m2701"]?.isOption == false)
        precondition(meta["DCE.m2701-C-3000"]?.isOption == true && meta["DCE.m2701-C-3000"]?.side == "CALL")
        precondition(meta["SHFE.rb2701P3000"]?.isOption == true && meta["SHFE.rb2701P3000"]?.strike == 3000)
        precondition(meta["incomplete"]?.isOption == true && meta["incomplete"]?.underlying == nil)
        precondition(data.account.risk_text == "服务器风险率")
        precondition(data.positions[0].closable_long == 1 && data.positions[0].closable_short == nil)
        precondition(data.positions[0].profit_long_display == nil && data.position_totals.profit == nil)
        precondition(data.working_orders[0].stateText == "服务端状态")
        precondition(data.working_orders[0].filled_quantity == 1) // never infer from raw quantity and remaining
        precondition(data.working_orders[0].feedback_text == "服务端回报")
        // Mark-to-market display must never substitute open-cost floating P&L.
        precondition(data.displayPositionProfit == nil && data.displayDailyProfit == nil)
        var pnl = snapshot
        pnl["account"] = ["balance":1000,"risk_text":"--","close_profit":100.0,
                          "position_profit":-20.0,"float_profit":250.0,"commission":3.3]
        let pnlData = try decode(["snapshot":pnl]).snapshot!
        precondition(pnlData.displayPositionProfit == -20)
        precondition(abs(pnlData.displayDailyProfit! - 76.7) < 0.00001)
        pnl["account"] = ["balance":1000,"risk_text":"--","close_profit":100.0,"commission":3.3]
        let missing = try decode(["snapshot":pnl]).snapshot!
        precondition(missing.displayPositionProfit == nil && missing.displayDailyProfit == nil)
        pnl["positions"] = []
        let flat = try decode(["snapshot":pnl]).snapshot!
        precondition(flat.displayPositionProfit == 0)
        precondition(abs(flat.displayDailyProfit! - 96.7) < 0.00001)
        pnl["snapshot_ready"] = false
        let stale = try decode(["snapshot":pnl]).snapshot!
        precondition(stale.displayPositionProfit == nil && stale.displayDailyProfit == nil)
        snapshot["protocol_version"] = 2
        let newer = try decode(["snapshot":snapshot])
        precondition(newer.snapshot?.supportsV1 == false)
        snapshot["protocol_version"] = 1
        snapshot["simulation_orders"] = true
        let simulated = try decode(["snapshot":snapshot])
        precondition(simulated.snapshot?.supportsV1 == false)
        snapshot["simulation_orders"] = false
        snapshot.removeValue(forKey:"position_totals")
        do { _ = try decode(["snapshot":snapshot]); fatalError("missing required snapshot field accepted") }
        catch is DecodingError { }
        let action: [String:Any] = ["title":"服务端按钮","price":null,"enabled":false]
        let ticket: [String:Any] = [
            "symbol":"SHFE.rb2701","buy":action,"sell":action,"close_long":action,"close_short":action,
            "close_sides":["long","short"],"preferred_close_side":null,
            "buy_capacity_text":"—","sell_capacity_text":"—","funding_text":"--",
            "quote_warning":"服务端提示","notices":["未知"],"limit_notices":[],
            "can_step_price":false,"quote_change":null,"quote_change_text":"--"
        ]
        let t = try decode(["ticket":ticket])
        precondition(t.ticket?.buy.price == nil && t.ticket?.buy.enabled == false)
        precondition(t.ticket?.close_sides == ["long","short"] && t.ticket?.preferred_close_side == nil)
        var fundingTicket = ticket
        fundingTicket["funding_text"] = "约多4252.00/空4250.00"
        let legacy = try decode(["ticket":fundingTicket]).ticket
        precondition(legacy?.futures_funding == nil)
        fundingTicket.removeValue(forKey: "funding_text")
        let withoutLegacyText = try decode(["ticket":fundingTicket]).ticket
        precondition(withoutLegacyText?.buy_capacity_text == "—" && withoutLegacyText?.futures_funding == nil)
        fundingTicket["futures_funding"] = ["margin":"2126.00","capacity":"约2","total":"4252.00"]
        let preview = try decode(["ticket":fundingTicket]).ticket?.futures_funding
        precondition(preview?.margin == "2126.00" && preview?.capacity == "约2" && preview?.total == "4252.00")
        fundingTicket["futures_funding"] = null
        fundingTicket["funding_text"] = "约多--/空4250.00"
        let incomplete = try decode(["ticket":fundingTicket]).ticket?.futures_funding
        precondition(incomplete == nil)
        fundingTicket["option_funding"] = ["premium":"1050.00","sellReference":"33153.40"]
        let optionPreview = try decode(["ticket":fundingTicket]).ticket?.option_funding
        precondition(optionPreview?.premium == "1050.00" && optionPreview?.sellReference == "33153.40")
        fundingTicket["option_funding"] = ["premium":"1050.00","sellReference":"--"]
        let partialOption = try decode(["ticket":fundingTicket]).ticket?.option_funding
        precondition(partialOption?.sellReference == "--")
        let draft: [String:Any] = [
            "id":"fixture-confirm","order_id":"fixture-order","symbol":"SHFE.rb2701",
            "price_text":"限价(100)","action_text":"卖出平今，1手","can_confirm":true,"notices":[],
            "close_types":[["key":"today","title":"平今"],["key":"his","title":"平昨"]],
            "close_type":"today"
        ]
        let d = try decode(["draft":draft])
        precondition(d.draft?.close_type == "today" && d.draft?.close_types.count == 2)
        precondition(TradeWireV1.confirm(d.draft!.id) == ["confirmation_id":"fixture-confirm"])
        precondition(TradeWireV1.cancel("fixture-order") == ["id":"fixture-order"])
        let input = TradeWireV1.ticket(symbol:"SHFE.rb2701",priceMode:"opponent",limitPrice:"",quantity:"3",holdingSide:"long",changeBasis:"settlement")
        precondition(Set(input.keys) == Set(["symbol","price_mode","limit_price","quantity","holding_side","change_basis"]))
        let intent = ConfirmedOpenIntent(symbol:"SHFE.rb2701",buy:true,quantity:3,price:2126,generation:UUID())!
        precondition(intent.fields["price"] == "2126.0" && intent.fields["direction"] == "BUY")
        precondition(intent.legacyPrepare["price_mode"] == "limit" && intent.legacyPrepare["quantity"] == "3")
        precondition(ConfirmedOpenIntent(symbol:"SHFE.rb2701",buy:true,quantity:0,price:2126,generation:UUID()) == nil)
        var opening = draft
        opening["price_text"] = "限价(2126)"
        opening["action_text"] = "买入开仓，3手"
        let matching = try decode(["draft":opening]).draft!
        precondition(intent.matches(matching))
        opening["price_text"] = "限价(2127)"
        let repriced = try decode(["draft":opening]).draft!
        precondition(!intent.matches(repriced))
        let close = ConfirmedOpenIntent(symbol:"SHFE.rb2701",buy:false,quantity:1,price:100,generation:UUID(),offset:"CLOSETODAY")!
        precondition(close.fields["offset"] == "CLOSETODAY" && close.fields["direction"] == "SELL" && close.matches(d.draft!))
        precondition(close.selectingCloseType("his")?.legacyPrepare["close_type"] == "his")
        precondition(close.selectingCloseType(nil) == nil)
        precondition(ConfirmedOpenIntent(symbol:"DCE.m2701",buy:false,quantity:1,price:100,generation:UUID(),offset:"CLOSETODAY") == nil)
        let p = TradeWireV1.prepare(input,action:"close_long",closeType:"today")
        precondition(p["action"] == "close_long" && p["close_type"] == "today" && p["quantity"] == "3")
        precondition(TradeWireV1.step(input,delta:-1)["delta"] == "-1")
        precondition(TradeRoute.priceStep.rawValue == "price_step" && TradeRoute.snapshot.isRead)
        var credentials = TradeSavedLogin(key:"fixture-key",username:"fixture-user",password:"fixture-auth",brokerAccount:"fixture-account",brokerPassword:"fixture-trade")
        precondition(credentials.complete)
        credentials.manuallyLoggedOut = true
        let restored = try decoder.decode(TradeSavedLogin.self,from:JSONEncoder().encode(credentials))
        precondition(restored == credentials && restored.manuallyLoggedOut)
        let fields = TradeWireV1.login(credentials)
        precondition(Set(fields.keys) == Set(["username","password","broker_account","broker_password","mode"]))
        precondition(fields["broker_account"] == "fixture-account" && fields["mode"] == "live")
        let url = URL(string:"https://fixture.example")!
        let scope = TradeFeedbackScope(endpoint:url,record:credentials)
        credentials.manuallyLoggedOut = false
        precondition(scope == TradeFeedbackScope(endpoint:url,record:credentials))
        let other = TradeSavedLogin(key:"fixture-key",username:"fixture-user",password:"fixture-auth",brokerAccount:"other",brokerPassword:"fixture-trade")
        precondition(scope != TradeFeedbackScope(endpoint:url,record:other))
        precondition(scope != TradeFeedbackScope(endpoint:URL(string:"https://other.example")!,record:credentials))
        // Independent tracking across overlapping orders and cancellations.
        func feedbackRow(_ id: String, _ key: String, terminal: Bool = false) throws -> CloudSnapshot.Order {
            var row = order
            row["id"] = id; row["feedback_key"] = key; row["terminal"] = terminal
            return try decoder.decode(CloudSnapshot.Order.self, from: JSONSerialization.data(withJSONObject: row))
        }
        let a = try feedbackRow("a","a1")
        let b = try feedbackRow("b","b1")
        let aDone = try feedbackRow("a","a2",terminal:true)
        let bDone = try feedbackRow("b","b2",terminal:true)
        // Reprice only the final SDK remainder after a confirmed terminal event.
        var finished = order
        finished["status"] = "FINISHED"; finished["is_dead"] = true; finished["is_error"] = false
        finished["remaining"] = 1; finished["terminal"] = true
        let original = try decoder.decode(CloudSnapshot.Order.self, from: JSONSerialization.data(withJSONObject: order))
        func replacement(_ changes: [String:Any] = [:]) throws -> ConfirmedOpenIntent? {
            let row = finished.merging(changes) { _, new in new }
            let final = try decoder.decode(CloudSnapshot.Order.self, from: JSONSerialization.data(withJSONObject: row))
            return original.replacementIntent(after: final, price: 3000, generation: UUID())
        }
        let replacementOrder = try replacement()
        precondition(replacementOrder?.quantity == 1 && replacementOrder?.symbol == original.symbol && replacementOrder?.offset == original.offset && replacementOrder?.buy == true)
        precondition(replacementOrder?.id != original.id)
        let invalidCases: [[String: Any]] = [["remaining":0],["remaining":3],["is_dead":false],["is_error":true],["is_error":null],["status":"ALIVE"],["id":"different"],["symbol":"DCE.m2701"],["direction":"SELL"],["offset":"CLOSE"]]
        for invalid in invalidCases {
            let result = try replacement(invalid)
            precondition(result == nil)
        }
        var tracker = TradeFeedbackTracker()
        tracker.trackOrder("a"); tracker.trackOrder("b")
        precondition(tracker.waitingForOrderFeedback("a") && tracker.waitingForOrderFeedback("b"))
        precondition(tracker.reconcile([a,b]).map { $0.id } == ["a","b"])
        precondition(!tracker.waitingForOrderFeedback("a") && !tracker.waitingForOrderFeedback("b"))
        precondition(tracker.reconcile([a,b]).isEmpty)
        tracker.trackCancel("a"); tracker.trackCancel("b")
        precondition(tracker.reconcile([aDone,b]).map { $0.id } == ["a"])
        precondition(!tracker.waitingForCancel("a") && tracker.waitingForCancel("b"))
        precondition(tracker.reconcile([aDone,bDone]).map { $0.id } == ["b"])
        precondition(!tracker.waitingForCancel("b") && tracker.reconcile([aDone,bDone]).isEmpty)
        var retry = TradeReconnectBackoff()
        let delays = [0.0,0.25,0.5,1,2,4,8,8]
        for (i,expected) in delays.enumerated() {
            retry.begin(now: Double(i))
            // A short-lived stream with one initial frame is not stable.
            retry.delivered()
            precondition(retry.failureDelay(now: Double(i)+0.1)==expected)
        }
        retry.begin(now: 20)
        retry.delivered()
        precondition(retry.failureDelay(now:26)==0)
        retry.begin(now:27)
        precondition(retry.failureDelay(now:27)==0.25)
        var independent = TradeReconnectBackoff()
        independent.begin(now:28)
        precondition(independent.failureDelay(now:28)==0)
        let schedule = ["day":[["09:00:00","10:15:00"],["10:30:00","11:30:00"],["13:30:00","15:00:00"]],
                        "night":[["21:00:00","26:30:00"]]]
        let iso = ISO8601DateFormatter()
        let days = ["2026-12-14":"trading","2026-12-15":"trading","2026-12-16":"trading",
                    "2026-12-18":"trading","2026-12-19":"weekend","2026-12-20":"weekend","2026-12-21":"trading"]
        let afternoon = iso.date(from:"2026-12-15T15:30:00+08:00")!
        let next = TradingCountdownPlan.make(status:"NOTRADING",schedule:schedule,days:days,now:afternoon,openingOnly:true)
        precondition(next?.label(at:afternoon,compact:true) == "预计 05:30:00")
        let breakTime = iso.date(from:"2026-12-15T10:20:00+08:00")!
        precondition(TradingCountdownPlan.make(status:"NOTRADING",schedule:schedule,days:days,now:breakTime,openingOnly:true)?.label(at:breakTime,compact:true)=="预计 10:00")
        let open = iso.date(from:"2026-12-15T09:30:00+08:00")!
        precondition(TradingCountdownPlan.make(status:"CONTINOUS",schedule:schedule,days:days,now:open,openingOnly:true)==nil)
        precondition(TradingCountdownPlan.make(status:"CONTINOUS",schedule:schedule,days:days,now:open,openingOnly:false)?.label(at:open,compact:false)=="交易中 · 距本段结束 45:00")
        precondition(TradingCountdownPlan.make(status:"NOTRADING",schedule:schedule,days:days,now:open,openingOnly:true)==nil)
        let midnight = iso.date(from:"2026-12-16T01:00:00+08:00")!
        precondition(TradingCountdownPlan.make(status:"CONTINOUS",schedule:schedule,days:days,now:midnight,openingOnly:false)?.label(at:midnight,compact:false)=="交易中 · 距本段结束 01:30:00")
        let auction = iso.date(from:"2026-12-15T20:57:00+08:00")!
        precondition(TradingCountdownPlan.make(status:"AUCTIONORDERING",schedule:schedule,days:days,now:auction,openingOnly:true)?.label(at:auction,compact:true)=="预计 03:00")
        let notices = try decode(["sdk_notifications":[["type":"MESSAGE","level":"INFO","content":"SDK通知"]]])
        precondition(notices.sdk_notifications?.first?.content=="SDK通知")
        print("TRADE_CLIENT_V1_CONTRACT_OK")
    }
}
