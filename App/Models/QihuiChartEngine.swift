import Foundation

enum QihuiChartEngine: String, CaseIterable, Identifiable {
    case nativeKLine = "NativeKLineView"
    case candleKit = "CandleKit"
    var id: String { rawValue }
    static let storageKey = "qihui.native-chart.engine.v1"
    static let initial = Self.nativeKLine
}
