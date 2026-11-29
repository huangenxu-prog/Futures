import Foundation

struct BacktestParameters: Sendable {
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
struct BacktestSignal: Sendable {
    var long = false
    var short = false
    var exit = false
    var stopPrice: Double? = nil
    var exitLong = false
    var exitShort = false
    // nil means all selected decision inputs are known; missing values are not false signals.
    var unavailableInput: String? = nil
}
struct BacktestTrade: Sendable, Identifiable {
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
struct BacktestResult: Sendable {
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
    private struct Position {
        let side, index: Int
        let entry, target, initialStop, plannedRisk: Double
        var stop: Double
        var breakEvenArmed = false
    }

    static func mappedSignals(_ source:String,bars:[FormulaBar],long:String,short:String,stop:String, crossA:String="",crossB:String="",reverseCross:Bool=false) throws -> [BacktestSignal] {
        try mappedSignals(FormulaProgram(source),bars:bars,long:long,short:short,stop:stop,crossA:crossA,crossB:crossB,reverseCross:reverseCross)
    }

    static func mappedSignals(_ program:FormulaProgram,bars:[FormulaBar],long:String,short:String,stop:String, crossA:String="",crossB:String="",reverseCross:Bool=false) throws -> [BacktestSignal] {
        let outputs = try program.evaluate(bars,signalConditions:true)
        let named = Dictionary(uniqueKeysWithValues:outputs.filter{$0.drawing == nil}.map{($0.name,$0.values)})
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
        return try bars.indices.map { i in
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
        let outputs = try FormulaProgram(source).evaluate(bars)
        let named = Dictionary(uniqueKeysWithValues:outputs.filter { $0.drawing == nil }.map { ($0.name,$0.values) })
        guard named["LONG"] != nil || named["SHORT"] != nil else {
            throw FormulaFailure("回测公式须输出 LONG 或 SHORT；可选 EXIT 与 STOP。均线本身不是交易规则。")
        }
        func yes(_ name:String,_ i:Int) -> Bool { (named[name]?[i] ?? 0) > 0 }
        return try bars.indices.map { i in
            if i % 256 == 0 { try Task.checkCancellation() }
            let unavailable = ["LONG","SHORT","EXIT"].first {
                named[$0] != nil && named[$0]?[i]?.isFinite != true
            }
            let stop = named["STOP"] == nil ? nil : (named["STOP"]?[i] ?? Double.nan)
            return BacktestSignal(long:yes("LONG",i),short:yes("SHORT",i),exit:yes("EXIT",i),
                                  stopPrice:stop,unavailableInput:unavailable)
        }
    }

    static func run(bars: [FormulaBar], signals: [BacktestSignal], p: BacktestParameters, startIndex: Int = 0) throws -> BacktestResult {
        guard p.valid, bars.count == signals.count, startIndex >= 0, startIndex < bars.count-1 else {
            throw FormulaFailure("回测参数或历史K线不足")
        }
        let unit = p.multiplier * Double(p.lots)
        let cost = p.feePerSide * Double(p.lots)
        let slip = Double(p.slippageTicks)*p.tick
        let riskDistance = (p.stopRisk-2*cost)/unit-slip
        guard unit.isFinite,cost.isFinite,slip.isFinite,riskDistance.isFinite,riskDistance > 0 else {
            throw FormulaFailure("回测参数超出计算范围")
        }
        var cash = p.initial, peak = p.initial, drawdown = 0.0
        var equity = [Double](), trades = [BacktestTrade]()
        var position: Position?
        var rejected = 0, ambiguous = 0, marginCalls = 0

        func tickRound(_ price:Double,up:Bool) -> Double {
            let ticks = price/p.tick
            return (up ? ceil(ticks-1e-9) : floor(ticks+1e-9))*p.tick
        }

        func close(_ pos:Position,_ price:Double,_ i:Int,_ reason:String) {
            let fill = price-Double(pos.side)*slip
            let rawNet = (fill-pos.entry)*Double(pos.side)*unit-2*cost
            let net = abs(rawNet) < 1e-7 ? 0 : rawNet
            cash += net
            trades.append(BacktestTrade(id:trades.count,side:pos.side,entryIndex:pos.index,
                exitIndex:i,entry:pos.entry,exit:fill,net:net,initialStop:pos.initialStop,
                initialTarget:p.targetR > 0 ? pos.target : nil,plannedRisk:pos.plannedRisk,fees:2*cost,reason:reason))
            position = nil
        }

        for i in startIndex..<bars.count {
            if i % 256 == 0 { try Task.checkCancellation() }
            let bar = bars[i]
            guard [bar.open,bar.high,bar.low,bar.close].allSatisfy(\.isFinite),
                  bar.high >= max(bar.open,bar.close),bar.low <= min(bar.open,bar.close) else { throw FormulaFailure("历史K线含无效价格") }
            if i > startIndex {
                let signal = signals[i-1] // observed only at previous close
                if let input = signal.unavailableInput {
                    throw FormulaFailure("回测信号 \(input) 在第\(i)根历史K线上缺失，无法判断交易决策；请检查公式、预热或数据覆盖")
                }
                var exitedAtOpen = false
                var reverseAllowed = false
                if let pos = position {
                    let gapStop = pos.side > 0 ? bar.open <= pos.stop : bar.open >= pos.stop
                    if gapStop { close(pos,bar.open,i,pos.breakEvenArmed ? "跳空保本止损" : "跳空止损"); exitedAtOpen = true }
                    else if pos.side > 0 ? signal.exitLong : signal.exitShort {
                        close(pos,bar.open,i,"结构失效"); exitedAtOpen = true
                    } else if signal.exit || (pos.side > 0 ? signal.short : signal.long) {
                        reverseAllowed = !signal.exit && (pos.side > 0 ? signal.short && !signal.long : signal.long && !signal.short)
                        close(pos,bar.open,i,"信号平仓"); exitedAtOpen = true
                    }
                }
                if position == nil && (!exitedAtOpen || (p.reverseOnSignal && reverseAllowed)) && i < bars.count-1 && !signal.exit {
                    if signal.long && signal.short { rejected += 1 }
                    else if signal.long || signal.short {
                        let side = signal.long ? 1 : -1
                        let entry = bar.open + Double(side)*slip
                        let intended = signal.stopPrice ?? (entry-Double(side)*riskDistance)
                        // Structural stops round outward; a default budget stop
                        // rounds inward, to the nearest exchange-valid tick.
                        guard intended.isFinite else { throw FormulaFailure("第\(i)根历史K线的结构止损值缺失或无效，无法可靠模拟开仓") }
                        let stop = tickRound(intended,up:signal.stopPrice == nil ? side > 0 : side < 0)
                        let risk = (entry-stop)*Double(side)
                        let netRisk = (risk+slip)*unit+2*cost
                        let margin = abs(entry)*unit*p.marginRate
                        // No adding, no partial margin financing, no entry
                        // with a structural stop farther than the risk cap.
                        if risk > 0 && netRisk <= p.stopRisk+1e-8 && (p.ignoreMargin || (cash >= margin+2*cost && cash > 0)) {
                            // Net target includes both fees and adverse exit slippage.
                            let distance = (netRisk*p.targetR+2*cost)/unit+slip
                            let target = tickRound(entry+Double(side)*distance,up:side > 0)
                            position = Position(side:side,index:i,entry:entry,target:target,initialStop:stop,plannedRisk:netRisk,stop:stop)
                        } else { rejected += 1 }
                    }
                }
            }
            if let pos = position {
                let hitStop = pos.side > 0 ? bar.low <= pos.stop : bar.high >= pos.stop
                let hitTarget = p.targetR > 0 && (pos.side > 0 ? bar.high >= pos.target : bar.low <= pos.target)
                if hitStop && hitTarget { ambiguous += 1 }
                // OHLC does not reveal intrabar order; assume stop first.
                if hitStop {
                    let price = pos.side > 0 ? min(bar.open,pos.stop) : max(bar.open,pos.stop)
                    close(pos,price,i,pos.breakEvenArmed ? "盈利回撤归零" : "止损")
                } else if hitTarget {
                    // No favorable gap fill beyond the specified target.
                    close(pos,pos.target,i,"止盈")
                } else {
                    let marked = cash+(bar.close-pos.entry)*Double(pos.side)*unit-2*cost
                    if !p.ignoreMargin && marked < abs(bar.close)*unit*p.marginRate {
                        marginCalls += 1
                        close(pos,bar.close,i,"模拟保证金不足")
                    } else if i == bars.count-1 {
                        close(pos,bar.close,i,"样本结束平仓")
                    } else if p.breakEvenAfterProfit && !pos.breakEvenArmed {
                        // At a confirmed close, arm the net breakeven stop
                        // for the NEXT bar. Do not infer intrabar sequencing.
                        let breakEven = tickRound(pos.entry+Double(pos.side)*(2*cost/unit+slip),up:pos.side > 0)
                        let profitable = (bar.close-breakEven)*Double(pos.side) > 0
                        if profitable {
                            var armed = pos
                            armed.stop = pos.side > 0 ? max(pos.stop,breakEven) : min(pos.stop,breakEven)
                            armed.breakEvenArmed = true
                            position = armed
                        }
                    }
                }
            }
            let value = position.map { cash+(bar.close-$0.entry)*Double($0.side)*unit-2*cost } ?? cash
            guard value.isFinite else { throw FormulaFailure("回测权益计算溢出") }
            equity.append(value)
            peak = max(peak,value)
            drawdown = max(drawdown,peak > 0 ? (peak-value)/peak : 0)
        }
        return BacktestResult(initial:p.initial,final:cash,trades:trades,equity:equity,
                              maxDrawdown:drawdown,rejected:rejected,ambiguous:ambiguous,marginCalls:marginCalls)
    }
}
