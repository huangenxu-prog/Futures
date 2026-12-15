import SwiftUI
import UIKit

private func optionNumber(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "--" }
    return value.formatted(.number.precision(.fractionLength(0...2)))
}
private func optionDays(_ value: Double?) -> String {
    guard let value, value.isFinite, value > 0 else { return "--" }
    return String(max(0, Int(ceil((value - Date().timeIntervalSince1970) / 86400)))) + "天"
}

struct OptionChainView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.qihuiThemeRevision) private var themeRevision
    let code: String
    let underlyingLast: Double?
    let underlyingName: String
    let productID: String
    @State private var activeCode: String
    @State private var months: [MarketDataService.ContractQuote] = []
    @State private var monthError = false
    @State private var loadID = UUID()
    init(code: String, underlyingLast: Double? = nil, underlyingName: String? = nil, productID: String? = nil) {
        self.code = code; self.underlyingLast = underlyingLast; self.underlyingName = underlyingName ?? code
        self.productID = productID ?? String(code.prefix(while: { !$0.isNumber }))
        _activeCode = State(initialValue: code)
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("qihui.change.basis.v1") private var basis = "settlement"
    @State private var rows: [MarketDataService.OptionQuote] = []
    @State private var last: Double?
    @State private var side = "PUT"
    @State private var selected: MarketDataService.OptionQuote?
    @State private var error: String?
    @State private var loading = false
    @State private var sort = 0
    @State private var descending = false
    @State private var greeks: [String: MarketDataService.OptionGreeks] = [:]
    @State private var greeksVisible = false
    @State private var greeksNote = ""
    private let quoteColumnCount = 13
    private let headings = ["最新价","涨幅%","持仓量","成交量","日增仓","买一","卖一","买一量","卖一量","今开","最高","最低","昨结","Delta","Gamma","Theta/日","Vega/1%","Rho/1%"]
    private var wantsGreeks: Bool { greeksVisible || sort > quoteColumnCount }
    // Starting the model request depends on the selected chain actually being
    // available. The transition from no rows to rows must wake a sleeping task.
    private var greekRowsReady: Bool { rows.contains { $0.side == side } }
    private var spot: Double? { last ?? (activeCode == code ? underlyingLast : nil) }
    private var name: String { underlyingName + monthLabel(activeCode) }
    private func monthLabel(_ symbol: String) -> String {
        if let month = months.first(where: { $0.code == symbol })?.month, month.count == 4 { return month }
        let digits = String(symbol.reversed().prefix(while: { $0.isNumber }).reversed())
        if digits.count == 3, let yearDigit = digits.first?.wholeNumberValue {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            let year = cal.component(.year, from: Date())
            let decade = year / 10 * 10
            let possible = [decade - 10 + yearDigit, decade + yearDigit, decade + 10 + yearDigit]
            let nearest = possible.min { abs($0-year) < abs($1-year) } ?? year
            return String(format: "%02d", nearest % 100) + String(digits.suffix(2))
        }
        return digits
    }
    private func switchMonth(_ symbol: String) {
        guard symbol != activeCode else { return }
        loadID = UUID(); rows = []; last = nil; error = nil; loading = false
        greeks = [:]; greeksVisible = false; greeksNote = ""
        activeCode = symbol
    }
    private var nearest: Double? {
        guard let spot else { return nil }
        return rows.map(\.strike).min { abs($0-spot) < abs($1-spot) }
    }
    private var tableRows: [OptionGridRow] {
        rows.filter { $0.side == side }.map { q in
            let numbers = values(q)
            return OptionGridRow(quote: q, numbers: numbers, text: [optionNumber(q.strike)] + numbers.enumerated().map { j, v in
                columnNumber(v, column: j) + (j == 1 && v != nil ? "%" : "")
            })
        }.sorted { a,b in
            if sort == 0 { return descending ? a.quote.strike > b.quote.strike : a.quote.strike < b.quote.strike }
            let x = a.numbers[sort-1], y = b.numbers[sort-1]
            guard let x else { return y == nil && a.quote.strike < b.quote.strike }
            guard let y else { return true }
            return x == y ? a.quote.strike < b.quote.strike : (descending ? x > y : x < y)
        }
    }
    private func values(_ q: MarketDataService.OptionQuote) -> [Double?] {
        let ref = basis == "open" ? q.opening : q.settlement
        let change = ref.flatMap { r in r > 0 ? q.last.map { ($0-r)/r*100 } : nil }
        let increase = q.previousInterest.flatMap { p in q.interest.map { $0-p } }
        let g = greeks[q.code]
        return [q.last,change,q.interest,q.volume,increase,q.bid,q.ask,q.bidVolume,q.askVolume,q.opening,q.highest,q.lowest,q.settlement,g?.delta,g?.gamma,g?.theta,g?.vega,g?.rho]
    }
    var body: some View {
        let _ = themeRevision
        let visibleRows = tableRows
        let atmStrike = nearest
        QihuiPageStack {
            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("标的最新价").font(.caption).foregroundStyle(MarketPalette.muted)
                        Text(optionNumber(spot)).font(.title2.bold()).monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("剩余期限").font(.caption).foregroundStyle(MarketPalette.muted)
                        Text(optionDays(visibleRows.first(where: { $0.quote.expireEpoch != nil })?.quote.expireEpoch)).font(.title2.bold()).foregroundStyle(MarketPalette.countdown)
                    }
                }.padding(.horizontal, 14)
                Picker("方向", selection: $side) { Text("沽 PUT").tag("PUT"); Text("购 CALL").tag("CALL") }.pickerStyle(.segmented).padding(.horizontal, 12)
                if loading && rows.isEmpty { Spacer(); ProgressView("获取期权行情"); Spacer() }
                else if rows.isEmpty { Spacer(); Text(error ?? "暂无挂牌期权"); Button("重试") { Task { await load() } }; Spacer() }
                else {
                    if let error { Text(error).font(.caption).foregroundStyle(MarketPalette.muted) }
                    if wantsGreeks {
                        Text(greeksNote.isEmpty ? "SDK模型估算 · 隐含波动率 · SDK默认利率" : greeksNote)
                            .font(.caption2).foregroundStyle(MarketPalette.muted)
                    }
                    OptionChainGrid(rows: visibleRows, headings: ["行权价"] + headings,
                        sort: sort, descending: descending, nearest: atmStrike,
                        symbol: activeCode, side: side, quoteColumnCount: quoteColumnCount,
                        colors: OptionGridColors(), changeSort: changeSort,
                        select: { selected = $0 }, refresh: { await load() },
                        greekVisibility: { visible in
                            if greeksVisible != visible { greeksVisible = visible }
                        })
                    .onChange(of: side) { _, _ in
                        greeksVisible = false; greeks = [:]; greeksNote = ""
                    }
                }
            }.background(MarketPalette.background)
            .navigationTitle(name + " 期权").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inPageStack { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if months.isEmpty {
                            Button(monthError ? "重新加载月份" : "加载月份") { Task { await loadMonths() } }
                        }
                        ForEach(months) { month in
                            Button {
                                switchMonth(month.code)
                            } label: {
                                if month.code == activeCode { Label(monthLabel(month.code), systemImage: "checkmark") }
                                else { Text(monthLabel(month.code)) }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) { Text(monthLabel(activeCode)); Image(systemName: "chevron.down") }.font(.subheadline)
                    }.accessibilityIdentifier("option.month")
                }
            }
            .task(id: "\(activeCode)-\(side)-\(wantsGreeks)-\(greekRowsReady)-\(scenePhase)-\(selected?.code ?? "")") {
                guard wantsGreeks, greekRowsReady, scenePhase == .active, selected == nil else { return }
                let symbol = activeCode, direction = side
                // [用户截图取消] 按需计算，不再固定60秒轮询。
                await loadGreeks(symbol: symbol, direction: direction)
            }
            .task(id: productID) { await loadMonths() }
            .navigationDestination(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
                if let q = selected { OptionDetailView(underlying: activeCode, name: name, initial: q, initialSpot: spot) }
            }
            .task(id: "\(activeCode)-\(scenePhase)-\(selected?.code ?? "")") {
                guard scenePhase == .active, selected == nil else { return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-option-grid-ui-test") {
                    repeat { await load(); do { try await Task.sleep(for: .seconds(1)) } catch { return } } while !Task.isCancelled
                    return
                }
                #endif
                // [用户取消] 正式期权链不再20秒轮询，复用SDK通知和原生SSE。
                await followChain(symbol: activeCode)
            }
            .task(id: "spot-\(activeCode)-\(scenePhase)-\(selected?.code ?? "")") {
                guard scenePhase == .active, selected == nil else { return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-option-grid-ui-test") { return }
                #endif
                await followSpot(symbol: activeCode)
            }
        }.tint(MarketPalette.accent)
    }
    private func columnNumber(_ value: Double?, column: Int) -> String {
        guard column >= quoteColumnCount else { return optionNumber(value) }
        guard let value, value.isFinite else { return "--" }
        return value.formatted(.number.precision(.fractionLength(4...6)))
    }

    @MainActor private func loadGreeks(symbol: String, direction: String) async {
        guard greekRowsReady, wantsGreeks, activeCode == symbol, side == direction else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-option-grid-ui-test") {
            let data = MarketDataService.OptionGreeks(delta: direction == "PUT" ? -0.5 : 0.5, gamma: 0.001, theta: -0.12, vega: 0.25, rho: symbol == "CZCE.SR2705" ? 0.06 : 0.04)
            greeks = Dictionary(uniqueKeysWithValues: rows.filter { $0.side == direction }.map { ($0.code, data) })
            greeksNote = "SDK模型估算 · 隐含波动率 · SDK默认利率"
            return
        }
        #endif
        greeksNote = "正在计算希腊值 · SDK模型估算"
        do {
            let result = try await MarketDataService.optionGreeks(symbol: symbol, side: direction)
            guard !Task.isCancelled, activeCode == symbol, side == direction, wantsGreeks else { return }
            greeks = result
            greeksNote = result.isEmpty ? "暂无有效希腊值 · 行情或模型输入不足" : "SDK模型估算 · 隐含波动率 · SDK默认利率"
        } catch {
            guard !Task.isCancelled, activeCode == symbol, side == direction, wantsGreeks else { return }
            greeks = [:]; greeksNote = "希腊值暂不可用 · 不影响行情"
        }
    }

    private func changeSort(_ column: Int) {
        if sort == column { descending.toggle() } else { sort = column; descending = column != 0 }
    }
    @MainActor private func loadMonths() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-option-grid-ui-test") {
            let alternate = "CZCE.SR2705"
            months = [
                MarketDataService.ContractQuote(code: code, month: monthLabel(code), last: 3000, settlement: nil, bid: nil, ask: nil, volume: nil, interest: nil, priceTick: 1, volumeMultiple: 10, bidVolume: nil, askVolume: nil, time: nil),
                MarketDataService.ContractQuote(code: alternate, month: "2705", last: 3000, settlement: nil, bid: nil, ask: nil, volume: nil, interest: nil, priceTick: 1, volumeMultiple: 10, bidVolume: nil, askVolume: nil, time: nil)
            ]
            monthError = false
            return
        }
        #endif
        do {
            let result = try await MarketDataService.listedContracts(for: productID)
            guard !Task.isCancelled else { return }
            months = result; monthError = false
        } catch { if !Task.isCancelled { monthError = true } }
    }
    @MainActor private func followChain(symbol: String) async {
        while !Task.isCancelled && activeCode == symbol && selected == nil {
            if rows.isEmpty { loading = true }
            do {
                try await MarketDataService.streamOptions(symbol: symbol) { incoming in
                    guard !Task.isCancelled, activeCode == symbol, selected == nil else { return }
                    rows = incoming; error = nil; loading = false
                }
            } catch {
                guard !Task.isCancelled, activeCode == symbol, selected == nil else { return }
                loading = false
                // Existing HTTP refresh is retained only for a failed connection.
                await load()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    @MainActor private func followSpot(symbol: String) async {
        while !Task.isCancelled && activeCode == symbol && selected == nil {
            do {
                try await MarketDataService.streamContractQuote(symbol: symbol) { quote in
                    guard !Task.isCancelled, activeCode == symbol, selected == nil else { return }
                    last = quote.last
                }
            } catch {
                guard !Task.isCancelled, activeCode == symbol, selected == nil else { return }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    @MainActor private func load() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-option-grid-ui-test") {
            // Deliberately delay a new month's first response, so tests exercise
            // the real ordering of task startup before the option chain arrives.
            if rows.isEmpty {
                let symbol = activeCode
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard !Task.isCancelled, activeCode == symbol else { return }
            }
            // Stable identities and changing market values, no network or real orders.
            let tick = Double(Int(Date().timeIntervalSince1970) % 100)
            rows = ["PUT", "CALL"].flatMap { direction in
                (0..<120).map { i in
                    let strike = 1800 + i * 20
                    return MarketDataService.OptionQuote(code: activeCode + (direction == "PUT" ? "P" : "C") + String(strike),
                        side: direction, strike: Double(strike), last: Double(i) + 10, ask: Double(i) + 11,
                        bid: Double(i) + 9, volume: Double(i) + tick, interest: Double(i) + 200,
                        priceTick: 1, volumeMultiple: 10, settlement: Double(i) + 9)
                }
            }
            last = 3000
            return
        }
        #endif
        guard !loading else { return }
        let request = UUID(), symbol = activeCode
        loadID = request; loading = true
        defer { if loadID == request { loading = false } }
        do {
            let result = try await MarketDataService.options(for: symbol)
            guard !Task.isCancelled, loadID == request, activeCode == symbol else { return }
            rows = result; error = nil
            if let q = try? await MarketDataService.contractQuote(symbol: symbol), !Task.isCancelled, loadID == request, activeCode == symbol { last = q.last }
            if wantsGreeks { await loadGreeks(symbol: symbol, direction: side) }
        } catch { if !Task.isCancelled, loadID == request, activeCode == symbol { self.error = "行情更新失败，请重试" } }
    }
}


private struct OptionGridRow {
    let quote: MarketDataService.OptionQuote
    let numbers: [Double?]
    let text: [String]
}

// Resolve the same existing theme roles once per SwiftUI data update.
private struct OptionGridColors {
    let background = UIColor(MarketPalette.background)
    let raised = UIColor(MarketPalette.raised)
    let ink = UIColor(MarketPalette.ink)
    let muted = UIColor(MarketPalette.muted)
    let up = UIColor(MarketPalette.up)
    let down = UIColor(MarketPalette.down)
    let countdown = UIColor(MarketPalette.countdown)
    let divider = UIColor(MarketPalette.divider)

    func movement(_ value: Double?) -> UIColor {
        guard let value else { return muted }
        return value > 0 ? up : value < 0 ? down : muted
    }
}

// One native two-axis scroll surface. Only visible grid items are enumerated.
// Row zero and column zero follow the content offset independently.
private final class OptionGridLayout: UICollectionViewLayout {
    static let strikeWidth: CGFloat = 54
    static let headerHeight: CGFloat = 32
    static let rowHeight: CGFloat = 44
    let columns: Int
    init(columns: Int) { self.columns = columns; super.init() }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    var columnWidth: CGFloat {
        max(58, ((collectionView?.bounds.width ?? 0) - Self.strikeWidth) / 4)
    }
    var rowCount: Int {
        guard let cv = collectionView, cv.numberOfSections > 0 else { return 0 }
        return cv.numberOfItems(inSection: 0) / columns
    }
    override var collectionViewContentSize: CGSize {
        CGSize(width: Self.strikeWidth + CGFloat(columns-1)*columnWidth,
               height: Self.headerHeight + CGFloat(max(0,rowCount-1))*Self.rowHeight)
    }
    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let cv = collectionView, indexPath.section == 0, indexPath.item >= 0,
              indexPath.item < rowCount*columns else { return nil }
        let r = indexPath.item / columns, c = indexPath.item % columns
        let attr = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        let x = c == 0 ? max(0,cv.bounds.minX) : Self.strikeWidth + CGFloat(c-1)*columnWidth
        let y = r == 0 ? max(0,cv.bounds.minY) : Self.headerHeight + CGFloat(r-1)*Self.rowHeight
        attr.frame = CGRect(x: x, y: y, width: c == 0 ? Self.strikeWidth : columnWidth,
                            height: r == 0 ? Self.headerHeight : Self.rowHeight)
        attr.zIndex = r == 0 && c == 0 ? 3 : c == 0 ? 2 : r == 0 ? 1 : 0
        return attr
    }
    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard rowCount > 0 else { return [] }
        let firstRow = max(1, Int(floor((rect.minY-Self.headerHeight)/Self.rowHeight))+1)
        let lastRow = min(rowCount-1, Int(floor((rect.maxY-Self.headerHeight)/Self.rowHeight))+1)
        let firstCol = max(1, Int(floor((rect.minX-Self.strikeWidth)/columnWidth))+1)
        let lastCol = min(columns-1, Int(floor((rect.maxX-Self.strikeWidth)/columnWidth))+1)
        var rs = [0], cs = [0]
        if firstRow <= lastRow { rs.append(contentsOf: firstRow...lastRow) }
        if firstCol <= lastCol { cs.append(contentsOf: firstCol...lastCol) }
        return rs.flatMap { r in
            cs.compactMap { c in
                guard let a = layoutAttributesForItem(at: IndexPath(item:r*columns+c,section:0)),
                      a.frame.intersects(rect) else { return nil }
                return a
            }
        }
    }
}

private final class OptionGridCell: UICollectionViewCell {
    static let reuse = "OptionGridCell"
    private let label = UILabel()
    private let divider = UIView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.numberOfLines = 1
        label.isAccessibilityElement = false
        contentView.addSubview(label)
        contentView.addSubview(divider)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
        divider.frame = CGRect(x:0,y:max(0,bounds.height-1),width:bounds.width,height:1)
    }
    func render(text: String, id: String, color: UIColor, fill: UIColor, rule: UIColor,
                header: Bool, strike: Bool, sorted: Bool) {
        if label.text != text { label.text = text }
        label.font = header ? UIFont.systemFont(ofSize:12,weight:strike ? .semibold : .regular)
            : UIFont.monospacedDigitSystemFont(ofSize:strike ? 14 : 13,weight:strike ? .semibold : .regular)
        label.textColor = color
        contentView.backgroundColor = fill
        divider.backgroundColor = rule
        divider.isHidden = header
        accessibilityIdentifier = id
        accessibilityLabel = text
        accessibilityTraits = sorted ? [.button,.selected] : .button
    }
}

