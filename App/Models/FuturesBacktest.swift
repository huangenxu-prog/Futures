import Foundation

struct BacktestParameters: Codable, Sendable {
    var initial = 50_000.0
    var multiplier: Double
    var tick: Double
    var marginRate: Double
    var feePerSide: Double
    var slippageTicks: Int
    var lots: Int
    var stopRisk: Double
    var targetR: Double
    var breakEvenAfterProfit = false
    var ignoreMargin = false
    var reverseOnSignal = false
    var valid: Bool {
        [initial,multiplier,tick,marginRate,feePerSide,stopRisk,targetR].allSatisfy(\.isFinite)
        && initial > 0 && multiplier > 0 && tick > 0 && marginRate > 0 && marginRate <= 1
        && feePerSide >= 0 && (0...100).contains(slippageTicks) && (1...1000).contains(lots)
        && stopRisk > 0 && targetR >= 0 && targetR <= 100
    }
}
struct BacktestSignal: Codable, Sendable {
    var long = false
    var short = false
    var exit = false
    var stopPrice: Double? = nil
    var exitLong = false
    var exitShort = false
    // nil means all selected decision inputs are known; missing values are not false signals.
    var unavailableInput: String? = nil
}
struct BacktestTrade: Decodable, Sendable, Identifiable {
    let id: Int
    let side: Int
    let entryIndex: Int
    let exitIndex: Int
    let entry: Double
    let exit: Double
    let net: Double
    let initialStop: Double
    let initialTarget: Double?
    let plannedRisk: Double
    let fees: Double
    var realizedR: Double { net/plannedRisk }
    let reason: String
}
struct BacktestResult: Decodable, Sendable {
    let initial: Double
    let final: Double
    let trades: [BacktestTrade]
    let equity: [Double]
    let maxDrawdown: Double
    let rejected: Int
    let ambiguous: Int
    let marginCalls: Int
    var wins: Int { trades.filter { $0.net > 0 }.count }
    var losses: Int { trades.filter { $0.net < 0 }.count }
    var breakevens: Int { trades.count-wins-losses }
    var totalFees: Double { trades.reduce(0) { $0+$1.fees } }
    var averageR: Double? { trades.isEmpty ? nil : trades.reduce(0) { $0+$1.realizedR }/Double(trades.count) }
    var profitFactor: Double? {
        let profit = trades.reduce(0.0) { $0+max(0,$1.net) }
        let loss = trades.reduce(0.0) { $0+max(0,-$1.net) }
        return loss > 0 ? profit/loss : nil
    }
    var winRate: Double? { trades.isEmpty ? nil : Double(wins)/Double(trades.count) }
}

enum FuturesBacktest {
    static func mappedSignals(_ source:String,bars:[FormulaBar],long:String,short:String,stop:String, crossA:String="",crossB:String="",reverseCross:Bool=false) throws -> [BacktestSignal] {
        try mappedSignals(FormulaProgram(luaSource:source),bars:bars,long:long,short:short,stop:stop,crossA:crossA,crossB:crossB,reverseCross:reverseCross)
    }

    static func mappedSignals(_ program:FormulaProgram,bars:[FormulaBar],long:String,short:String,stop:String, crossA:String="",crossB:String="",reverseCross:Bool=false) throws -> [BacktestSignal] {
        let outputs = try program.evaluate(bars,signalConditions:true)
        return try mappedSignals(outputs:outputs,count:bars.count,long:long,short:short,stop:stop,crossA:crossA,crossB:crossB,reverseCross:reverseCross)
    }

    static func mappedSignals(outputs:[FormulaOutput],count:Int,long:String,short:String,stop:String,crossA:String="",crossB:String="",reverseCross:Bool=false) throws -> [BacktestSignal] {
        let named = try validatedSeries(outputs,count:count)
        let crossing = !crossA.isEmpty && !crossB.isEmpty
        guard crossing ? (crossA != crossB && named[crossA] != nil && named[crossB] != nil) : (!long.isEmpty || !short.isEmpty) else { throw FormulaFailure("请选择有效的交易信号") }
        for name in [long,short,stop] where !name.isEmpty {
            guard named[name] != nil else { throw FormulaFailure("映射已失效，请重新选择信号") }
        }
        func yes(_ key:String,_ i:Int)->Bool { guard let v=named[key]?[i] else {return false};return v.isFinite && v != 0 }
        func cross(_ a:String,_ b:String,_ i:Int)->Bool {
            guard i>0, let x=named[a]?[i],let y=named[b]?[i],let px=named[a]?[i-1],let py=named[b]?[i-1] else {return false}
            return x>y && px<=py
        }
        func known(_ key: String, _ i: Int) -> Bool {
            named[key]?[i]?.isFinite == true
        }
        return try (0..<count).map { i in
            if i % 256 == 0 { try Task.checkCancellation() }
            let l = crossing ? cross(reverseCross ? crossB:crossA,reverseCross ? crossA:crossB,i) : yes(long,i)
            let sh = crossing ? cross(reverseCross ? crossA:crossB,reverseCross ? crossB:crossA,i) : yes(short,i)
            let price = stop.isEmpty ? nil : named[stop]?[i]
            let unavailable: String?
            if crossing {
                unavailable = [crossA,crossB].first { key in
                    i == 0 || !known(key,i) || !known(key,i-1)
                }
            } else {
                unavailable = [long,short].first { !$0.isEmpty && !known($0,i) }
            }
            // Missing structural stop must not silently become a fixed-risk entry.
            return BacktestSignal(long:l,short:sh,stopPrice:stop.isEmpty ? nil : (price ?? Double.nan),
                                  unavailableInput:unavailable)
        }
    }

