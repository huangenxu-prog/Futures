import SwiftUI
import UIKit

/// User-selected appearance. Default is dark, with an explicit system option.
enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system, dark, light, black, gray

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色"
        case .black: return "纯黑"
        case .gray: return "灰蓝"
        case .light: return "浅色"
        }
    }
    var icon: String {
        switch self {
        case .system: return "iphone.gen3"
        case .dark: return "moon.fill"
        case .black: return "circle.fill"
        case .gray: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark, .black, .gray: return .dark
        case .light: return .light
        }
    }
}


enum ThemeColorRole: String, CaseIterable, Identifiable {
    case surface, raised, control, dialog, ink, muted, divider, accent, chart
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
        }
    }
    func rgb(_ mode: AppAppearanceMode) -> Int {
        let colors: (Int,Int,Int,Int)
        switch self {
        case .surface, .chart: colors=(0x111318,0xF1F3F6,0x1E2632,0x000000)
        case .raised: colors=(0x191F29,0xE7EBF0,0x242D3A,0x101010)
        case .control: colors=(0x111318,0xF1F3F6,0x303A48,0x000000)
        case .dialog: colors=(0x242838,0xE7EBF0,0x242D3A,0x101010)
        case .ink: colors=(0xE6EAF0,0x242D3B,0xE6EAF0,0xE6EAF0)
        case .muted: colors=(0x8994A6,0x758195,0x9CAABA,0x8994A6)
        case .divider: colors=(0x292F39,0xD9DFE7,0x35404E,0x242424)
        case .accent: colors=(0x508FFF,0x345C91,0x649AFF,0x508FFF)
        }
        switch mode {
        case .light: return colors.1
        case .gray: return colors.2
        case .black: return colors.3
        case .dark, .system: return colors.0
        }
    }
}

enum ThemePalette {
    static let revisionKey = "qihui.theme.revision.v1"
    static func resolvedMode(_ raw: String, light: Bool) -> AppAppearanceMode {
        let mode = AppAppearanceMode(rawValue: raw) ?? .dark
        return mode == .system ? (light ? .light : .dark) : mode
    }
    static var storedMode: String {
        UserDefaults.standard.string(forKey: "qihui.appearance.mode.v1") ?? AppAppearanceMode.dark.rawValue
    }
    static func key(_ role: ThemeColorRole, _ mode: AppAppearanceMode) -> String {
        "qihui.theme.color.v1." + mode.rawValue + "." + role.rawValue
    }
    static func overrideRGB(_ role: ThemeColorRole, _ mode: AppAppearanceMode) -> Int {
        let value = UserDefaults.standard.object(forKey:key(role,mode)) as? Int ?? -1
        return (0...0xFFFFFF).contains(value) ? value : -1
    }
    static func set(_ rgb: Int, role: ThemeColorRole, mode: AppAppearanceMode) {
        let defaults=UserDefaults.standard
        if (0...0xFFFFFF).contains(rgb) { defaults.set(rgb,forKey:key(role,mode)) }
        else { defaults.removeObject(forKey:key(role,mode)) }
        defaults.set(defaults.integer(forKey:revisionKey) &+ 1,forKey:revisionKey)
    }
    static func resetInterface() {
        let defaults=UserDefaults.standard
        for mode in AppAppearanceMode.allCases {
            for role in ThemeColorRole.allCases { defaults.removeObject(forKey:key(role,mode)) }
        }
        defaults.set(defaults.integer(forKey:revisionKey) &+ 1,forKey:revisionKey)
    }
    static func effectiveRGB(_ role: ThemeColorRole, _ mode: AppAppearanceMode) -> Int {
        let value=overrideRGB(role,mode)
        if value >= 0 { return value }
        if role == .chart || (role == .control && mode != .gray) {
            return effectiveRGB(.surface,mode)
        }
        // The existing trade confirmation panel is intentionally dark by default.
        if role == .dialog && mode != .gray { return 0x242838 }
        return role.rgb(mode)
    }
    static func color(_ role: ThemeColorRole, fallback: Color) -> Color {
        let raw=storedMode
        let darkMode=resolvedMode(raw,light:false)
        let lightMode=resolvedMode(raw,light:true)
        let dark=overrideRGB(role,darkMode)
        let light=overrideRGB(role,lightMode)
        if dark == -1 && light == -1 { return fallback }
        return Color(uiColor: UIColor { traits in
            let rgb=traits.userInterfaceStyle == .light ? light : dark
            guard rgb >= 0 else { return UIColor(fallback).resolvedColor(with:traits) }
            return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        })
    }
}

