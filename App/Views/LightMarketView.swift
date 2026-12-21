import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A minimal, light trading terminal shell around the existing TqSdk feed.
/// The chart, rather than decorative cards or account widgets, remains the focus.
enum MarketPalette {
    // UIColor dynamic providers follow the explicitly selected SwiftUI
    // preferredColorScheme AND the device appearance in system mode.
    // Centralize colors so sheets, lists and chart legends never mix themes.
    private static func adaptive(light: UInt32, dark: UInt32, blueGray: UInt32? = nil) -> Color {
        let isBlueGray = UserDefaults.standard.string(forKey: "qihui.appearance.mode.v1") == AppAppearanceMode.gray.rawValue
        let darkRGB = isBlueGray ? (blueGray ?? dark) : dark
        return Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? darkRGB : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    static var background: Color { ThemePalette.color(.surface) }
    static var surface: Color { ThemePalette.color(.surface) }
    static var raised: Color { ThemePalette.color(.raised) }
    static var ink: Color { ThemePalette.color(.ink) }
    static var muted: Color { ThemePalette.color(.muted) }
    static var weak: Color { ThemePalette.color(.muted) }
    static var divider: Color { ThemePalette.color(.divider) }
    static var accent: Color { ThemePalette.color(.accent) }
    static var contractName: Color { ThemePalette.color(.contractName) }
    static var detailContractName: Color { ThemePalette.color(.detailContractName) }
    static var periodFill: Color { ThemePalette.color(.periodFill) }
    static var periodInk: Color { ThemePalette.color(.periodInk) }
    static let countdown = adaptive(light: 0x996000, dark: 0xFFD34E)
    // Domestic futures convention: red = rising, cyan/green = falling.
    static var up: Color { quoteColor(.quoteUp) }
    static var down: Color { quoteColor(.quoteDown) }
    private static func quoteColor(_ role: ThemeAppearancePreferences.Role) -> Color {
        let raw=ThemePalette.storedMode
        let dark=ThemeAppearancePreferences.value(role,ThemeAppearancePreferences.resolve(raw,light:false))
        let light=ThemeAppearancePreferences.value(role,ThemeAppearancePreferences.resolve(raw,light:true))
        return Color(uiColor:UIColor { traits in
            let rgb=traits.userInterfaceStyle == .light ? light : dark
            return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        })
    }
    static let ema20 = adaptive(light: 0x366EB8, dark: 0x4C8DFF)
    static let ema50 = adaptive(light: 0xDE812A, dark: 0xF5A623)
    static let sma = adaptive(light: 0x8657BE, dark: 0xB57CFF)
    static let wma = adaptive(light: 0x188B6F, dark: 0x4CD6A7)

    static func tradeControl(_ fallback: Color) -> Color {
        let raw=ThemePalette.storedMode
        let dark=ThemePalette.resolvedMode(raw,light:false)
        let light=ThemePalette.resolvedMode(raw,light:true)
        // Preserve the original dark/light trade control defaults unless the role is customized.
        func value(_ mode: AppAppearanceMode) -> Int? {
            if mode == .light || mode == .wenhua || mode == .navy {
                return ThemePalette.effectiveRGB(.control,mode)
            }
            return nil
        }
        let d=value(dark),l=value(light)
        return Color(uiColor:UIColor { traits in
            guard let rgb=traits.userInterfaceStyle == .light ? l : d else {
                return UIColor(fallback).resolvedColor(with:traits)
            }
            return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        })
    }

    static func movement(_ change: Double?) -> Color {
        guard let change else { return muted }
        if change > 0 { return up }
        if change < 0 { return down }
        return muted
    }
}
// Home quote-list accents; candle and indicator colors remain independently configured.
private enum HomeMarketPalette {
    private static func adaptive(light: UInt32, dark: UInt32, blueGray: UInt32? = nil) -> Color {
        let isBlueGray = UserDefaults.standard.string(forKey: "qihui.appearance.mode.v1") == AppAppearanceMode.gray.rawValue
        let darkRGB = isBlueGray ? (blueGray ?? dark) : dark
        return Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? darkRGB : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    static var background: Color { ThemePalette.color(.surface) }
    static var surface: Color { background }
    static var header: Color { ThemePalette.color(.raised) }
    static var ink: Color { ThemePalette.color(.ink) }
    static var muted: Color { ThemePalette.color(.muted) }
    static var divider: Color { ThemePalette.color(.divider) }
    static var accent: Color { ThemePalette.color(.accent) }
    static var up: Color { MarketPalette.up }
    static var down: Color { MarketPalette.down }

    static func movement(_ change: Double?) -> Color {
        guard let change, change.isFinite else { return muted }
        if change > 0 { return up }
        if change < 0 { return down }
        return muted
    }
}
struct LightMarketView: View {
    @Environment(\.qihuiLayout) private var layout
    @Binding var quoteProducts: [String]
    init(quoteProducts: Binding<[String]> = .constant([])) {
        _quoteProducts = quoteProducts
    }
    @State private var visibleQuoteIDs: Set<String> = []
    @State private var deliveryQuotes: [String: MarketDataService.ContractQuote] = [:]
    var backgroundStyle = MarketBackgroundStyle()
    private enum Scope: String, CaseIterable {
        case favorites = "自选"
        case catalog = "全部品种"
        case rankings = "行情排行"
    }

