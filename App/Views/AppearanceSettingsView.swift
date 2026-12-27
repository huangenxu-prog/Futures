import SwiftUI
import UIKit

/// User-selected appearance. Default is dark, with an explicit system option.
enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system, dark, light, classic, black, gray, wenhua, navy

    static var allCases: [Self] { [.dark,.classic,.wenhua,.navy] }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色"
        case .black: return "纯黑"
        case .gray: return "灰蓝"
        case .light: return "浅色"
        case .classic: return "经典版"
        case .wenhua: return "文华经典"
        case .navy: return "深海蓝"
        }
    }
    var icon: String {
        switch self {
        case .system: return "iphone.gen3"
        case .dark: return "moon.fill"
        case .black: return "circle.fill"
        case .gray: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .classic: return "moon.circle.fill"
        case .wenhua: return "chart.xyaxis.line"
        case .navy: return "moon.stars.fill"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark, .classic, .black, .gray, .wenhua, .navy: return .dark
        case .light: return .light
        }
    }
}


extension ThemeColorRole {
    func rgb(_ mode: AppAppearanceMode) -> Int {rgb(mode.rawValue)}
}

enum ThemePalette {
    static let revisionKey = "qihui.theme.revision.v1"
    static func resolvedMode(_ raw: String, light: Bool) -> AppAppearanceMode {
        AppAppearanceMode(rawValue: ThemeAppearancePreferences.resolve(raw,light:light)) ?? .dark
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
        // Fixed interface presets. Old override keys remain on disk but are inactive.
        role.effectiveRGB(mode.rawValue,override:{_ in -1})
    }
    static func color(_ role: ThemeColorRole) -> Color {
        let raw=storedMode
        let dark=effectiveRGB(role,resolvedMode(raw,light:false))
        let light=effectiveRGB(role,resolvedMode(raw,light:true))
        return Color(uiColor: UIColor { traits in
            let rgb=traits.userInterfaceStyle == .light ? light : dark
            return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        })
    }

}