private struct OptionChainGrid: UIViewRepresentable {
    let rows: [OptionGridRow]
    let headings: [String]
    let sort: Int
    let descending: Bool
    let nearest: Double?
    let symbol: String
    let side: String
    let quoteColumnCount: Int
    let colors: OptionGridColors
    let changeSort: (Int) -> Void
    let select: (MarketDataService.OptionQuote) -> Void
    let refresh: () async -> Void
    let greekVisibility: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UICollectionView {
        let cv = UICollectionView(frame:.zero,collectionViewLayout:OptionGridLayout(columns:headings.count))
        cv.register(OptionGridCell.self,forCellWithReuseIdentifier:OptionGridCell.reuse)
        cv.dataSource = context.coordinator
        cv.delegate = context.coordinator
        cv.contentInsetAdjustmentBehavior = .never
        cv.alwaysBounceVertical = true
        cv.showsHorizontalScrollIndicator = false
        cv.showsVerticalScrollIndicator = true
        cv.isDirectionalLockEnabled = true
        cv.allowsMultipleSelection = false
        cv.accessibilityIdentifier = "option.grid"
        cv.backgroundColor = colors.background
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator,action:#selector(Coordinator.pull(_:)),for:.valueChanged)
        cv.refreshControl = refresh
        context.coordinator.view = cv
        return cv
    }
    func updateUIView(_ cv: UICollectionView, context: Context) {
        context.coordinator.update(self, in: cv)
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var parent: OptionChainGrid
        weak var view: UICollectionView?
        private var lastSymbol: String?
        private var lastSide: String?
        private var count = -1
        private var anchor: Double?
        private var pendingCenter = true
        private var reportedGreeks: Bool?
        private var generation = 0
        private var refreshing = false

        init(_ parent: OptionChainGrid) { self.parent = parent }
        func update(_ next: OptionChainGrid, in cv: UICollectionView) {
            let symbolChanged = lastSymbol != next.symbol
            let directionChanged = lastSide != next.side
            parent = next
            cv.backgroundColor = next.colors.background
            if symbolChanged || directionChanged {
                generation += 1
                reportedGreeks = nil
                pendingCenter = true
                if symbolChanged { anchor = nil }
                lastSymbol = next.symbol; lastSide = next.side
            }
            if count != next.rows.count || symbolChanged || directionChanged {
                count = next.rows.count
                let oldOffset = cv.contentOffset
                cv.reloadData()
                cv.collectionViewLayout.invalidateLayout()
                if !symbolChanged && !directionChanged {
                    cv.layoutIfNeeded()
                    let x = min(max(0,oldOffset.x),max(0,cv.contentSize.width-cv.bounds.width))
                    let y = min(max(0,oldOffset.y),max(0,cv.contentSize.height-cv.bounds.height))
                    if cv.contentOffset != CGPoint(x:x,y:y) { cv.setContentOffset(CGPoint(x:x,y:y),animated:false) }
                } else if cv.contentOffset.x != 0 {
                    cv.setContentOffset(CGPoint(x:0,y:cv.contentOffset.y),animated:false)
                }
            } else {
                // No reloadData, contentOffset write or layout invalidation on
                // periodic quote/Greeks refresh. Reconfigure only live cells.
                for case let cell as OptionGridCell in cv.visibleCells {
                    if let index = cv.indexPath(for:cell) { configure(cell, index) }
                }
            }
            if pendingCenter {
                centerWhenReady(cv)
            }
            reportVisibility(cv)
        }
        private func centerWhenReady(_ cv: UICollectionView) {
            guard pendingCenter, !parent.rows.isEmpty, anchor != nil || parent.nearest != nil else { return }
            let token = generation
            DispatchQueue.main.async { [weak self, weak cv] in
                guard let self, let cv, token == self.generation, self.pendingCenter,
                      cv.bounds.height > 0, cv.bounds.width > 0, !self.parent.rows.isEmpty else { return }
                cv.layoutIfNeeded()
                let target = self.anchor ?? self.parent.nearest
                self.anchor = target
                let index = target.flatMap { value in self.parent.rows.firstIndex { $0.quote.strike == value } }
                let maxY = max(0,cv.contentSize.height-cv.bounds.height)
                let y = index.map { min(maxY,max(0,OptionGridLayout.headerHeight + (CGFloat($0)+0.5)*OptionGridLayout.rowHeight - (cv.bounds.height+OptionGridLayout.headerHeight)/2)) } ?? 0
                cv.setContentOffset(CGPoint(x:0,y:y),animated:false)
                self.pendingCenter = false
                self.reportVisibility(cv)
            }
        }
        private func reportVisibility(_ cv: UICollectionView) {
            guard let layout = cv.collectionViewLayout as? OptionGridLayout, cv.bounds.width > 0 else { return }
            let visible = cv.contentOffset.x + cv.bounds.width > OptionGridLayout.strikeWidth + CGFloat(parent.quoteColumnCount)*layout.columnWidth
            guard reportedGreeks != visible else { return }
            reportedGreeks = visible
            let token = generation
            // UIKit scroll delegate must not mutate SwiftUI during updateUIView.
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation, self.reportedGreeks == visible else { return }
                self.parent.greekVisibility(visible)
            }
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if let cv = scrollView as? UICollectionView { reportVisibility(cv) }
        }
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            (parent.rows.count+1)*parent.headings.count
        }
        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier:OptionGridCell.reuse,for:indexPath) as! OptionGridCell
            configure(cell,indexPath)
            return cell
        }
        private func configure(_ cell: OptionGridCell, _ index: IndexPath) {
            let row = index.item / parent.headings.count, col = index.item % parent.headings.count
            let colors = parent.colors
            if row == 0 {
                let sorted = parent.sort == col
                let text = parent.headings[col] + (col > 0 && sorted ? (parent.descending ? "↓" : "↑") : "")
                cell.render(text:text,id:"option.header.\(col)",color:col == 0 ? colors.ink : colors.muted,
                    fill:col == 0 ? colors.raised : colors.background,rule:colors.divider,
                    header:true,strike:col == 0,sorted:sorted)
                return
            }
            guard parent.rows.indices.contains(row-1) else { return }
            let model = parent.rows[row-1]
            let color = col == 0 ? (model.quote.strike == parent.nearest ? colors.countdown : colors.ink)
                : (col == 2 || col == 5 ? colors.movement(model.numbers[col-1]) : colors.ink)
            cell.render(text:model.text[col],id:"option.cell.\(model.quote.code).\(col)",color:color,
                fill:col == 0 ? colors.raised : colors.background,rule:colors.divider,
                header:false,strike:col == 0,sorted:false)
        }
        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at:indexPath,animated:false)
            let row = indexPath.item / parent.headings.count, col = indexPath.item % parent.headings.count
            if row == 0 { parent.changeSort(col) }
            else if parent.rows.indices.contains(row-1) { parent.select(parent.rows[row-1].quote) }
        }
        @objc func pull(_ sender: UIRefreshControl) {
            guard !refreshing else { return }
            refreshing = true
            Task { @MainActor [weak self, weak sender] in
                guard let self else { sender?.endRefreshing(); return }
                await self.parent.refresh()
                self.refreshing = false
                sender?.endRefreshing()
            }
        }
    }
}