    @Environment(\.scenePhase) private var marketScenePhase
    @Environment(\.mainContracts) private var contracts
    @Environment(\.futuresCatalog) private var catalog
    @EnvironmentObject private var favorites: Favorites
    @State private var scope: Scope = .favorites
    @State private var search = ""
    @State private var immersiveSearching = false
    @FocusState private var immersiveSearchFocused: Bool
    @AppStorage(QihuiInterfaceStyle.key) private var interfaceStyle = QihuiInterfaceStyle.defaultValue
    private var immersive: Bool { QihuiInterfaceStyle.isImmersive(interfaceStyle) }
    @State private var editing = false
    @AppStorage("qihui.appearance.mode.v1") private var appearanceMode = AppAppearanceMode.dark.rawValue
    @Environment(\.colorScheme) private var colorScheme
    var quoteAppearance = QuoteAppearanceStyle()
    private struct DetailSelection: Hashable {
        let instrument: FuturesInstrument
        let sequence: [FuturesInstrument]
        var contract: MarketDataService.ContractQuote? = nil
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.instrument == rhs.instrument && lhs.sequence == rhs.sequence && lhs.contract?.code == rhs.contract?.code
        }
        func hash(into hasher: inout Hasher) {
            hasher.combine(instrument); hasher.combine(sequence); hasher.combine(contract?.code)
        }
    }
    private struct SearchRow: Identifiable {
        let instrument: FuturesInstrument
        let contract: MarketDataService.ContractQuote
        var id: String { contract.code }
    }
    @State private var searchedRows: [SearchRow] = []
    @State private var loadedSearchKey = ""
    @State private var searchLoading = false
    @State private var searchFailed = false
    @State private var detailSelection: DetailSelection?
    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    @State private var showingSettings = false
    @State private var showingCalendar = false
    @State private var showingExternalQuotes = false
    // [项目设计·用户授权] Three peer pages, default home. Left swipe:
    // market → insight → trade → market; right swipe reverses the cycle.
    private enum PeerPage: Int, CaseIterable { case insight, market, trade }
    @State private var peerPage: PeerPage = .market
    @State private var insightVisited = false
    private struct FavoriteReveal {
        let id: String
        let leading: Bool
    }
    @State private var favoriteReveal: FavoriteReveal?
    @State private var selectedCategory = "全部"
    @State private var sortBy = "默认"
    @State private var homeMorePresented = false
    @State private var homeScopePresented = false
    private let categories = ["全部", "上期所", "大商所", "郑商所", "广期所", "能源中心", "中金所"]

    private func exchangeCode(for category: String) -> String? {
        switch category {
        case "上期所": return "SHFE"
        case "大商所": return "DCE"
        case "郑商所": return "CZCE"
        case "广期所": return "GFEX"
        case "能源中心": return "INE"
        case "中金所": return "CFFEX"
        default: return nil
        }
    }

    private func quote(for id: String) -> MarketDataService.MainContract? {
        if let delivery = Favorites.Delivery(id: id),
           let product = catalog.first(where: { $0.id == delivery.product }) {
            return searchQuote(product, deliveryQuotes[id] ?? delivery.identity)
        }
        return contracts[id]
    }

    private func favoriteInstrument(_ id: String) -> FuturesInstrument? {
        guard let delivery = Favorites.Delivery(id: id) else {
            return catalog.first { $0.id == id }
        }
        guard let product = catalog.first(where: { $0.id == delivery.product }) else { return nil }
        return FuturesInstrument(id: id, name: product.name, exchange: product.exchange)
    }

    private func deliveryID(_ product: FuturesInstrument, _ quote: MarketDataService.ContractQuote) -> String {
        Favorites.Delivery(product: product.id, code: quote.code, month: quote.month).id
    }

    @MainActor private func followFavoriteDelivery(_ delivery: Favorites.Delivery) async {
        let id = delivery.id
        guard homeVisible, marketScenePhase == .active, favorites.entries.contains(id) else { return }
        deliveryQuotes.removeValue(forKey: id)
        // [项目设计] 只在这条自选行挂载且首页在前台时接入既有精确 SSE。
        // 无新轮询、重试策略或额度；断开后回到首页或滚动回该行重新订阅。
        try? await MarketDataService.streamContractQuote(symbol: delivery.code) { quote in
            guard !Task.isCancelled, favorites.entries.contains(id), quote.month == delivery.month else { return }
            deliveryQuotes[id] = quote
        }
        if !Task.isCancelled { deliveryQuotes.removeValue(forKey: id) }
    }

    private var homeVisible: Bool {
        peerPage == .market && detailSelection == nil && !showingSettings && !showingCalendar && !showingExternalQuotes
    }

    private var favoriteWarmKey: String {
        favorites.ids.compactMap { contracts[$0]?.code }.joined(separator: "|")
    }

    private var requestedQuoteProducts: [String] {
        guard homeVisible, marketScenePhase == .active else { return [] }
        if !searchKeyword.isEmpty { return searchProducts.map(\.id).sorted() }
        let ordered = (immersive ? immersiveSequence : instruments).map(\.id).filter { Favorites.Delivery(id: $0) == nil }
        // Ranking/sorting requires every candidate, not only visible rows.
        if scope == .rankings || sortBy != "默认" { return Array(Set(ordered)).sorted() }
        // [已证实·小Q 1.19.9] MAX_SUBSCRIBE_QUOTES=24，从首可见行起订阅24项。
        // https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Model/CommonConstants.swift
        // https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/QuoteTableViewController.swift#L302-L343
        // 期汇保留该优化并覆盖额外可见行；搜索/排序需全候选。24不是总量上限。
        // 用户取消48品种硬上限，不得换数字恢复。
        let visible = Set(ordered).intersection(visibleQuoteIDs)
        let first = ordered.firstIndex(where: { visible.contains($0) }) ?? 0
        return Array(Set(ordered.dropFirst(first).prefix(24)).union(visible)).sorted()
    }

    private func changePercentage(_ item: FuturesInstrument) -> Double? {
        quote(for: item.id)?.ratio(basis: changeBasis)
    }

    private var instruments: [FuturesInstrument] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = scope == .favorites && keyword.isEmpty
            ? favorites.entries.compactMap(favoriteInstrument)
            : catalog
        if !keyword.isEmpty {
            base = base.filter { item in
                item.name.localizedCaseInsensitiveContains(keyword)
                    || item.id.localizedCaseInsensitiveContains(keyword)
                    || item.exchange.localizedCaseInsensitiveContains(keyword)
                    || (quote(for: item.id)?.month.contains(keyword) ?? false)
                    || (quote(for: item.id)?.code.localizedCaseInsensitiveContains(keyword) ?? false)
            }
        }
        if scope != .favorites, selectedCategory != "全部" {
            base = base.filter { $0.exchange == exchangeCode(for: selectedCategory) }
        }
        let order = scope == .rankings && (!immersive || sortBy == "默认") ? "涨幅" : sortBy
        if order != "默认" {
            base.sort { lhs, rhs in
                let left: Double?
                let right: Double?
                switch order {
                case "成交量":
                    left = quote(for: lhs.id)?.volume
                    right = quote(for: rhs.id)?.volume
                case "日增仓":
                    left = quote(for: lhs.id)?.interestChange
                    right = quote(for: rhs.id)?.interestChange
                default:
                    left = changePercentage(lhs)
                    right = changePercentage(rhs)
                }
                if left == nil { return false }
                if right == nil { return true }
                if left != right { return left! > right! }
                return lhs.id < rhs.id
            }
        }
        return base
    }

