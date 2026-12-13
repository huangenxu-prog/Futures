import Foundation
import TradingChart

/// Translate existing preferences to the restored native indicator constructors.
/// Unsupported items remain saved for Vela; never replace their algorithms.
struct TradingChartNativeStudies {
    static func supports(_ type: MovingAverageType) -> Bool {
        switch type {
        case .sma, .ema, .wma, .ema2: return true
        default: return false
        }
    }
    static func supports(_ kind: ChartIndicatorKind) -> Bool {
        switch kind {
        case .sma, .emaFast, .emaSlow, .wma, .boll, .volume, .macd, .rsi: return true
        default: return false
        }
    }

    let indicators: [any ChartIndicator]
    let formulas: [FormulaDefinition]
    let unsupported: [String]

    init(settings: ChartDisplaySettings, mode: String, defaults: UserDefaults = .standard) {
        var result: [any ChartIndicator] = []
        var missing = Set<String>()
        var ids = Set<String>()
        func append(_ indicator: any ChartIndicator) {
            if ids.insert(indicator.id).inserted { result.append(indicator) }
            else { missing.insert("duplicate native identity: " + indicator.id) }
        }
        func color(_ value: FormulaLineColor) -> ChartColor {
            ChartColor(red: value.red, green: value.green, blue: value.blue, opacity: value.opacity)
        }
        func average(_ type: MovingAverageType, period: Int, style: IndicatorLineStyle) {
            guard period > 0 else { missing.insert("invalid average period"); return }
            switch type {
            case .sma: append(SMA(period: period, style: style))
            case .ema: append(EMA(period: period, style: style))
            case .wma, .ema2: append(WMA(period: period, style: style))
            default: missing.insert(type.title)
            }
        }
        for a in settings.additionalAverages where a.enabled && settings.activeAverages.contains(a.type) && settings.toolbarAverages.contains(a.type) {
            let key = a.id.uuidString
            let style = settings.averageStyle(key: key, type: a.type, period: a.period)
            average(a.type, period: a.period, style: .init(
                color: color(settings.themedAverageColor(key: key, type: a.type, period: a.period, mode: mode)),
                width: style.width, dash: style.dash))
        }
        if settings.isValid {
            for kind in settings.enabled.intersection(settings.toolbarKinds).sorted(by: { $0.rawValue < $1.rawValue }) {
                switch kind {
                case .sma: average(.sma, period: settings.sma, style: .init())
                case .emaFast: average(.ema, period: settings.emaFast, style: .init())
                case .emaSlow: average(.ema, period: settings.emaSlow, style: .init())
                case .wma: average(.wma, period: settings.wma, style: .init())
                case .boll:
                    append(BollingerBands(period: settings.bollPeriod, multiplier: settings.bollMultiplier,
                        color: ChartColor(hex: "#00BCD4")))
                case .macd:
                    append(MACD(fast: settings.macdFast, slow: settings.macdSlow, signal: settings.macdSignal,
                        macdStyle: .init(color: color(settings.themedMACDColor(.diff, mode: mode, defaults: defaults))),
                        signalStyle: .init(color: color(settings.themedMACDColor(.dea, mode: mode, defaults: defaults)))))
                    // Native histogram follows directional theme tones. Independent
                    // MACD histogram color overrides require presentation adaptation.
                    if settings.macdColors[MACDColorRole.positive.rawValue] != nil ||
                       settings.macdColors[MACDColorRole.negative.rawValue] != nil {
                        missing.insert("MACD histogram custom colors")
                    }
                case .rsi: append(RSI(period: settings.rsi, style: .init(color: ChartColor(hex: "#FDD835"))))
                case .volume:
                    append(Volume())
                    // Native volume is its own pane, not Vela's overlay.
                default: missing.insert(kind.title)
                }
            }
        } else { missing.insert("invalid settings") }
        indicators = result
        formulas = settings.formulas.filter { $0.pine == true && $0.enabled && settings.toolbarFormulas.contains($0.id) }
        unsupported = missing.sorted()
    }
}