private struct OptionDetailView: View {
    @Environment(\.qihuiThemeRevision) private var themeRevision
    let underlying: String
    let name: String
    let initial: MarketDataService.OptionQuote
    let initialSpot: Double?
    @Environment(\.scenePhase) private var scenePhase
    @State private var quote: MarketDataService.OptionQuote?
    @State private var spot: Double?
    @State private var underlyingBars: [MarketBar] = []
    @State private var optionBars: [MarketBar] = []
    @State private var period = 1800
    @State private var selectedTime: Int64?
    @State private var selectedSource: String?
    @State private var error: String?
    @State private var trading = false
    private var q: MarketDataService.OptionQuote { quote ?? initial }
    private var put: Bool { q.side == "PUT" }
    private var label: String { (put ? "沽" : "购") + optionNumber(q.strike) }
    private var underlyingPrice: Double? { spot ?? initialSpot }
    private var intrinsic: Double? { underlyingPrice.map { max(0, put ? q.strike-$0 : $0-q.strike) } }
    var body: some View {
        let _ = themeRevision
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    metric("期权最新", optionNumber(q.last), color: MarketPalette.movement(q.settlement.flatMap { s in q.last.map { $0-s } }))
                    metric("标的价格", optionNumber(underlyingPrice))
                    metric("剩余期限", optionDays(q.expireEpoch), color: MarketPalette.countdown)
                }
                Divider()
                chartSection(name + " · 标的走势", symbol: underlying, bars: underlyingBars)
                Divider()
                chartSection(label + " · 期权走势", symbol: initial.code, bars: optionBars)
                HStack {
                    ForEach([60,300,900,1800,3600,86400], id: \.self) { p in
                        Button(p == 86400 ? "日线" : "\(p/60)分") { period = p }
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(period == p ? MarketPalette.accent : MarketPalette.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(MarketPalette.muted) }
                Divider()
                HStack { metric("行权价", optionNumber(q.strike)); metric("买一", optionNumber(q.bid)); metric("卖一", optionNumber(q.ask)) }
                HStack {
                    metric("内在价值", optionNumber(intrinsic))
                    metric("时间价值", optionNumber(intrinsic.flatMap { v in q.last.map { $0-v } }))
                    metric("到期盈亏平衡价", optionNumber(q.last.map { put ? q.strike-$0 : q.strike+$0 }))
                }
                Text("按最新权利金估算，未计手续费").font(.caption2).foregroundStyle(MarketPalette.muted)
            }.padding(12)
        }.background(MarketPalette.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { trading = true } label: {
                Text("交易").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
            }.buttonStyle(.borderedProminent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(MarketPalette.background)
        }
        .navigationTitle(name + " " + label).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $trading) {
            TradingCenterView(initialContract: q.paperContract(underlying: underlying, name: name), nativeDetailNavigation: true)
                .environment(\.qihuiInPageStack, true)
        }
        .task(id: "\(period)-\(scenePhase)") {
            guard scenePhase == .active else { return }
            underlyingBars = []; optionBars = []; selectedTime = nil; selectedSource = nil; error = nil
            let p = period
            // [用户截图取消] 两路K线直接订阅SDK事件，取消15秒轮询。
            async let u: Void = followBars(symbol: underlying, p: p, isUnderlying: true)
            async let o: Void = followBars(symbol: initial.code, p: p, isUnderlying: false)
            _ = await (u, o)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // [用户截图取消] 两路报价直接使用已有SSE，取消5秒轮询。
            async let q: Void = followOptionQuote()
            async let u: Void = followUnderlyingQuote()
            _ = await (q, u)
        }
    }
    @MainActor private func followBars(symbol: String, p: Int, isUnderlying: Bool) async {
        while !Task.isCancelled && period == p {
            do {
                try await MarketDataService.streamCandles(symbol: symbol, period: p, count: KlineStartupMerge.initialCount, delta: false) { frame in
                    guard !Task.isCancelled, period == p, let bars = frame.bars else { return }
                    if isUnderlying { underlyingBars = bars } else { optionBars = bars }
                    if !underlyingBars.isEmpty && !optionBars.isEmpty { error = nil }
                }
            } catch {
                guard !Task.isCancelled, period == p else { return }
                self.error = "部分K线暂不可用，请核对行情网关"
                // Failure-only connection recovery, same interval as the existing detail screen.
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    @MainActor private func followOptionQuote() async {
        while !Task.isCancelled {
            do {
                try await MarketDataService.streamOptionQuote(symbol: initial.code, underlying: underlying) { incoming in
                    guard !Task.isCancelled else { return }
                    quote = incoming
                }
            } catch {
                guard !Task.isCancelled else { return }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    @MainActor private func followUnderlyingQuote() async {
        while !Task.isCancelled {
            do {
                try await MarketDataService.streamContractQuote(symbol: underlying) { incoming in
                    guard !Task.isCancelled else { return }
                    spot = incoming.last
                }
            } catch {
                guard !Task.isCancelled else { return }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private func metric(_ title: String, _ value: String, color: Color = MarketPalette.ink) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(MarketPalette.muted)
            Text(value).font(.system(size: 19, weight: .semibold)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func chartSection(_ title: String, symbol: String, bars: [MarketBar]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if bars.isEmpty {
                Text("暂无K线 · 正在请求行情").font(.caption).foregroundStyle(MarketPalette.muted).frame(maxWidth: .infinity).frame(height: 155)
            } else {
                // [用户截图取消] 不截断52个时间点，Vela接收完整请求窗口。
                OptionVelaChart(symbol: symbol, period: period, bars: bars,
                    selectedTime: selectedTime, onSelection: { time in
                        if let time {
                            selectedSource = symbol
                            selectedTime = time
                        } else if selectedSource == symbol {
                            selectedSource = nil
                            selectedTime = nil
                        }
                    })
                    .frame(height: 155)
            }
            if let selectedTime, let bar = bars.first(where: { $0.time == selectedTime }) {
                Text("收 " + optionNumber(bar.close) + "  高 " + optionNumber(bar.high) + "  低 " + optionNumber(bar.low)).font(.caption2)
            }
        }
    }
}

/// Thin transport adapter. Vela owns all candles, scales and native selection.
private struct OptionVelaChart: View {
    @Environment(\.colorScheme) private var scheme
    var candleAppearance = CandleAppearanceStyle()
    var backgroundStyle = MarketBackgroundStyle()
    let symbol: String
    let period: Int
    let bars: [MarketBar]
    let selectedTime: Int64?
    let onSelection: (Int64?) -> Void
    @State private var error: String?
    private var payload: VelaPayload {
        let dark = scheme == .dark
        return .init(symbol: symbol, timeframe: period == 86400 ? "1D" : String(period/60),
            bars: bars, studies: [], tick: nil, multiplier: nil, dark: dark, hollow: candleAppearance.hollow,
            up: VelaColor.css(candleAppearance.up, dark: dark), down: VelaColor.css(candleAppearance.down, dark: dark),
            background: VelaColor.css(backgroundStyle.chart, dark: dark), drawingToolbar: false,
            hostAttribution: true, compactDetail: true, downHollow: candleAppearance.downHollow,
            linkedSelection: true)
    }
    var body: some View {
        VStack(spacing: 2) {
            VelaSurface(payload: payload, interactive: true, onCrosshair: onSelection,
                onError: { error = $0 }, onHistory: { _, _ in [] }, onSwipe: { _ in }, onApplied: { _, _ in },
                externalCrosshairTime: selectedTime.flatMap { t in bars.contains(where: { $0.time == t }) ? t : nil })
            if let error { Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(1) }
        }
    }
}
