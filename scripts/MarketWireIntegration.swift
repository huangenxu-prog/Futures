import Foundation

@main
struct MarketWireIntegration {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder()
        func bytes(_ name: String) throws -> Data {
            try Data(contentsOf: folder.appendingPathComponent(name))
        }
        func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
            try decoder.decode(type, from: bytes(name))
        }
        let catalog = try decode([FuturesInstrument].self, "catalog.json")
        precondition(catalog.count == 1 && catalog[0].id == "CZCE.MA" && catalog[0].name == "甲醇")
        let main = try decode([String: MarketDataService.MainContract].self, "main.json")
        precondition(main["CZCE.MA"]?.code == "CZCE.MA701" && main["CZCE.MA"]?.last == 2501)
        let contracts = try decode([MarketDataService.ContractQuote].self, "contracts.json")
        precondition(contracts.count == 1 && contracts[0].priceTick == 1 && contracts[0].volumeMultiple == 10)
        let quote = try decode(MarketDataService.ContractQuote.self, "quote.json")
        precondition(quote.code == "CZCE.MA2701" && quote.bid == nil && quote.openMinLimitVolume == 2)
        let options = try decode([MarketDataService.OptionQuote].self, "options.json")
        precondition(options.count == 1 && options[0].side == "PUT" && options[0].strike == 2500)
        let option = try decode(MarketDataService.OptionQuote.self, "option.json")
        precondition(option.code == "CZCE.MA2701P2500" && option.paperContract(underlying:"CZCE.MA2701",name:"甲醇").hasMetadata)
        let live = try decode(MarketDataService.CandlePush.self, "live.json")
        let history = try decode(MarketDataService.CandlePush.self, "history.json")
        guard let bars = live.bars, let older = history.bars else { fatalError("missing bars") }
        precondition(live.symbol == "CZCE.MA2701" && bars.count == 8 && bars.last?.closeInterest == 108)
        precondition(history.symbol == live.symbol && older == Array(bars.prefix(5)))
        let raw = try bytes("live.json")
        let obj = try JSONSerialization.jsonObject(with: raw) as? [String:Any]
        precondition(obj?["source"] as? String == "live")
        var stream = SSEFrameDecoder<MarketDataService.CandlePush>()
        var frames: [MarketDataService.CandlePush] = []
        for byte in try bytes("intraday.sse") {
            try stream.append(Data([byte]),epoch:1,uptime:1) { frames.append($0.value) }
        }
        precondition(frames.count == 1)
        let frame = frames[0]
        precondition(frame.symbol == live.symbol && frame.bars == bars && frame.bar == nil)
        precondition(frame.trading_day != nil && frame.session_start == bars[2].time && frame.session_complete == true)
        precondition(frame.averages == [nil,nil,2500.5,nil,nil,nil,nil,2501.5])
        let backtest = try decode(FuturesBacktest.ReplayResponse.self, "backtest.json")
        precondition(backtest.engine == "Backtrader" && abs(backtest.result.final-10056)<1e-7)
        precondition(backtest.result.equity.count == 6 && backtest.result.trades.count == 1)
        print("SWIFT_SERVER_WIRE_INTEGRATION_OK")
    }
}
