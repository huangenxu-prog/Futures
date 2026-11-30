import Foundation

enum QihuiChartEngine: String, CaseIterable, Identifiable {
    case tradingChart = "TradingChart"
    case candleKit = "CandleKit"
    var id: String { rawValue }
    static let storageKey = "qihui.native-chart.engine.v1"
    static func resolve(_ raw:String)->Self { Self(rawValue:raw) ?? .tradingChart }
    static let initial = Self.tradingChart
}
