import Foundation

// Contract metadata and display labels for the TqSdk cloud trading UI.
// Orders, positions, fills, margin and P&L are not simulated on the phone.
struct PaperContract: Codable, Equatable, Sendable, Identifiable {
    var id: String { symbol }
    let symbol:String
    let name:String
    let tick:Double?
    let multiplier:Double?
    let last:Double?
    let bid:Double?
    let ask:Double?
    // Optional option metadata.
    let option:PaperOptionDetails?

    init(symbol:String,name:String,tick:Double?,multiplier:Double?,last:Double?,bid:Double?,ask:Double?,option:PaperOptionDetails? = nil) {
        self.symbol = symbol;self.name = name;self.tick = tick;self.multiplier = multiplier
        self.last = last;self.bid = bid;self.ask = ask;self.option = option
    }
    var isOption:Bool {option != nil}
    private static let optionSymbolRegex = try! NSRegularExpression(pattern: #"^[A-Za-z]+\.[A-Za-z]+[0-9]{3,4}-?[CPcp]-?[0-9]+(?:\.[0-9]+)?$"#)
    static func isOptionSymbol(_ symbol: String) -> Bool {
        optionSymbolRegex.firstMatch(in: symbol, range: NSRange(symbol.startIndex..., in: symbol)) != nil
    }
    var optionTitle:String? {
        option.map{$0.side == "CALL" ? "看涨期权" : "看跌期权"}
    }
    func actionTitle(direction:PaperDirection,offset:PaperOffset)->String {
        guard let optionTitle else {
            let long = offset == .open ? direction == .buy : direction == .sell
            return (offset == .open ? "开" : "平") + (long ? "多" : "空")
        }
        return direction.title+optionTitle
    }
    var displayName:String {
        guard let option else {return name}
        let side = option.side == "CALL" ? "看涨" : "看跌"
        return name+" "+side+" "+option.strike.formatted(.number.grouping(.never))
    }
    var productCode:String {
        let future = option?.underlying ?? symbol
        return String(future.dropLast(future.reversed().prefix{$0.isNumber}.count))
    }
    var isConcreteFuture:Bool {
        let parts = symbol.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count == 2, ["SHFE","DCE","CZCE","GFEX","INE","CFFEX"].contains(String(parts[0])) else { return false }
        let body = parts[1]
        let prefix = body.prefix { $0.isASCII && $0.isLetter }
        let suffix = body.dropFirst(prefix.count)
        return !prefix.isEmpty && (3...4).contains(suffix.count) && suffix.allSatisfy{$0.isASCII && $0.isNumber}
    }

    var hasMetadata:Bool {
        guard let tick,let multiplier,tick.isFinite,tick > 0,multiplier.isFinite,multiplier > 0 else {return false}
        if let option {
            let underlying = PaperContract(symbol:option.underlying,name:name,tick:nil,multiplier:nil,last:nil,bid:nil,ask:nil)
            return underlying.isConcreteFuture && symbol.hasPrefix(option.underlying)
                && symbol != option.underlying && ["CALL","PUT"].contains(option.side)
                && option.strike.isFinite && option.strike > 0
        }
        return isConcreteFuture
    }
}
struct PaperOptionDetails:Codable,Equatable,Sendable {
    let underlying:String
    let side:String
    let strike:Double
}

enum PaperDirection:String,Codable,CaseIterable,Sendable {
    case buy,sell
    var title:String { self == .buy ? "买入" : "卖出" }
}
enum PaperOffset:String,Codable,CaseIterable,Sendable {
    case open,close
    var title:String { self == .open ? "开仓" : "平仓" }
}
