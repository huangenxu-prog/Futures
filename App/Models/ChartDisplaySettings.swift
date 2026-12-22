import Foundation

enum ChartIndicatorKind: String, Codable, CaseIterable, Hashable, Identifiable {
    case sma, emaFast, emaSlow, wma, boll, volume, macd, rsi, kdj, atr, sar, opi
    case pivotPoints, vpvr, adx, roc
    var id: String { rawValue }
    // Legacy enum values decode old preferences only; never enter the live catalog.
    static var allCases: [Self] { [.sma,.emaFast,.emaSlow,.wma,.boll,.volume,.macd,.rsi,.atr,.sar,.pivotPoints,.vpvr,.adx,.roc] }
    static var available: [Self] { allCases }

    var title: String {
        switch self {
        case .sma: return "SMA"
        case .emaFast: return "EMA 1"
        case .emaSlow: return "EMA 2"
        case .wma: return "WMA"
        case .boll: return "BOLL"
        case .volume: return "VOL"
        case .macd: return "MACD"
        case .rsi: return "RSI"
        case .kdj: return "KDJ"
        case .atr: return "ATR"
        case .sar: return "SAR"
        case .opi: return "OPI"
        case .pivotPoints: return "Pivot Points"
        case .vpvr: return "VPVR"
        case .adx: return "ADX"
        case .roc: return "ROC"
        }
    }
}

enum MACDColorRole: String, CaseIterable {
    case diff, dea, positive, negative
    var title: String {
        switch self {
        case .diff: return "DIFF 线"
        case .dea: return "DEA 线"
        case .positive: return "正柱颜色"
        case .negative: return "负柱颜色"
        }
    }
    var defaultHex: String {
        switch self {
        case .diff: return "FFFFFF"
        case .dea: return "FDD835"
        case .positive: return "F23645"
        case .negative: return "4CAF50"
        }
    }
    var defaultPine: String {
        switch self {
        case .diff: return "color.white"
        case .dea: return "color.yellow"
        case .positive: return "color.red"
        case .negative: return "color.green"
        }
    }
}

struct ChartDisplaySettings: Codable, Equatable {
    // Toolbar availability and chart drawing are independent.
    var paneResizeEnabled: Bool = true
    // [用户明确授权 2026-12-22] Enabled studies are the cycle pool; visible
    // selections do not toggle enablement or modify the formulas themselves.
    var cyclePaneCount: Int = 2
    var cycleMainStudy: String? = nil
    var cyclePaneStudies: [String] = []
    var enabled: Set<ChartIndicatorKind> = [.macd]
    var toolbarKinds: Set<ChartIndicatorKind> = [.boll,.macd,.volume]
    var toolbarAverages: Set<MovingAverageType> = [.sma,.ema,.wma]
    var activeAverages: Set<MovingAverageType> = [.ema]
    var toolbarFormulas: Set<UUID> = []
    var sma = 20
    var emaFast = 20
    var emaSlow = 50
    var wma = 20
    var averageColors: [String: String] = [:]
    var averageWidths: [String: Double] = [:]
    var averageLineTypes: [String: String] = [:]
    var additionalAverages: [AdditionalMovingAverage] = [AdditionalMovingAverage(type:.ema,period:20),AdditionalMovingAverage(type:.ema,period:50),AdditionalMovingAverage(type:.sma,period:20),AdditionalMovingAverage(type:.wma,period:20)]
    var formulas: [FormulaDefinition] = []
    var bollPeriod = 20
    var bollMultiplier = 2.0
    var volumeMA = 20
    var macdFast = 12
    var macdSlow = 26
    var macdSignal = 9
    var macdColors: [String: String] = [:]
    var rsi = 14
    var kdjPeriod = 9
    var kdjK = 3
    var kdjD = 3
    var atrPeriod = 14
    var sarStep = 0.02
    var sarMaximum = 0.2
    // Opt-in additions; existing settings and formulas retain their identities.
    var adxDILength: Int = 14
    var adxSmoothing: Int = 14
    var adxThreshold: Double = 25.0
    var rocPeriod: Int = 12
    var vpvrRows: Int = 24
    var vpvrWidth: Int = 30
    var vpvrValueArea: Int = 70
    var vpvrShowPOC: Bool = true
    var nativeIndicatorColors: [String:String] = [:]

    // New indicator schema; reset of previous indicator preferences was approved.
    private static let key = "qihui.klc.formulas.v1"

    init() {}

