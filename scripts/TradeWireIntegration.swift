@main
struct TradeWireIntegration {
    static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func read(_ name: String) throws -> CloudReply {
            try JSONDecoder().decode(CloudReply.self, from: Data(contentsOf: dir.appendingPathComponent(name)))
        }
        let login = try read("trade-login.json")
        let reply = try read("trade-snapshot.json")
        precondition(login.token?.isEmpty == false && reply.token == nil)
        guard let data = reply.snapshot, let first = login.snapshot else { fatalError("no snapshot") }
        precondition(data.trade_mode == "simulation" && data.simulation_orders == true)
        precondition(data.order_submission_enabled == true && data.snapshot_age_ms == 5)
        precondition(data.account.balance == 100000 && first.account.available == 80000)
        precondition(data.account.risk_ratio == nil && data.account.commission == 12 && data.account.close_profit == 125.5)
        precondition(data.positions.count == 1 && data.positions[0].symbol == "SHFE.rb2701")
        let position = data.positions[0]
        precondition(position.long == 3 && position.frozen_long == 1)
        precondition(position.close_long_today == 1 && position.close_long_his == 1)
        let orders = Dictionary(uniqueKeysWithValues: (data.orders ?? []).map { ($0.id,$0) })
        precondition(orders.count == 5)
        precondition(orders["working"]?.stateText == "挂单")
        precondition(orders["partial"]?.stateText == "部分成交")
        precondition(orders["terminal"]?.stateText == "已结束")
        precondition(orders["filled"]?.stateText == "已成")
        precondition(orders["rejected"]?.stateText == "废单")
        precondition(orders["terminal"]?.message == "SDK原始消息")
        precondition(orders["terminal"]?.potentiallyOpen == false)
        precondition(data.fills?.count == 1 && data.fills?.first?.quantity == 3)
        precondition(data.fills?.first?.commission == nil && data.fills?.first?.offset == "CLOSE")
        print("SWIFT_TRADE_WIRE_INTEGRATION_OK")
    }
}
