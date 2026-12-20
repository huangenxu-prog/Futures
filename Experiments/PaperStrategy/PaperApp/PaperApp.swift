import SwiftUI
import Charts
import UIKit

private let base = Color(red: 0.06, green: 0.065, blue: 0.075)
private let panel = Color(red: 0.105, green: 0.115, blue: 0.130)
private let mint = Color(red: 0.22, green: 0.73, blue: 0.57)
private let vermilion = Color(red: 0.98, green: 0.29, blue: 0.34)
private let amber = Color(red: 0.91, green: 0.68, blue: 0.32)

@main struct QihuiPaperApp: App {
    var body: some Scene { WindowGroup { Shell().preferredColorScheme(.dark).tint(mint) } }
}

@MainActor private struct Shell: View {
    @StateObject private var m = PaperModel()
    var body: some View {
        TabView(selection: $m.tab) {
            StrategyPage(m: m).tabItem { Label("策略", systemImage: "checkmark.square") }.tag(0)
            HistoryPage(m: m).tabItem { Label("回测", systemImage: "clock.arrow.circlepath") }.tag(1)
            PaperPage(m: m).tabItem { Label("实盘", systemImage: "chart.bar.xaxis") }.tag(2)
        }
        .sheet(isPresented: $m.loginShowing) { Login(m: m) }
        .task(id: m.credentials.available) { if m.credentials.available { await m.refresh() } }
        .task(id: m.credentials.available && !m.requiresReauth) { await m.loadContractNames() }
        .onChange(of: m.loginShowing) { showing in
            if !showing { Task { await m.loadContractNames() } }
        }
    }
}

private struct Screen<Content: View, Action: View>: View {
    var title: String
    var dismissKeyboardOnScroll = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var action: () -> Action
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 14, content: content).padding(16) }
                .scrollDismissesKeyboard(dismissKeyboardOnScroll ? .interactively : .automatic)
                .background(base.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .navigationBarTrailing, content: action) }
                .toolbarBackground(base, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}
private struct Card<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.08)) }
    }
}
private struct Notice: View {
    let text: String
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
private struct MainButton: View {
    let title: String
    let run: () -> Void
    var body: some View {
        Button(action: run) { Text(title).font(.headline).frame(maxWidth: .infinity).padding(9) }
            .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
    }
}
private func yuan(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2))) + " 元" }
private func positiveColor(_ v: Double) -> Color { v > 0 ? vermilion : v < 0 ? mint : .white }
private func displayTime(_ v: String) -> String { String(v.prefix(16)).replacingOccurrences(of: "T", with: " ") }
private func actionName(_ v: String) -> String {
    switch v {
    case "target", "take_profit": return "止盈"
    case "stop", "stop_loss": return "止损"
    case "end": return "样本结束"
    case "entry", "open": return "开仓成交"
    case "exit", "close", "manual": return "平仓成交"
    default: return v
    }
}
private struct Login: View {
    @ObservedObject var m: PaperModel
    @State private var value = Credentials()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("期汇网页版") {
                    TextField("账号", text: $value.user).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("密码", text: $value.password).textContentType(.password)
                    Notice(text: "仅保存在这台 iPhone 的钥匙串，下次自动连接。")
                }
                Button("连接") { m.login(value) }.disabled(!value.available)
            }
            .onAppear { value = m.credentials }
            .navigationTitle("服务器连接").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

private struct StrategyPage: View {
    @ObservedObject var m: PaperModel
    @State private var editor: Rule?
    @State private var deleting: Rule?
    @State private var confirmingDelete = false
    var body: some View {
        Screen(title: "策略") {
            Notice(text: "一次只启用一套策略。启用不会开始成交。")
            if let a = m.active {
                Card {
                    HStack { Text(a.name).font(.title2.bold()); Spacer(); Label("已启用", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(mint) }
                    Notice(text: "收盘确认方向 · 用于历史回测和盘中运行")
                    HStack {
                        Button("去回测") { m.tab = 1 }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                        Spacer()
                        Button("停用") { m.changeActive(nil) }.buttonStyle(.bordered).disabled(m.paper?.canChangeRule == false || (m.paper == nil && m.paperError != nil))
                    }
                }
            }
            Text("策略库").font(.headline)
            ForEach(m.rules) { r in
                Card {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.name).font(.headline).lineLimit(1)
                            Notice(text: r.runnable ? "已验证 · 内置" : "Pine 草稿 · 尚未支持执行")
                        }
                        Spacer()
                        if r.runnable && r.id != m.activeID {
                            Button("启用") { m.changeActive(r.id) }.buttonStyle(.bordered)
                                .disabled(m.paper?.canChangeRule == false)
                        }
                        if !r.runnable {
                            Button("编辑") { editor = r }.buttonStyle(.bordered)
                            Button(role: .destructive) { deleting = r; confirmingDelete = true } label: {
                                Image(systemName: "trash").frame(minWidth: 32, minHeight: 32)
                                    .accessibilityLabel("删除草稿 " + r.name)
                            }.buttonStyle(.bordered)
                        }
                    }
                }
            }
        } action: {
            Button { editor = Rule(id: UUID().uuidString, name: "", pine: "") } label: { Label("新增", systemImage: "plus") }
        }
        .sheet(item: $editor) { rule in RuleEditor(rule: rule, m: m) }
        .alert("删除策略草稿？", isPresented: $confirmingDelete, presenting: deleting) { rule in
            Button("删除草稿", role: .destructive) { m.remove(rule); deleting = nil }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { rule in
            Text("仅删除本机的「" + rule.name + "」草稿，不影响当前策略或持仓。")
        }
    }
}
private struct RuleEditor: View {
    @State var rule: Rule
    @ObservedObject var m: PaperModel
    @Environment(\.dismiss) private var dismiss
    private var valid: Bool { !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !rule.pine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rule.pine.utf8.count <= 65536 }
    var body: some View {
        NavigationStack {
            Form {
                TextField("策略名称", text: $rule.name)
                Section("粘贴 Pine 代码") {
                    TextEditor(text: $rule.pine).font(.system(.body, design: .monospaced)).frame(minHeight: 230)
                    Notice(text: "此版先验证内置 BRT。外部代码只保存为草稿，不会执行或启用。")
                }
            }
            .navigationTitle("策略草稿").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { m.save(rule); dismiss() }.disabled(!valid) }
            }
        }
    }
}
private struct RecommendationPanel: View {
    @ObservedObject var model: PaperModel
    var current: OptimizationContext?
    var stop: Int?
    var target: Int?
    var mode: ExitMode?
    var run: () -> Void
    var apply: (Int, Int) -> Void
    @State private var detailRank: Int?
    @State private var rankingExpanded = true

