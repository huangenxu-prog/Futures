import SwiftUI

struct TermStructureView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    enum Destination: String, Identifiable {
        case combined, term, ranking
        var id: String { rawValue }
    }

    let symbol: String
    let name: String
    let product: String
    let destination: Destination

    init(symbol: String, name: String, product: String, destination: Destination = .combined) {
        self.symbol = symbol
        self.name = name
        self.product = product
        self.destination = destination
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("qihui.change.basis.v1") private var basis = "settlement"
    @State private var period = 0
    @State private var analysisTab = 0
    private var selectedTab: Int { destination == .ranking ? 1 : destination == .term ? 0 : analysisTab }
    @State private var contracts: [MarketDataService.ContractQuote] = []
    @State private var history = TermStructureHistory()
    @State private var directoryCutoff: Int64?
    @State private var dailyFallback: [TermStructureHistory.Identity: MarketBar] = [:]
    @State private var fallbackAttempt: [TermStructureHistory.Identity: Date] = [:]
    @State private var loading = false
    @State private var error: String?
    private let labels = ["实时", "1日前", "1周前", "2周前", "1月前", "3月前", "6月前"]
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }
    private func targetDay(_ index: Int) -> Date {
        let now = calendar.startOfDay(for: Date())
        if index >= 4 {
            return calendar.date(byAdding: .month, value: -[1,3,6][index-4], to: now) ?? now
        }
        return calendar.date(byAdding: .day, value: -[0,1,7,14][index], to: now) ?? now
    }
    private func day(_ bar: MarketBar) -> Date {
        calendar.startOfDay(for: Date(timeIntervalSince1970: Double(bar.time)))
    }
    private func identity(_ quote: MarketDataService.ContractQuote) -> TermStructureHistory.Identity {
        .init(code: quote.code, month: quote.month)
    }
    private var currentCutoff: Int64 { Int64(calendar.startOfDay(for: Date()).timeIntervalSince1970) }
    private var historicalDay: Date? {
        guard period != 0 else { return nil }
        return history.latestDay(for: contracts.map(identity), onOrBefore: targetDay(period), calendar: calendar)
    }
    private struct Row: Identifiable {
        let id: String
        let month: String
        let price: Double?
        let ratio: Double?
        let volume: Double?
        let interest: Double?
        var fallbackDay: Date? = nil
        var label: String { String(id.split(separator: ".").last ?? "") }
    }
    private var rows: [Row] {
        let date = historicalDay
        return contracts.map { q in
            if period == 0 {
                if let price = finite(q.last) {
                    return Row(id:q.code, month:q.month, price:price, ratio:q.ratio(basis:basis), volume:q.volume, interest:q.interest)
                }
                if let bar = dailyFallback[identity(q)] {
                    let reference = basis == "open" ? bar.open : bar.preSettlement
                    let ratio = reference.flatMap { $0 > 0 ? bar.close / $0 - 1 : nil }
                    return Row(id:q.code, month:q.month, price:finite(bar.close), ratio:ratio, volume:Double(bar.volume), interest:bar.closeInterest, fallbackDay:day(bar))
                }
                return Row(id:q.code, month:q.month, price:nil, ratio:nil, volume:nil, interest:q.interest)
            }
            let bars = history.bars(for: identity(q))
            guard let date, let bar = bars.last(where: { day($0) == date }) else {
                return Row(id:q.code, month:q.month, price:nil, ratio:nil, volume:nil, interest:nil)
            }
            let reference = basis == "open" ? bar.open : bar.preSettlement
            let ratio = reference.flatMap { $0 > 0 ? bar.close / $0 - 1 : nil }
            return Row(id:q.code, month:q.month, price:finite(bar.close), ratio:ratio, volume:Double(bar.volume), interest:bar.closeInterest)
        }
    }
    private func finite(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v > 0 else { return nil }
        return v
    }
    private func number(_ v: Double?, signed: Bool = false) -> String {
        guard let v, v.isFinite else { return "--" }
        return (signed && v > 0 ? "+" : "") + v.formatted(.number.precision(.fractionLength(0...2)))
    }
    @Environment(\.qihuiLayout) private var layout
    var body: some View {
        QihuiPageStack {
            GeometryReader { geo in
                VStack(spacing: 8) {
                    // Keep the legacy combined entry for classic layout only.
                    if destination == .combined {
                        HStack(spacing: 2) {
                            analysisButton("期限结构", tab: 0, id: "analysis.term")
                            analysisButton("龙虎榜", tab: 1, id: "analysis.ranking")
                        }
                        .padding(3)
                        .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 8)
                    }
                    if selectedTab == 0 {
                        structureContent(columnWidth: max(55, (geo.size.width - 84) / 5), chartHeight: layout.termChartHeight(available: geo.size.height))
                    } else {
                        ContractRankingView(symbol: symbol)
                    }
                }
            }
            .background(MarketPalette.background)
            .navigationTitle(pageTitle + (destination == .combined ? "" : destination == .ranking ? " · 龙虎榜" : " · 期限结构"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inPageStack {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("返回")
                    }
                }
            }
            .task(id: "\(period)-\(scenePhase)-\(selectedTab)") {
                guard scenePhase == .active, selectedTab == 0 else { return }
                await load(period)
            }
        }.tint(MarketPalette.accent)
    }
    private func analysisButton(_ title: String, tab: Int, id: String) -> some View {
        Button { analysisTab = tab } label: {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(analysisTab == tab ? MarketPalette.ink : MarketPalette.muted)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(analysisTab == tab ? MarketPalette.background : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
            .accessibilityAddTraits(analysisTab == tab ? .isSelected : [])
    }
    private var pageTitle: String {
        let month = contracts.first(where: { $0.code == symbol })?.month
        return name + (month ?? " " + String(symbol.split(separator: ".").last ?? ""))
    }
    private func dateLabel(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    private var datePickerBar: some View {
        HStack(spacing: 4) {
            ForEach(labels.indices, id: \.self) { i in
                Button(labels[i]) { period = i }
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .foregroundStyle(period == i ? MarketPalette.accent : MarketPalette.muted)
                    .background(period == i ? MarketPalette.accent.opacity(0.12) : MarketPalette.raised)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
        }.buttonStyle(.plain).padding(.horizontal, 8)
    }
    private func structureContent(columnWidth: CGFloat, chartHeight: CGFloat) -> some View {
        let data = rows
        let base = data.first(where: { $0.id == symbol })
        return VStack(spacing: 8) {
            datePickerBar
            if loading { ProgressView().controlSize(.small) }
            if let error { Text(error).font(.caption2).foregroundStyle(MarketPalette.muted) }
            if period != 0, let date = historicalDay {
                Text(dateLabel(date)).font(.caption2).foregroundStyle(MarketPalette.muted)
            }
            if period == 0, data.contains(where: { $0.fallbackDay != nil }) {
                Text("* 最近可用日线价，非实时成交价").font(.caption2).foregroundStyle(MarketPalette.muted)
            }
            if !data.contains(where: { $0.price != nil }) {
                Text(loading ? "正在获取行情" : "暂无有效价格，等待行情更新")
                    .font(.caption).foregroundStyle(MarketPalette.muted)
                    .frame(maxWidth:.infinity).frame(height: chartHeight)
            } else {
                chart(data).frame(height: chartHeight).padding(.horizontal, 8)
            }
            structureTable(data, base: base, col: columnWidth)
        }
    }
    private func structureTable(_ data: [Row], base: Row?, col: CGFloat) -> some View {
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                contractColumn(data)
                ScrollView(.horizontal, showsIndicators: false) {
                    dataColumn(data, base: base, col: col)
                }.clipped()
            }.padding(.horizontal, 8)
        }
    }
    private func rowBackground(_ row: Row) -> Color {
        row.id == symbol ? MarketPalette.raised : MarketPalette.background
    }
    private func contractColumn(_ data: [Row]) -> some View {
        VStack(spacing: 0) {
            cell("合约", width: 68, color: MarketPalette.muted, leading: true)
                .background(MarketPalette.raised)
            ForEach(data) { row in
                VStack(spacing: 0) {
                    cell(row.label, width: 68, leading: true).background(rowBackground(row))
                    Divider().frame(height: 1)
                }
            }
        }.frame(width: 68).background(MarketPalette.background).zIndex(1)
    }
    private func dataColumn(_ data: [Row], base: Row?, col: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(["最新", "价差", "涨跌幅", "成交量", "持仓量"], id: \.self) { title in
                    cell(title, width: col, color: MarketPalette.muted)
                }
            }.background(MarketPalette.raised)
            ForEach(data) { row in
                VStack(spacing: 0) {
                    quoteRow(row, base: base, col: col)
                    Divider().frame(height: 1)
                }
            }
        }.fixedSize(horizontal: true, vertical: false)
    }
    private func quoteRow(_ row: Row, base: Row?, col: CGFloat) -> some View {
        let spread: Double? = base.flatMap { b in
            guard b.fallbackDay == row.fallbackDay, let bp = b.price, let rp = row.price else { return nil }
            return rp - bp
        }
        let percent = row.ratio.map { String(format: "%+.2f%%", $0 * 100) } ?? "--"
        let movement = MarketPalette.movement(row.ratio)
        return HStack(spacing: 0) {
            cell(number(row.price) + (row.fallbackDay != nil ? "*" : ""), width: col, color: movement)
            cell(number(spread, signed: true), width: col, color: MarketPalette.movement(spread))
            cell(percent, width: col, color: movement)
            cell(CompactMarketQuantity.format(row.volume), width: col)
            cell(CompactMarketQuantity.format(row.interest), width: col)
        }.background(rowBackground(row))
    }
    private func cell(_ value:String,width:CGFloat,color:Color = MarketPalette.ink,leading:Bool = false) -> some View {
        Text(value).font(.system(size:13)).monospacedDigit().lineLimit(1)
            .foregroundStyle(color).frame(width:width,height:32,alignment:leading ? .leading : .trailing)
            .padding(.trailing,0).clipped()
    }
    private func chart(_ data:[Row]) -> some View {
        Canvas { ctx,size in
            let prices = data.compactMap(\.price)
            guard let low = prices.min(), let high = prices.max(), !data.isEmpty else { return }
            let span = max(high-low, max(abs(high)*0.02,1))
            let bottom = low-span*0.12, top = high+span*0.12
            let ticks = (0...4).map { bottom + (top-bottom)*Double($0)/4 }
            let labelWidths = ticks.map { price in
                ctx.resolve(Text(number(price)).font(.system(size:10)).monospacedDigit())
                    .measure(in: CGSize(width: size.width, height: 24)).width
            }
            let left: CGFloat = max(44, (labelWidths.max() ?? 0) + 12)
            let right = max(left+1,size.width-18)
            let h = max(1,size.height-36)
            func x(_ i:Int)->CGFloat { left + (right-left)*CGFloat(i)/CGFloat(max(1,data.count-1)) }
            func y(_ p:Double)->CGFloat { 10 + CGFloat((top-p)/max(1,top-bottom))*h }
            for i in 0...4 {
                let p = bottom+(top-bottom)*Double(i)/4
                var grid=Path(); grid.move(to:CGPoint(x:left,y:y(p)));grid.addLine(to:CGPoint(x:right,y:y(p)))
                ctx.stroke(grid,with:.color(MarketPalette.divider),lineWidth:0.6)
                ctx.draw(Text(number(p)).font(.system(size:10)).monospacedDigit().foregroundStyle(MarketPalette.muted),at:CGPoint(x:left-6,y:y(p)),anchor:.trailing)
            }
            var line=Path()
            var started=false
            for (i,row) in data.enumerated() {
                let xx=x(i)
                if i % max(1,Int(ceil(Double(data.count)/12))) == 0 {
                    ctx.draw(Text(row.month).font(.system(size:9)).foregroundStyle(MarketPalette.muted),at:CGPoint(x:xx,y:size.height-10))
                }
                if row.id == symbol {
                    var marker=Path();marker.move(to:CGPoint(x:xx,y:10));marker.addLine(to:CGPoint(x:xx,y:h+10))
                    ctx.stroke(marker,with:.color(MarketPalette.muted),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                }
                guard let p=row.price else { started=false;continue }
                let point=CGPoint(x:xx,y:y(p))
                if started { line.addLine(to:point) } else { line.move(to:point);started=true }
                ctx.fill(Path(ellipseIn:CGRect(x:point.x-2.5,y:point.y-2.5,width:5,height:5)),with:.color(MarketPalette.up))
            }
            ctx.stroke(line,with:.color(MarketPalette.up),lineWidth:1.5)
        }
    }
    @MainActor private func load(_ selection:Int) async {
        loading = true; error = nil
        defer { if !Task.isCancelled { loading=false } }
        let cutoff = currentCutoff
        if contracts.isEmpty || selection == 0 || directoryCutoff != cutoff {
            do {
                let result = try await MarketDataService.listedContracts(for:product)
                guard !Task.isCancelled else { return }
                contracts=result.sorted { $0.month < $1.month }
                directoryCutoff = cutoff
            } catch { if !Task.isCancelled { self.error="合约行情获取失败" };return }
        }
        if selection == 0 {
            await loadMissingDailyQuotes()
            guard !Task.isCancelled else { return }
            loading=false
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(10)) } catch { return }
                if let result = try? await MarketDataService.listedContracts(for:product), !Task.isCancelled {
                    contracts=result.sorted { $0.month < $1.month };error=nil
                    directoryCutoff = currentCutoff
                    await loadMissingDailyQuotes()
                } else if !Task.isCancelled { error="行情更新失败" }
            }
        } else {
            // Query only one delivery month at a time; no new SSE subscription.
            // Reuse only successfully obtained windows for this delivery and
            // day. A cancelled request is not a completed cache entry.
            for q in contracts {
                guard !Task.isCancelled else { return }
                let key = identity(q)
                guard history.needsLoad(for: key, cutoff: cutoff) else { continue }
                do {
                    let bars = try await MarketDataService.fetchOlder(symbol:q.code,period:86400,before:cutoff,count:180,depth:500)
                    guard !Task.isCancelled else { return }
                    history.store(bars, for: key, cutoff: cutoff)
                } catch { if !Task.isCancelled { self.error="部分历史行情未取得" } }
            }
            if historicalDay == nil && !Task.isCancelled { error="暂无对应日期历史行情" }
        }
    }
    @MainActor private func loadMissingDailyQuotes() async {
        // Missing prices commonly occur between trading sessions. Read genuine
        // daily bars through the existing HTTP snapshot API, one at a time.
        // Never subscribe to a new live K-line stream or use settlement as last.
        for q in contracts where finite(q.last) == nil {
            guard !Task.isCancelled else { return }
            let key = identity(q)
            if let attempted = fallbackAttempt[key],
               Date().timeIntervalSince(attempted) < (dailyFallback[key] == nil ? 60 : 300) { continue }
            fallbackAttempt[key] = Date()
            do {
                let bars = try await MarketDataService.fetch(symbol:q.code, period:86400, count:5)
                guard !Task.isCancelled else { return }
                if let bar = bars.last(where: { finite($0.close) != nil }) {
                    dailyFallback[key] = bar
                }
            } catch {
                if Task.isCancelled { return }
                // A failed request is not evidence that the contract has no trades.
            }
        }
    }

}

