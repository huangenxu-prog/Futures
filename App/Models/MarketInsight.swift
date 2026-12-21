import Foundation

/// Read-only products and presentation of the existing BRT Pine output.
/// No Swift implementation of the Bayesian model or indicator engine.
enum MarketInsightPeriod: Int, CaseIterable, Identifiable {
    case fifteen = 900, sixty = 3600
    var id: Int { rawValue }
    var title: String { "\(rawValue / 60)分" }
}

enum MarketInsightTrend: Int, CaseIterable {
    case bear = -1, neutral = 0, bull = 1
    var title: String {
        switch self { case .bear: return "空头"; case .neutral: return "中性"; case .bull: return "多头" }
    }
}

struct MarketInsightSignal: Equatable {
    let trend: MarketInsightTrend
    let bullProbability: Double
    let structure: Double
    let reversal: Int
    let channelBreak: Int
    let volumeRatio: Double?
    let barTime: Int64
    let historyCount: Int

    // Existing formula with additional machine-readable projections. PineTS
    // owns all BRT computations, state transitions, and volume SMA.
    static let source = ExternalQuoteStudies.brt + """

    plot(ready ? trend : na, "QIHUI_SCAN_TREND", display=display.none)
    plot(ready ? bullProb : na, "QIHUI_SCAN_BULL", display=display.none)
    plot(ready ? structure : na, "QIHUI_SCAN_STRUCTURE", display=display.none)
    plot(newLong ? 1 : newShort ? -1 : 0, "QIHUI_SCAN_REVERSAL", display=display.none)
    plot(bearBreak ? 1 : bullBreak ? -1 : 0, "QIHUI_SCAN_BREAK", display=display.none)
    scanVolumeMean = ta.sma(volume[1], 20)
    plot(scanVolumeMean > 0 ? volume / scanVolumeMean : na, "QIHUI_SCAN_VOLUME", display=display.none)
    """

    static func read(_ frame: PinePlotFrame, confirmed: MarketBar, historyCount: Int) -> Self? {
        // A subsequent real bar proves this bar closed. Never use the forming
        // tail or infer confirmation from the phone clock.
        func value(_ title: String) -> Double? {
            frame.entry(title)?.points.last(where: { $0.timestampMS == confirmed.time * 1000 })?.value.number
        }
        guard let raw = value("QIHUI_SCAN_TREND"),
              let integer = Int(exactly: raw), let trend = MarketInsightTrend(rawValue: integer),
              let p = value("QIHUI_SCAN_BULL"), (0...1).contains(p),
              let structure = value("QIHUI_SCAN_STRUCTURE"), structure.isFinite,
              let r = value("QIHUI_SCAN_REVERSAL"), let reversal = Int(exactly: r), (-1...1).contains(reversal),
              let b = value("QIHUI_SCAN_BREAK"), let channelBreak = Int(exactly: b), (-1...1).contains(channelBreak) else { return nil }
        return .init(trend: trend, bullProbability: p, structure: structure, reversal: reversal, channelBreak: channelBreak,
                     volumeRatio: value("QIHUI_SCAN_VOLUME"), barTime: confirmed.time, historyCount: historyCount)
    }
}

/// Descriptive relation of two independently calculated BRT states.
enum MarketInsightAlignment: String, CaseIterable {
    case bull = "同向多", bear = "同向空", disagreement = "周期分歧"
    case neutral = "尚未同向", unavailable = "未分析"

    init(_ short: MarketInsightSignal?, _ long: MarketInsightSignal?) {
        guard let short, let long else { self = .unavailable; return }
        switch (short.trend, long.trend) {
        case (.bull, .bull): self = .bull
        case (.bear, .bear): self = .bear
        case (.bull, .bear), (.bear, .bull): self = .disagreement
        default: self = .neutral
        }
    }
}

enum MarketInsightSector: String, CaseIterable, Identifiable {
    case ferrous = "黑色", metals = "有色", precious = "贵金属", energy = "能源化工"
    case agriculture = "农产品", finance = "金融", other = "其他"
    var id: String { rawValue }
    // [项目设计·市场洞察] 产品级板块仅用于等权统计，不改变行情品种/合约身份。
    static func classify(_ item: FuturesInstrument) -> Self {
        if item.exchange == "CFFEX" { return .finance }
        let code = item.id.split(separator: ".").last?.lowercased() ?? ""
        switch code {
        case "rb","hc","ss","i","j","jm","sf","sm","wr": return .ferrous
        case "cu","al","ao","zn","pb","ni","sn","bc","lc","si","ps","ad": return .metals
        case "au","ag","pt","pd": return .precious
        case "sc","fu","lu","bu","pg","ma","ta","eg","eb","pp","l","v","ru","nr","br","sa","sh","ur","fg","pf","px","pr","bz","pl","sp": return .energy
        case "a","b","m","y","p","c","cs","jd","lh","rr","rm","oi","cf","cy","sr","ap","cj","pk","wh","pm","ri","jr","lr","rs","bb","fb": return .agriculture
        default: return .other
        }
    }
}

struct MarketInsightBreadth {
    let rising: Int
    let falling: Int
    let flat: Int
    let coverage: Int

    init(_ ratios: [Double]) {
        let valid = ratios.filter { $0.isFinite }
        rising = valid.filter { $0 > 0 }.count
        falling = valid.filter { $0 < 0 }.count
        flat = valid.filter { $0 == 0 }.count
        coverage = valid.count
    }
}
