import Foundation

enum ThemeAppearancePreferences {
    enum Role: String, CaseIterable {
        case quoteUp, quoteDown, candleUp, candleDown, risingHollow, fallingHollow
        var isColor: Bool { self != .risingHollow && self != .fallingHollow }
    }
    static let modes = ["dark","classic","wenhua","navy"]
    // Owner 2026-12-27: the classic quote panel's rules use the active
    // chart grid palette (ChartAssets/Vela/bridge.js quietGridColor).
    // Keep this display role local to the quote panel: no chart/grid changes.
    static func classicQuoteGridRGB(_ mode: String) -> Int {
        switch mode {
        case "wenhua": return 0x251515
        case "navy": return 0x182233
        case "light": return 0xF2F2F2
        default:
            let background = ThemeColorRole.chart.rgb(mode)
            func channel(_ shift: Int) -> Int {
                Int((Double((background >> shift) & 255) * 0.98 + 255 * 0.02).rounded())
            }
            return (channel(16) << 16) | (channel(8) << 8) | channel(0)
        }
    }
    static let revisionKey = "qihui.theme.revision.v1"
    static let migratedKey = "qihui.theme.market-style.migrated.v2"
    static func resolve(_ raw: String, light: Bool) -> String {
        // The retired light selection migrates to the classic dark palette.
        if raw == "light" { return "classic" }
        if raw == "system" { return "dark" }
        return modes.contains(raw) ? raw : "dark"
    }
    static func migrateSelection(defaults: UserDefaults = .standard) {
        let key = "qihui.appearance.mode.v1"
        if let raw = defaults.string(forKey:key), !modes.contains(raw) {
            defaults.set(resolve(raw,light:false),forKey:key)
        }
    }
    static func key(_ role: Role, _ mode: String) -> String {
        "qihui.theme.market-style.v2." + mode + "." + role.rawValue
    }
    static func defaultValue(_ role: Role, _ mode: String) -> Int {
        // Classic layout’s original dark defaults, not any stored light overrides.
        if mode == "classic" { return defaultValue(role,"dark") }
        if mode == "navy" {
            switch role {
            case .quoteUp, .candleUp: return 0xDF4778
            case .quoteDown, .candleDown: return 0x65C9AF
            case .risingHollow: return 1
            case .fallingHollow: return 0
            }
        }
        switch role {
        case .risingHollow: return 1
        case .fallingHollow: return 0
        case .quoteUp:
            return mode == "light" ? 0xEA5458 : mode == "wenhua" ? 0xE60000 : 0xFF5B5B
        case .quoteDown:
            return mode == "light" ? 0x0F9363 : mode == "wenhua" ? 0x00E600 : 0x23C6C8
        case .candleUp:
            return mode == "light" ? 0xEA5458 : mode == "wenhua" ? 0xFF0000 : 0xFF5B5B
        case .candleDown:
            return mode == "light" ? 0x0F9363 : mode == "wenhua" ? 0x00FCFC : 0x23C6C8
        }
    }
    static func valid(_ value: Int, _ role: Role) -> Bool {
        role.isColor ? (0...0xFFFFFF).contains(value) : (0...1).contains(value)
    }
    static func overrideValue(_ role: Role, _ mode: String, defaults: UserDefaults = .standard) -> Int {
        guard modes.contains(mode), let value=defaults.object(forKey:key(role,mode)) as? Int,valid(value,role) else {return -1}
        return value
    }
    static func value(_ role: Role, _ mode: String, defaults: UserDefaults = .standard) -> Int {
        if role == .quoteUp || role == .quoteDown { return defaultValue(role,mode) }
        let stored=overrideValue(role,mode,defaults:defaults)
        return stored < 0 ? defaultValue(role,mode) : stored
    }
    static func bump(_ defaults: UserDefaults) {
        defaults.set(defaults.integer(forKey:revisionKey) &+ 1,forKey:revisionKey)
    }
    static func set(_ value: Int, role: Role, mode: String, defaults: UserDefaults = .standard) {
        guard modes.contains(mode) else {return}
        if valid(value,role) { defaults.set(value,forKey:key(role,mode)) }
        else {defaults.removeObject(forKey:key(role,mode))}
        bump(defaults)
    }
    static func reset(_ roles: [Role], mode: String, defaults: UserDefaults = .standard) {
        guard modes.contains(mode) else {return}
        for role in roles { defaults.removeObject(forKey:key(role,mode)) }
        bump(defaults)
    }
    static func resetAll(defaults: UserDefaults = .standard) {
        defaults.set(true,forKey:migratedKey)
        for mode in modes { for role in Role.allCases { defaults.removeObject(forKey:key(role,mode)) } }
        bump(defaults)
    }
    static func migrate(defaults: UserDefaults = .standard) {
        migrateSelection(defaults:defaults)
        guard !defaults.bool(forKey:migratedKey) else {return}
        let oldUp="qihui.klc.candle-up-rgb.v1",oldDown="qihui.klc.candle-down-rgb.v1"
        let oldRising="qihui.klc.rising-hollow.v1",oldFalling="qihui.klc.falling-hollow.v1"
        let hadShape=defaults.object(forKey:oldRising) != nil || defaults.object(forKey:oldFalling) != nil
        let rising=defaults.object(forKey:oldRising) as? Bool ?? true
        let falling=defaults.object(forKey:oldFalling) as? Int ?? -1
        // Keep legacy migration for rollback; classic has independent default storage.
        for mode in ["dark","light"] {
            let prefix=mode == "light" ? "light" : "dark"
            let keys: [(Role,String)] = [
                (.quoteUp,"qihui.quote.\(prefix)-up-rgb.v1"),(.quoteDown,"qihui.quote.\(prefix)-down-rgb.v1"),
                (.candleUp,oldUp),(.candleDown,oldDown)
            ]
            for (role,old) in keys {
                if defaults.object(forKey:key(role,mode)) == nil,
                   let value=defaults.object(forKey:old) as? Int,valid(value,role) {
                    defaults.set(value,forKey:key(role,mode))
                }
            }
            if hadShape {
                if defaults.object(forKey:key(.risingHollow,mode)) == nil {defaults.set(rising ? 1 : 0,forKey:key(.risingHollow,mode))}
                if defaults.object(forKey:key(.fallingHollow,mode)) == nil {defaults.set(falling == -1 ? (rising ? 1 : 0) : (falling == 1 ? 1 : 0),forKey:key(.fallingHollow,mode))}
            }
        }
        defaults.set(true,forKey:migratedKey)
        bump(defaults)
    }
}

