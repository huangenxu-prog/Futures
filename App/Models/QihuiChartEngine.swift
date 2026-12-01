import Foundation

enum QihuiChartEngine: String, CaseIterable, Identifiable {
    case tradingChart = "TradingChart"
    case candleKit = "CandleKit"
    var id: String { rawValue }
    static let storageKey = "qihui.native-chart.engine.v1"
    // Old enum retained solely for legacy settings/preview source compatibility during migration.
    // Stored engine selection no longer controls any live chart.
    static func resolve(_ raw:String)->Self { .tradingChart }
    static let initial = Self.tradingChart
}
