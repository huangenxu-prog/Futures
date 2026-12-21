import SwiftUI

/// Independent read-only, on-demand watchlist analysis. Home/chart/trading
/// continue using their existing data subscriptions and navigation.
struct MarketInsightView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.futuresCatalog) private var catalog
    @Environment(\.mainContracts) private var homeQuotes
    @EnvironmentObject private var favorites: Favorites
    @State private var period: MarketInsightPeriod = .fifteen
    @State private var main: [String: MarketDataService.MainContract] = [:]
    @State private var fixed: [String: MarketDataService.ContractQuote] = [:]
    @State private var results: [String: ScanRow] = [:]
    @State private var selected: FuturesInstrument?
    @State private var filter = "全部"
    @State private var revision = 0
    @State private var scanning = false
    @State private var completed = 0

    private struct Identity: Equatable {
        let code, month: String
    }
    private struct ScanRow {
        let identity: Identity
        let period: MarketInsightPeriod
        let signal: MarketInsightSignal
    }
    private var active: Bool { scene == .active && selected == nil }
    private var items: [FuturesInstrument] {
        favorites.entries.map { id in
            let product = Favorites.Delivery(id: id)?.product ?? id
            let found = catalog.first { $0.id == product }
            return FuturesInstrument(id: id, name: found?.name ?? product,
                                     exchange: found?.exchange ?? String(product.split(separator: ".").first ?? ""))
        }
    }
    private var quoteKey: String { "\(active)/\(revision)/" + items.map(\.id).joined(separator: ";") }
    private var scanKey: String {
        let identities = items.map { item in
            let id = identity(item)
            return item.id + ":" + (id?.code ?? "") + "/" + (id?.month ?? "")
        }.joined(separator: ";")
        return "\(active)/\(period.rawValue)/\(revision)/" + identities
    }
    private func identity(_ item: FuturesInstrument) -> Identity? {
        if let delivery = Favorites.Delivery(id: item.id) { return .init(code: delivery.code, month: delivery.month) }
        guard let quote = main[item.id], !quote.code.isEmpty, !quote.month.isEmpty else { return nil }
        return .init(code: quote.code, month: quote.month)
    }
    private func ratio(_ item: FuturesInstrument) -> Double? {
        if Favorites.Delivery(id: item.id) != nil { return fixed[item.id]?.ratio(basis: "settlement") }
        return main[item.id]?.ratio(basis: "settlement")
    }
    private func interest(_ item: FuturesInstrument) -> Double? {
        if Favorites.Delivery(id: item.id) != nil { return fixed[item.id]?.interestChange }
        return main[item.id]?.interestChange
    }
    private func sector(_ item: FuturesInstrument) -> MarketInsightSector {
        .classify(.init(id: Favorites.Delivery(id: item.id)?.product ?? item.id, name: item.name, exchange: item.exchange))
    }
    private func signal(_ item: FuturesInstrument) -> MarketInsightSignal? {
        guard let row = results[item.id], row.period == period, row.identity == identity(item) else { return nil }
        return row.signal
    }
    private func color(_ direction: Double) -> Color {
        direction > 0 ? MarketPalette.up : direction < 0 ? MarketPalette.down : MarketPalette.muted
    }
    private func percent(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        return String(format: "%+.2f%%", ratio * 100)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                overview
                sectors
                trendPanel
            }
            .padding(12)
        }
        // [项目设计] 普通右滑回首页；系统返回手势、导航栏仍保留。
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard selected == nil, drag.translation.width > 70,
                  abs(drag.translation.width) > abs(drag.translation.height) * 2 else { return }
            dismiss()
        })
        .foregroundStyle(MarketPalette.ink)
        .background(MarketPalette.background.ignoresSafeArea())
        .tint(MarketPalette.accent)
        .navigationTitle("市场洞察")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("刷新趋势扫描")
            }
        }
        .navigationDestination(item: $selected) { item in
            InstrumentDetailView(instrument: item,
                selectedContract: Favorites.Delivery(id: item.id).map { fixed[item.id] ?? $0.identity },
                sequence: items)
                .environment(\.mainContracts, main)
        }
        .task(id: quoteKey) { await followQuotes() }
        .task(id: scanKey) { await scan() }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 12))
    }
    private var overview: some View {
        let breadth = MarketInsightBreadth(items.compactMap(ratio))
        let trends = items.compactMap(signal)
        return panel {
            HStack {
                Text("自选概览").font(.headline)
                Spacer()
                Text("报价 \(breadth.coverage)/\(items.count)").font(.caption).foregroundStyle(MarketPalette.muted)
            }
            HStack {
                statistic("上涨", breadth.rising, MarketPalette.up)
                statistic("下跌", breadth.falling, MarketPalette.down)
                statistic("平盘", breadth.flat, MarketPalette.muted)
                statistic("暂无报价", items.count - breadth.coverage, MarketPalette.muted)
            }
            Divider().overlay(MarketPalette.divider)
            HStack {
                statistic("多头", trends.filter { $0.trend == .bull }.count, MarketPalette.up)
                statistic("空头", trends.filter { $0.trend == .bear }.count, MarketPalette.down)
                statistic("中性", trends.filter { $0.trend == .neutral }.count, MarketPalette.muted)
                statistic("未分析", items.count - trends.count, MarketPalette.muted)
            }
            Text("涨跌按昨结；趋势为 BRT 收盘状态，不等同于交易胜率。").font(.caption2).foregroundStyle(MarketPalette.muted)
        }
    }
    private func statistic(_ title: String, _ count: Int, _ foreground: Color) -> some View {
        VStack(spacing: 4) {
            Text("\(count)").font(.system(size: 23, weight: .semibold)).monospacedDigit().foregroundStyle(foreground)
            Text(title).font(.caption).foregroundStyle(MarketPalette.muted)
        }.frame(maxWidth: .infinity)
    }
    private var sectors: some View {
        panel {
            Text("自选板块强弱").font(.headline)
            let groups = Dictionary(grouping: items, by: sector)
            ForEach(MarketInsightSector.allCases) { group in
                if let members = groups[group] {
                    let values = members.compactMap(ratio).filter { $0.isFinite }
                    let average = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
                    HStack {
                        Text(group.rawValue).font(.subheadline)
                        Text("\(values.count)/\(members.count)").font(.caption).foregroundStyle(MarketPalette.muted)
                        Spacer()
                        Text(percent(average)).monospacedDigit().foregroundStyle(color(average ?? 0))
                    }
                }
            }
            Text("自选合约等权平均涨跌幅，非板块指数；包括固定交割月。")
                .font(.caption2).foregroundStyle(MarketPalette.muted)
        }
    }
    private var trendPanel: some View {
        panel {
            Text("趋势与异动").font(.headline)
            Picker("扫描周期", selection: $period) {
                ForEach(MarketInsightPeriod.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("insight.period")
            HStack {
                Text("BRT \(items.compactMap(signal).count)/\(items.count)")
                    .accessibilityIdentifier("insight.coverage")
                Spacer()
                if scanning { ProgressView().controlSize(.small); Text("扫描 \(completed)/\(items.count)") }
                else { Text("仅已就绪K线") }
            }.font(.caption).foregroundStyle(MarketPalette.muted)
            Picker("筛选", selection: $filter) {
                ForEach(["全部", "多头", "空头", "中性", "异动"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            if items.isEmpty {
                Text("暂无自选合约").font(.subheadline).foregroundStyle(MarketPalette.muted)
            }
            LazyVStack(spacing: 0) {
                ForEach(items.filter(matches)) { item in
                    Button { selected = item } label: { scanLabel(item) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("insight.row." + item.id)
                    Divider().overlay(MarketPalette.divider)
                }
            }
            Text("趋势采样按上一根已确认K线。历史未就绪或元数据缺失时显示未分析；不补造数据。")
                .font(.caption2).foregroundStyle(MarketPalette.muted)
        }
    }
    private func events(_ item: FuturesInstrument) -> [String] {
        var labels: [String] = []
        if let s = signal(item) {
            if s.reversal == 1 { labels.append("转多") }
            if s.reversal == -1 { labels.append("转空") }
            if s.channelBreak == 1 { labels.append("突破空头上轨") }
            if s.channelBreak == -1 { labels.append("跌破多头下轨") }
            // [项目设计·市场洞察] 放量显示阈值1.5倍，基准为此前20根完成K线的均量。
            if let v = s.volumeRatio, v >= 1.5 { labels.append(String(format:"放量 %.1f倍", v)) }
        }
        if let r = ratio(item), let i = interest(item), r.isFinite, i.isFinite, i > 0 {
            if r > 0 { labels.append("增仓上涨") }
            if r < 0 { labels.append("增仓下跌") }
        }
        return labels
    }
    private func matches(_ item: FuturesInstrument) -> Bool {
        switch filter {
        case "异动": return !events(item).isEmpty
        case "全部": return true
        default: return signal(item)?.trend.title == filter
        }
    }
    private func scanLabel(_ item: FuturesInstrument) -> some View {
        let s = signal(item)
        let p = ratio(item)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.name).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MarketPalette.contractName)
                Text(identity(item)?.code ?? "—").font(.caption2).foregroundStyle(MarketPalette.muted)
                Spacer()
                Text(percent(p)).monospacedDigit().foregroundStyle(color(p ?? 0))
            }
            HStack {
                if let s {
                    Text(s.trend.title).foregroundStyle(color(Double(s.trend.rawValue)))
                    Text(String(format: "%@ %.1f%%", s.bullProbability >= 0.5 ? "多概率" : "空概率", max(s.bullProbability, 1 - s.bullProbability) * 100))
                    Spacer()
                    Text(Date(timeIntervalSince1970: Double(s.barTime)), format: .dateTime.month().day().hour().minute())
                    Text("\(s.historyCount)根")
                } else {
                    Text("未分析")
                    Spacer()
                }
            }.font(.caption).foregroundStyle(MarketPalette.muted)
            let labels = events(item)
            if !labels.isEmpty { Text(labels.joined(separator: " · ")).font(.caption2).foregroundStyle(MarketPalette.accent) }
        }.padding(.vertical, 9).contentShape(Rectangle())
    }

    @MainActor private func followQuotes() async {
        guard active else { return }
        main = [:]; fixed = [:]
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            main = homeQuotes
            return
        }
        #endif
        let products = favorites.ids
        let deliveries = favorites.entries.compactMap(Favorites.Delivery.init(id:))
        await withTaskGroup(of: Void.self) { group in
            if !products.isEmpty {
                group.addTask { await followMain(products) }
            }
            for delivery in deliveries {
                group.addTask { await followFixed(delivery) }
            }
            await group.waitForAll()
        }
    }
    @MainActor private func followMain(_ products: [String]) async {
        try? await MarketDataService.streamQuotes(products: products) { live in
            guard !Task.isCancelled, active, favorites.ids == products else { return }
            main = live
        }
        if !Task.isCancelled, active { main = [:] }
    }
    @MainActor private func followFixed(_ delivery: Favorites.Delivery) async {
        try? await MarketDataService.streamContractQuote(symbol: delivery.code) { quote in
            guard !Task.isCancelled, active, favorites.entries.contains(delivery.id), quote.month == delivery.month else { return }
            fixed[delivery.id] = quote
        }
        if !Task.isCancelled, active { fixed.removeValue(forKey: delivery.id) }
    }

    @MainActor private func scan() async {
        guard active else { return }
        let key = scanKey, interval = period, scope = items
        // Same PineTS runtime implementation, separate session from chart work.
        // [项目设计] Only this selected interval and watchlist; sequential read
        // of already-ready series, no extra gateway subscriptions or cache.
        let runtime = PineFormulaRuntime()
        while !Task.isCancelled, key == scanKey {
            scanning = true; completed = 0
            for item in scope {
                guard !Task.isCancelled, key == scanKey else { return }
                let id = identity(item)
                var output: MarketInsightSignal?
                if let id {
                    output = try? await analyze(item, id, interval, runtime)
                }
                guard !Task.isCancelled, key == scanKey else { return }
                if let output, let id {
                    results[item.id] = .init(identity: id, period: interval, signal: output)
                } else { results.removeValue(forKey: item.id) }
                completed += 1
            }
            scanning = false
            if scope.isEmpty { return }
            // [项目设计·用户授权增量刷新] BRT uses confirmed bars; renew the
            // read-only selected scan at its own candle interval, or manual refresh,
            // never poll every quote tick. Publish results row-by-row.
            do { try await Task.sleep(for: .seconds(interval.rawValue)) } catch { return }
        }
    }
    @MainActor private func analyze(_ item: FuturesInstrument, _ id: Identity, _ interval: MarketInsightPeriod,
                         _ runtime: PineFormulaRuntime) async throws -> MarketInsightSignal? {
        let bars: [MarketBar]
        let metadata: MarketDataService.ContractQuote
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            bars = DetailPagerFixture.candles(period: interval.rawValue, count: 200)
            metadata = DetailPagerFixture.delivery(product: Favorites.Delivery(id: item.id)?.product ?? item.id, month: id.month, price: 3000)
        } else {
            bars = try await MarketDataService.fetch(symbol: id.code, period: interval.rawValue, count: 1500, requirePeriod: true, readyOnly: true)
            metadata = try await contractMetadata(item, id)
        }
        #else
        // [项目设计] 1500 matches the authorized main chart history depth;
        // ready_only reads just the already available rows, without expanding it.
        bars = try await MarketDataService.fetch(symbol: id.code, period: interval.rawValue, count: 1500, requirePeriod: true, readyOnly: true)
        metadata = try await contractMetadata(item, id)
        #endif
        // Never infer that the final row closed by wall-clock time.
        guard bars.count >= 2, let confirmed = bars.dropLast().last else { return nil }
        let snapshot = PineChartSnapshot(symbol: id.code, period: interval.rawValue, tick: metadata.priceTick, multiplier: metadata.volumeMultiple, bars: bars)
        let formula = FormulaDefinition(name: "BRT 扫描", source: MarketInsightSignal.source)
        let frame = try await runtime.evaluate(snapshot.request(for: formula))
        return MarketInsightSignal.read(frame, confirmed: confirmed, historyCount: bars.count)
    }
    @MainActor private func contractMetadata(_ item: FuturesInstrument, _ id: Identity) async throws -> MarketDataService.ContractQuote {
        let product = Favorites.Delivery(id: item.id)?.product ?? item.id
        // /v1/contracts is metadata-only and does not open an exact subscription.
        let rows = try await MarketDataService.listedContracts(for: product)
        guard let match = rows.first(where: { $0.code == id.code && $0.month == id.month }) else {
            throw MarketDataError.noData
        }
        return match
    }
}
