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
            if mode == .light || mode == .wenhua {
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
    @State private var showingStrategyCenter = false
    @State private var showingTradingCenter = false
    @State private var selectedCategory = "全部"
    @State private var sortBy = "默认"
    @State private var homeMorePresented = false
    @State private var homeScopePresented = false
    @State private var onDemandQuotes: [String: MarketDataService.MainContract] = [:]
    @State private var lastWarmedCodes = ""
    @State private var lastWarmRequest = Date.distantPast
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
        guard let live = contracts[id] else { return onDemandQuotes[id] }
        guard live.last == nil, let extra = onDemandQuotes[id], extra.code == live.code else { return live }
        return extra
    }

    private var quoteRequestKey: String {
        [scope.rawValue, selectedCategory, search,
         favorites.ids.joined(separator: ","), catalog.map(\.id).joined(separator: ",")].joined(separator: "|")
    }

    private var favoriteWarmKey: String {
        favorites.ids.compactMap { id in
            contracts[id]?.code ?? onDemandQuotes[id]?.code
        }.joined(separator: "|")
    }

    private var quoteRequestIDs: [String] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var options = keyword.isEmpty && scope == .favorites
            ? favorites.ids
            : catalog.map(\.id)
        let available = Set(catalog.map(\.id))
        options = options.filter { available.contains($0) }
        if scope != .favorites, let exchange = exchangeCode(for: selectedCategory) {
            let supported = Set(catalog.filter { $0.exchange == exchange }.map(\.id))
            options = options.filter { supported.contains($0) }
        }
        if !keyword.isEmpty {
            let matching = Set(catalog.filter { item in
                item.name.localizedCaseInsensitiveContains(keyword) ||
                    item.id.localizedCaseInsensitiveContains(keyword)
            }.map(\.id))
            options = options.filter { matching.contains($0) }
        }
        return options
    }

    @MainActor
    private func refreshVisibleQuotes() async {
        // Keep the last valid quote across failed or partial responses.
        // Missing quotes go first, then refresh already populated rows.
        let ids = quoteRequestIDs.filter { contracts[$0]?.last == nil }
        let ordered = ids.filter { onDemandQuotes[$0]?.last == nil }
                    + ids.filter { onDemandQuotes[$0]?.last != nil }
        var missing: [String] = []
        for start in stride(from: 0, to: ordered.count, by: 12) {
            if Task.isCancelled { return }
            let chunk = Array(ordered[start..<min(start + 12, ordered.count)])
            let received = (try? await MarketDataService.selectedProductQuotes(chunk)) ?? [:]
            if Task.isCancelled { return }
            let valid = received.filter { chunk.contains($0.key) && $0.value.last?.isFinite == true }
            onDemandQuotes.merge(valid) { old, new in
                if let oldTime = old.time, let newTime = new.time, newTime < oldTime { return old }
                return new
            }
            missing.append(contentsOf: chunk.filter { valid[$0] == nil })
            if start + 12 < ordered.count {
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            }
        }
        // Retry a bounded subset using smaller requests; leave other missing
        // rows at the front of the next ordinary refresh cycle.
        let retry = Array(missing.prefix(12))
        for start in stride(from: 0, to: retry.count, by: 4) {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let chunk = Array(retry[start..<min(start + 4, retry.count)])
            guard let received = try? await MarketDataService.selectedProductQuotes(chunk),
                  !Task.isCancelled else { continue }
            onDemandQuotes.merge(received.filter { chunk.contains($0.key) && $0.value.last?.isFinite == true }) { old, new in
                if let oldTime = old.time, let newTime = new.time, newTime < oldTime { return old }
                return new
            }
        }
    }

    @MainActor
    private func warmFavoritesIfNeeded() async {
        let codes = favorites.ids.compactMap { quote(for: $0)?.code }
        guard !codes.isEmpty else { return }
        let signature = Array(Set(codes)).sorted().joined(separator: "|")
        let now = Date()
        guard signature != lastWarmedCodes ||
              now.timeIntervalSince(lastWarmRequest) >= 900 else { return }
        // Best effort; retry failed requests without marking them successful.
        do {
            try await MarketDataService.warmFavoriteHistory(codes)
            lastWarmedCodes = signature
            lastWarmRequest = now
        } catch { }
    }

    private func changePercentage(_ item: FuturesInstrument) -> Double? {
        quote(for: item.id)?.ratio(basis: changeBasis)
    }

    private var instruments: [FuturesInstrument] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = scope == .favorites && keyword.isEmpty
            ? favorites.ids.compactMap { id in catalog.first(where: { $0.id == id }) }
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
        let order = scope == .rankings ? "涨幅" : sortBy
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
        return [item.name, item.id, item.name + contract.month, contract.code, alias,
                item.exchange + "." + alias].contains { $0.localizedCaseInsensitiveContains(keyword) }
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
        if let main = quote(for: item.id), main.code == contract.code,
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
    private var mergedQuotes: [String: MarketDataService.MainContract] {
        contracts.merging(onDemandQuotes) { live, extra in
            live.last == nil && live.code == extra.code ? extra : live
        }
    }

    private var mergedMainCodes: [String: String] {
        mergedQuotes.mapValues(\.code)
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
                    .listRowBackground(backgroundStyle.surface)
                    .listRowSeparatorTint(backgroundStyle.divider)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if favorites.ids.contains(item.id) {
                            Button("移出自选", role: .destructive) {
                                favorites.toggle(item.id)
                            }
                        } else {
                            Button("加入自选") { favorites.toggle(item.id) }.tint(HomeMarketPalette.accent)
                        }
                    }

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

    private var marketContent: some View {
        VStack(spacing: 0) {
            if immersive {
                immersiveHeader
                if immersiveSearching { immersiveSearchField }
                immersiveList
            } else {
                searchField
                scopeSelector
                if scope != .favorites { categorySelector }
                columnHeadings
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
                    ImmersiveHomeMoreMenu(sortBy: sortBy, chooseSort: { option in
                        sortBy = option
                        homeMorePresented = false
                    }, openTrade: {
                        homeMorePresented = false
                        IndicatorKeyboard.dismiss()
                        showingTradingCenter = true
                    }, openSettings: {
                        homeMorePresented = false
                        showingStrategyCenter = true
                    }, openRanking: {
                        homeMorePresented = false
                        selectImmersiveScope(.rankings)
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
                        ImmersiveMenuSelectionRow(title: "自选", selected: scope == .favorites) {
                            homeScopePresented = false
                            selectImmersiveScope(.favorites)
                        }
                        ImmersiveMenuSelectionRow(title: "全部商品", selected: scope == .catalog) {
                            homeScopePresented = false
                            selectImmersiveScope(.catalog)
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
            editing = false
            immersiveSearching = immersive && !search.isEmpty
        }
    }

    private var marketDestinations: some View {
        marketContent
            .navigationDestination(item: $detailSelection) { selection in
                InstrumentDetailView(instrument: selection.instrument, selectedContract: selection.contract, sequence: selection.sequence)
                    .id(selection.contract?.code ?? selection.instrument.id)
                    .environment(\.mainContracts, mergedQuotes)
            }
            .navigationDestination(isPresented: $showingTradingCenter) {
                TradingCenterView(favoriteIDs: favorites.ids, mainCodes: mergedMainCodes)
                    .environment(\.qihuiInPageStack, true)
            }
            .navigationDestination(isPresented: $showingStrategyCenter) {
                QihuiSettingsView(instruments: catalog, favoriteIDs: favorites.ids, mainCodes: mergedMainCodes)
                    .environment(\.qihuiInPageStack, true)
            }
    }

    private var searchTaskID: String { monthSearchKey + "|" + String(describing: marketScenePhase) }
    private var quoteTaskID: String { quoteRequestKey + "|" + String(describing: marketScenePhase) }
    private var warmTaskID: String { favoriteWarmKey + "|" + String(describing: marketScenePhase) }

    @MainActor private func runSearchTask() async {
        guard marketScenePhase == .active else { return }
        await loadMonthSearch()
    }

    @MainActor private func runQuoteTask() async {
        guard marketScenePhase == .active else { return }
        while !Task.isCancelled {
            await refreshVisibleQuotes()
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    @MainActor private func runWarmTask() async {
        guard marketScenePhase == .active, !favoriteWarmKey.isEmpty else { return }
        while !Task.isCancelled {
            await warmFavoritesIfNeeded()
            do { try await Task.sleep(for: .seconds(900)) } catch { return }
        }
    }

    var body: some View {
        NavigationStack {
            marketDestinations
                .task(id: searchTaskID) { await runSearchTask() }
                .task(id: quoteTaskID) { await runQuoteTask() }
                .task(id: warmTaskID) { await runWarmTask() }
        }
        .tint(MarketPalette.accent)
    }

    private func selectImmersiveScope(_ option: Scope) {
        scope = option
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
                    immersiveMarketRow(row.instrument, exact: row.contract)
                        .listRowBackground(ImmersivePalette.surface)
                        .listRowSeparatorTint(ImmersivePalette.divider)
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
                    .onMove(perform: scope == .favorites && search.isEmpty && sortBy == "默认" ? moveImmersiveFavorites : nil)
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
              let savedTarget = favorites.ids.firstIndex(of: visible[target]) else { return }
        favorites.move(visible[from], to: savedTarget)
    }

    private func immersiveListRow(_ item: FuturesInstrument) -> some View {
        // Native List reorder owns the entire drag. Do not nest a competing
        // NSItemProvider drop target inside a swipe-enabled List row.
        immersiveMarketRow(item)
            .listRowBackground(ImmersivePalette.surface)
            .listRowSeparatorTint(ImmersivePalette.divider)
            .listRowInsets(EdgeInsets(top: 0, leading: 17, bottom: 0, trailing: 17))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if favorites.ids.contains(item.id) {
                    Button("移出自选", role: .destructive) { favorites.toggle(item.id) }
                } else {
                    Button("加入自选") { favorites.toggle(item.id) }.tint(HomeMarketPalette.accent)
                }
            }
    }

    private func immersiveMarketRow(_ item: FuturesInstrument, exact: MarketDataService.ContractQuote? = nil) -> some View {
        let q = exact.map { searchQuote(item, $0) } ?? quote(for: item.id)
        let isMain = exact != nil && exact?.code == quote(for: item.id)?.code
        let change = q?.change(basis: changeBasis)
        let movement = quoteAppearance.movement(change, neutral: ImmersivePalette.ink)
        let label = ImmersivePalette.contractLabel(symbol: q?.code ?? item.id, month: q?.month)
        let changeLabel = change.map { ($0 > 0 ? "+" : "") + $0.formatted() } ?? "--"
        return Button {
            detailSelection = DetailSelection(instrument: item, sequence: exact == nil ? immersiveSequence : [item], contract: exact)
        } label: {
            HStack(spacing: 14) {
            ExchangeLetterBadge(instrument: item)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(item.name + (q.map { " " + $0.month } ?? ""))
                        .font(.system(size: 16, weight: .regular)).foregroundStyle(ImmersivePalette.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if isMain { Text("主力").font(.system(size: 11)).foregroundStyle(MarketPalette.countdown) }
                }
                Text(label + " · " + ImmersivePalette.exchangeName(item.exchange))
                    .font(.system(size: 13, weight: .regular)).foregroundStyle(ImmersivePalette.muted)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(dataValue(0, q))
                    .font(.system(size: 17, weight: .regular)).foregroundStyle(movement)
                HStack(spacing: 7) {
                    Text(changeLabel)
                    Text(q?.changePercent(basis: changeBasis) ?? "--")
                }.font(.system(size: 13, weight: .regular)).foregroundStyle(movement)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
            .frame(height: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("immersive.home." + (exact?.code ?? item.id))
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
                showingStrategyCenter = true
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
                showingTradingCenter = true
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
                                guard scope == .favorites, search.isEmpty, sortBy == "默认", let provider = providers.first, favorites.ids.contains(item.id) else { return false }
                                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                                    guard let id = object as? String else { return }
                                    DispatchQueue.main.async {
                                        guard scope == .favorites, search.isEmpty, sortBy == "默认", favorites.ids.contains(id), let currentTarget = favorites.ids.firstIndex(of: item.id) else { return }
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
        if immersive { immersiveMarketRow(item) }
        else { classicMarketRow(item) }
    }

    private func classicMarketRow(_ item: FuturesInstrument, exact: MarketDataService.ContractQuote? = nil) -> some View {
        let q = exact.map { searchQuote(item, $0) } ?? quote(for: item.id)
        let isMain = exact != nil && exact?.code == quote(for: item.id)?.code
        let isFavorite = favorites.ids.contains(item.id)
        return HStack(spacing: 5) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        Text(item.name + (q.map { " " + $0.month } ?? ""))
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(MarketPalette.contractName)
                            .lineLimit(1).minimumScaleFactor(0.68)
                        if isMain { Text("主力").font(.system(size: 10)).foregroundStyle(MarketPalette.countdown) }
                    }
                    Text(q?.code ?? item.id)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(HomeMarketPalette.muted)
                        .lineLimit(1).minimumScaleFactor(0.7)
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
                detailSelection = DetailSelection(instrument: item, sequence: exact == nil ? instruments : [item], contract: exact)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard !editing else { return }
                detailSelection = DetailSelection(instrument: item, sequence: exact == nil ? instruments : [item], contract: exact)
            }
            if showsFavoriteControl {
                Button { favorites.toggle(item.id) } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star").font(.system(size: 12))
                        .foregroundStyle(isFavorite ? HomeMarketPalette.accent : HomeMarketPalette.muted)
                        .frame(width: 23, height: 40)
                }.buttonStyle(.borderless)
            }
        }.frame(height: 57)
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
        guard scope == .favorites, search.isEmpty,
              let from = source.first, instruments.indices.contains(from) else { return }
        let id = instruments[from].id
        let target = destination > from ? destination - 1 : destination
        favorites.move(id, to: min(max(0, target), favorites.ids.count - 1))
    }
}