private struct ThemeColorRow: View {
    let title: String
    @Binding var rgb: Int
    let fallback: Int
    let suggestions: [Int]
    @State private var editingHex=false
    @State private var editingColor=false
    @State private var hexDraft=""
    private var current: Int { (0...0xFFFFFF).contains(rgb) ? rgb : fallback }
    private var parsedHex: Int? {
        let value=hexDraft.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        let digits=value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard digits.count==6,digits.allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        return Int(digits,radix:16)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(title)
                Spacer()
                Button(String(format:"#%06X",current)) {
                    hexDraft=String(format:"#%06X",current)
                    editingHex=true
                }.font(.caption.monospacedDigit()).buttonStyle(.borderless)
                .accessibilityLabel(title+" HEX 色值")
                Button("默认") { rgb = -1 }.buttonStyle(.borderless).font(.caption)
            }
            HStack(spacing:0) {
                ForEach(0..<3,id:\.self) { index in
                    Button { rgb=suggestions[index] } label: {
                        VStack(spacing:4) {
                            Circle().fill(CandleAppearance.color(suggestions[index],fallback:.clear))
                                .frame(width:30,height:30)
                                .overlay(Circle().strokeBorder(current==suggestions[index] ? MarketPalette.accent : Color.secondary.opacity(0.45),lineWidth:current==suggestions[index] ? 2 : 1))
                            Text(["浅色","灰蓝","黑色"][index]).font(.caption2).foregroundStyle(MarketPalette.ink)
                        }.frame(maxWidth:.infinity,minHeight:52)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(["浅色","灰蓝","黑色"][index] + title)
                    .accessibilityAddTraits(current==suggestions[index] ? .isSelected : [])
                }
                Button { editingColor=true } label: {
                    VStack(spacing:4) {
                        ZStack {
                            Circle().strokeBorder(AngularGradient(colors:[.red,.yellow,.green,.cyan,.blue,.purple,.red],center:.center),lineWidth:3)
                            Circle().fill(CandleAppearance.color(current,fallback:.primary)).padding(4)
                        }.frame(width:30,height:30)
                        Text("自定义").font(.caption2).foregroundStyle(MarketPalette.ink)
                    }.frame(maxWidth:.infinity,minHeight:52).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(title+" 自定义颜色")
            }
        }.padding(.vertical,3)
        .sheet(isPresented:$editingColor) {
            NavigationStack {
                Form {
                    ColorPicker(title,selection:Binding(get:{CandleAppearance.color(current,fallback:.primary)},set:{if let value=CandleAppearance.rgb($0){rgb=value}}),supportsOpacity:false)
                }.navigationTitle("自定义颜色").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { editingColor=false } } }
            }.presentationDetents([.medium,.large])
        }
        .alert(title+" · HEX",isPresented:$editingHex) {
            TextField("#RRGGBB",text:$hexDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("应用") { if let value=parsedHex { rgb=value } }.disabled(parsedHex == nil)
            Button("取消",role:.cancel) {}
        }
    }
}

