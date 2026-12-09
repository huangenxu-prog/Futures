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
    let onOverview: () -> Void
    let onTerm: () -> Void
    let onRanking: () -> Void
    let onContracts: () -> Void
    let onOptions: () -> Void
    let onTrade: () -> Void
    let onBack: () -> Void

}

// Navigation-backed three-page strip. Only this dedicated bottom region owns
// horizontal page switches; native pop and chart pan remain independent.
struct DetailPageStrip: View {
    let selected: Int
    var contractReady = true
    var enabled = true
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                Button { choose(index) } label: {
                    Capsule()
                        .fill(ImmersivePalette.ink.opacity(index == selected ? 0.85 : 0.25))
                        .frame(width: index == selected ? 30 : 13, height: 3)
                        .frame(width: 38, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(["期权页", "K线页", "交易页"][index])
                .accessibilityIdentifier("detail.page.strip." + String(index))
                .accessibilityAddTraits(index == selected ? .isSelected : [])
                .disabled(!enabled || index == selected || (!contractReady && index != 1))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
            let dx = value.translation.width, dy = value.translation.height
            guard abs(dx) > abs(dy) * 1.5 else { return }
            let next = selected + (dx < 0 ? 1 : -1)
            if (0...2).contains(next) { choose(next) }
        })
        .background(ImmersivePalette.chart)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.page.strip")
    }

    private func choose(_ index: Int) {
        guard enabled, index != selected, contractReady || index == 1 else { return }
        select(selected == 1 ? index : 1)
    }
}

// One quick-selection menu shared by the real chart and its loading state.
// A separate Settings entry opens the existing full editor.
// Explicit presentation state and a dedicated scroll view, not a native Menu.
struct ImmersiveIndicatorMenu: View {
    @Binding var settings: ChartDisplaySettings
    let openSettings: () -> Void
    let goBack: () -> Void

    var body: some View {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: goBack) {
                        Label("返回工具", systemImage: "chevron.left")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }.buttonStyle(.plain)
                    Divider()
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
                        openSettings()
                    } label: {
                        Label("设置", systemImage: "slider.horizontal.3")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }.buttonStyle(.plain)
                }
                .frame(width: 265)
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
    let sortBy: String
    let chooseSort: (String) -> Void
    let openTrade: () -> Void
    let openSettings: () -> Void
    let openRanking: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            actionRow("交易", icon: "arrow.left.arrow.right", action: openTrade)
            actionRow("设置", icon: "gearshape", action: openSettings)
            actionRow("行情排行", icon: "chart.bar", action: openRanking)
            Divider().padding(.horizontal, 16)
            ForEach(["默认", "涨幅", "成交量", "日增仓"], id: \.self) { option in
                ImmersiveMenuSelectionRow(title: option, selected: sortBy == option) {
                    chooseSort(option)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(width: 245)
        .fixedSize(horizontal: true, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .background(ImmersivePalette.surface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(ImmersivePalette.divider, lineWidth: 0.5).allowsHitTesting(false))
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.more.panel")
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
                Text(titleFor(period)).font(.system(size: 14, weight: .regular))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .regular))
            }
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择周期")
        .accessibilityValue(titleFor(period))
        .popover(isPresented: $presented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 4),
                GridItem(.flexible(), spacing: 4)
            ], spacing: 2) {
                ForEach(items, id: \.self) { item in
                    Button {
                        presented = false
                        period = item
                    } label: {
                        Text(titleFor(item))
                            .font(.system(size: 16, weight: period == item ? .semibold : .regular))
                            .foregroundStyle(period == item ? Color.blue : ImmersivePalette.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(period == item ? .isSelected : [])
                }
            }
            .padding(8)
            .frame(width: 200)
            .fixedSize(horizontal: false, vertical: true)
            .presentationCompactAdaptation(.popover)
            .accessibilityIdentifier("period.menu.scroll")
        }
    }
}