    var body: some View {
        let showing = current != nil && current == model.optimizationConfig?.context && mode == model.rankMode
        let result = showing ? model.optimization : nil
        VStack(alignment: .leading, spacing: 7) {
            Button {
                if result != nil {
                    rankingExpanded.toggle()
                    if !rankingExpanded { detailRank = nil }
                } else {
                    run()
                }
            } label: {
                HStack {
                    Label(model.workingOptimization ? "正在测算…" :
                          (result == nil ? (mode == nil ? "旧版 53 组测算" : "排列组合测算") : (rankingExpanded ? "收起前 10" : "展开前 10")),
                          systemImage: "slider.horizontal.3")
                    Spacer()
                    if model.workingOptimization {
                        ProgressView().controlSize(.small)
                    } else if result != nil {
                        Image(systemName: rankingExpanded ? "chevron.up" : "chevron.down").font(.caption)
                    }
                }.frame(minHeight: 38)
            }
            .buttonStyle(.bordered)
            .disabled(model.workingOptimization || (result == nil && (model.active == nil || model.workingHistory || model.workingDistribution)))
            .contextMenu {
                if result != nil && model.active != nil && !model.workingHistory && !model.workingOptimization {
                    Button(action: run) { Label("重新测算", systemImage: "arrow.clockwise") }
                }
            }
            if showing, model.workingOptimization {
                ProgressView("已完成 \(model.gridCompleted)／\(model.gridTotal)", value: Double(model.gridCompleted), total: Double(model.gridTotal))
                    .font(.caption).tint(mint)
            }
            if showing, let error = model.optimizationError {
                Text(error).font(.footnote).foregroundStyle(amber)
            }
            if let result {
                if rankingExpanded {
                    Text("\(result.rows.count) 组排行 · 前 \(min(10, result.rows.count))" + (mode.map { " · " + $0.title } ?? "")).font(.subheadline.bold())
                    ranking(result)
                } else if let best = result.rows.first(where: { $0.rank == 1 }) {
                    Notice(text: "第 1 名 \(best.stop)／\(best.target) · 净 " + yuan(best.net) + " · 回撤 " + yuan(best.drawdown))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: model.workingOptimization) { loading in
                if loading { rankingExpanded = true; detailRank = nil }
            }
    }

    private func ranking(_ result: OptimizationResponse) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Notice(text: mode == nil ? "按全区间净盈亏排序 · 单手 · 回撤按平仓权益" : "按每边加一跳后净盈亏排序 · 单手 · 回撤按平仓权益")
            ForEach(result.rows.sorted { $0.rank < $1.rank }.prefix(10)) { row in
                rankRow(row, candidate: result.candidate)
            }
            if let selected = result.rows.first(where: { $0.rank > 10 && $0.stop == stop && $0.target == target }) {
                Notice(text: "当前参数第 \(selected.rank) 名 · 净 " + yuan(selected.net) + " · 回撤 " + yuan(selected.drawdown))
            }
            Divider()
            Text(result.reason).font(.footnote).fixedSize(horizontal: false, vertical: true)
            if mode == nil {
                Notice(text: "筛选 \(result.train_bars) 根 · 验证 \(result.validation_bars) 根 K 线")
            } else {
                Notice(text: "仅拟合期 · \(result.train_bars) 根 K 线 · 不作为样本外验证")
            }
            if let c = result.candidate,
               let match = result.rows.first(where: { $0.stop == c.stop && $0.target == c.target }) {
                if match.rank > 10 {
                    Notice(text: "通过验证的候选未进全区间前 10。")
                } else {
                    Notice(text: "验证净盈亏 " + yuan(c.validation_net) + " · 基准 " + yuan(c.baseline_net))
                    Notice(text: "验证回撤 " + yuan(c.validation_drawdown) + " · 平仓 \(c.validation_trades) 笔")
                }
            }
        }
    }

