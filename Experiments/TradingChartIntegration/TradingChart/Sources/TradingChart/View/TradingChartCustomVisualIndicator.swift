import SwiftUI
import TradingChartCore

/// Visual-only host extension. The chart owns all data, geometry, input and
/// autoscale. Implementations consume already calculated indicator outputs.
public struct TradingChartCandlePaint: Sendable {
    public let body, wick, border: ChartColor?
    public init(body: ChartColor?, wick: ChartColor?, border: ChartColor?) {
        self.body = body; self.wick = wick; self.border = border
    }
}

public protocol TradingChartCustomVisualIndicator: ChartIndicator {
    var hasCustomVisuals: Bool { get }
    func candlePaint(for candle: Candle) -> TradingChartCandlePaint?
    func drawCustomVisuals(in context: GraphicsContext, size: CGSize,
        visible: ClosedRange<Date>, foreground: Bool,
        x: (Date) -> CGFloat, y: (Double) -> CGFloat, palette: [Color])
}
public extension TradingChartCustomVisualIndicator {
    func candlePaint(for candle: Candle) -> TradingChartCandlePaint? { nil }
}