    private var searchKeyword: String {
        search.filter { !$0.isWhitespace }.uppercased()
    }
    private var searchProducts: [FuturesInstrument] {
        let prefix = searchKeyword.filter { !$0.isNumber }
        guard !prefix.isEmpty else { return [] }
        return catalog.filter { item in
            if scope != .favorites, let exchange = exchangeCode(for: selectedCategory), item.exchange != exchange { return false }
            if prefix == "PVC" { return item.id == "DCE.v" }
            return item.name.localizedCaseInsensitiveContains(prefix) ||
                item.id.localizedCaseInsensitiveContains(prefix) ||
                ImmersivePalette.productLetters(item.id).localizedCaseInsensitiveContains(prefix)
        }
    }
    private var monthSearchKey: String {
        searchKeyword + "|" + searchProducts.map(\.id).joined(separator: ",")
    }
    private var monthSearchRows: [SearchRow] {
        guard !searchKeyword.isEmpty, loadedSearchKey == monthSearchKey else { return [] }
        return searchedRows.sorted { a,b in
            if a.instrument.id != b.instrument.id { return a.instrument.id < b.instrument.id }
            let main = quote(for: a.instrument.id)?.code
            if (a.contract.code == main) != (b.contract.code == main) { return a.contract.code == main }
            if a.contract.month != b.contract.month { return a.contract.month < b.contract.month }
            return a.contract.code < b.contract.code
        }
    }
    private func matchesSearch(_ item: FuturesInstrument, _ contract: MarketDataService.ContractQuote, keyword: String) -> Bool {
        let alias = ImmersivePalette.contractLabel(symbol: contract.code, month: contract.month)
        var terms = [item.name, item.id, item.name + contract.month, contract.code, alias, item.exchange + "." + alias]
        // Match the product name the owner types even when the SDK catalog
        // names DCE.v 聚氯乙烯 and the exchange symbol is just V.
        if item.id == "DCE.v" { terms.append("PVC" + contract.month) }
        return terms.contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
    @MainActor private func loadMonthSearch() async {
        let key = monthSearchKey, keyword = searchKeyword, products = searchProducts
        searchedRows = []; loadedSearchKey = key; searchFailed = false
        searchLoading = !keyword.isEmpty && !products.isEmpty
        defer { if !Task.isCancelled && loadedSearchKey == key { searchLoading = false } }
        guard !keyword.isEmpty else { return }
        // Avoid subscribing to every listed month on every keystroke.
        do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
        for item in products {
            guard !Task.isCancelled, monthSearchKey == key else { return }
            do {
                let rows = try await MarketDataService.listedContracts(for: item.id)
                guard !Task.isCancelled, monthSearchKey == key else { return }
                let matching = rows.filter { row in
                    let pieces = row.code.split(separator: ".", maxSplits: 1)
                    return pieces.count == 2 && pieces[0] == item.exchange &&
                        ImmersivePalette.productLetters(row.code) == ImmersivePalette.productLetters(item.id) &&
                        row.month.count == 4 && row.month.allSatisfy { $0.isASCII && $0.isNumber } &&
                        matchesSearch(item, row, keyword: keyword)
                }
                var seen = Set(searchedRows.map(\.id))
                searchedRows.append(contentsOf: matching.filter { seen.insert($0.code).inserted }.map {
                    SearchRow(instrument: item, contract: $0)
                })
                // The listing endpoint supplies cached quotes and verified metadata.
                // Only a focused product/contract search requests missing exact prices.
                // Broad partial-name searches stay directory-only.
                let prefix = keyword.filter { !$0.isNumber }
                let focused = [item.name.uppercased(), item.id.uppercased(),
                               ImmersivePalette.productLetters(item.id)].contains(prefix)
                    || (item.id == "DCE.v" && prefix == "PVC")
                if focused {
                    let missing = matching.filter { row in
                        row.last == nil && !(quote(for: item.id)?.code == row.code && quote(for: item.id)?.last != nil)
                    }
                    for start in stride(from: 0, to: missing.count, by: 4) {
                        guard !Task.isCancelled, monthSearchKey == key else { return }
                        let codes = missing[start..<min(start + 4, missing.count)].map(\.code)
                        await withTaskGroup(of: MarketDataService.ContractQuote?.self) { group in
                            for code in codes {
                                group.addTask { try? await MarketDataService.contractQuote(symbol: code) }
                            }
                            for await result in group {
                                guard !Task.isCancelled, monthSearchKey == key else { group.cancelAll(); break }
                                guard let result, result.last?.isFinite == true,
                                      let index = searchedRows.firstIndex(where: { $0.id == result.code && $0.contract.month == result.month }) else { continue }
                                searchedRows[index] = SearchRow(instrument: item, contract: result)
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled, monthSearchKey == key else { return }
                searchFailed = true
            }
        }
    }
    private func searchQuote(_ item: FuturesInstrument, _ contract: MarketDataService.ContractQuote) -> MarketDataService.MainContract {
        if let main = quote(for: item.id), main.code == contract.code, main.month == contract.month,
           main.last != nil, contract.last == nil || (main.time ?? "") >= (contract.time ?? "") {
            return main
        }
        return .init(code: contract.code, month: contract.month, last: contract.last, settlement: contract.settlement,
                     bid: contract.bid, ask: contract.ask, volume: contract.volume, interest: contract.interest,
                     previousInterest: contract.previousInterest, bidVolume: contract.bidVolume, askVolume: contract.askVolume,
                     opening: contract.opening, highest: contract.highest, lowest: contract.lowest, time: contract.time)
    }
    @ViewBuilder private var monthSearchStatus: some View {
        if monthSearchRows.isEmpty || searchFailed {
            if searchLoading { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            else { Text(searchFailed ? "部分合约暂不可用，请重新搜索" : "没有找到匹配的合约")
                .font(.subheadline).foregroundStyle(HomeMarketPalette.muted)
                .frame(maxWidth: .infinity).padding(.vertical, 50).listRowBackground(Color.clear) }
        }
    }
    private var mainCodes: [String: String] {
        contracts.mapValues(\.code)
    }

    private var classicList: some View {
        List {
            if !searchKeyword.isEmpty {
                ForEach(monthSearchRows) { row in
                    classicMarketRow(row.instrument, exact: row.contract)
                        .listRowBackground(backgroundStyle.surface)
                        .listRowSeparatorTint(backgroundStyle.divider)
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                }
                monthSearchStatus
            } else {
            ForEach(instruments) { item in
                reorderableRow(item)
                    .onAppear { visibleQuoteIDs.insert(item.id) }
                    .onDisappear { visibleQuoteIDs.remove(item.id) }
                    .listRowBackground(backgroundStyle.surface)
                    .listRowSeparatorTint(backgroundStyle.divider)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))

            }
            .onMove(perform: move)
            if instruments.isEmpty {
                Text(search.isEmpty ? "还没有自选品种，可在全部品种中添加。" : "没有找到匹配的品种")
                    .foregroundStyle(HomeMarketPalette.muted)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 50)
                    .listRowBackground(Color.clear)
            }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(backgroundStyle.surface)
        .environment(\.editMode, .constant(editing ? .active : .inactive))
    }

    // [项目设计·2026-12-21] 用户明确区分普通左滑翻页与长按后双向横滑。
    // 原生 DragGesture 同步接收行触摸，单次横滑只触发一种操作；
    // 普通纵滑仍由 List 滚动；只有长按后的明确纵向位移用于自选排序。
    private func isHorizontal(_ translation: CGSize) -> Bool {
        abs(translation.width) > 70 && abs(translation.width) > abs(translation.height) * 2
    }

    private func swipeHome(_ translation: CGSize) {
        guard homeVisible, !editing, search.isEmpty, !immersiveSearching,
              !homeMorePresented, !homeScopePresented,
              isHorizontal(translation) else { return }
        favoriteReveal = nil
        cyclePeer(translation)
    }

    private func showPeer(_ page: PeerPage) {
        if page == .insight { insightVisited = true }
        peerPage = page
    }

    private func cyclePeer(_ translation: CGSize) {
        guard isHorizontal(translation) else { return }
        let count = PeerPage.allCases.count
        let next = (peerPage.rawValue + (translation.width < 0 ? 1 : count - 1)) % count
        if let page = PeerPage(rawValue: next) { showPeer(page) }
    }

    private var insightSwipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { swipeHome($0.translation) }
    }

    // A single native drag owns the row gesture's timing. The previous
    // LongPress -> Drag exclusive sequence did not reveal the action
    // in the native List regression (50752209452, testHomeEntriesAndImmediateSheet).
    // Keep the existing 0.45s/12pt hold and horizontal 70pt/2:1 criteria.
    private struct HomeRowSwipe: ViewModifier {
        let onSwipe: (CGSize, Bool) -> Void
        @GestureState private var tracking = false
        @State private var beganAt: Date?
        @State private var heldAtFirstMovement: Bool?

        func body(content: Content) -> some View {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($tracking) { _, active, _ in active = true }
                    .onChanged { value in
                        if beganAt == nil { beganAt = value.time }
                        // Classify at the first movement beyond the original
                        // long-press tolerance, not by total drag duration.
                        if heldAtFirstMovement == nil,
                           hypot(value.translation.width, value.translation.height) > 12,
                           let beganAt {
                            heldAtFirstMovement = value.time.timeIntervalSince(beganAt) >= 0.45
                        }
                    }
                    .onEnded { value in
                        let held = heldAtFirstMovement ?? false
                        beganAt = nil
                        heldAtFirstMovement = nil
                        onSwipe(value.translation, held)
                    }
            )
            .onChange(of: tracking) { _, active in
                // Native cancellation (e.g. List scroll/reorder) must not
                // carry a previous touch's hold state into the next touch.
                if !active {
                    beganAt = nil
                    heldAtFirstMovement = nil
                }
            }
        }
    }

    private func favoriteRowActions<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        content()
            .modifier(HomeRowSwipe { translation, held in
                guard homeVisible, !editing, !homeMorePresented, !homeScopePresented else { return }
                if held && immersive && abs(translation.height) > abs(translation.width) * 2 {
                    moveImmersiveFavorite(id, by: translation.height)
                    return
                }
                guard isHorizontal(translation) else { return }
                if held {
                    // Hold + either direction only reveals the existing action.
                    favoriteReveal = FavoriteReveal(id: id, leading: translation.width > 0)
                } else {
                    swipeHome(translation)
                }
            })
            .overlay(alignment: favoriteReveal?.leading == true ? .leading : .trailing) {
                if favoriteReveal?.id == id {
                    let saved = favorites.entries.contains(id)
                    Button(role: saved ? .destructive : nil) {
                        favorites.toggle(id)
                        favoriteReveal = nil
                    } label: {
                        Text(saved ? "移出自选" : "加入自选")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(saved ? MarketPalette.up : HomeMarketPalette.accent)
                    .accessibilityIdentifier("home.favorite.reveal." + id)
                }
            }
            .accessibilityAction(named: Text("自选操作")) {
                favoriteReveal = FavoriteReveal(id: id, leading: false)
            }
            .onDisappear {
                if favoriteReveal?.id == id { favoriteReveal = nil }
            }
    }

    private var marketContent: some View {
        VStack(spacing: 0) {
            if immersive {
                immersiveHeader.simultaneousGesture(insightSwipe)
                if immersiveSearching { immersiveSearchField }
                immersiveList
            } else {
                searchField
                scopeSelector.simultaneousGesture(insightSwipe)
                // Exchange selector owns horizontal scrolling; row/header swipes remain available.
                if scope != .favorites { categorySelector }
                columnHeadings.simultaneousGesture(insightSwipe)
                classicList
            }
        }
        .allowsHitTesting(!homeMorePresented && !homeScopePresented)
        .accessibilityHidden(homeMorePresented || homeScopePresented)
        .background((immersive ? ImmersivePalette.surface : backgroundStyle.raised).ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            if immersive && homeMorePresented {
                // The panel is a sibling of the live list, never a popover
                // attached to a quote-refreshed header or an interactive glass.
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { homeMorePresented = false }
                        .accessibilityHidden(true)
                    ImmersiveHomeMoreMenu(openTrade: {
                        homeMorePresented = false
                        IndicatorKeyboard.dismiss()
                        showPeer(.trade)
                    }, openSettings: {
                        homeMorePresented = false
                        showingSettings = true
                    }, openCalendar: {
                        homeMorePresented = false
                        showingCalendar = true
                    })
                    .padding(.leading, 16)
                    .padding(.top, 52)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(1)
            }
        }
        .overlay(alignment: .top) {
            if immersive && homeScopePresented {
                // Match the existing stable home-menu overlay: keep the
                // selection surface separate from the quote-refreshed list.
                ZStack(alignment: .top) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { homeScopePresented = false }
                        .accessibilityHidden(true)
                    VStack(spacing: 0) {
                        ImmersiveMenuSelectionRow(title: "自选", selected: scope == .favorites && sortBy == "默认", rowHeight: scopeMenuRowHeight) {
                            homeScopePresented = false
                            selectImmersiveScope(.favorites)
                        }
                        ImmersiveMenuSelectionRow(title: "全部商品", selected: scope == .catalog && sortBy == "默认", rowHeight: scopeMenuRowHeight) {
                            homeScopePresented = false
                            selectImmersiveScope(.catalog)
                        }
                        Divider().padding(.horizontal, 16)
                        ImmersiveMenuSelectionRow(title: "行情排行", selected: scope == .rankings && sortBy == "默认", rowHeight: scopeMenuRowHeight) {
                            homeScopePresented = false
                            selectImmersiveScope(.rankings)
                        }
                        ImmersiveMenuSelectionRow(title: "外盘", selected: false, rowHeight: scopeMenuRowHeight) {
                            homeScopePresented = false
                            IndicatorKeyboard.dismiss()
                            showingExternalQuotes = true
                        }
                        ForEach(["涨幅", "成交量", "日增仓"], id: \.self) { option in
                            ImmersiveMenuSelectionRow(title: option, selected: sortBy == option, rowHeight: scopeMenuRowHeight) {
                                sortBy = option
                                editing = false
                                homeScopePresented = false
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(width: 200)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                    .background(ImmersivePalette.surface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(ImmersivePalette.divider, lineWidth: 0.5).allowsHitTesting(false))
                    .contentShape(RoundedRectangle(cornerRadius: 22))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.scope.panel")
                    .padding(.top, 52)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(1)
            }
        }
        .tint(HomeMarketPalette.accent)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: interfaceStyle) { _, _ in
            homeMorePresented = false
            homeScopePresented = false
            selectedCategory = "全部"
            favoriteReveal = nil
            editing = false
            immersiveSearching = immersive && !search.isEmpty
        }
    }

    private var marketDestinations: some View {
        marketContent
            .accessibilityAction(named: Text("市场洞察")) { if homeVisible { showPeer(.insight) } }
            .navigationDestination(item: $detailSelection) { selection in
                InstrumentDetailView(instrument: selection.instrument, selectedContract: selection.contract, sequence: selection.sequence)
                    .id(selection.contract?.code ?? selection.instrument.id)
                    .environment(\.mainContracts, contracts)
            }
            .navigationDestination(isPresented: $showingCalendar) {
                FinancialCalendarView()
            }
            .navigationDestination(isPresented: $showingExternalQuotes) {
                ExternalQuoteView()
            }
            .navigationDestination(isPresented: $showingSettings) {
                QihuiSettingsView(instruments: catalog, favoriteIDs: favorites.ids, mainCodes: mainCodes)
                    .environment(\.qihuiInPageStack, true)
            }
    }

    private var searchTaskID: String { monthSearchKey + "|" + String(describing: marketScenePhase) + "|" + String(homeVisible) }
    private var warmTaskID: String { favoriteWarmKey + "|" + String(describing: marketScenePhase) + "|" + String(homeVisible) }

    @MainActor private func runSearchTask() async {
        guard homeVisible, marketScenePhase == .active else { return }
        await loadMonthSearch()
    }

    @MainActor private func runWarmTask() async {
        guard homeVisible, marketScenePhase == .active, !favoriteWarmKey.isEmpty else { return }
        // The gateway owns persistent SDK subscriptions and deduplication.
        // [用户取消·2026-12-13] 900秒冷却和15分钟定时预热已删除。
        // 现有生命周期/合约身份触发；服务端去重，不恢复16合约分批或新定时限制。
        // 依据 docs/DEVELOPMENT_LOG.md §90。
        try? await MarketDataService.warmFavoriteHistory(favorites.ids.compactMap { quote(for: $0)?.code })
    }

    var body: some View {
        ZStack {
            // Keep the original market stack and scroll state mounted.
            // No parent pan recognizer: row hold+swipe and exchange scrolling
            // remain owned by the original list.
            NavigationStack {
                marketDestinations
                    .task(id: searchTaskID) { await runSearchTask() }
                    .task(id: warmTaskID) { await runWarmTask() }
            }
            .opacity(peerPage == .market ? 1 : 0)
            .allowsHitTesting(peerPage == .market)
            .accessibilityHidden(peerPage != .market)
            if insightVisited {
                NavigationStack {
                    MarketInsightView(peerActive: peerPage == .insight,
                                      onPeerSwipe: cyclePeer, onHome: { showPeer(.market) })
                }
                .opacity(peerPage == .insight ? 1 : 0)
                .allowsHitTesting(peerPage == .insight)
                .accessibilityHidden(peerPage != .insight)
            }
            // Trade is mounted only while selected, exactly like its original
            // navigation entry. Shared session still owns login/SDK state.
            // Do not keep a second hidden ticket/snapshot subscriber alive.
            if peerPage == .trade {
                NavigationStack {
                    TradingCenterView(favoriteIDs: favorites.ids, mainCodes: mainCodes,
                                      onPeerSwipe: cyclePeer, onPeerHome: { showPeer(.market) })
                        .environment(\.qihuiInPageStack, true)
                }
            }
        }
        .tint(MarketPalette.accent)
        .onChange(of: requestedQuoteProducts, initial: true) { _, products in
            quoteProducts = products
        }
    }

    private var scopeMenuRowHeight: CGFloat { layout == .phoneLandscape ? 36 : 48 }

    private func selectImmersiveScope(_ option: Scope) {
        scope = option
        favoriteReveal = nil
        selectedCategory = "全部"
        editing = false
        sortBy = "默认"
    }

    private var immersiveHeader: some View {
        HStack {
            Button { homeMorePresented = true } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .medium))
                    .frame(width: 42, height: 42)
                    .immersiveGlass()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
            Spacer()
            Button { homeScopePresented = true } label: {
                HStack(spacing: 6) {
                    Text(scope == .catalog ? "全部商品" : scope.rawValue)
                        .font(.system(size: 18, weight: .regular))
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .regular))
                }.frame(minWidth: 100, minHeight: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("切换行情列表")
                .accessibilityValue(scope == .catalog ? "全部商品" : scope.rawValue)
            Spacer()
            Button {
                immersiveSearching.toggle()
                if immersiveSearching { immersiveSearchFocused = true }
                else { search = ""; immersiveSearchFocused = false; IndicatorKeyboard.dismiss() }
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 21, weight: .regular))
                    .frame(width: 42, height: 42)
                    .immersiveGlass()
            }.accessibilityLabel("搜索")
        }
        .buttonStyle(.plain)
        .foregroundStyle(ImmersivePalette.ink)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    private var immersiveSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(ImmersivePalette.muted)
            TextField("搜索品种、代码", text: $search)
                .font(.system(size: 15))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($immersiveSearchFocused)
                .accessibilityLabel("搜索期货品种")
            Button { search = ""; immersiveSearching = false; immersiveSearchFocused = false } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(ImmersivePalette.muted)
            }.accessibilityLabel("关闭搜索")
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(backgroundStyle.control, in: Capsule())
        .padding(.horizontal, 17).padding(.bottom, 6)
        .onAppear { immersiveSearchFocused = true }
    }