    private func rankRow(_ row: GridRow, candidate: OptimizationCandidate?) -> some View {
        let recommended = candidate?.stop == row.stop && candidate?.target == row.target
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Button {
                    apply(row.stop, row.target)
                    rankingExpanded = false
                    detailRank = nil
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("\(row.rank). 止损 \(row.stop) ／ 止盈 \(row.target)").font(.caption.bold())
                            if recommended { Text("建议").font(.caption2.bold()).foregroundStyle(mint) }
                            Spacer()
                            if row.stop == stop && row.target == target {
                                Image(systemName: "checkmark").foregroundStyle(mint).accessibilityLabel("当前参数")
                            }
                        }
                        HStack(spacing: 3) {
                            Text("净 " + yuan(row.net)).foregroundStyle(positiveColor(row.net))
                            Text("· 回撤 " + yuan(row.drawdown) + " · \(row.trades) 笔")
                        }
                    }.frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).font(.caption).monospacedDigit()
                    .accessibilityHint("填入这一组止盈止损，不运行回测")
                Button {
                    detailRank = detailRank == row.rank ? nil : row.rank
                } label: {
                    Image(systemName: detailRank == row.rank ? "chevron.up" : "chevron.down")
                        .font(.caption).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(detailRank == row.rank ? "收起第 \(row.rank) 名明细" : "展开第 \(row.rank) 名明细")
            }
            if detailRank == row.rank {
                Notice(text: "前段 " + yuan(row.early) + " · 后段 " + yuan(row.late) + "（按平仓时间）")
                Notice(text: "开平各加 1 跳成本：" + yuan(row.stress) + " · 路径差 " + yuan(row.pathdiff))
            }
            Divider()
        }
    }
}

private struct BacktestNumberField: UIViewRepresentable {
    @Binding var text: String
    let title: String
    let decimals: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = decimals ? .decimalPad : .numberPad
        field.textAlignment = .right
        field.borderStyle = .roundedRect
        field.backgroundColor = .tertiarySystemBackground
        field.font = .monospacedDigitSystemFont(ofSize: 17, weight: .medium)
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityLabel = title
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "完成", style: .done, target: context.coordinator, action: #selector(Coordinator.done))
        ]
        field.inputAccessoryView = bar
        context.coordinator.field = field
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.accessibilityLabel = title
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: BacktestNumberField
        weak var field: UITextField?
        init(_ parent: BacktestNumberField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        @objc func done() { field?.resignFirstResponder() }
        func textFieldDidBeginEditing(_ field: UITextField) {
            let existing = field.text
            DispatchQueue.main.async { [weak field] in
                guard let field, field.isFirstResponder, field.text == existing else { return }
                field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
            }
        }
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let next = ((field.text ?? "") as NSString).replacingCharacters(in: range, with: string)
            guard !parent.decimals else {
                let clean = next.replacingOccurrences(of: ",", with: ".")
                let parts = clean.split(separator: ".", omittingEmptySubsequences: false)
                return parts.count <= 2 && clean.count <= 7
                    && parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
                    && (parts.count < 2 || parts[1].count <= 2)
            }
            return next.count <= 4 && next.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}

@MainActor private struct BacktestDateRow: View {
    let title: String
    let text: String
    @Binding var selection: Date
    @State private var isOpen = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button(text) {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                isOpen = true
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(title + " " + text)
        }
        .sheet(isPresented: $isOpen) {
            BacktestMonthSheet(title: title, selected: selection) { day in
                selection = day
                isOpen = false
            } cancel: { isOpen = false }
            .presentationDetents([.height(460), .large])
            .presentationDragIndicator(.visible)
        }
    }
}

@MainActor private struct BacktestMonthSheet: View {
    let title: String
    let selected: Date
    let choose: (Date) -> Void
    let cancel: () -> Void
    @State private var visibleMonth: Date

