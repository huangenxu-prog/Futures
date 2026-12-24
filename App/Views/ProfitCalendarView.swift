import SwiftUI

struct ProfitCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiThemeRevision) private var themeRevision
    let loadYear: @MainActor (Int) async throws -> ProfitCalendarResponse
    let loadDay: @MainActor (Int, String) async throws -> ProfitCalendarResponse
    let contractName: (String) -> String
    @State private var dayDetail: ProfitCalendarResponse?
    @State private var detailsFailed = false
    @State private var monthOffset = 0
    @State private var anchor = Date()
    @State private var selected: String?
    @State private var response: ProfitCalendarResponse?
    @State private var loading = false
    @State private var failed = false
    @State private var revision = 0
    private let purple = Color.purple
    private var calendar: Calendar { FinancialCalendarDates.calendar }
    private var bounds: (Date, Date) { FinancialCalendarDates.month(monthOffset, now: anchor) }
    private var year: Int { calendar.component(.year, from: bounds.0) }
    private var monthKey: String { String(FinancialCalendarDates.key(bounds.0).prefix(7)) }
    private var activeResponse: ProfitCalendarResponse? { response?.year == year ? response : nil }
    private var rows: [ProfitCalendarResponse.Day] { activeResponse?.records ?? [] }
    private var monthRows: [ProfitCalendarResponse.Day] { rows.filter { $0.trading_day.hasPrefix(monthKey + "-") } }
    private var monthly: ProfitCalendarTotals { .init(monthRows.filter(\.hasAmount)) }
    private var annual: ProfitCalendarTotals { .init(rows.filter(\.hasAmount)) }
    private var monthTitle: String {
        "\(year)年\(calendar.component(.month, from: bounds.0))月"
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 14) {
                    monthBar
                    overview
                    monthGrid
                    if let selected { closeDetails(selected) }
                    monthlyCard
                    status
                }.padding(.horizontal, 14).padding(.vertical, 12)
            }.refreshable { await load() }
        }
        .foregroundStyle(MarketPalette.ink)
        .background(MarketPalette.background.ignoresSafeArea())
        .gesture(QihuiPageEdgeBack(onBack: { dismiss() }))
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(year)/\(revision)") { await load() }
        .task(id: "\(selected ?? "")/\(revision)") {
            guard let day = selected else { return }
            dayDetail = nil
            detailsFailed = false
            do {
                let detail = try await loadDay(year, day)
                guard !Task.isCancelled, selected == day, detail.detail_day == day else { return }
                dayDetail = detail
            } catch {
                if !Task.isCancelled, selected == day { detailsFailed = true }
            }
        }
        .onChange(of: monthOffset) { _, _ in selected = nil }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(MarketPalette.raised, in: Circle())
            }.accessibilityLabel("返回")
            Spacer()
            Text("盈亏日历").font(.system(size: 20, weight: .semibold))
            Spacer()
            Button { revision += 1 } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 19))
                    .frame(width: 44, height: 44)
                    .background(MarketPalette.raised, in: Circle())
            }.accessibilityLabel("刷新盈亏记录")
        }.buttonStyle(.plain).padding(.horizontal, 16)
    }

    private var monthBar: some View {
        HStack(spacing: 16) {
            Button { monthOffset -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36)
            }.accessibilityLabel("上一月").disabled(monthOffset <= -360)
            Menu {
                ForEach(0..<12, id: \.self) { m in
                    Button("\(m+1)月") {
                        let current = calendar.component(.month, from: bounds.0)
                        monthOffset += m+1-current
                        monthOffset = min(0, max(-360, monthOffset))
                    }
                }
                Button("返回本月") { monthOffset = 0 }
            } label: {
                HStack(spacing: 5) {
                    Text(monthTitle).font(.system(size: 18, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 10))
                }
            }
            Button { monthOffset += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36)
            }.accessibilityLabel("下一月").disabled(monthOffset >= 0)
        }.buttonStyle(.plain).padding(.horizontal, 10)
            .background(MarketPalette.raised, in: Capsule())
    }

    private func color(_ value: Int64) -> Color {
        value > 0 ? MarketPalette.up : value < 0 ? MarketPalette.down : MarketPalette.muted
    }
    private func amount(_ value: Int64, known: Bool) -> String {
        known ? ProfitCalendarTotals.amount(value) : "—"
    }
    private func card<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content().padding(12)
            .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(purple.opacity(0.18), lineWidth: 0.7))
    }

    private var overview: some View {
        card {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    summaryMetric("本月盈亏", total: monthly, icon: "chart.bar.xaxis")
                    Divider().frame(height: 46)
                    summaryMetric(monthOffset == 0 || year == calendar.component(.year, from: anchor) ? "本年盈亏" : "\(year)年盈亏", total: annual, icon: "calendar")
                }
                Divider()
                HStack(spacing: 6) {
                    countMetric("盈利天数", count: monthly.wins, tint: MarketPalette.up, icon: "arrow.up.right")
                    Divider().frame(height: 38)
                    countMetric("亏损天数", count: monthly.losses, tint: MarketPalette.down, icon: "arrow.down.right")
                    Divider().frame(height: 38)
                    countMetric("持平天数", count: monthly.flat, tint: MarketPalette.muted, icon: "minus")
                }
            }
        }
    }
    private func summaryMetric(_ title: String, total: ProfitCalendarTotals, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 21)).foregroundStyle(purple)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 12)).foregroundStyle(MarketPalette.muted)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(amount(total.net, known: total.recordedCount > 0))
                    .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(color(total.net)).lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func countMetric(_ title: String, count: Int, tint: Color, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint).frame(width: 25, height: 25)
                .background(tint.opacity(0.13), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 11)).foregroundStyle(MarketPalette.muted).lineLimit(1)
                Text(monthly.recordedCount > 0 ? "\(count) 天" : "—")
                    .font(.system(size: 15, weight: .medium)).monospacedDigit()
            }
        }.frame(maxWidth: .infinity)
    }

    private var monthGrid: some View {
        let count = calendar.range(of: .day, in: .month, for: bounds.0)?.count ?? 0
        let pad = (calendar.component(.weekday, from: bounds.0)+5)%7
        let lookup = Dictionary(monthRows.map { ($0.trading_day,$0) }, uniquingKeysWith: { a,_ in a })
        return card {
            VStack(spacing: 9) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(["周一","周二","周三","周四","周五","周六","周日"], id: \.self) {
                        Text($0).font(.system(size: 11)).foregroundStyle(MarketPalette.muted)
                    }
                    ForEach(0..<(pad+count), id: \.self) { index in
                        if index < pad {
                            Color.clear.frame(height: 52)
                        } else {
                            let n = index-pad+1
                            let key = FinancialCalendarDates.key(FinancialCalendarDates.adding(n-1, to: bounds.0))
                            dayCell(n, key: key, row: lookup[key])
                        }
                    }
                }
                if let selected, let record = lookup[selected] {
                    HStack {
                        Text(record.trading_day).font(.system(size: 12))
                        Spacer()
                        Text(record.hasAmount ? ProfitCalendarTotals.amount(record.net_cents) : "—").monospacedDigit()
                            .foregroundStyle(color(record.net_cents))
                        Text(record.closeNote.isEmpty ? "平仓成交" : record.closeNote).font(.system(size: 10))
                            .foregroundStyle(MarketPalette.muted)
                    }.font(.system(size: 14)).padding(.top, 5)
                }
            }
        }
    }
    private func fillTime(_ time: Int64) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: Date(timeIntervalSince1970: Double(time)))
    }

    private func closeDetails(_ day: String) -> some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("平仓明细 · " + day).font(.subheadline.weight(.semibold))
                if detailsFailed {
                    Text("明细暂不可用").font(.caption)
                } else if dayDetail?.detail_day != day {
                    ProgressView().controlSize(.small)
                } else if let rows = dayDetail?.details, !rows.isEmpty {
                    ForEach(rows) { fill in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(fillTime(fill.time)).monospacedDigit()
                                Text(contractName(fill.symbol) + (fill.side == "long" ? " 平多" : " 平空"))
                                Text("\(fill.quantity) 手")
                                Spacer()
                                Text(fill.net_cents.map { ProfitCalendarTotals.amount($0) + " 元" } ?? "成本缺失")
                                    .foregroundStyle(fill.net_cents.map { color($0) } ?? MarketPalette.muted)
                            }
                            HStack {
                                Text("成本 " + (fill.open_cost.flatMap { Double($0) }.map { $0.formatted(.number.precision(.fractionLength(0...4))) } ?? "—"))
                                Text("成交 " + (fill.close_price.map { $0.formatted(.number.precision(.fractionLength(0...4))) } ?? "—"))
                                Spacer()
                                Text(fill.fee_cents.map { "手续费 " + ProfitCalendarTotals.amount($0) } ?? "手续费未扣")
                            }.foregroundStyle(MarketPalette.muted)
                        }.font(.caption)
                    }
                    if dayDetail?.details_truncated == true {
                        Text("仅显示最近 500 笔").font(.caption).foregroundStyle(MarketPalette.muted)
                    }
                } else {
                    Text("没有已记录的平仓成交").font(.caption).foregroundStyle(MarketPalette.muted)
                }
            }
        }
    }

    private func dayCell(_ n: Int, key: String, row: ProfitCalendarResponse.Day?) -> some View {
        let tint = row.flatMap { $0.hasAmount ? color($0.net_cents) : nil } ?? MarketPalette.muted
        let isToday = key == FinancialCalendarDates.key(anchor)
        let rest = activeResponse?.isTradingDay(key) == false
        return Button { selected = selected == key ? nil : key } label: {
            VStack(spacing: 3) {
                Text(String(n)).font(.system(size: 13, weight: .medium))
                Text(row.map { $0.hasAmount ? ProfitCalendarTotals.amount($0.net_cents) : "成本缺失" } ?? (rest ? "休市" : "—"))
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.48)
                Circle().fill(row?.closeNote.isEmpty == false ? purple : Color.clear).frame(width: 3, height: 3)
            }.frame(maxWidth: .infinity).frame(height: 52)
                .background(row == nil ? MarketPalette.background.opacity(0.55) : tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected == key || isToday ? purple : Color.clear, lineWidth: 1.2))
        }.buttonStyle(.plain)
            .accessibilityLabel(key + " " + (row.map { ($0.hasAmount ? ProfitCalendarTotals.amount($0.net_cents) : "—") + " " + $0.closeNote } ?? (rest ? "休市" : "无记录")))
    }

    private var monthlyCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "chart.bar.fill").foregroundStyle(purple)
                    Text("月度统计 · 平仓成交").font(.system(size: 16, weight: .semibold))
                }
                Divider()
                statRow("本月盈利", monthly.profit)
                Divider()
                statRow("本月亏损", monthly.loss)
                Divider()
                statRow("本月净盈亏", monthly.net)
                if monthRows.contains(where: { ($0.missing_count ?? 0) > 0 }) {
                    Text("有成交缺少成本，未计入合计").font(.caption).foregroundStyle(MarketPalette.muted)
                }
                if monthRows.contains(where: { ($0.fee_missing_count ?? 0) > 0 }) {
                    Text("部分手续费未扣").font(.caption).foregroundStyle(MarketPalette.muted)
                }
            }
        }
    }
    private func statRow(_ title: String, _ value: Int64) -> some View {
        HStack {
            Text(title).font(.system(size: 14))
            Spacer()
            Text(amount(value, known: monthly.recordedCount > 0))
                .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(color(value))
        }
    }
    private var status: some View {
        VStack(spacing: 5) {
            if loading { ProgressView().controlSize(.small) }
            if failed {
                Text("盈亏记录暂不可用，点击刷新重试").foregroundStyle(Color.orange)
            } else if activeResponse != nil && rows.isEmpty {
                Text("暂无已记录交易日")
            }
            if annual.provisional > 0 {
                Text("含暂记：本月 \(monthly.provisional) 天，本年 \(annual.provisional) 天")
                    .foregroundStyle(Color.orange)
                Text("紫点为暂记，尚未与正式结算单核对")
            }
            Text("仅汇总已记录日期 · 按实际平仓成交计盈亏")
            Text("不含完整期权权益变化 · — 表示未记录")
        }.font(.system(size: 11)).foregroundStyle(MarketPalette.muted).multilineTextAlignment(.center)
    }
    @MainActor private func load() async {
        let requested = year
        loading = true; failed = false
        defer { if requested == year && !Task.isCancelled { loading = false } }
        do {
            let result = try await loadYear(requested)
            guard !Task.isCancelled, requested == year else { return }
            response = result
        } catch {
            guard !Task.isCancelled, requested == year else { return }
            failed = true
            response = nil
        }
    }
}