struct UnifiedAppearanceFields: View {
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision = 0
    @Environment(\.colorScheme) private var scheme
    @State private var confirmReset = false
    private var selected: AppAppearanceMode { ThemePalette.resolvedMode(mode,light:scheme == .light) }
    private func themeButton(_ candidate: AppAppearanceMode) -> some View {
        let active=mode == candidate.rawValue
        let ink=CandleAppearance.color(ThemeColorRole.ink.rgb(candidate),fallback:.primary)
        return Button { mode=candidate.rawValue } label: {
            HStack(spacing:5) {
                Text(candidate == .dark ? "深色（默认）" : candidate.title)
                    .font(.subheadline).foregroundStyle(ink)
                Spacer(minLength:0)
                Image(systemName:active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? CandleAppearance.color(ThemeColorRole.accent.rgb(candidate),fallback:ink) : ink.opacity(0.45))
            }.padding(.horizontal,10).frame(minHeight:48)
                .background(CandleAppearance.color(ThemeColorRole.surface.rgb(candidate),fallback:.clear),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(active ? CandleAppearance.color(ThemeColorRole.accent.rgb(candidate),fallback:ink) : ink.opacity(0.25),lineWidth:active ? 2 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
    private func resetAll() {
        ThemePalette.resetInterface()
        let defaults=UserDefaults.standard
        for key in [QuoteAppearance.lightUpKey,QuoteAppearance.lightDownKey,QuoteAppearance.darkUpKey,QuoteAppearance.darkDownKey,CandleAppearance.upKey,CandleAppearance.downKey,CandleAppearance.dojiKey] {
            defaults.set(CandleAppearance.automatic,forKey:key)
        }
        defaults.set(true,forKey:CandleAppearance.hollowKey)
        defaults.set(0,forKey:CandleAppearance.downHollowKey)
        mode=AppAppearanceMode.dark.rawValue
    }
    var body: some View {
        Section {
            VStack(alignment:.leading,spacing:10) {
                Text("主题").font(.subheadline)
                LazyVGrid(columns:[GridItem(.flexible(),spacing:10),GridItem(.flexible(),spacing:10)],spacing:10) {
                    ForEach([AppAppearanceMode.dark,.light,.gray,.black]) { candidate in
                        themeButton(candidate)
                    }
                }
                Button { mode=AppAppearanceMode.system.rawValue } label: {
                    HStack {
                        Text("跟随系统").foregroundStyle(MarketPalette.ink)
                        Spacer()
                        Image(systemName:mode == AppAppearanceMode.system.rawValue ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(mode == AppAppearanceMode.system.rawValue ? MarketPalette.accent : MarketPalette.muted)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(mode == AppAppearanceMode.system.rawValue ? .isSelected : [])
            }.padding(.vertical,4)
        } footer: { Text("界面颜色按当前主题独立保存；建议色只改变所在项目。行情仍按深浅分别保存，K线样式独立保存。") }
        Section("界面配色") {
            ForEach(ThemeColorRole.allCases) { role in
                ThemeColorRow(title:role.title,rgb:Binding(get:{
                    _ = revision
                    return ThemePalette.overrideRGB(role,selected)
                },set:{ThemePalette.set($0,role:role,mode:selected)}),fallback:ThemePalette.effectiveRGB(role,selected),suggestions:[role.rgb(.light),role.rgb(.gray),role.rgb(.black)])
            }
        }
        QuoteAppearanceFields()
        CandleAppearanceFields()
        Section {
            Button("恢复全部默认配色与K线样式",role:.destructive) { confirmReset=true }
                .confirmationDialog("恢复默认深色及全部外观设置？",isPresented:$confirmReset,titleVisibility:.visible) {
                    Button("恢复默认",role:.destructive) { resetAll() }
                    Button("取消",role:.cancel) {}
                }
        } footer: { Text("仅恢复外观，不影响自选、指标公式、策略或交易设置。自定义颜色需保持文字与背景的对比度。") }
    }
}

struct AppearanceSettingsView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    private var backgroundStyle = MarketBackgroundStyle()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { UnifiedAppearanceFields() }
            .scrollContentBackground(.hidden)
            .background(backgroundStyle.surface.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inPageStack { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
            }
        }
        .tint(MarketPalette.accent)
    }
}

/// Independent display preferences: no changes to indicator parameters,
/// trading colors, quotes, history, or real-time chart data.
enum CandleAppearance {
    static let hollowKey = "qihui.klc.rising-hollow.v1"
    static let downHollowKey = "qihui.klc.falling-hollow.v1"
    // -1 inherits the legacy shared preference until the user edits either side.
    static func resolvedDownHollow(_ stored: Int, rising: Bool) -> Bool {
        stored == -1 ? rising : stored == 1
    }
    static let upKey = "qihui.klc.candle-up-rgb.v1"
    static let downKey = "qihui.klc.candle-down-rgb.v1"
    static let dojiKey = "qihui.klc.candle-doji-rgb.v1"
    static let automatic = -1

    static var defaultDoji: Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? .white : .black })
    }
    static func color(_ rgb: Int, fallback: Color) -> Color {
        guard (0...0xFFFFFF).contains(rgb) else { return fallback }
        return Color(red: Double((rgb >> 16) & 255)/255,
                     green: Double((rgb >> 8) & 255)/255,
                     blue: Double(rgb & 255)/255)
    }
    static func rgb(_ color: Color) -> Int? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha),
              [red,green,blue].allSatisfy({$0.isFinite}) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(1,max(0,v))*255).rounded()) }
        return (byte(red)<<16) | (byte(green)<<8) | byte(blue)
    }
}