    // Decode new-schema preferences, allowing missing optional fields.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paneResizeEnabled = try c.decodeIfPresent(Bool.self, forKey: .paneResizeEnabled) ?? true
        cyclePaneCount = (try c.decodeIfPresent(Int.self, forKey: .cyclePaneCount)) == 1 ? 1 : 2
        cycleMainStudy = try c.decodeIfPresent(String.self, forKey: .cycleMainStudy)
        cyclePaneStudies = try c.decodeIfPresent([String].self, forKey: .cyclePaneStudies) ?? []
        enabled = try c.decodeIfPresent(Set<String>.self, forKey: .enabled).map { Set($0.compactMap(ChartIndicatorKind.init(rawValue:))) } ?? enabled
        toolbarKinds = try c.decodeIfPresent(Set<String>.self, forKey: .toolbarKinds).map { Set($0.compactMap(ChartIndicatorKind.init(rawValue:))) } ?? toolbarKinds
        toolbarAverages = try c.decodeIfPresent(Set<MovingAverageType>.self,forKey:.toolbarAverages) ?? toolbarAverages
        activeAverages = try c.decodeIfPresent(Set<MovingAverageType>.self,forKey:.activeAverages) ?? activeAverages
        toolbarFormulas = try c.decodeIfPresent(Set<UUID>.self,forKey:.toolbarFormulas) ?? []
        sma = try c.decodeIfPresent(Int.self, forKey: .sma) ?? sma
        emaFast = try c.decodeIfPresent(Int.self, forKey: .emaFast) ?? emaFast
        emaSlow = try c.decodeIfPresent(Int.self, forKey: .emaSlow) ?? emaSlow
        wma = try c.decodeIfPresent(Int.self, forKey: .wma) ?? wma
        averageColors = try c.decodeIfPresent([String: String].self, forKey: .averageColors) ?? [:]
        averageWidths = try c.decodeIfPresent([String: Double].self, forKey: .averageWidths) ?? [:]
        averageLineTypes = try c.decodeIfPresent([String: String].self, forKey: .averageLineTypes) ?? [:]
        additionalAverages = try c.decodeIfPresent([AdditionalMovingAverage].self, forKey: .additionalAverages) ?? additionalAverages
        formulas = try c.decodeIfPresent([FormulaDefinition].self, forKey: .formulas) ?? []
        bollPeriod = try c.decodeIfPresent(Int.self, forKey: .bollPeriod) ?? bollPeriod
        bollMultiplier = try c.decodeIfPresent(Double.self, forKey: .bollMultiplier) ?? bollMultiplier
        volumeMA = try c.decodeIfPresent(Int.self, forKey: .volumeMA) ?? volumeMA
        macdFast = try c.decodeIfPresent(Int.self, forKey: .macdFast) ?? macdFast
        macdSlow = try c.decodeIfPresent(Int.self, forKey: .macdSlow) ?? macdSlow
        macdSignal = try c.decodeIfPresent(Int.self, forKey: .macdSignal) ?? macdSignal
        macdColors = try c.decodeIfPresent([String:String].self, forKey: .macdColors) ?? [:]
        rsi = try c.decodeIfPresent(Int.self, forKey: .rsi) ?? rsi
        kdjPeriod = try c.decodeIfPresent(Int.self, forKey: .kdjPeriod) ?? kdjPeriod
        kdjK = try c.decodeIfPresent(Int.self, forKey: .kdjK) ?? kdjK
        kdjD = try c.decodeIfPresent(Int.self, forKey: .kdjD) ?? kdjD
        atrPeriod = try c.decodeIfPresent(Int.self, forKey: .atrPeriod) ?? atrPeriod
        sarStep = try c.decodeIfPresent(Double.self, forKey: .sarStep) ?? sarStep
        sarMaximum = try c.decodeIfPresent(Double.self, forKey: .sarMaximum) ?? sarMaximum
        adxDILength = try c.decodeIfPresent(Int.self, forKey: .adxDILength) ?? adxDILength
        adxSmoothing = try c.decodeIfPresent(Int.self, forKey: .adxSmoothing) ?? adxSmoothing
        adxThreshold = try c.decodeIfPresent(Double.self, forKey: .adxThreshold) ?? adxThreshold
        rocPeriod = try c.decodeIfPresent(Int.self, forKey: .rocPeriod) ?? rocPeriod
        vpvrRows = try c.decodeIfPresent(Int.self, forKey: .vpvrRows) ?? vpvrRows
        vpvrWidth = try c.decodeIfPresent(Int.self, forKey: .vpvrWidth) ?? vpvrWidth
        vpvrValueArea = try c.decodeIfPresent(Int.self, forKey: .vpvrValueArea) ?? vpvrValueArea
        vpvrShowPOC = try c.decodeIfPresent(Bool.self, forKey: .vpvrShowPOC) ?? vpvrShowPOC
        nativeIndicatorColors = (try c.decodeIfPresent([String:String].self, forKey: .nativeIndicatorColors) ?? [:])
            .filter { !["supertrend.upColor", "supertrend.downColor"].contains($0.key) }
    }

    func macdColor(_ role: MACDColorRole) -> FormulaLineColor {
        macdColors[role.rawValue].flatMap(FormulaLineColor.init(hex:)) ?? FormulaLineColor(hex: role.defaultHex)!
    }
    func macdPineColor(_ role: MACDColorRole) -> String {
        macdColors[role.rawValue].flatMap(FormulaLineColor.init(hex:))?.pineLiteral ?? role.defaultPine
    }

    // The UI regression needs a long real indicator list, not an empty
    // default menu. Never read or overwrite saved preferences in this probe.
    private static var menuScrollProbe: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-menu-scroll-probe")
        #else
        return false
        #endif
    }

    static func load() -> Self {
        if menuScrollProbe {
            var fixture = Self()
            fixture.toolbarKinds = Set(mainKinds + subKinds)
            fixture.toolbarAverages = Set(MovingAverageType.allCases)
            return fixture
        }
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        let migrated = value.withoutLegacyFormulas()
        guard migrated.isValid else { return Self() }
        // Unknown retired indicator kinds are ignored by the decoder. Persist
        // the cleaned preferences while keeping all surviving user settings.
        let retiredKind = (try? JSONSerialization.jsonObject(with:data) as? [String:Any]).map { raw in
            ["enabled","toolbarKinds"].contains { key in (raw[key] as? [String])?.contains("intraday") == true }
        } ?? false
        if migrated != value || retiredKind {
            // Preserve the exact old settings for rollback, without exposing
            // Lua scripts as runnable formulas in the new engine.
            let backupKey = key + ".pre-pine-backup"
            if UserDefaults.standard.data(forKey:backupKey) == nil {
                UserDefaults.standard.set(data,forKey:backupKey)
            }
            migrated.save()
        }
        return migrated
    }

    func withoutLegacyFormulas() -> Self {
        var copy=self
        copy.enabled.formIntersection(Set(ChartIndicatorKind.available))
        copy.toolbarKinds.formIntersection(Set(ChartIndicatorKind.available))
        let allowedAverages=Set(MovingAverageType.allCases)
        copy.activeAverages.formIntersection(allowedAverages)
        copy.toolbarAverages.formIntersection(allowedAverages)
        copy.additionalAverages.removeAll { !allowedAverages.contains($0.type) }
        copy.formulas.removeAll { $0.pine != true }
        copy.toolbarFormulas.formIntersection(Set(copy.formulas.map(\.id)))
        return copy
    }

    func save() {
        guard !Self.menuScrollProbe, isValid, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    private var enabledAverageKeys: [String] {
        var keys: [String] = []
        keys += additionalAverages.filter(\.enabled).map(\.key)
        return keys
    }

    var hasDuplicateAverages: Bool {
        let keys = enabledAverageKeys
        return Set(keys).count != keys.count
    }

    var isValid: Bool {
        let periods = [sma, emaFast, emaSlow, wma, bollPeriod,
                       macdFast, macdSlow, macdSignal, rsi, atrPeriod]
        let extraPeriods = [adxDILength, adxSmoothing, rocPeriod]
        let extraValid = extraPeriods.allSatisfy { (1...500).contains($0) }
            && adxThreshold.isFinite && (0...100).contains(adxThreshold)
            && (2...400).contains(vpvrRows) && (5...90).contains(vpvrWidth)
            && (0...100).contains(vpvrValueArea)
        return extraValid && periods.allSatisfy { (2...500).contains($0) }
            && additionalAverages.allSatisfy(\.isValid)
            && Set(additionalAverages.map(\.id)).count == additionalAverages.count
            && formulas.count <= 100 && Set(formulas.map(\.id)).count == formulas.count
            && !hasDuplicateAverages
            && macdFast < macdSlow
            && sarStep.isFinite && sarMaximum.isFinite && sarStep > 0 && sarStep <= sarMaximum && sarMaximum <= 1
            && bollMultiplier.isFinite && bollMultiplier >= 0.1 && bollMultiplier <= 10
    }

    static let mainKinds: [ChartIndicatorKind] = [.boll,.sar,.pivotPoints,.vpvr,.volume]
    static let subKinds: [ChartIndicatorKind] = [.macd,.rsi,.atr,.adx,.roc]
    mutating func setToolbarKind(_ kind:ChartIndicatorKind,_ visible:Bool) {
        if visible { toolbarKinds.insert(kind) } else { toolbarKinds.remove(kind); enabled.remove(kind) }
    }
    mutating func setToolbarAverage(_ type:MovingAverageType,_ visible:Bool) {
        if visible { toolbarAverages.insert(type) } else { toolbarAverages.remove(type); activeAverages.remove(type) }
    }
    mutating func toggleAverageGroup(_ type:MovingAverageType) {
        guard toolbarAverages.contains(type) else { return }
        if activeAverages.contains(type) { activeAverages.remove(type) } else { activeAverages.insert(type) }
    }
    mutating func setToolbarFormula(_ id:UUID,_ visible:Bool) {
        if visible { toolbarFormulas.insert(id) } else { toolbarFormulas.remove(id); if let i=formulas.firstIndex(where:{$0.id==id}) { formulas[i].enabled=false } }
    }
    func toggle(_ kind: ChartIndicatorKind) -> Self {
        var changed = self
        guard toolbarKinds.contains(kind) else { return changed }
        if changed.enabled.contains(kind) {
            changed.enabled.remove(kind)
        } else {
            changed.enabled.insert(kind)
        }
        return changed
    }

    mutating func toggleAverage(id: UUID) {
        guard let index = additionalAverages.firstIndex(where: { $0.id == id }) else { return }
        additionalAverages[index].enabled.toggle()
    }

    mutating func addAverage() {
        let used = Set(enabledAverageKeys)
        let suggested = [10, 30, 60, 100, 120, 200]
        guard let period = (suggested + Array(2...500)).first(where: { !used.contains("EMA:\($0)") }) else { return }
        additionalAverages.append(AdditionalMovingAverage(type: .ema, period: period))
    }

    func label(for kind: ChartIndicatorKind) -> String {
        switch kind {
        case .sma: return "MA\(sma)"
        case .emaFast: return "EMA\(emaFast)"
        case .emaSlow: return "EMA\(emaSlow)"
        case .wma: return "WMA\(wma)"
        case .boll: return "BOLL"
        case .volume: return "VOL"
        case .macd: return "MACD"
        case .rsi: return "RSI"
        case .kdj: return "KDJ"
        case .atr: return "ATR"
        case .sar: return "SAR"
        case .opi: return "OPI"
        case .pivotPoints: return "Pivot Points"
        case .vpvr: return "VPVR"
        case .adx: return "ADX"
        case .roc: return "ROC"
        }
    }

    // A line's colour depends only on its type and period; toggling another
    // indicator does not silently change the line's colour.
    static func averageColor(type: MovingAverageType, period: Int) -> FormulaLineColor {
        if type == .ema && period == 20 {
            return FormulaLineColor(hex: "366EB8")!
        }
        if type == .ema && period == 50 {
            return FormulaLineColor(hex: "F18B31")!
        }
        let colors = ["8952BA", "159A92", "C06077", "A47A31",
                      "416DB0", "C75743", "588047", "8158B1",
                      "297F93", "B85D97", "6D7899", "B07B45"]
        let offset: Int
        switch type {
        case .sma: offset = 0
        case .ema: offset = 4
        case .wma, .ema2: offset = 8
        case .hma: offset = 1
        case .dema: offset = 2
        case .tema: offset = 3
        case .smoothSMA: offset = 5
        case .dma: offset = 6
        case .wilder: offset = 7
        }
        return FormulaLineColor(hex: colors[(period * 7 + offset) % colors.count])!
    }

    func averageStyle(key: String, type: MovingAverageType, period: Int) -> FormulaLineStyle {
        let color = averageColors[key].flatMap { FormulaLineColor(hex: $0) } ?? Self.averageColor(type: type, period: period)
        let width = averageWidths[key].flatMap { $0.isFinite && (0.5...4).contains($0) ? $0 : nil } ?? 1.7
        let dash: [Double] = averageLineTypes[key] == "dash" ? [5,3] : averageLineTypes[key] == "dot" ? [1,3] : []
        return FormulaLineStyle(color: color, width: width, dash: dash)
    }
}
