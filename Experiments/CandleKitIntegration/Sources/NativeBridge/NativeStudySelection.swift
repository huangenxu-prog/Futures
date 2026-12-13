import Foundation
import CandleKitCore

/// Translate the existing saved indicator preferences into official
/// CandleKit constructors. No new formula library, no Vela data roundtrip,
/// and no reimplementation of indicator math. Keep unavailable settings
/// intact, reporting differences instead of silently substituting algorithms.
struct NativeStudySelection {
    // Capability filtering only. Never mutate or prune the shared saved configuration.
    static func supports(_ type: MovingAverageType) -> Bool {
        switch type {
        case .sma, .ema, .wma, .ema2: return true
        default: return false
        }
    }
    static func supports(_ kind: ChartIndicatorKind, settings: ChartDisplaySettings) -> Bool {
        switch kind {
        case .kdj, .opi, .pivotPoints: return false
        case .adx: return settings.adxDILength == settings.adxSmoothing
        default: return true
        }
    }
    struct Study {
        let id: String
        let indicator: any Indicator
        let colors: [String]
    }
    var studies: [Study] = []
    var formulas: [FormulaDefinition] = []
    struct Profile {
        let bucketCount: Int
        let maximumWidthShare: Double
        let valueAreaShare: Double
        let showsPointOfControl: Bool
    }
    var volumeVisible = false
    var profile: Profile?
    var unsupported: [String] = []

    init(settings: ChartDisplaySettings, mode: String, defaults: UserDefaults = .standard) {
        func color(_ value: FormulaLineColor) -> String { value.pineLiteral }
        func append(_ id: String, _ indicator: any Indicator, colors: [String] = []) {
            studies.append(.init(id: id, indicator: indicator, colors: colors))
        }
        for average in settings.additionalAverages where average.enabled &&
            settings.activeAverages.contains(average.type) && settings.toolbarAverages.contains(average.type) {
            let method: MovingAverageIndicator.Method
            switch average.type {
            case .sma: method = .simple
            case .ema: method = .exponential
            case .wma, .ema2: method = .weighted
            default: unsupported.append(average.label); continue
            }
            let id = average.id.uuidString
            append(id, MovingAverageIndicator(period: average.period, method: method),
                colors: [color(settings.themedAverageColor(key: id, type: average.type,
                    period: average.period, mode: mode))])
        }
        for kind in settings.enabled.intersection(settings.toolbarKinds).sorted(by: { $0.rawValue < $1.rawValue }) {
            let id = kind.rawValue
            switch kind {
            case .sma: append(id, MovingAverageIndicator(period: settings.sma, method: .simple))
            case .emaFast: append(id, MovingAverageIndicator(period: settings.emaFast, method: .exponential))
            case .emaSlow: append(id, MovingAverageIndicator(period: settings.emaSlow, method: .exponential))
            case .wma: append(id, MovingAverageIndicator(period: settings.wma, method: .weighted))
            case .boll:
                append(id, BollingerBandsIndicator(period: settings.bollPeriod, multiplier: settings.bollMultiplier),
                    colors: ["#00BCD4", "#FDD835"])
            case .macd:
                append(id, MACDIndicator(fastPeriod: settings.macdFast, slowPeriod: settings.macdSlow,
                    signalPeriod: settings.macdSignal), colors: [
                    color(settings.themedMACDColor(.diff, mode: mode, defaults: defaults)),
                    color(settings.themedMACDColor(.dea, mode: mode, defaults: defaults))
                ])
                // Official histogram uses the chart's directional colors.
                // Do not pretend it supports separate user MACD bar overrides.
                if settings.macdColors[MACDColorRole.positive.rawValue] != nil ||
                    settings.macdColors[MACDColorRole.negative.rawValue] != nil {
                    unsupported.append("MACD histogram colors")
                }
            case .rsi: append(id, RSIIndicator(period: settings.rsi), colors: ["#FDD835"])
            case .atr: append(id, ATRIndicator(period: settings.atrPeriod), colors: ["#FDD835"])
            case .sar:
                append(id, ParabolicSARIndicator(step: settings.sarStep, maximum: settings.sarMaximum))
            case .volume: volumeVisible = true
            case .roc:
                append(id, ROCIndicator(period: settings.rocPeriod),
                    colors: [color(settings.nativeIndicatorColor("roc.color", mode: mode, defaults: defaults))])
            case .adx:
                // Upstream exposes one period, not Vela's independent DI and ADX lengths.
                guard settings.adxDILength == settings.adxSmoothing else {
                    unsupported.append("ADX independent lengths"); continue
                }
                append(id, ADXIndicator(period: settings.adxDILength),
                    colors: [color(settings.nativeIndicatorColor("adx.adxColor", mode: mode, defaults: defaults))])
                unsupported.append("ADX threshold / independent DI colors")
            case .pivotPoints:
                // Native daily pivots use calendar days; Chinese futures trading
                // days include the previous evening. Do not assume equivalence.
                unsupported.append("Pivot Points trading-day semantics")
            case .vpvr:
                // Official VolumeProfileStyle has a 60% maximum width and
                // volume/value-area colors, not Vela's directional split.
                // Preserve preferences and report visual/parameter differences.
                profile = Profile(bucketCount: settings.vpvrRows,
                    maximumWidthShare: Double(settings.vpvrWidth) / 100,
                    valueAreaShare: Double(settings.vpvrValueArea) / 100,
                    showsPointOfControl: settings.vpvrShowPOC)
                if settings.vpvrWidth > 60 { unsupported.append("VPVR width") }
                unsupported.append("VPVR directional colors")
            case .kdj, .opi:
                unsupported.append(kind.title)
            }
        }
        formulas = settings.formulas.filter {
            $0.pine == true && $0.enabled && settings.toolbarFormulas.contains($0.id)
        }
    }
}