enum ThemeColorRole: String, CaseIterable, Identifiable {
    case surface, raised, control, dialog, ink, muted, divider, accent, chart, contractName, detailContractName, periodFill, periodInk
    var id: String { rawValue }
    var title: String {
        switch self {
        case .surface: return "页面背景"
        case .raised: return "顶部与导航"
        case .control: return "搜索与控件"
        case .dialog: return "弹窗背景"
        case .ink: return "主文字"
        case .muted: return "次文字"
        case .divider: return "分割线"
        case .accent: return "强调色"
        case .chart: return "K线背景"
        case .contractName: return "品种名称"
        case .detailContractName: return "详情合约名称"
        case .periodFill: return "选中周期背景"
        case .periodInk: return "选中周期文字"
        }
    }
    func rgb(_ mode: String) -> Int {
        // The owner approved one palette meaning in both interface layouts:
        // dark = original immersive black; classic = original classic charcoal
        // (the first column of the historical palette table below).
        if mode == "dark" {
            switch self {
            case .surface, .chart, .control: return 0x000000
            case .ink, .contractName, .detailContractName: return 0xFFFFFF
            case .muted: return 0x9E9E9E
            case .divider: return 0x2E2E2E
            case .accent, .periodFill: return 0x0A84FF
            case .raised: return 0x191F29
            case .dialog: return 0x242838
            case .periodInk: return 0xFFFFFF
            }
        }
        // Independent Webull-inspired navy preset; existing theme values stay intact.
        if mode == "navy" {
            switch self {
            case .surface, .chart: return 0x131C2D
            case .raised, .control, .dialog: return 0x192438
            case .ink, .contractName, .detailContractName: return 0xEEF2F8
            case .muted: return 0x929DB0
            case .divider: return 0x263247
            case .accent, .periodFill: return 0x388CE7
            case .periodInk: return 0xFFFFFF
            }
        }
        let colors: (Int,Int,Int)
        switch self {
        case .surface, .chart: colors=(0x111318,0xFFFFFF,0x151515)
        case .raised: colors=(0x191F29,0xF8F8F8,0x202020)
        case .control: colors=(0x111318,0xF0F0F0,0x3D3D3D)
        case .dialog: colors=(0x242838,0xF8F8F8,0x202020)
        case .ink: colors=(0xE6EAF0,0x414141,0xF0F0F0)
        case .muted: colors=(0x8994A6,0x7D7D7D,0xAAAAAA)
        case .divider: colors=(0x292F39,0xDCDCDC,0x2B2B2B)
        case .accent: colors=(0x508FFF,0xC65325,0xE96300)
        // Owner: use the immersive palette’s normal ink for contract names.
        case .contractName: colors=(0xE6EAF0,0x414141,0xF0F0F0)
        case .detailContractName: colors=(0xE6EAF0,0xD1981C,0xF0F0F0)
        case .periodFill: colors=(0x508FFF,0xFC7F4D,0xE96300)
        case .periodInk: colors=(0xFFFFFF,0xFFFFFF,0xFFFFFF)
        }
        switch mode {
        case "light": return colors.1
        case "wenhua": return colors.2
        default: return colors.0
        }
    }
}

extension ThemeColorRole {
    func effectiveRGB(_ mode: String, override: (ThemeColorRole) -> Int) -> Int {
        let stored=override(self)
        if (0...0xFFFFFF).contains(stored) {return stored}
        if self == .chart || (self == .control && (mode == "dark" || mode == "classic")) {
            return ThemeColorRole.surface.effectiveRGB(mode,override:override)
        }
        return rgb(mode)
    }
}
extension ThemeAppearancePreferences {
    static func suggestedIndex(current: Int, suggestions: [Int], mode: String) -> Int? {
        let preferred=["light","gray","black"].firstIndex(of:mode)
        if let preferred, suggestions.indices.contains(preferred), suggestions[preferred]==current {return preferred}
        return suggestions.firstIndex(of:current)
    }
    static func prefersLightText(on rgb: Int) -> Bool {
        func channel(_ shift: Int) -> Double {
            let v=Double((rgb >> shift)&255)/255
            return v<=0.04045 ? v/12.92 : pow((v+0.055)/1.055,2.4)
        }
        let luminance=0.2126*channel(16)+0.7152*channel(8)+0.0722*channel(0)
        return luminance < 0.179
    }
}