private struct ThemeColorRow: View {
    let title: String
    @Binding var rgb: Int
    let fallback: Int
    let suggestions: [Int]
    @AppStorage("qihui.appearance.mode.v1") private var mode=AppAppearanceMode.dark.rawValue
    @Environment(\.colorScheme) private var scheme
    @State private var editingHex=false
    @State private var editingColor=false
    @State private var hexDraft=""
    private var current: Int { (0...0xFFFFFF).contains(rgb) ? rgb : fallback }
    private var selectedMode: String { ThemeAppearancePreferences.resolve(mode,light:scheme == .light) }
    // Keep the existing three swatch slots. In navy, the dark slot becomes the current theme's default.
    private var displayedSuggestions: [Int] { selectedMode == "navy" ? [suggestions[0],suggestions[1],fallback] : suggestions }
    private var suggestionTitles: [String] { ["浅色","文华",selectedMode == "navy" ? "深海蓝" : selectedMode == "classic" ? "经典版" : "深色"] }
    private var selectedIndex: Int? { ThemeAppearancePreferences.suggestedIndex(current:current,suggestions:displayedSuggestions,mode:selectedMode) }
    private var parsedHex: Int? {
        let value=hexDraft.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        let digits=value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard digits.count==6,digits.allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        return Int(digits,radix:16)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(title).foregroundStyle(MarketPalette.ink)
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
                    Button { rgb=displayedSuggestions[index] } label: {
                        VStack(spacing:4) {
                            Circle().fill(CandleAppearance.color(displayedSuggestions[index],fallback:.clear))
                                .frame(width:30,height:30)
                                .overlay(Circle().strokeBorder(selectedIndex==index ? MarketPalette.accent : Color.secondary.opacity(0.45),lineWidth:selectedIndex==index ? 2 : 1))
                            Text(suggestionTitles[index]).font(.caption2).foregroundStyle(MarketPalette.ink)
                        }.frame(maxWidth:.infinity,minHeight:52)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(suggestionTitles[index] + title)
                    .accessibilityAddTraits(selectedIndex==index ? .isSelected : [])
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
    @State private var paneResizeEnabled = ChartDisplaySettings.load().paneResizeEnabled
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision = 0
    @Environment(\.colorScheme) private var scheme
    private var backgroundStyle=MarketBackgroundStyle()
    private func themeButton(_ candidate: AppAppearanceMode) -> some View {
        let active=mode == candidate.rawValue
        let _ = revision
        let ink=CandleAppearance.color(ThemePalette.effectiveRGB(.ink,candidate),fallback:.primary)
        let bg=CandleAppearance.color(ThemePalette.effectiveRGB(.chart,candidate),fallback:.clear)
        let up=CandleAppearance.color(ThemeAppearancePreferences.value(.candleUp,candidate.rawValue),fallback:.red)
        let down=CandleAppearance.color(ThemeAppearancePreferences.value(.candleDown,candidate.rawValue),fallback:.green)
        let upHollow=ThemeAppearancePreferences.value(.risingHollow,candidate.rawValue)==1
        let downHollow=false
        return Button { mode=candidate.rawValue } label: {
            VStack(spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    ForEach(0..<5, id: \.self) { index in
                        let rising = index != 1 && index != 3
                        let color = rising ? up : down
                        let hollow = rising ? upHollow : downHollow
                        ZStack {
                            Rectangle().fill(color).frame(width: 1, height: 27)
                            Rectangle().fill(hollow ? bg : color)
                                .overlay(Rectangle().strokeBorder(color, lineWidth: 1))
                                .frame(width: 7, height: CGFloat([13, 10, 18, 12, 16][index]))
                        }.offset(y: CGFloat([5, 8, 0, 3, -5][index]))
                    }
                }.frame(height: 40)
                Text(candidate.title).font(.caption).foregroundStyle(ink)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity, minHeight: 68)
                .padding(.vertical, 5)
                .background(bg,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(active ? ((candidate == .navy || candidate == .classic || candidate == .dark) ? CandleAppearance.color(ThemePalette.effectiveRGB(.accent,candidate),fallback:.blue) : Color.blue) : ink.opacity(0.25),lineWidth:active ? 1.5 : 0.5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("appearance.theme." + candidate.rawValue)
    }
    var body: some View {
        Section {
            VStack(alignment:.leading,spacing:10) {
                Text("主题").font(.subheadline).foregroundStyle(MarketPalette.ink)
                LazyVGrid(columns:Array(repeating: GridItem(.flexible(),spacing:8), count:4),spacing:8) {
                    ForEach(AppAppearanceMode.allCases) { candidate in
                        themeButton(candidate)
                    }
                }
            }.padding(.vertical,4)
        } footer: { Text("四套固定主题；K线颜色与空心、实心样式仍按主题独立保存。") }
        .listRowBackground(backgroundStyle.formRow)
        Section {
            Toggle("主副图高度调节", isOn: $paneResizeEnabled)
                .onAppear { paneResizeEnabled = ChartDisplaySettings.load().paneResizeEnabled }
                .onChange(of: paneResizeEnabled) { _, enabled in
                    var settings = ChartDisplaySettings.load()
                    guard settings.paneResizeEnabled != enabled else { return }
                    settings.paneResizeEnabled = enabled
                    settings.save()
                }
        } header: { Text("图表布局") } footer: { Text("开启后直接拖动主图与副图之间的分隔线调节高度；关闭后锁定比例。") }
        .listRowBackground(backgroundStyle.formRow)
        CandleAppearanceFields()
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
    @AppStorage(ThemePalette.revisionKey) private var revision=0
    @Environment(\.colorScheme) private var scheme
    private var selected: String { ThemeAppearancePreferences.resolve(mode,light:scheme == .light) }
    private func binding(_ role: ThemeAppearancePreferences.Role) -> Binding<Int> {
        let key=selected
        return Binding(get:{ _ = revision; return ThemeAppearancePreferences.overrideValue(role,key) },
                       set:{ThemeAppearancePreferences.set($0,role:role,mode:key)})
    }
    private func shape(_ role: ThemeAppearancePreferences.Role) -> Binding<Bool> {
        let key=selected
        return Binding(get:{ _ = revision; return ThemeAppearancePreferences.value(role,key)==1 },
                       set:{ThemeAppearancePreferences.set($0 ? 1 : 0,role:role,mode:key)})
    }
    private var risingBinding: Binding<Bool> { shape(.risingHollow) }
    private var hollow: Bool { risingBinding.wrappedValue }
    private var downHollow: Bool { false }
    private var backgroundStyle=MarketBackgroundStyle()
    private func candleDefault(up: Bool) -> Int { ThemeAppearancePreferences.defaultValue(up ? .candleUp : .candleDown,selected) }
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
                    ThemeColorRow(title:"上涨K线颜色",rgb:binding(.candleUp),fallback:candleDefault(up:true),suggestions:[0xEA5458,0xFF0000,0xFF5B5B])
                    ThemeColorRow(title:"下跌K线颜色",rgb:binding(.candleDown),fallback:candleDefault(up:false),suggestions:[0x0F9363,0x00FCFC,0x23C6C8])
                }.listRowBackground(backgroundStyle.formRow)
                Section {
                    HStack(spacing: 22) {
                        sample("上涨", color: QuoteAppearance.color(binding(.candleUp).wrappedValue,fallback:candleDefault(up:true)), outlined: hollow)
                        sample("下跌", color: QuoteAppearance.color(binding(.candleDown).wrappedValue,fallback:candleDefault(up:false)), outlined: downHollow)
                    }
                    .frame(maxWidth: .infinity)
                    Button("恢复当前主题K线样式") {
                        ThemeAppearancePreferences.reset([.candleUp,.candleDown,.risingHollow,.fallingHollow],mode:selected)
                    }
                } footer: {
                    Text("仅修改当前主题的K线样式。")
                }.listRowBackground(backgroundStyle.formRow)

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
    @AppStorage("qihui.appearance.mode.v1") private var mode=AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision=0
    @Environment(\.colorScheme) private var scheme
    private var selected: String {ThemeAppearancePreferences.resolve(mode,light:scheme == .light)}
    func movement(_ change: Double?, neutral: Color = MarketPalette.muted) -> Color {
        _ = revision
        guard let change,change.isFinite,change != 0 else {return neutral}
        let value=ThemeAppearancePreferences.value(change > 0 ? .quoteUp : .quoteDown,selected)
        return CandleAppearance.color(value,fallback:neutral)
    }
}

struct CandleAppearanceStyle: DynamicProperty {
    @AppStorage("qihui.appearance.mode.v1") private var mode=AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision=0
    @Environment(\.colorScheme) private var scheme
    private var selected: String {ThemeAppearancePreferences.resolve(mode,light:scheme == .light)}
    private func value(_ role: ThemeAppearancePreferences.Role) -> Int {
        _ = revision
        return ThemeAppearancePreferences.value(role,selected)
    }
    var up: Color { CandleAppearance.color(value(.candleUp),fallback:.red) }
    var down: Color { CandleAppearance.color(value(.candleDown),fallback:.green) }
    var hollow: Bool {value(.risingHollow)==1}
    var downHollow: Bool {false}
}

struct QuoteAppearanceFields: View {
    @AppStorage("qihui.appearance.mode.v1") private var mode=AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision=0
    @Environment(\.colorScheme) private var scheme
    private var selected: String {ThemeAppearancePreferences.resolve(mode,light:scheme == .light)}
    private func binding(_ role: ThemeAppearancePreferences.Role) -> Binding<Int> {
        let key=selected
        return Binding(get:{_ = revision;return ThemeAppearancePreferences.overrideValue(role,key)},
                       set:{ThemeAppearancePreferences.set($0,role:role,mode:key)})
    }
    private var backgroundStyle=MarketBackgroundStyle()
    var body: some View {
        Section {
            ThemeColorRow(title:"上涨／资金流入",rgb:binding(.quoteUp),fallback:ThemeAppearancePreferences.defaultValue(.quoteUp,selected),suggestions:[QuoteAppearance.lightUp,QuoteAppearance.blueGrayUp,QuoteAppearance.darkUp])
            ThemeColorRow(title:"下跌／资金流出",rgb:binding(.quoteDown),fallback:ThemeAppearancePreferences.defaultValue(.quoteDown,selected),suggestions:[QuoteAppearance.lightDown,QuoteAppearance.blueGrayDown,QuoteAppearance.darkDown])
            Button("恢复当前主题行情配色") {
                ThemeAppearancePreferences.reset([.quoteUp,.quoteDown],mode:selected)
            }
        } header: {Text("行情配色")} footer: {Text("只修改当前主题的行情颜色，不影响其他主题或K线样式。")}
        .listRowBackground(backgroundStyle.formRow)
    }
}

/// Fixed theme background roles; chart appearance remains independent.
struct MarketBackgroundStyle: DynamicProperty {
    @AppStorage("qihui.appearance.mode.v1") private var mode = AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var revision = 0
    @Environment(\.colorScheme) private var scheme
    private var selected: AppAppearanceMode { ThemePalette.resolvedMode(mode,light:scheme == .light) }
    var isCustom: Bool {
        _ = revision
        return selected == .light || selected == .wenhua || selected == .navy
    }
    private func role(_ role: ThemeColorRole) -> Color {
        _ = revision
        return CandleAppearance.color(ThemePalette.effectiveRGB(role,selected),fallback:.primary)
    }
    var surface: Color { role(.surface) }
    var raised: Color { role(.raised) }
    var divider: Color { role(.divider) }
    var classicQuoteDivider: Color {
        _ = revision
        return CandleAppearance.color(ThemeAppearancePreferences.classicQuoteGridRGB(selected.rawValue), fallback: divider)
    }
    var control: Color { role(.control) }
    var chart: Color { role(.chart) }
    var formRow: Color? { isCustom ? raised : nil }
}