    private var immersiveGroups: [String] {
        let present = Set(instruments.map(\.exchange))
        return ImmersivePalette.exchangeOrder.filter { present.contains($0) }
            + present.subtracting(ImmersivePalette.exchangeOrder).sorted()
    }

    private var immersiveSequence: [FuturesInstrument] {
        let rows = instruments
        guard scope == .catalog else { return rows }
        return immersiveGroups.flatMap { exchange in rows.filter { $0.exchange == exchange } }
    }

    private var immersiveList: some View {
        List {
            if !searchKeyword.isEmpty {
                ForEach(monthSearchRows) { row in
                    HStack(spacing: 5) {
                        immersiveMarketRow(row.instrument, exact: row.contract)
                        watchlistStar(deliveryID(row.instrument, row.contract), width: 44)
                    }
                        .listRowBackground(ImmersivePalette.surface)
                        .listRowSeparatorTint(ImmersivePalette.divider)
                        .listRowSeparator(appearanceMode == "navy" ? .hidden : .automatic)
                        .listRowInsets(EdgeInsets(top: 0, leading: 17, bottom: 0, trailing: 17))
                }
                monthSearchStatus
            } else if scope == .catalog {
                ForEach(immersiveGroups, id: \.self) { exchange in
                    Section {
                        ForEach(instruments.filter { $0.exchange == exchange }) { item in
                            immersiveListRow(item)
                        }
                    } header: {
                        Text(ImmersivePalette.exchangeName(exchange))
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(ImmersivePalette.muted)
                            .textCase(nil)
                            .padding(.vertical, 5)
                    }
                }
            } else {
                ForEach(instruments) { item in immersiveListRow(item) }
            }
            if searchKeyword.isEmpty && instruments.isEmpty {
                Text(search.isEmpty ? "还没有自选品种，可在全部商品中添加。" : "没有找到匹配的品种")
                    .font(.subheadline).foregroundStyle(ImmersivePalette.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 50)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(0)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(ImmersivePalette.surface)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("immersive.home.list")
    }

    private func moveImmersiveFavorites(from source: IndexSet, to destination: Int) {
        guard scope == .favorites, search.isEmpty, sortBy == "默认",
              let from = source.first, source.count == 1 else { return }
        let visible = instruments.map(\.id)
        guard visible.indices.contains(from), (0...visible.count).contains(destination) else { return }
        let target = destination > from ? destination - 1 : destination
        guard visible.indices.contains(target), target != from,
              let savedTarget = favorites.entries.firstIndex(of: visible[target]) else { return }
        favorites.move(visible[from], to: savedTarget)
    }

    private var immersiveRowHeight: CGFloat { 62 * layout.scale }

    // The held row drag already samples the first movement. Route its
    // vertical branch to the persisted favorite order instead of installing
    // a second long-press recognizer on the same List cell.
    private func moveImmersiveFavorite(_ id: String, by distance: CGFloat) {
        guard scope == .favorites, searchKeyword.isEmpty, sortBy == "默认",
              distance.isFinite, abs(distance) >= immersiveRowHeight / 2 else { return }
        let visible = instruments.map(\.id)
        guard let from = visible.firstIndex(of: id) else { return }
        let offset = (distance / immersiveRowHeight).rounded()
        let target = Int(min(max(CGFloat(from) + offset, 0), CGFloat(visible.count - 1)))
        guard target != from, let savedTarget = favorites.entries.firstIndex(of: visible[target]) else { return }
        favoriteReveal = nil
        favorites.move(id, to: savedTarget)
    }

    private func immersiveListRow(_ item: FuturesInstrument) -> some View {
        marketRow(item)
            .onAppear { visibleQuoteIDs.insert(item.id) }
            .onDisappear { visibleQuoteIDs.remove(item.id) }
            .listRowBackground(ImmersivePalette.surface)
            .listRowSeparatorTint(ImmersivePalette.divider)
            .listRowSeparator(appearanceMode == "navy" ? .hidden : .automatic)
            .listRowInsets(EdgeInsets(top: 0, leading: 17, bottom: 0, trailing: 17))
    }

    private func watchlistStar(_ id: String, width: CGFloat = 23) -> some View {
        let saved = favorites.entries.contains(id)
        return Button { favorites.toggle(id) } label: {
            Image(systemName: saved ? "star.fill" : "star").font(.system(size: 12))
                .foregroundStyle(saved ? HomeMarketPalette.accent : HomeMarketPalette.muted)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(saved ? "移出自选" : "加入自选")
        .accessibilityIdentifier("home.favorite." + id)
    }

    private func deliveryPage(_ item: FuturesInstrument, _ contract: MarketDataService.ContractQuote) -> FuturesInstrument {
        FuturesInstrument(id: deliveryID(item, contract), name: item.name, exchange: item.exchange)
    }

    private func openDetail(_ item: FuturesInstrument, exact: MarketDataService.ContractQuote?) {
        // Keep the visible order, including fixed months alongside their main product.
        // A delivery page uses the existing favorite identity, not the shared product ID.
        let initial = exact.map { deliveryPage(item, $0) } ?? item
        let sequence = searchKeyword.isEmpty
            ? (immersive ? immersiveSequence : instruments)
            : monthSearchRows.map { deliveryPage($0.instrument, $0.contract) }
        favoriteReveal = nil
        detailSelection = DetailSelection(instrument: initial, sequence: sequence, contract: exact)
    }

    private func immersiveMarketRow(_ item: FuturesInstrument, exact: MarketDataService.ContractQuote? = nil,
                                    savedDelivery: Bool = false) -> some View {
        let q = exact.map { searchQuote(item, $0) } ?? quote(for: item.id)
        let isMain = exact != nil && exact?.code == quote(for: item.id)?.code
        let change = q?.change(basis: changeBasis)
        let movement = quoteAppearance.movement(change, neutral: ImmersivePalette.ink)
        let label = ImmersivePalette.contractLabel(symbol: q?.code ?? item.id, month: q?.month)
        let changeLabel = change.map { ($0 > 0 ? "+" : "") + $0.formatted() } ?? "--"
        let favoriteID = exact.map { deliveryID(item, $0) } ?? item.id
        return favoriteRowActions(favoriteID) {
        Button {
            openDetail(item, exact: exact)
        } label: {
            HStack(spacing: 14) {
            ExchangeLetterBadge(instrument: item)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(item.name + (q.map { " " + $0.month } ?? ""))
                        .font(.system(size: 16 * layout.scale, weight: .regular)).foregroundStyle(ImmersivePalette.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if !savedDelivery && isMain {
                        Text("主力").font(.system(size: 11)).foregroundStyle(MarketPalette.countdown)
                    }
                }
                HStack(spacing: 3) {
                    if scope == .favorites && searchKeyword.isEmpty && exact == nil && !savedDelivery {
                        Circle().strokeBorder(ImmersivePalette.muted, lineWidth: 1)
                            .frame(width: 6, height: 6).accessibilityHidden(true)
                    }
                    Text(label + " · " + ImmersivePalette.exchangeName(item.exchange))
                        .font(.system(size: 13 * layout.scale, weight: .regular)).foregroundStyle(ImmersivePalette.muted)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(dataValue(0, q))
                    .font(.system(size: 17 * layout.scale, weight: .regular)).foregroundStyle(movement)
                HStack(spacing: 7) {
                    Text(changeLabel)
                    Text(q?.changePercent(basis: changeBasis) ?? "--")
                }.font(.system(size: 13 * layout.scale, weight: .regular)).foregroundStyle(movement)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
            .frame(height: immersiveRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // UIKit's native separator tint can be flattened to system gray.
        // Navy draws the same one-point, text-aligned line without affecting row layout or hit testing.
        .overlay(alignment: .bottom) {
            if appearanceMode == "navy" {
                Rectangle().fill(backgroundStyle.divider).frame(height: 1)
                    .padding(.leading, 50).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier("immersive.home." + (exact?.code ?? item.id))
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(HomeMarketPalette.muted)
                TextField("搜索品种、代码", text: $search)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeMarketPalette.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("搜索期货品种")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(HomeMarketPalette.muted)
                    }
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(backgroundStyle.control, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(backgroundStyle.divider.opacity(0.7), lineWidth: 0.6))
            Button {
                showingSettings = true
            } label: {
                HStack(spacing:3) {
                    Image(systemName:"gearshape")
                        .font(.system(size:15,weight:.medium))
                    Text("设置").font(.system(size:13,weight:.medium))
                }
                .foregroundStyle(HomeMarketPalette.accent)
                .frame(height:36)
                .padding(.horizontal,3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            Button {
                IndicatorKeyboard.dismiss()
                showPeer(.trade)
            } label: {
                Text("交易").font(.system(size:13,weight:.medium))
                    .foregroundStyle(HomeMarketPalette.accent)
                    .frame(height:36).padding(.horizontal,3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("交易中心")

        }
        .padding(.horizontal, 12)
        .padding(.top, 3)
        .padding(.bottom, 3)
    }

    private var scopeSelector: some View {
        HStack(spacing: 10) {
            ForEach(Scope.allCases, id: \.self) { option in
                Button {
                    scope = option
                    favoriteReveal = nil
                    selectedCategory = "全部"
                    editing = false
                } label: {
                    VStack(spacing: 9) {
                        Text(option.rawValue)
                            .font(.system(size: 15, weight: scope == option ? .semibold : .regular))
                            .foregroundStyle(scope == option ? HomeMarketPalette.ink : HomeMarketPalette.muted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Rectangle()
                            .fill(scope == option ? HomeMarketPalette.accent : .clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }
            Button {
                IndicatorKeyboard.dismiss()
                showingExternalQuotes = true
            } label: {
                VStack(spacing:9) {
                    Text("外盘").font(.system(size:15)).foregroundStyle(HomeMarketPalette.muted)
                        .fixedSize(horizontal:true,vertical:false)
                    Color.clear.frame(height:2)
                }
            }.buttonStyle(.plain)
            Spacer(minLength: 4)

            Menu {
                Picker("排序", selection: $sortBy) {
                    Text("默认").tag("默认")
                    Text("涨幅").tag("涨幅")
                    Text("成交量").tag("成交量")
                    Text("日增仓").tag("日增仓")
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeMarketPalette.muted)
                    .frame(width: 25, height: 30)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private var categorySelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(categories, id: \.self) { group in
                    Button {
                        selectedCategory = group
                        editing = false
                    } label: {
                        Text(group)
                            .font(.system(size: 12, weight: selectedCategory == group ? .semibold : .regular))
                            .foregroundStyle(selectedCategory == group ? HomeMarketPalette.accent : HomeMarketPalette.muted)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(selectedCategory == group ? HomeMarketPalette.accent.opacity(0.08) : backgroundStyle.surface,
                                        in: Capsule())
                            .overlay(Capsule().stroke(backgroundStyle.divider, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.top, 8)
        .padding(.bottom, 7)
    }

    private var showsFavoriteControl: Bool { scope != .favorites || !search.isEmpty }

    private let nameWidth: CGFloat = 115
    private let columns = ["最新价", "涨跌幅", "日增仓"]
    private var columnHeadings: some View {
        HStack(spacing: 5) {
            Text("品种").frame(width: nameWidth, alignment: .leading)
            ForEach(columns, id: \.self) { column in
                Text(column).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if showsFavoriteControl || editing { Color.clear.frame(width: 23) }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(HomeMarketPalette.muted)
        .padding(.horizontal, 12).frame(height: 33)
        .background(appearanceMode == "light" ? backgroundStyle.control : backgroundStyle.raised)
        .overlay(alignment: .bottom) { Rectangle().fill(backgroundStyle.divider).frame(height: 1) }
    }
    @ViewBuilder private func reorderableRow(_ item: FuturesInstrument) -> some View {
        if scope == .favorites && search.isEmpty && sortBy == "默认" {
            marketRow(item)
                            .onDrag { NSItemProvider(object: item.id as NSString) }
                            .onDrop(of: [.text], isTargeted: nil) { providers in
                                guard scope == .favorites, search.isEmpty, sortBy == "默认", let provider = providers.first, favorites.entries.contains(item.id) else { return false }
                                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                                    guard let id = object as? String else { return }
                                    DispatchQueue.main.async {
                                        guard scope == .favorites, search.isEmpty, sortBy == "默认", favorites.entries.contains(id), let currentTarget = favorites.entries.firstIndex(of: item.id) else { return }
                                        favorites.move(id, to: currentTarget)
                                    }
                                }
                                return true
                            }
        } else {
            marketRow(item)
        }
    }
    @ViewBuilder private func marketRow(_ item: FuturesInstrument) -> some View {
        if let delivery = Favorites.Delivery(id: item.id),
           let product = catalog.first(where: { $0.id == delivery.product }) {
            let quote = deliveryQuotes[item.id] ?? delivery.identity
            Group {
                if immersive { immersiveMarketRow(product, exact: quote, savedDelivery: true) }
                else { classicMarketRow(product, exact: quote, savedDelivery: true) }
            }
            .task(id: "\(delivery.id)/\(homeVisible)/\(marketScenePhase)") {
                await followFavoriteDelivery(delivery)
            }
        } else if immersive { immersiveMarketRow(item) }
        else { classicMarketRow(item) }
    }

    private func classicMarketRow(_ item: FuturesInstrument, exact: MarketDataService.ContractQuote? = nil,
                                  savedDelivery: Bool = false) -> some View {
        let q = exact.map { searchQuote(item, $0) } ?? quote(for: item.id)
        let isMain = exact != nil && exact?.code == quote(for: item.id)?.code
        let favoriteID = exact.map { deliveryID(item, $0) } ?? item.id
        return favoriteRowActions(favoriteID) {
        HStack(spacing: 5) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        Text(item.name + (q.map { " " + $0.month } ?? ""))
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(MarketPalette.contractName)
                            .lineLimit(1).minimumScaleFactor(0.68)
                        if !savedDelivery && isMain {
                            Text("主力").font(.system(size: 10)).foregroundStyle(MarketPalette.countdown)
                        }
                    }
                    HStack(spacing: 3) {
                        if scope == .favorites && searchKeyword.isEmpty && exact == nil && !savedDelivery {
                            Circle().strokeBorder(HomeMarketPalette.muted, lineWidth: 1)
                                .frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                        Text(q?.code ?? item.id)
                            .font(.system(size: 9, design: .monospaced)).foregroundStyle(HomeMarketPalette.muted)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }.frame(width: nameWidth, alignment: .leading)
                ForEach(0..<3) { index in
                    Text(dataValue(index, q))
                        .font(.system(size: index == 0 ? 14 : 12, weight: .medium, design: .rounded))
                        .foregroundStyle(index == 2 ? (ThemePalette.storedMode == "wenhua" ? HomeMarketPalette.muted : HomeMarketPalette.ink) : quoteAppearance.movement(q?.change(basis: changeBasis), neutral: HomeMarketPalette.muted))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(height: 57)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !editing else { return }
                openDetail(item, exact: exact)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard !editing else { return }
                openDetail(item, exact: exact)
            }
            if showsFavoriteControl {
                watchlistStar(favoriteID)
            }
        }.frame(height: 57)
        }
    }
    private func dataValue(_ index: Int, _ q: MarketDataService.MainContract?) -> String {
        func number(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "--" }
            return value.formatted()
        }
        guard let q else { return "--" }
        switch index {
        case 0: return number(q.last)
        case 1: return q.changePercent(basis: changeBasis)
        case 2:
            guard let change = q.interestChange, change.isFinite else { return "--" }
            return (change > 0 ? "+" : "") + number(change)
        default: return "--"
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        moveImmersiveFavorites(from: source, to: destination)
    }
}
