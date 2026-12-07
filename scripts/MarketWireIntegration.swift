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
        // Fixed regression fixture: both explicitly selected bases must
        // preserve the same last price; neither may substitute the other.
        let basisData = Data(#"{"code":"CZCE.MA701","month":"2701","last":3347,"settlement":3179,"opening":3253}"#.utf8)
        let basisMain = try decoder.decode(MarketDataService.MainContract.self, from: basisData)
        let basisContract = try decoder.decode(MarketDataService.ContractQuote.self, from: basisData)
        precondition(basisMain.change(basis: "settlement") == 168 && basisMain.change(basis: "open") == 94)
        precondition(basisContract.change(basis: "settlement") == 168 && basisContract.change(basis: "open") == 94)
        precondition(abs((basisMain.ratio(basis: "settlement") ?? .nan) - 168.0 / 3179.0) < 1e-12)
        precondition(abs((basisContract.ratio(basis: "open") ?? .nan) - 94.0 / 3253.0) < 1e-12)
        let missingOpen = Data(#"{"code":"CZCE.MA701","month":"2701","last":3347,"settlement":3179}"#.utf8)
        let missingMain = try decoder.decode(MarketDataService.MainContract.self, from: missingOpen)
        let missingContract = try decoder.decode(MarketDataService.ContractQuote.self, from: missingOpen)
        precondition(missingMain.change(basis: "open") == nil && missingContract.change(basis: "open") == nil)
        let pinned = try decoder.decode(MarketDataService.ContractQuote.self, from: Data(#"{"code":"CZCE.MA701","month":"2701","last":2500,"time":"2026-12-07 10:00:00"}"#.utf8))
        func board(_ code: String, _ month: String, _ stamp: String) -> MarketDataService.MainContract {
            MarketDataService.MainContract(code:code,month:month,last:2501,settlement:2490,bid:nil,ask:nil,volume:nil,interest:nil,previousInterest:nil,bidVolume:nil,askVolume:nil,time:stamp)
        }
        let same = board("CZCE.MA701","2701","2026-12-07 10:00:00")
        precondition(pinned.preferredMainDisplay(same,basis:"settlement")?.change(basis:"settlement") == 11)
        precondition(pinned.preferredMainDisplay(board("CZCE.MA701","3701","2026-12-07 10:01:00"),basis:"settlement") == nil)
        precondition(pinned.preferredMainDisplay(board("CZCE.MA705","2705","2026-12-07 10:01:00"),basis:"settlement") == nil)
        precondition(pinned.preferredMainDisplay(board("CZCE.MA701","2701","2026-12-07 09:59:00"),basis:"settlement") == nil)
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