    static func formulaSignals(_ source: String, bars: [FormulaBar]) throws -> [BacktestSignal] {
        try formulaSignals(FormulaProgram(luaSource:source),bars:bars)
    }

    static func formulaSignals(_ program: FormulaProgram, bars: [FormulaBar]) throws -> [BacktestSignal] {
        let outputs = try program.evaluate(bars)
        return try formulaSignals(outputs:outputs,count:bars.count)
    }

    static func formulaSignals(outputs:[FormulaOutput],count:Int) throws -> [BacktestSignal] {
        let named = try validatedSeries(outputs,count:count)
        guard named["LONG"] != nil || named["SHORT"] != nil else {
            throw FormulaFailure("回测公式须输出 LONG 或 SHORT；可选 EXIT 与 STOP。均线本身不是交易规则。")
        }
        func yes(_ name:String,_ i:Int) -> Bool { (named[name]?[i] ?? 0) > 0 }
        return try (0..<count).map { i in
            if i % 256 == 0 { try Task.checkCancellation() }
            let unavailable = ["LONG","SHORT","EXIT"].first {
                named[$0] != nil && named[$0]?[i]?.isFinite != true
            }
            let stop = named["STOP"] == nil ? nil : (named["STOP"]?[i] ?? Double.nan)
            return BacktestSignal(long:yes("LONG",i),short:yes("SHORT",i),exit:yes("EXIT",i),
                                  stopPrice:stop,unavailableInput:unavailable)
        }
    }

    private static func validatedSeries(_ outputs:[FormulaOutput],count:Int) throws -> [String:[Double?]] {
        guard count>=0,outputs.allSatisfy({$0.values.count==count}),Set(outputs.map(\.name)).count==outputs.count else {
            throw FormulaFailure("回测输出名称重复或数列长度不一致")
        }
        return Dictionary(uniqueKeysWithValues:outputs.map{($0.name,$0.values)})
    }

    // Only the signal adapter remains. All execution and accounting run in
    // Backtrader through MarketDataService; there is no local fallback.
    struct ReplayBar: Encodable, Sendable {
        let time: Int64
        let open, high, low, close, volume: Double
    }
    struct ReplayRequest: Encodable, Sendable {
        let bars: [ReplayBar]
        let signals: [BacktestSignal]
        let parameters: BacktestParameters
        let startIndex: Int
    }
    struct ReplayResponse: Decodable, Sendable {
        let engine: String
        let note: String
        let result: BacktestResult
        enum CodingKeys: String, CodingKey { case engine, note }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            engine = try c.decode(String.self, forKey: .engine)
            note = try c.decode(String.self, forKey: .note)
            result = try BacktestResult(from: decoder)
        }
    }
    static func request(bars: [ReplayBar], signals: [BacktestSignal], p: BacktestParameters,
                        startIndex: Int) throws -> ReplayRequest {
        guard p.valid, bars.count == signals.count, startIndex >= 0, startIndex < bars.count-1 else {
            throw FormulaFailure("回测参数或历史K线不足")
        }
        // Discard unusable pre-warmup / final signals. Missing stop values in
        // the tradable range are errors, not silently replaced by budget stops.
        var clean = signals
        for i in clean.indices {
            if i < startIndex || i == clean.count-1 {
                clean[i] = BacktestSignal()
            } else {
                if let input = clean[i].unavailableInput {
                    throw FormulaFailure("回测信号缺失：\(input)")
                }
                if let stop = clean[i].stopPrice, !stop.isFinite {
                    if clean[i].long || clean[i].short { throw FormulaFailure("结构止损值缺失") }
                    clean[i].stopPrice = nil
                }
            }
        }
        return ReplayRequest(bars:bars,signals:clean,parameters:p,startIndex:startIndex)
    }
}
