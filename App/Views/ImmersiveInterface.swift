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
    static var selectionAccent: Color { ThemePalette.storedMode == "navy" ? MarketPalette.accent : Color.blue }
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
    var onIndicators: (() -> Void)? = nil

}

// Native Liquid Glass capsule expands from its anchored edge without relayout.
// Navigation remains owned by the existing detail actions, not a new pager.
struct DetailActionCapsule: View {
    @Binding var settings: ChartDisplaySettings
    let contractReady: Bool
    let openIndicatorSettings: () -> Void
    let openTrade: () -> Void
    var leadingAnchor = false
    @State private var indicatorsPresented = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { expanded = value }
    }

    var body: some View {
        HStack(spacing: 0) {
            if leadingAnchor { toggle }
            if expanded {
                actions
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: leadingAnchor ? .leading : .trailing)))
            }
            if !leadingAnchor { toggle }
        }
        // Owner 2026-12-22: keep the 44pt interactive cells and the
        // anchored center; shrink only the native glass silhouette.
        .background {
            Color.clear
                .frame(width: expanded ? 132 : 30, height: expanded ? 34 : 30)
                .immersiveGlass()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.action.capsule")
        .onChange(of: indicatorsPresented) { _, presented in
            if !presented { setExpanded(false) }
        }
    }

    private var toggle: some View {
        action(expanded ? "收起图表操作" : "展开图表操作",
               icon: "singleRing", id: "toggle") {
            setExpanded(!expanded)
        }
        .accessibilityValue(expanded ? "已展开" : "已收起")
    }

    private var actions: some View {
        HStack(spacing: 0) {
            action("指标", icon: "indicatorTrend", id: "indicator") {
                indicatorsPresented = true
            }
            .popover(isPresented: $indicatorsPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                ImmersiveIndicatorMenu(settings: $settings, openSettings: {
                    indicatorsPresented = false
                    openIndicatorSettings()
                })
                .presentationCompactAdaptation(.popover)
            }
            action("交易", icon: "bolt.fill", id: "trade") {
                setExpanded(false)
                openTrade()
            }
            .disabled(!contractReady)
        }
        .overlay(alignment: .center) {
            Rectangle().fill(ImmersivePalette.divider)
                .frame(width: 0.5, height: 24)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func action(_ title: String, icon: String, id: String, width: CGFloat = 44, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            glyph(icon)
                .frame(width: 24, height: 24)
                .foregroundStyle(ImmersivePalette.ink)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("detail.action." + id)
    }

    // Design A silhouettes, rendered in the current theme's monochrome ink.
    // No icon tint, gradient, custom glass, glow, or colored border.
    @ViewBuilder private func glyph(_ icon: String) -> some View {
        if icon == "singleRing" {
            Circle()
                .strokeBorder(lineWidth: 1.15)
                .frame(width: 17, height: 17)
        } else if icon == "indicatorTrend" {
            ZStack {
                Path { path in
                    path.addRoundedRect(in: CGRect(x: 1, y: 17, width: 5, height: 6), cornerSize: CGSize(width: 1, height: 1))
                    path.addRoundedRect(in: CGRect(x: 9, y: 13, width: 5, height: 10), cornerSize: CGSize(width: 1, height: 1))
                    path.addRoundedRect(in: CGRect(x: 17, y: 8, width: 5, height: 15), cornerSize: CGSize(width: 1, height: 1))
                }.fill()
                Path { path in
                    path.move(to: CGPoint(x: 3.5, y: 12))
                    path.addLine(to: CGPoint(x: 10.5, y: 6.5))
                    path.addLine(to: CGPoint(x: 15, y: 9))
                    path.addLine(to: CGPoint(x: 21, y: 2))
                }.stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                Path { path in
                    for point in [CGPoint(x: 3.5, y: 12), CGPoint(x: 10.5, y: 6.5), CGPoint(x: 21, y: 2)] {
                        path.addEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
                    }
                }.fill()
            }
        } else {
            Image(systemName: icon)
                .font(.system(size: icon == "xmark" ? 18 : 21, weight: .medium))
        }
    }
}

// One quick-selection menu shared by the real chart and its loading state.
// A separate Settings entry opens the existing full editor.
// Explicit presentation state and a dedicated scroll view, not a native Menu.
struct ImmersiveIndicatorMenu: View {
    @AppStorage(ChartEnginePreference.key) private var engine = ChartEnginePreference.defaultValue
    private var nativeOnly: Bool { ChartEnginePreference.usesNative(engine) }
    @Binding var settings: ChartDisplaySettings
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    indicatorGroup("主图", kinds: ChartDisplaySettings.mainKinds.filter { $0 != .volume }, main: true)
                    Divider()
                    indicatorGroup("副图", kinds: [.volume] + ChartDisplaySettings.subKinds, main: false)
                }
            }
            .frame(maxHeight: 280)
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

    // Visual grouping only. The existing toolbar and formula placement still
    // own visibility; VOL is listed with lower-chart studies for discoverability.
    private func indicatorGroup(_ title: String, kinds: [ChartIndicatorKind], main: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(MarketPalette.muted)
                .padding(.horizontal, 12).padding(.top, 8)
                .accessibilityIdentifier(main ? "indicator.group.main" : "indicator.group.sub")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 0) {
                if main {
                    ForEach(MovingAverageType.allCases.filter { settings.toolbarAverages.contains($0) && (!nativeOnly || TradingChartNativeStudies.supports($0)) }) { type in
                        selection(type.title, enabled: settings.activeAverages.contains(type)) {
                            settings.toggleAverageGroup(type)
                        }
                    }
                }
                ForEach(kinds.filter { settings.toolbarKinds.contains($0) && (!nativeOnly || TradingChartNativeStudies.supports($0)) }) { kind in
                    selection(kind.title, enabled: settings.enabled.contains(kind)) {
                        settings = settings.toggle(kind)
                    }
                }
                ForEach(settings.formulas.filter { settings.toolbarFormulas.contains($0.id) && ($0.resolvedPlacement != .pane) == main }) { formula in
                    selection(formula.name, enabled: formula.enabled) {
                        guard let index = settings.formulas.firstIndex(where: { $0.id == formula.id }) else { return }
                        settings.formulas[index].enabled.toggle()
                    }
                }
            }
        }
    }

    private func selection(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").foregroundStyle(MarketPalette.accent)
                    .opacity(enabled ? 1 : 0).frame(width: 14)
                Text(title).font(.system(size: 14)).foregroundStyle(MarketPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(enabled ? .isSelected : [])
    }
}


// Explicit presentation state lives in the trigger, not in the live quote
// payload or a rebuilt UIKit menu. Keep actions stable and full-row tappable.
struct ImmersiveMenuSelectionRow: View {
    let title: String
    let selected: Bool
    var rowHeight: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? ImmersivePalette.selectionAccent : ImmersivePalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(minHeight: rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ImmersiveHomeMoreMenu: View {
    let openTrade: () -> Void
    let openSettings: () -> Void
    let openInsight: () -> Void
    var openCalendar: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            actionRow("交易", icon: "arrow.left.arrow.right", action: openTrade)
            actionRow("设置", icon: "gearshape", action: openSettings)
            actionRow("市场洞察", icon: "chart.bar.xaxis", action: openInsight)
            actionRow("财经日历", icon: "calendar", action: openCalendar)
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
                    .foregroundStyle(ImmersivePalette.selectionAccent)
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
                            .foregroundStyle(period == item ? ImmersivePalette.selectionAccent : ImmersivePalette.ink)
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
