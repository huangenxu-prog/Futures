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
        case .gray: return "蓝灰"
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

struct AppearanceSettingsView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    private var backgroundStyle = MarketBackgroundStyle()
    @AppStorage("qihui.appearance.mode.v1") private var selectedMode = AppAppearanceMode.dark.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Button {
                            selectedMode = mode.rawValue
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mode.icon)
                                    .frame(width: 23)
                                    .foregroundStyle(MarketPalette.accent)
                                Text(mode.title)
                                    .foregroundStyle(MarketPalette.ink)
                                Spacer()
                                if selectedMode == mode.rawValue {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(MarketPalette.accent)
                                }
                            }
                            .frame(minHeight: 35)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedMode == mode.rawValue ? .isSelected : [])
                    }
                } header: {
                    Text("外观")
                } footer: {
                    Text("默认使用深色。切换立即生效，并会在下次启动时保持。")
                }
            }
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
                    ColorPicker("上涨颜色", selection: colorBinding($up, fallback: MarketPalette.up), supportsOpacity: false)
                    ColorPicker("下跌颜色", selection: colorBinding($down, fallback: MarketPalette.down), supportsOpacity: false)
                }
                Section {
                    HStack(spacing: 22) {
                        sample("上涨", color: CandleAppearance.color(up, fallback: MarketPalette.up), outlined: hollow)
                        sample("下跌", color: CandleAppearance.color(down, fallback: MarketPalette.down), outlined: downHollow)
                    }
                    .frame(maxWidth: .infinity)
                    Button("恢复默认") {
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
                ColorPicker("上涨／资金流入", selection: binding($darkUp, fallback: QuoteAppearance.darkDefault(up: true, mode: mode)), supportsOpacity: false)
                ColorPicker("下跌／资金流出", selection: binding($darkDown, fallback: QuoteAppearance.darkDefault(up: false, mode: mode)), supportsOpacity: false)
            }
            Section {
                ColorPicker("上涨／资金流入", selection: binding($lightUp, fallback: QuoteAppearance.lightUp), supportsOpacity: false)
                ColorPicker("下跌／资金流出", selection: binding($lightDown, fallback: QuoteAppearance.lightDown), supportsOpacity: false)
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
    @Environment(\.colorScheme) private var scheme

    var isCustom: Bool { scheme == .dark && (mode == AppAppearanceMode.black.rawValue || mode == AppAppearanceMode.gray.rawValue) }

    private func role(_ original: Color, black: Int, gray: Int) -> Color {
        guard isCustom else { return original }
        return CandleAppearance.color(mode == AppAppearanceMode.black.rawValue ? black : gray, fallback: original)
    }
    var surface: Color { role(MarketPalette.surface, black: 0x000000, gray: 0x1E2632) }
    var raised: Color { role(MarketPalette.raised, black: 0x101010, gray: 0x242D3A) }
    var divider: Color { role(MarketPalette.divider, black: 0x242424, gray: 0x35404E) }
    var control: Color { scheme == .dark && mode == AppAppearanceMode.gray.rawValue ? CandleAppearance.color(0x303A48, fallback: surface) : surface }
}
