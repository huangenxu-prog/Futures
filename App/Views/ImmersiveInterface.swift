import SwiftUI

// A layout preference only. Existing theme, watchlist and market state are shared.
enum QihuiInterfaceStyle: String, CaseIterable {
    case classic, immersive
    static let key = "qihui.interface.style.v1"
    static let defaultValue = QihuiInterfaceStyle.immersive.rawValue
    static func isImmersive(_ raw: String) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            return ProcessInfo.processInfo.arguments.contains("-test-immersive")
        }
        #endif
        return (Self(rawValue: raw) ?? .immersive) == .immersive
    }
}

enum ImmersivePalette {
    static var surface: Color {
        ThemePalette.storedMode == "dark" ? .black : MarketPalette.surface
    }
    static var chart: Color {
        ThemePalette.storedMode == "dark" ? .black : ThemePalette.color(.chart)
    }
    static var ink: Color {
        ThemePalette.storedMode == "dark" ? Color.white : MarketPalette.ink
    }
    static var muted: Color {
        ThemePalette.storedMode == "dark" ? Color(white: 0.62) : MarketPalette.muted
    }
    static var divider: Color {
        ThemePalette.storedMode == "dark" ? Color(white: 0.18) : MarketPalette.divider
    }
    static let exchangeOrder = ["CZCE", "DCE", "SHFE", "GFEX", "CFFEX", "INE"]
    static func exchangeName(_ code: String) -> String {
        switch code.uppercased() {
        case "CZCE": return "郑商所"
        case "DCE": return "大商所"
        case "SHFE": return "上期所"
        case "GFEX": return "广期所"
        case "CFFEX": return "中金所"
        case "INE": return "上海能源"
        default: return code
        }
    }
    static func exchangeRGB(_ code: String) -> UInt32 {
        switch code.uppercased() {
        case "CZCE": return 0x345DA8
        case "DCE": return 0x287E70
        case "SHFE": return 0xB84045
        case "GFEX": return 0x7654AD
        case "CFFEX": return 0xBA8935
        case "INE": return 0x287D94
        default: return 0x666A72
        }
    }
    static func productLetters(_ id: String) -> String {
        let part = id.split(separator: ".").last.map(String.init) ?? id
        return String(part.prefix { $0.isASCII && $0.isLetter }).uppercased()
    }
    // Display aliases only. The full, exact server symbol remains the route key.
    static func contractLabel(symbol: String, month: String?) -> String {
        let part = symbol.split(separator: ".").last.map(String.init) ?? symbol
        let letters = productLetters(symbol)
        if let month, month.count == 4, month.allSatisfy({ $0.isASCII && $0.isNumber }),
           !letters.isEmpty {
            let suffix = part.dropFirst(letters.count)
            if (3...4).contains(suffix.count), suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
               month.hasSuffix(String(suffix)) { return letters + month }
        }
        return part.uppercased()
    }
}

struct ExchangeLetterBadge: View {
    let instrument: FuturesInstrument
    var size: CGFloat = 36
    var body: some View {
        let rgb = ImmersivePalette.exchangeRGB(instrument.exchange)
        let letter = ImmersivePalette.productLetters(instrument.id).first.map(String.init) ?? "?"
        Circle()
            .fill(Color(red: Double((rgb >> 16) & 255) / 255,
                        green: Double((rgb >> 8) & 255) / 255,
                        blue: Double(rgb & 255) / 255))
            .overlay {
                Text(letter).font(.system(size: size * 0.55, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct ImmersiveGlassModifier: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(ImmersivePalette.divider, lineWidth: 0.7))
        }
    }
}

extension View {
    func immersiveGlass() -> some View { modifier(ImmersiveGlassModifier()) }
}

struct ImmersiveDetailControls {
    let contractLabel: String
    let isFavorite: Bool
    let contractReady: Bool
    let onFavorite: () -> Void
    let period: Binding<String>
    let periodTitle: (String) -> String
    let onTerm: () -> Void
    let onRanking: () -> Void
    let onContracts: () -> Void
    let onOptions: () -> Void
    let onTrade: () -> Void
    let onBack: () -> Void

    func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(ImmersivePalette.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .contentShape(Rectangle())
    }
    private var separator: some View {
        Rectangle().fill(ImmersivePalette.muted.opacity(0.45))
            .frame(width: 0.5, height: 19)
    }