private struct ContractRankingView: View {
    let symbol: String
    @Environment(\.scenePhase) private var scenePhase
    @State private var kind = "LONG"
    @State private var latest = true
    @State private var selected = Date()
    @State private var retry = 0
    @State private var result: MarketDataService.RankingResult?
    @State private var loading = false
    @State private var failed = false

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return c
    }
    private var day: String? {
        guard !latest else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: selected)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    private var dateRange: ClosedRange<Date> {
        let now = calendar.startOfDay(for: Date())
        // [SDK官方范围] TqSdk 3.10.6 query_symbol_ranking 支持2020-07-20起。
        // https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2756-L2848
        // [用户取消] 原365/366天限制不得恢复；具体合约及免费账户覆盖由SDK决定。
        let first = calendar.date(from: DateComponents(year: 2020, month: 7, day: 20))!
        return first...(calendar.date(byAdding: .day, value: 1, to: now)?.addingTimeInterval(-1) ?? Date())
    }
    private var visibleResult: MarketDataService.RankingResult? {
        guard let result, result.kind == kind,
              day == nil || result.date == day || (result.date == nil && result.rows.isEmpty && (result.trend ?? []).isEmpty) else { return nil }
        return result
    }
    var body: some View {
        VStack(spacing: 8) {
            Picker("排名类别", selection: $kind) {
                Text("多头").tag("LONG")
                Text("空头").tag("SHORT")
                Text("成交").tag("VOLUME")
                Text("多空统计").tag("SUMMARY")
            }.pickerStyle(.segmented)
            HStack {
                Button(latest ? "最新交易日" : "查询最新") { latest = true; retry += 1 }
                    .foregroundStyle(MarketPalette.accent)
                Spacer()
                DatePicker("历史", selection: $selected, in: dateRange, displayedComponents: .date)
                    .labelsHidden().environment(\.calendar, calendar).environment(\.timeZone, calendar.timeZone)
                    .onChange(of: selected) { _, _ in latest = false }
                Button("查询") { latest = false; retry += 1 }
                    .foregroundStyle(MarketPalette.accent)
            }.font(.system(size: 13))
            Text(visibleResult?.date.map { "交易日 " + $0 + " · 盘后数据" } ?? "交易所公布的盘后排名")
                .font(.caption).foregroundStyle(MarketPalette.muted)
            if loading {
                ProgressView().controlSize(.small)
                Spacer()
            } else if failed {
                Text("龙虎榜暂不可用").foregroundStyle(MarketPalette.muted)
                Button("重试") { retry += 1 }.foregroundStyle(MarketPalette.accent)
                Spacer()
            } else if let value = visibleResult, kind == "SUMMARY", let points = value.trend, !points.isEmpty {
                summary(points)
            } else if let value = visibleResult, !value.rows.isEmpty {
                table(value.rows)
            } else {
                Text("暂无该交易日排名数据").font(.caption).foregroundStyle(MarketPalette.muted)
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .task(id: "\(symbol)-\(kind)-\(day ?? "latest")-\(retry)-\(scenePhase)") {
            guard scenePhase == .active else { return }
            await load()
        }
    }
    private func summary(_ points: [MarketDataService.RankingPoint]) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                if let last = points.last {
                    HStack {
                        VStack { Text("多头前20"); Text(last.long.formatted()).foregroundStyle(MarketPalette.up) }
                        Spacer()
                        VStack { Text("空头前20"); Text(last.short.formatted()).foregroundStyle(MarketPalette.down) }
                        Spacer()
                        VStack { Text("榜单差"); Text(signed(last.net)).foregroundStyle(last.net >= 0 ? MarketPalette.up : MarketPalette.down) }
                    }.font(.caption).padding(8).background(MarketPalette.raised)
                }
                Text("近20个有效交易日 · 多头前20减空头前20")
                    .font(.caption2).foregroundStyle(MarketPalette.muted)
                Canvas { ctx, size in
                    let maxValue = max(1, points.map { abs(Double($0.net)) }.max() ?? 1)
                    let baseline = size.height / 2
                    var zero = Path()
                    zero.move(to: CGPoint(x: 0, y: baseline))
                    zero.addLine(to: CGPoint(x: size.width, y: baseline))
                    ctx.stroke(zero, with: .color(MarketPalette.divider), lineWidth: 1)
                    let width = size.width / CGFloat(max(1, points.count))
                    for (i, point) in points.enumerated() {
                        let h = CGFloat(abs(Double(point.net)) / maxValue) * (baseline - 4)
                        let rect = CGRect(x: CGFloat(i) * width + 1, y: point.net >= 0 ? baseline - h : baseline,
                                          width: max(1, width - 2), height: h)
                        ctx.fill(Path(rect), with: .color(point.net >= 0 ? MarketPalette.up : MarketPalette.down))
                    }
                }.frame(height: 112)
                HStack {
                    Text(points.first?.date ?? "")
                    Spacer()
                    Text(points.last?.date ?? "")
                }.font(.caption2).foregroundStyle(MarketPalette.muted)
                line("日期", "多头前20", "空头前20", "榜单差", color: MarketPalette.muted)
                    .background(MarketPalette.raised)
                ForEach(Array(points.reversed())) { point in
                    HStack(spacing: 5) {
                        Text(point.date).frame(maxWidth: .infinity, alignment: .leading)
                        Text(point.long.formatted()).frame(width: 74, alignment: .trailing)
                        Text(point.short.formatted()).frame(width: 74, alignment: .trailing)
                        Text(signed(point.net)).frame(width: 77, alignment: .trailing)
                            .foregroundStyle(point.net >= 0 ? MarketPalette.up : MarketPalette.down)
                    }.font(.system(size: 11)).monospacedDigit().padding(.vertical, 6)
                    Divider()
                }
                Text("仅统计同日完整前20名榜单，不代表全市场净持仓；缺失日期不补值。")
                    .font(.caption2).foregroundStyle(MarketPalette.muted)
            }
        }
    }
    private func table(_ rows: [MarketDataService.RankingRow]) -> some View {
        let total = rows.reduce(0) { $0 + $1.quantity }
        let changes = rows.compactMap(\.change)
        return ScrollView {
            VStack(spacing: 0) {
                line("排名", "期货公司", kind == "VOLUME" ? "成交量" : "持仓量", "增减", color: MarketPalette.muted)
                    .background(MarketPalette.raised)
                ForEach(rows) { row in
                    line(String(row.rank), row.broker, row.quantity.formatted(), signed(row.change), color: MarketPalette.ink, change: row.change)
                    Divider()
                }
                line("合计", "榜单\(rows.count)家", total.formatted(), signed(changes.count == rows.count ? changes.reduce(0, +) : nil), color: MarketPalette.ink)
                    .background(MarketPalette.raised)
            }
        }
    }
    private func signed(_ n: Int?) -> String {
        guard let n else { return "--" }
        return (n > 0 ? "+" : "") + n.formatted()
    }
    private func line(_ rank: String, _ broker: String, _ quantity: String, _ delta: String, color: Color, change: Int? = nil) -> some View {
        HStack(spacing: 5) {
            Text(rank).frame(width: 34, alignment: .leading)
            Text(broker).frame(maxWidth: .infinity, alignment: .leading)
            Text(quantity).monospacedDigit().frame(width: 78, alignment: .trailing)
            Text(delta).monospacedDigit().frame(width: 75, alignment: .trailing)
                .foregroundStyle(change.map { $0 > 0 ? MarketPalette.up : ($0 < 0 ? MarketPalette.down : color) } ?? color)
        }
        .font(.system(size: 12))
        .foregroundStyle(color)
        .padding(.horizontal, 4).frame(minHeight: 32)
    }
    @MainActor private func load() async {
        let requestedKind = kind, requestedDay = day
        loading = true; failed = false; result = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let value = try await MarketDataService.contractRanking(symbol: symbol, kind: requestedKind, day: requestedDay)
            guard !Task.isCancelled, kind == requestedKind, day == requestedDay else { return }
            result = value
        } catch {
            guard !Task.isCancelled, kind == requestedKind, day == requestedDay else { return }
            failed = true
        }
    }
}