struct CandleAppearanceView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CandleAppearance.hollowKey) private var hollow = true
    @AppStorage(CandleAppearance.upKey) private var up = CandleAppearance.automatic
    @AppStorage(CandleAppearance.downKey) private var down = CandleAppearance.automatic
    @AppStorage(CandleAppearance.dojiKey) private var doji = CandleAppearance.automatic

    var body: some View {
        NavigationStack {
            Form { CandleAppearanceFields() }
                .navigationTitle("K线样式").navigationBarTitleDisplayMode(.inline)
                .toolbar { if !inPageStack { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } } }
        }.tint(MarketPalette.accent)
    }
}

struct CandleAppearanceFields: View {
    @AppStorage("qihui.appearance.mode.v1") private var mode=AppAppearanceMode.dark.rawValue
    @Environment(\.colorScheme) private var scheme
    private func candleDefault(up: Bool) -> Int {
        scheme == .light ? (up ? QuoteAppearance.lightUp : QuoteAppearance.lightDown) : QuoteAppearance.darkDefault(up:up,mode:mode)
    }
    @AppStorage(CandleAppearance.hollowKey) private var hollow = true
    @AppStorage(CandleAppearance.downHollowKey) private var downHollowValue = -1
    private var downHollow: Bool { CandleAppearance.resolvedDownHollow(downHollowValue, rising: hollow) }
    private var risingBinding: Binding<Bool> {
        Binding(get: { hollow }, set: { value in
            if downHollowValue == -1 { downHollowValue = hollow ? 1 : 0 }
            hollow = value
        })
    }
    private var fallingBinding: Binding<Bool> {
        Binding(get: { downHollow }, set: { downHollowValue = $0 ? 1 : 0 })
    }
    @AppStorage(CandleAppearance.upKey) private var up = CandleAppearance.automatic
    @AppStorage(CandleAppearance.downKey) private var down = CandleAppearance.automatic
    @AppStorage(CandleAppearance.dojiKey) private var doji = CandleAppearance.automatic
    var body: some View {
        Group {
                Section("K线样式") {
                    HStack {
                        Text("上涨K线")
                        Spacer()
                        Picker("上涨K线", selection: risingBinding) {
                            Text("空心").tag(true)
                            Text("实心").tag(false)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    }
                    HStack {
                        Text("下跌K线")
                        Spacer()
                        Picker("下跌K线", selection: fallingBinding) {
                            Text("空心").tag(true)
                            Text("实心").tag(false)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    }
                    ThemeColorRow(title:"上涨K线颜色",rgb:$up,fallback:candleDefault(up:true),suggestions:[0xD43B4A,0xFF6268,0xFF5B5B])
                    ThemeColorRow(title:"下跌K线颜色",rgb:$down,fallback:candleDefault(up:false),suggestions:[0x0F9166,0x29C9C3,0x23C6C8])
                }
                Section {
                    HStack(spacing: 22) {
                        sample("上涨", color: CandleAppearance.color(up, fallback: MarketPalette.up), outlined: hollow)
                        sample("下跌", color: CandleAppearance.color(down, fallback: MarketPalette.down), outlined: downHollow)
                    }
                    .frame(maxWidth: .infinity)
                    Button("恢复K线默认样式") {
                        hollow = true
                        downHollowValue = 0
                        up = CandleAppearance.automatic
                        down = CandleAppearance.automatic
                        doji = CandleAppearance.automatic
                    }
                } footer: {
                    Text("上涨、下跌的颜色和空心／实心分别设置，自动保存。")
                }

        }
    }

    private func colorBinding(_ value: Binding<Int>, fallback: Color) -> Binding<Color> {
        Binding(get: { CandleAppearance.color(value.wrappedValue, fallback: fallback) },
                set: { if let rgb = CandleAppearance.rgb($0) { value.wrappedValue = rgb } })
    }

    private func sample(_ title: String, color: Color, outlined: Bool, isDoji: Bool = false) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 0) {
                Rectangle().fill(color).frame(width: 1.5,height: 9)
                if isDoji {
                    Rectangle().fill(color).frame(width: 15,height: 1.5)
                } else if outlined {
                    Rectangle().strokeBorder(color,lineWidth: 1.5).frame(width: 12,height: 22)
                } else {
                    Rectangle().fill(color).frame(width: 12,height: 22)
                }
                Rectangle().fill(color).frame(width: 1.5,height: 9)
            }.frame(height: 42)
            Text(title).font(.caption).foregroundStyle(MarketPalette.muted)
        }.frame(maxWidth: .infinity)
    }
}