    // The existing Vela host supplies the actual indicator and drawing controls.
    func toolbar<Indicator: View, Drawing: View>(@ViewBuilder indicator: @escaping () -> Indicator,
                                                 @ViewBuilder drawing: @escaping () -> Drawing) -> some View {
        GeometryReader { geo in
            // Reference screenshot: left capsule ~46%, right ~37% of
            // screen width, outside margins ~7%, gap ~3%.
            let inset = geo.size.width * 0.07
            let gap = geo.size.width * 0.03
            HStack(spacing: gap) {
                HStack(spacing: 0) {
                    drawing()
                    separator
                    ImmersivePeriodMenu(period: period, items: QihuiPeriods.all, titleFor: periodTitle)
                    separator
                    indicator()
                }
                .foregroundStyle(ImmersivePalette.ink)
                .buttonStyle(.plain)
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity)
                .immersiveGlass()
                HStack(spacing: 0) {
                    Button(action: onOptions) {
                        Text("期权").font(.system(size: 13))
                            .foregroundStyle(ImmersivePalette.ink)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .contentShape(Rectangle())
                    }.disabled(!contractReady).accessibilityLabel("期权")
                    separator
                    Button(action: onTrade) {
                        Text("交易").font(.system(size: 13))
                            .foregroundStyle(ImmersivePalette.ink)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .contentShape(Rectangle())
                    }
                        .disabled(!contractReady)
                        .accessibilityLabel("进入交易")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 5)
                .frame(width: max(0, geo.size.width * 0.37))
                .immersiveGlass()
            }
            .padding(.horizontal, inset)
        }
        .frame(height: 48)
        .padding(.top, 8)
        .padding(.bottom, 0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("immersive.detail.toolbar")
    }
}

    
// One quick-selection menu shared by the real chart and its loading state.
// A separate Settings entry opens the existing full editor.
// Explicit presentation state and a dedicated scroll view, not a native Menu.
struct ImmersiveIndicatorMenu: View {
    @Binding var settings: ChartDisplaySettings
    let controls: ImmersiveDetailControls
    let openSettings: () -> Void
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: { controls.icon("waveform.path") }
            .buttonStyle(.plain)
            .accessibilityLabel("指标选择")
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("指标选择").font(.caption).foregroundStyle(MarketPalette.muted).padding(12)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(MovingAverageType.allCases.filter { settings.toolbarAverages.contains($0) }) { type in
                                selection(type.title, enabled: settings.activeAverages.contains(type)) {
                                    settings.toggleAverageGroup(type)
                                }
                            }
                            ForEach((ChartDisplaySettings.mainKinds + ChartDisplaySettings.subKinds).filter { settings.toolbarKinds.contains($0) }) { kind in
                                selection(kind.title, enabled: settings.enabled.contains(kind)) {
                                    settings = settings.toggle(kind)
                                }
                            }
                            ForEach(settings.formulas.filter { settings.toolbarFormulas.contains($0.id) }) { formula in
                                selection(formula.name, enabled: formula.enabled) {
                                    guard let index = settings.formulas.firstIndex(where: { $0.id == formula.id }) else { return }
                                    settings.formulas[index].enabled.toggle()
                                }
                            }
                        }
                    }.frame(maxHeight: 280)
                        .accessibilityIdentifier("indicator.menu.scroll")
                    Divider()
                    Button {
                        presented = false
                        openSettings()
                    } label: {
                        Label("设置", systemImage: "slider.horizontal.3")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }.buttonStyle(.plain)
                }
                .frame(width: 245)
                .fixedSize(horizontal: true, vertical: true)
                .presentationCompactAdaptation(.popover)
            }
    }

    private func selection(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").foregroundStyle(MarketPalette.accent)
                    .opacity(enabled ? 1 : 0).frame(width: 18)
                Text(title).foregroundStyle(MarketPalette.ink)
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(enabled ? .isSelected : [])
    }
}


// Explicit presentation state lives in the trigger, not in the live quote
// payload or a rebuilt UIKit menu. Keep actions stable and full-row tappable.
private struct ImmersiveMenuSelectionRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.blue : ImmersivePalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ImmersiveHomeMoreMenu: View {
    @Binding var sortBy: String
    let openTrade: () -> Void
    let openSettings: () -> Void
    let openRanking: () -> Void
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "ellipsis").font(.system(size: 20, weight: .medium))
                .frame(width: 42, height: 42)
                .immersiveGlass()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多")
        .popover(isPresented: $presented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(spacing: 0) {
                actionRow("交易", icon: "arrow.left.arrow.right", action: openTrade)
                actionRow("设置", icon: "gearshape", action: openSettings)
                actionRow("行情排行", icon: "chart.bar", action: openRanking)
                Divider().padding(.horizontal, 16)
                ForEach(["默认", "涨幅", "成交量", "日增仓"], id: \.self) { option in
                    ImmersiveMenuSelectionRow(title: option, selected: sortBy == option) {
                        presented = false
                        sortBy = option
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(width: 245)
            .fixedSize(horizontal: true, vertical: true)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            presented = false
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.blue)
                    .frame(width: 24)
                Text(title).font(.system(size: 17)).foregroundStyle(ImmersivePalette.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ImmersivePeriodMenu: View {
    @Binding var period: String
    let items: [String]
    let titleFor: (String) -> String
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            HStack(spacing: 4) {
                Text(titleFor(period)).font(.system(size: 16, weight: .regular))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
                .frame(maxWidth: .infinity).frame(height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择周期")
        .accessibilityValue(titleFor(period))
        .popover(isPresented: $presented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items, id: \.self) { item in
                        ImmersiveMenuSelectionRow(title: titleFor(item), selected: period == item) {
                            presented = false
                            period = item
                        }
                    }
                }
            }
            .frame(width: 245, height: min(CGFloat(items.count) * 48, 480))
            .presentationCompactAdaptation(.popover)
            .accessibilityIdentifier("period.menu.scroll")
        }
    }
}