    private static var cal: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.firstWeekday = 1
        return calendar
    }

    init(title: String, selected: Date, choose: @escaping (Date) -> Void, cancel: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.choose = choose
        self.cancel = cancel
        _visibleMonth = State(initialValue: Self.cal.dateInterval(of: .month, for: selected)?.start ?? selected)
    }

    private var monthTitle: String {
        let parts = Self.cal.dateComponents([.year, .month], from: visibleMonth)
        return "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月"
    }
    private var cells: [Date?] {
        let calendar = Self.cal
        let count = calendar.range(of: .day, in: .month, for: visibleMonth)?.count ?? 0
        let leading = (calendar.component(.weekday, from: visibleMonth) - calendar.firstWeekday + 7) % 7
        let trailing = (7 - (leading + count) % 7) % 7
        return Array<Date?>(repeating: nil, count: leading)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: visibleMonth) }
            + Array<Date?>(repeating: nil, count: trailing)
    }
    private func move(_ offset: Int) {
        if let next = Self.cal.date(byAdding: .month, value: offset, to: visibleMonth) {
            visibleMonth = next
        }
    }
    private func dateLabel(_ date: Date) -> String {
        let parts = Self.cal.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月 \(parts.day ?? 0) 日"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                HStack {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("取消", action: cancel).frame(minHeight: 44)
                }
                HStack {
                    Button { move(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("上个月")
                    Spacer()
                    Text(monthTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer()
                    Button { move(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }.accessibilityLabel("下个月")
                }.buttonStyle(.plain)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
                    ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { weekday in
                        Text(weekday).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    let days = cells
                    ForEach(days.indices, id: \.self) { i in
                        if let day = days[i] {
                            let isSelected = Self.cal.isDate(day, inSameDayAs: selected)
                            let isToday = Self.cal.isDateInToday(day)
                            Button { choose(day) } label: {
                                Text(String(Self.cal.component(.day, from: day)))
                                    .font(.body.monospacedDigit())
                                    .lineLimit(1).minimumScaleFactor(0.65)
                                    .foregroundStyle(isSelected ? Color.black : isToday ? mint : Color.primary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background {
                                        if isSelected { Circle().fill(mint).frame(width: 34, height: 34) }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(dateLabel(day))
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        } else {
                            Color.clear.frame(height: 44).accessibilityHidden(true)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 12)
        }
    }
}

private struct HistoryPage: View {
    @ObservedObject var m: PaperModel
    @State private var startOn = false
    @State private var endOn = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var stop = "30"
    @State private var target = "100"
    @State private var fee = "5"
    @State private var lots = "1"
    @State private var direction: TradeDirection = .both
    @State private var rankExitMode: ExitMode = .fixed
    @State private var backtestExitMode: ExitMode?
    @State private var appliedFitEnd: String?
    @State private var distributionExpanded = true
    @State private var legacyExpanded = false
    @State private var initialLotsLoaded = false
    @State private var inputError: String?
    @State private var path = 0
    @State private var chooser = false
    @State private var contract = ContractChoice.pvc
    @AppStorage("paper.backtest.sizing.v2") private var sizesData = Data()
    private struct Sizing: Codable { var stop: String; var target: String; var fee: String; var lots: String?; var direction: TradeDirection? }

    private func saveSizing() {
        var all = (try? JSONDecoder().decode([String:Sizing].self, from: sizesData)) ?? [:]
        all[contract.code] = Sizing(stop: stop, target: target, fee: fee, lots: lots, direction: direction)
        if let packed = try? JSONEncoder().encode(all) { sizesData = packed }
    }

    private func select(_ choice: ContractChoice, _: String) {
        if choice.code != contract.code {
            saveSizing()
            let previous = (try? JSONDecoder().decode([String:Sizing].self, from: sizesData))?[choice.code]
            stop = previous?.stop ?? (choice.code == "DCE.v2705" ? "30" : "")
            target = previous?.target ?? (choice.code == "DCE.v2705" ? "100" : "")
            fee = previous?.fee ?? (choice.code == "DCE.v2705" ? "5" : "")
            lots = previous?.lots ?? "1"
            direction = previous?.direction ?? .both
        }
        contract = choice
        inputError = nil
        chooser = false
    }

    private func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    private var settings: Settings? {
        guard let stopTicks = Int(stop), let targetTicks = Int(target),
              (1...1000).contains(stopTicks), (1...1000).contains(targetTicks),
              let quantity = Int(lots), (1...1000).contains(quantity),
              let feeAmount = Double(fee.replacingOccurrences(of: ",", with: ".")),
              (0...1000).contains(feeAmount) else { return nil }
        return Settings(symbol: contract.code, start: startOn ? day(start) : nil, end: endOn ? day(end) : nil, stop: stopTicks, target: targetTicks, fee: feeAmount, lots: quantity, direction: direction, exit_mode: backtestExitMode)
    }
    private var optimizationContext: OptimizationContext? {
        guard let paid = Double(fee.replacingOccurrences(of: ",", with: ".")),
              paid.isFinite, (0...1000).contains(paid) else { return nil }
        return OptimizationContext(symbol: contract.code, direction: direction, fee: paid,
            start: startOn ? day(start) : nil, end: endOn ? day(end) : nil)
    }
    private var optimizationRequest: OptimizationRequest? {
        guard let context = optimizationContext else { return nil }
        let s = Int(stop.trimmingCharacters(in: .whitespacesAndNewlines))
        let t = Int(target.trimmingCharacters(in: .whitespacesAndNewlines))
        let valid = s.map { (1...1000).contains($0) } == true
            && t.map { (1...1000).contains($0) } == true
        return OptimizationRequest(symbol: context.symbol, direction: context.direction, fee: context.fee,
            start: context.start, end: context.end, stop: valid ? s : nil, target: valid ? t : nil)
    }
    private var matchingDistribution: TickDistribution? {
        guard let context = optimizationContext, context == m.distributionContext else { return nil }
        return m.distribution
    }
    private var canMeasureDistribution: Bool {
        m.active != nil && !m.workingHistory && !m.workingDistribution && !m.workingOptimization
    }
    private var distributionButtonTitle: String {
        if m.workingDistribution { return "正在统计跳数…" }
        if matchingDistribution == nil { return "测试跳数分布" }
        return distributionExpanded ? "收起跳数分布" : "展开跳数分布"
    }
    private func tapDistribution() {
        dismissKeyboard()
        guard var request = optimizationRequest else { inputError = "请输入有效手续费。"; return }
        request.end = nil
        guard let current = optimizationContext else { return }
        inputError = nil
        distributionExpanded = true
        Task { await m.measureDistribution(request, displayContext: current) }
    }
    private func tapOptimize(_ mode: ExitMode? = nil) {
        dismissKeyboard()
        guard let request = optimizationRequest else {
            inputError = "请输入有效手续费，再测止盈止损。"
            return
        }
        inputError = nil
        Task { await m.optimize(request, exitMode: mode) }
    }
    private var resultMatches: Bool {
        guard !m.rankingFillNeedsBacktest, let settings, let historical = m.historyConfig else { return false }
        return settings == historical
    }
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    private func startBacktest() {
        dismissKeyboard()
        guard let settings else {
            inputError = "请填入 1–1000 整数手，以及有效的止损、止盈和手续费。"
            return
        }
        if backtestExitMode != nil, let fitEnd = appliedFitEnd,
           settings.start.map({ $0 > fitEnd }) != true {
            inputError = "请指定晚于分布结束日（\(fitEnd)）的回测开始日期，避免拿测参样本验证同一组参数。"
            return
        }
        inputError = nil
        path = 0
        saveSizing()
        Task { await m.backtest(settings) }
    }
    private func rankingPanel(mode: ExitMode?) -> some View {
        RecommendationPanel(model: m, current: optimizationContext,
            stop: Int(stop), target: Int(target), mode: mode, run: { tapOptimize(mode) }) { selectedStop, selectedTarget in
            guard let context = optimizationContext, context == m.optimizationConfig?.context,
                  m.rankMode == mode,
                  m.optimization?.rows.contains(where: { $0.stop == selectedStop && $0.target == selectedTarget }) == true else { return }
            if mode != nil && matchingDistribution == nil { return }
            stop = String(selectedStop)
            target = String(selectedTarget)
            backtestExitMode = mode
            appliedFitEnd = mode == nil ? nil : matchingDistribution.map { String($0.end.prefix(10)) }
            m.rankingFillNeedsBacktest = true
            saveSizing()
        }
    }
    var body: some View {
        Screen(title: "历史回测", dismissKeyboardOnScroll: true) {
            Card {
                Label(m.active?.name ?? "先在策略页启用一套策略", systemImage: "checkmark.circle").font(.headline)
                Notice(text: "回测只使用当前启用策略，不在这里切换。")
            }
            Card {
                Text("回测参数").font(.headline)
                Button {
                    dismissKeyboard()
                    if m.credentials.available && !m.requiresReauth { chooser = true }
                    else { m.loginShowing = true }
                } label: {
                    HStack {
                        Text("合约")
                        Spacer()
                        Text(m.contractTitle(contract.code)).foregroundStyle(mint)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Notice(text: "15 分钟 · 1 跳 = " + yuan(contract.priceTick * contract.volumeMultiple) + "／手（未计费用）")
                Notice(text: "日期不填则使用可用历史区间。")
                Toggle("指定开始日期", isOn: $startOn)
                if startOn { BacktestDateRow(title: "开始日期", text: day(start), selection: $start) }
                Toggle("指定结束日期", isOn: $endOn)
                if endOn { BacktestDateRow(title: "结束日期", text: day(end), selection: $end) }
                Picker("交易方向", selection: $direction) {
                    ForEach(TradeDirection.allCases) { value in Text(value.title).tag(value) }
                }.pickerStyle(.segmented).accessibilityLabel("交易方向")
                numeric("手数（1–1000）", value: $lots)
                numeric("止损（跳）", value: $stop)
                numeric("止盈（跳）", value: $target)
                numeric("手续费（元／手／边）", value: $fee, decimals: true)
                Button {
                    if matchingDistribution == nil { tapDistribution() }
                    else { distributionExpanded.toggle() }
                } label: {
                    Label(distributionButtonTitle, systemImage: matchingDistribution == nil ? "chart.bar" :
                          (distributionExpanded ? "chevron.up" : "chevron.down"))
                }.buttonStyle(.borderedProminent).disabled(matchingDistribution == nil && !canMeasureDistribution)
                if optimizationContext != nil && optimizationContext == m.distributionContext, let error = m.distributionError {
                    Notice(text: error)
                }
                if let fit = matchingDistribution {
                    Notice(text: "跳数分布 · \(fit.start) 至 \(fit.end) · \(fit.sample_count) 个样本")
                    if distributionExpanded {
                        HStack { Text("到达跳数"); Spacer(); Text("顺向"); Spacer(); Text("逆向") }.font(.caption.bold())
                        ForEach(fit.rows.sorted { $0.ticks < $1.ticks }) { row in
                            let total = max(1, fit.sample_count)
                            HStack {
                                Text("≥ \(row.ticks) 跳")
                                Spacer()
                                Text("\(row.favorable)／\(total) · \(row.favorable * 100 / total)%")
                                Spacer()
                                Text("\(row.adverse)／\(total) · \(row.adverse * 100 / total)%")
                            }.font(.caption).monospacedDigit()
                        }
                        Notice(text: "统计曾达到的比例，不代表在触及止损前也能到达。")
                        Button("重新测算", action: tapDistribution)
                            .font(.footnote).disabled(!canMeasureDistribution)
                    }
                    Picker("组合退出模式", selection: $rankExitMode) {
                        ForEach(ExitMode.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                        .onChange(of: rankExitMode) { _ in m.clearRanking() }
                    rankingPanel(mode: rankExitMode)
                }
                DisclosureGroup("旧版手动测算", isExpanded: $legacyExpanded) {
                    rankingPanel(mode: nil)
                }
                if let mode = backtestExitMode {
                    Notice(text: "当前回测退出方式：\(mode.title)")
                    if let fitEnd = appliedFitEnd { Notice(text: "参数已填入。开始日期须晚于 \(fitEnd)；改日期后已填参数会保留。") }
                    Button("恢复旧版回测模式") { backtestExitMode = nil; appliedFitEnd = nil }
                        .buttonStyle(.bordered)
                }
                if let e = inputError ?? m.historyError { Text(e).font(.footnote).foregroundStyle(amber) }
                MainButton(title: m.workingHistory ? "回测中…" : "开始回测") { startBacktest() }
                    .disabled(m.active == nil || m.workingHistory || m.workingOptimization || m.workingDistribution)
            }
            if let output = m.history, !output.results.isEmpty {
                let result = output.results[min(path, output.results.count - 1)]
                Card {
                    HStack { Text(resultMatches ? "回测结果" : "上次回测").font(.headline); Spacer(); Notice(text: "\(m.contractTitle(output.symbol)) · \(output.effectiveDirection.title) · \(m.historyConfig?.lots ?? 1) 手 · \(output.bars) 根") }
                    Text(yuan(result.net_CNY)).font(.title.bold()).monospacedDigit().foregroundStyle(positiveColor(result.net_CNY))
                    if !result.trades.isEmpty {
                        let curve = result.trades.reduce(into: [0.0]) { $0.append(($0.last ?? 0) + $1.net) }
                        Chart(curve.indices, id: \.self) { i in
                            LineMark(x: .value("成交", i), y: .value("净盈亏", curve[i]))
                                .foregroundStyle(mint)
                        }.chartXAxis(.hidden).frame(height: 105)
                        .accessibilityLabel("平仓累计净盈亏")
                    }
                    HStack { Text("平仓 \(result.closed) 笔"); Spacer(); Text("胜率 \(result.closed == 0 ? 0 : result.wins * 100 / result.closed)%"); Spacer(); Text("费用 " + yuan(result.fees_CNY)) }.font(.caption)
                    if output.results.count > 1 {
                        Picker("盘中路径", selection: $path) {
                            ForEach(output.results.indices, id: \.self) { i in Text(output.results[i].path == "O-L-H-C" ? "先低后高" : "先高后低").tag(i) }
                        }.pickerStyle(.segmented)
                    }
                    MainButton(title: "带到实盘") {
                        dismissKeyboard()
                        if let settings { m.transfer(settings) }
                    }
                    .disabled(!resultMatches || m.workingHistory || (backtestExitMode != nil && backtestExitMode != .reverse))
                    if backtestExitMode != nil && backtestExitMode != .reverse {
                        Notice(text: "此退出模式仅支持历史回测，不能带到实盘。")
                    }
                }
                Card {
                    Text("逐笔明细").font(.headline)
                    if result.trades.isEmpty { Notice(text: "这段行情没有完成平仓的交易。") }
                    ForEach(result.trades) { t in
                        Divider()
                        HStack { Text((t.sign == 1 ? "多 · " : "空 · ") + actionName(t.reason)); Spacer(); Text(yuan(t.net)).foregroundStyle(positiveColor(t.net)) }.font(.subheadline)
                        Notice(text: "\(displayTime(t.entry_time)) → \(displayTime(t.exit_time)) · \(t.entry.formatted()) → \(t.exit.formatted())")
                    }
                }
            }
        } action: { EmptyView() }
        .onChange(of: optimizationContext) { _ in m.clearDistribution() }
        .sheet(isPresented: $chooser) { ContractChooser(model: m, select: select) }
        .onAppear {
            guard !initialLotsLoaded else { return }
            initialLotsLoaded = true
            let prior = (try? JSONDecoder().decode([String:Sizing].self, from: sizesData))?[contract.code]
            lots = prior?.lots ?? "1"
            direction = prior?.direction ?? .both
        }
    }
    private func numeric(_ title: String, value: Binding<String>, decimals: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            BacktestNumberField(text: value, title: title, decimals: decimals).frame(width: 106, height: 44)
        }
    }
}

private struct ContractChooser: View {
    @ObservedObject var model: PaperModel
    let select: (ContractChoice, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [ProductChoice] = []
    @State private var matches: [ContractChoice] = []
    @State private var product: ProductChoice?
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?
    @State private var revision = 0
    var body: some View {
        NavigationStack {
            List {
                if busy { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(amber) }
                if let product {
                    Button("返回品种列表") { revision += 1; busy = false; error = nil; self.product = nil; matches = [] }
                    ForEach(matches) { row in
                        Button {
                            select(row, product.name)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(product.name + row.month).font(.headline)
                                Notice(text: row.code + " · 每跳 " + yuan(row.priceTick * row.volumeMultiple))
                            }
                        }
                    }
                    if matches.isEmpty && !busy && error == nil { Notice(text: "该品种没有可回测的交割合约。") }
                } else {
                    ForEach(rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }) { row in
                        Button {
                            product = row
                            matches = []
                            revision += 1
                            let token = revision
                            Task { await loadContracts(row, token: token) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(row.name)
                                Notice(text: row.id)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索品种或代码")
            .navigationTitle(product?.name ?? "选择合约")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task {
                busy = true; error = nil
                do { rows = try await model.products() }
                catch { self.error = "合约目录暂不可用，旧版服务仍可回测 PVC2705。" }
                busy = false
            }
        }
    }
    private func loadContracts(_ value: ProductChoice, token: Int) async {
        busy = true; error = nil
        do {
            let result = try await model.contracts(value)
            guard token == revision else { return }
            matches = result
        } catch {
            guard token == revision else { return }
            self.error = "未取到这个品种的合约规格。"
        }
        busy = false
    }
}

private struct PaperPage: View {
    @ObservedObject var m: PaperModel
    @State private var stopping = false
    @State private var stoppingSymbol: String?
    @State private var selectedManual: PaperPosition?
    @State private var closingManual = false
    @State private var removingTermination: TerminatedPlan?
    @State private var confirmingTerminationRemoval = false
    private func status(_ raw: String) -> String {
        switch raw { case "running": return "运行中"; case "paused": return "已暂停"; case "terminating": return "撤单确认中"; default: return "已停止" }
    }
    @ViewBuilder private func oldPosition(_ holding: PaperPosition) -> some View {
        Notice(text: "\(holding.side == "long" ? "多" : "空") \(holding.lots) 手 · 均价 \(holding.entry_price.formatted())")
        if holding.manual {
            Button("手动平仓") { selectedManual = holding; closingManual = true }
                .buttonStyle(.bordered).disabled(m.workingPaper)
        }
    }
    var body: some View {
        Screen(title: "实盘") {
            ForEach(m.drafts) { d in
                Card {
                    Label("待启动 · " + m.contractTitle(d.symbol), systemImage: "clock").font(.headline)
                    Notice(text: "\(d.strategy_name) · \(d.lots) 手 · \(d.period / 60) 分钟 · 止损 \(d.stop_ticks) 跳 / 止盈 \(d.target_ticks) 跳")
                    Notice(text: "交易方向：\(d.effectiveDirection.title)")
                    Notice(text: "仅带入回测参数，未启动。")
                    if m.paper?.supportsDirection(d.effectiveDirection) == false {
                        Text("运行服务暂不支持这个交易方向").font(.footnote).foregroundStyle(amber)
                    }
                    if m.paper?.cannotAddContract(d.symbol) == true {
                        Text("已达上限：10 个合约").font(.footnote).foregroundStyle(amber)
                    }
                    HStack {
                        Button("启动") { Task { await m.startContract(d) } }
                            .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                            .disabled(m.workingPaper || m.paper == nil || m.paper?.isStarted(d.symbol) == true || m.paper?.supportsDirection(d.effectiveDirection) == false)
                        Button("移除待启动合约") { m.drafts.removeAll { $0.symbol == d.symbol } }
                            .font(.caption).disabled(m.workingPaper)
                    }
                }
            }
            if let s = m.paper {
                Card {
                    HStack { Text(m.active?.name ?? "未启用策略").font(.headline); Spacer(); Text(status(s.status)).font(.caption.bold()).foregroundStyle(s.status == "running" ? mint : amber) }
                    Notice(text: s.market_status == "ready" ? "行情已就绪" : s.market_status == "stale" ? "行情已过期，禁止新开仓" : "等待有效行情，不会补单")

                }
                Card {
                    Text("累计净盈亏").font(.headline)
                    Text(yuan(s.net_pnl)).font(.largeTitle.bold()).monospacedDigit().foregroundStyle(positiveColor(s.net_pnl))
                    HStack { Text("平仓 \(s.closed) 笔"); Spacer(); Text("胜率 \(s.closed == 0 ? 0 : s.wins * 100 / s.closed)%"); Spacer(); Text("费用 " + yuan(s.fees)) }.font(.caption)
                }
                Text("运行合约").font(.headline)
                if s.plans.isEmpty && s.positions.isEmpty { Notice(text: "还没有运行合约。回测后可带入参数。") }
                ForEach(s.plans) { p in
                    let holding = s.positions.first { $0.symbol == p.symbol }
                    Card {
                        HStack { Text(m.contractTitle(p.symbol)).font(.headline); Spacer(); Text(holding?.manual == true ? "待手动处理" : holding != nil ? "持仓中" : "空仓").font(.caption).foregroundStyle(holding?.manual == true ? amber : mint) }
                        Notice(text: "\(p.period / 60) 分钟 · \(p.lots) 手 · 止损 \(p.stop_ticks) 跳 / 止盈 \(p.target_ticks) 跳")
                        Notice(text: "交易方向：\(p.effectiveDirection.title)")
                        if !s.supportsDirection(p.effectiveDirection) { Text("运行服务暂不支持这个交易方向").font(.footnote).foregroundStyle(amber) }
                        if s.isPaused(p.symbol) { Notice(text: "已暂停开仓") }
                        if p.enabled && s.isStarted(p.symbol) {
                            HStack {
                                Button(s.isPaused(p.symbol) ? "继续" : "暂停") {
                                    Task { await m.contractCommand(s.isPaused(p.symbol) ? "resume-contract" : "pause-contract", symbol: p.symbol) }
                                }.buttonStyle(.bordered).disabled(s.isPaused(p.symbol) && !s.supportsDirection(p.effectiveDirection))
                                Button("终止", role: .destructive) { stoppingSymbol = p.symbol; stopping = true }
                                    .buttonStyle(.bordered)
                            }.disabled(m.workingPaper)
                        } else if holding == nil {
                            HStack {
                                Button("启动") { Task { await m.startContract(p) } }
                                    .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                                    .disabled(!p.enabled || m.active == nil || !s.supportsDirection(p.effectiveDirection) || m.drafts.contains { $0.symbol == p.symbol })
                                Button("移除合约") { Task { await m.contractCommand("remove-contract", symbol: p.symbol) } }.buttonStyle(.bordered)
                            }.disabled(m.workingPaper)
                        }
                        if let h = holding {
                            Notice(text: "\(h.side == "long" ? "多" : "空") \(h.lots) 手 · 均价 \(h.entry_price.formatted())")
                            if h.manual {
                                Button("手动平仓") { selectedManual = h; closingManual = true }.buttonStyle(.bordered).disabled(m.workingPaper)
                            }
                        }
                    }
                }
                let terminated = m.visibleTerminations(s.terminated_plans ?? [])
                let orphans = s.positions.filter { h in
                    !s.plans.contains { $0.symbol == h.symbol } && !terminated.contains { $0.symbol == h.symbol }
                }
                if !terminated.isEmpty {
                    Text("已终止合约").font(.headline)
                    ForEach(terminated) { plan in
                        Card {
                            HStack {
                                Text(m.contractTitle(plan.symbol)).font(.headline)
                                Spacer()
                                Button("移除", role: .destructive) {
                                    removingTermination = plan
                                    confirmingTerminationRemoval = true
                                }.buttonStyle(.bordered).controlSize(.small)
                            }
                            Notice(text: "\(plan.period / 60) 分钟 · \(plan.lots ?? 1) 手 · 止损 \(plan.stop_ticks) 跳 / 止盈 \(plan.target_ticks) 跳")
                            Notice(text: "交易方向：\(plan.effectiveDirection.title)")
                            if let holding = s.positions.first(where: { $0.symbol == plan.symbol }) {
                                oldPosition(holding)
                            }
                        }
                    }
                }
                if !orphans.isEmpty {
                    Text("待手动处理的旧仓").font(.headline)
                    ForEach(orphans) { h in
                        Card {
                            Text(m.contractTitle(h.symbol)).font(.headline)
                            oldPosition(h)
                        }
                    }
                }
                ClosedTradesCard(m: m, snapshot: s)
            } else {
                Card {
                    Text(m.workingPaper ? "正在查询状态…" : "未连接运行服务").font(.headline)
                    Notice(text: m.paperError ?? "连接期汇网页版账号后，可读取运行服务状态。")
                    Button(m.requiresReauth || !m.credentials.available ? "登录" : "重新读取") {
                        if m.requiresReauth || !m.credentials.available { m.loginShowing = true } else { Task { await m.refresh() } }
                    }.buttonStyle(.bordered).disabled(m.workingPaper)
                }
            }
            if m.paper != nil, let e = m.paperError { Text(e).font(.footnote).foregroundStyle(amber) }
        } action: { Button("刷新") { if m.credentials.available && !m.requiresReauth { Task { await m.refresh() } } else { m.loginShowing = true } }.disabled(m.workingPaper) }
        .task {
            while !Task.isCancelled {
                await m.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .alert(stoppingSymbol.map { "终止" + m.contractTitle($0) + "？" } ?? "终止合约？", isPresented: $stopping) {
            Button("终止并撤开仓挂单", role: .destructive) {
                let symbol = stoppingSymbol
                Task {
                    if let symbol { await m.contractCommand("terminate-contract", symbol: symbol) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只撤销此合约的开仓挂单，不自动平仓。不影响其他合约。")
        }
        .alert("无法启动合约", isPresented: $m.startIssueShowing) {
            Button("知道了", role: .cancel) {}
        } message: { Text(m.startIssue) }
        .alert("从已终止列表移除？", isPresented: $confirmingTerminationRemoval, presenting: removingTermination) { plan in
            Button("移除", role: .destructive) { m.hideTermination(plan); removingTermination = nil }
            Button("取消", role: .cancel) { removingTermination = nil }
        } message: { plan in
            Text(m.contractTitle(plan.symbol) + "仅从本机列表移除。成交、持仓和挂单不变；如果还有旧仓，仍可在「待手动处理的旧仓」查看。")
        }
        .alert("手动平仓", isPresented: $closingManual, presenting: selectedManual) { h in
            Button("确认平仓", role: .destructive) { Task { await m.manualClose(h.symbol) } }
            Button("取消", role: .cancel) {}
        } message: { h in Text(m.contractTitle(h.symbol) + " · " + String(h.lots) + " 手。只处理这笔独立成交记录。") }
    }
}

private struct ClosedTradesCard: View {
    @ObservedObject var m: PaperModel
    let snapshot: PaperSnapshot
    @State private var requested: String?
    @State private var page: ClosedTradePage?
    @State private var updated = UUID()
    @State private var loadingMore = false
    @State private var fallback = false
    @State private var error: String?

    private var recent: [PaperFill] { snapshot.fills.filter { $0.pnl != nil } }
    private var symbols: [String] {
        if fallback { return Set(recent.map(\.symbol)).sorted() }
        return page?.symbols ?? []
    }
    private var selected: String? { requested ?? (fallback ? recent.first?.symbol : page?.symbol) }
    private var rows: [PaperFill] {
        if fallback { return recent.filter { $0.symbol == selected } }
        guard page?.symbol == selected else { return [] }
        return page?.trades ?? []
    }
    private func closeTime(_ value: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: value) else { return displayTime(value) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
    var body: some View {
        Card {
            HStack {
                Text("平仓明细").font(.headline)
                Spacer()
                if let selected, !symbols.isEmpty {
                    Menu {
                        ForEach(symbols, id: \.self) { symbol in
                            Button(m.contractTitle(symbol)) { requested = symbol; updated = UUID() }
                        }
                    } label: {
                        Label(m.contractTitle(selected), systemImage: "chevron.down").font(.subheadline)
                    }
                }
            }
            if let error { Notice(text: error) }
            if fallback { Notice(text: "服务未升级，目前只显示最近的记录。") }
            if rows.isEmpty { Notice(text: page != nil || fallback ? "这个合约还没有平仓。" : "正在读取平仓明细…") }
            ForEach(rows) { fill in
                if let pnl = fill.pnl {
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(fill.kind == "manual" ? "手动平仓" : actionName(fill.kind))
                            Notice(text: closeTime(fill.time))
                        }
                        Spacer()
                        Text((pnl > 0 ? "+" : "") + yuan(pnl)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(positiveColor(pnl))
                    }
                }
            }
            if !fallback, let before = page?.next_before, let selected, page?.symbol == selected {
                Button(loadingMore ? "正在读取…" : "查看更多") {
                    Task { await more(selected, before) }
                }.disabled(loadingMore)
            }
        }
        .task(id: "\(snapshot.closed):\(updated.uuidString)") {
            error = nil
            do {
                let output = try await m.closedTrades(symbol: requested)
                if !Task.isCancelled { page = output; fallback = output == nil }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
    private func more(_ symbol: String, _ before: Int) async {
        let key = updated
        loadingMore = true
        defer { loadingMore = false }
        do {
            guard let output = try await m.closedTrades(symbol: symbol, before: before),
                  key == updated, page?.symbol == symbol, page?.next_before == before else { return }
            var merged = page ?? output
            let ids = Set(merged.trades.map(\.id))
            merged.trades.append(contentsOf: output.trades.filter { !ids.contains($0.id) })
            merged.next_before = output.next_before
            page = merged
        } catch {
            if key == updated { self.error = error.localizedDescription }
        }
    }
}