/// Quote colors are intentionally independent of candle/indicator colors.
enum QuoteAppearance {
    static let lightUpKey = "qihui.quote.light-up-rgb.v1"
    static let lightDownKey = "qihui.quote.light-down-rgb.v1"
    static let darkUpKey = "qihui.quote.dark-up-rgb.v1"
    static let darkDownKey = "qihui.quote.dark-down-rgb.v1"

    // Use the existing detail-header colors as the shared defaults.
    static let lightUp = 0xD43B4A
    static let lightDown = 0x0F9166
    static let darkUp = 0xFF5B5B
    static let darkDown = 0x23C6C8
    static let blueGrayUp = 0xFF6268
    static let blueGrayDown = 0x29C9C3

    static func darkDefault(up: Bool, mode: String) -> Int {
        if mode == AppAppearanceMode.gray.rawValue { return up ? blueGrayUp : blueGrayDown }
        return up ? darkUp : darkDown
    }

    static func color(_ rgb: Int, fallback: Int) -> Color {
        CandleAppearance.color(rgb, fallback: CandleAppearance.color(fallback, fallback: .primary))
    }
}

struct QuoteAppearanceStyle: DynamicProperty {
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @Environment(\.colorScheme) private var scheme
    @AppStorage(QuoteAppearance.lightUpKey) private var lightUp = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.lightDownKey) private var lightDown = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.darkUpKey) private var darkUp = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.darkDownKey) private var darkDown = CandleAppearance.automatic

    func movement(_ change: Double?, neutral: Color = MarketPalette.muted) -> Color {
        guard let change, change.isFinite, change != 0 else { return neutral }
        if scheme == .dark {
            return change > 0
                ? QuoteAppearance.color(darkUp, fallback: QuoteAppearance.darkDefault(up: true, mode: mode))
                : QuoteAppearance.color(darkDown, fallback: QuoteAppearance.darkDefault(up: false, mode: mode))
        }
        return change > 0
            ? QuoteAppearance.color(lightUp, fallback: QuoteAppearance.lightUp)
            : QuoteAppearance.color(lightDown, fallback: QuoteAppearance.lightDown)
    }
}

struct QuoteAppearanceFields: View {
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @AppStorage(QuoteAppearance.lightUpKey) private var lightUp = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.lightDownKey) private var lightDown = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.darkUpKey) private var darkUp = CandleAppearance.automatic
    @AppStorage(QuoteAppearance.darkDownKey) private var darkDown = CandleAppearance.automatic

    var body: some View {
        Group {
            Section("行情配色 · 深色") {
                ThemeColorRow(title:"上涨／资金流入",rgb:$darkUp,fallback:QuoteAppearance.darkDefault(up:true,mode:mode),suggestions:[QuoteAppearance.lightUp,QuoteAppearance.blueGrayUp,QuoteAppearance.darkUp])
                ThemeColorRow(title:"下跌／资金流出",rgb:$darkDown,fallback:QuoteAppearance.darkDefault(up:false,mode:mode),suggestions:[QuoteAppearance.lightDown,QuoteAppearance.blueGrayDown,QuoteAppearance.darkDown])
            }
            Section {
                ThemeColorRow(title:"上涨／资金流入",rgb:$lightUp,fallback:QuoteAppearance.lightUp,suggestions:[QuoteAppearance.lightUp,QuoteAppearance.blueGrayUp,QuoteAppearance.darkUp])
                ThemeColorRow(title:"下跌／资金流出",rgb:$lightDown,fallback:QuoteAppearance.lightDown,suggestions:[QuoteAppearance.lightDown,QuoteAppearance.blueGrayDown,QuoteAppearance.darkDown])
                Button("恢复行情默认配色") {
                    lightUp = CandleAppearance.automatic
                    lightDown = CandleAppearance.automatic
                    darkUp = CandleAppearance.automatic
                    darkDown = CandleAppearance.automatic
                }
            } header: {
                Text("行情配色 · 浅色")
            } footer: {
                Text("首页与合约详情报价、资金流向统一配色。深浅主题分别保存，不影响K线和指标。")
            }
        }
    }

    private func binding(_ value: Binding<Int>, fallback: Int) -> Binding<Color> {
        Binding(get: { QuoteAppearance.color(value.wrappedValue, fallback: fallback) },
                set: { if let rgb = CandleAppearance.rgb($0) { value.wrappedValue = rgb } })
    }
}


/// Background roles only. The stored gray identifier now selects blue-gray.
struct MarketBackgroundStyle: DynamicProperty {
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision = 0
    @Environment(\.colorScheme) private var scheme
    private var selected: AppAppearanceMode { ThemePalette.resolvedMode(mode,light:scheme == .light) }
    var isCustom: Bool {
        _ = revision
        return selected == .black || selected == .gray || ThemeColorRole.allCases.contains { ThemePalette.overrideRGB($0,selected) >= 0 }
    }
    private func role(_ role: ThemeColorRole, fallback: Color) -> Color {
        _ = revision
        return CandleAppearance.color(ThemePalette.overrideRGB(role,selected),fallback:fallback)
    }
    var surface: Color { role(.surface,fallback:CandleAppearance.color(ThemeColorRole.surface.rgb(selected),fallback:MarketPalette.surface)) }
    var raised: Color { role(.raised,fallback:CandleAppearance.color(ThemeColorRole.raised.rgb(selected),fallback:MarketPalette.raised)) }
    var divider: Color { role(.divider,fallback:CandleAppearance.color(ThemeColorRole.divider.rgb(selected),fallback:MarketPalette.divider)) }
    var control: Color { role(.control,fallback:selected == .gray ? CandleAppearance.color(0x303A48,fallback:surface) : surface) }
    var chart: Color { role(.chart,fallback:surface) }
}
