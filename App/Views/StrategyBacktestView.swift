import SwiftUI
import Charts

struct StrategyBacktestView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    @FocusState private var focusedField: String?
    private var backgroundStyle = MarketBackgroundStyle()
    let instruments: [FuturesInstrument]
    let favoriteIDs: [String]
    let mainCodes: [String:String]
    let formulas: [FormulaDefinition]
    @State private var productID = ""
    @State private var symbol = ""
    @State private var period = 1800
    @State private var strategyID = "default"
    @AppStorage("qihui.backtest.strategy-parameters.v1") private var savedParameters = Data()
    private struct StrategyParameters: Codable, Equatable {
        var risk: Double = 1000
        var target: Double = 2
        var protectProfit: Bool = true
        var customSource: String? = nil
        var longSignal: String? = nil
        var shortSignal: String? = nil
        var stopSeries: String? = nil
        var crossA: String? = nil
        var crossB: String? = nil
        var crossMode: Bool? = nil
        var reverse: Bool? = nil
        var reverseCross: Bool? = nil
        var capital: Double? = nil
        var contracts: Int? = nil
        var history: Int? = nil
        var sourceSnapshot: String? = nil
    }
    @State private var contracts: [MarketDataService.ContractQuote] = []
    @State private var loadingContracts = false
    @State private var contractError: String?
    @State private var showTrades = false
    private var chosen: MarketDataService.ContractQuote? { contracts.first { $0.code == symbol } }
    private var sortedProducts: [FuturesInstrument] {
        instruments.sorted {
            let a = favoriteIDs.firstIndex(of: $0.id) ?? Int.max
            let b = favoriteIDs.firstIndex(of: $1.id) ?? Int.max
            return a == b ? $0.name.localizedCompare($1.name) == .orderedAscending : a < b
        }
    }
    @State private var source = "//@version=6\nindicator(\"EMA20/50 cross\")\nfast = ta.ema(close,20)\nslow = ta.ema(close,50)\nplot(ta.crossover(fast,slow) ? 1 : 0, \"LONG\")\nplot(ta.crossunder(fast,slow) ? 1 : 0, \"SHORT\")"
    @State private var initial = 50_000.0
    @State private var lots = 1
    @State private var longSignal = ""
    @State private var shortSignal = ""
    @State private var stopSeries = ""
    @State private var crossA = ""
    @State private var crossB = ""
    @State private var crossMode = false
    @State private var reverse = false
    @State private var reverseCross = false
    private var mapped: Bool { strategyID != "default" && strategyID != "custom" }
    private func selectedDefinition(for id:String) -> FormulaDefinition? {
        formulas.first { $0.id.uuidString == id }
    }
    @State private var availableSignals:[FormulaSignalChoice]=[]
    @State private var signalDiscoveryError:String?
    private func selectedPine() throws -> FormulaDefinition {
        if mapped {
            guard let definition=selectedDefinition(for:strategyID),definition.pine==true else {
                throw FormulaFailure("请选择 Pine 指标")
            }
            return definition
        }
        var definition=FormulaDefinition()
        definition.source=source;definition.pine=true
        return definition
    }
    private func sourceIdentity(for id:String) -> String {
        selectedDefinition(for:id)?.compilationIdentity ?? source
    }
    private var signalChoices:[FormulaSignalChoice] {availableSignals}
    private var seriesChoices:[FormulaSignalChoice] {availableSignals}
    private var discoveryKey:String {
        [strategyID,symbol,String(period),sourceIdentity(for:strategyID),String(describing:chosen?.priceTick)].joined(separator:"|")
    }
    @MainActor private func discoverSignals() async {
        availableSignals=[];signalDiscoveryError=nil
        guard mapped,let chosen,let tick=chosen.priceTick,let multiplier=chosen.volumeMultiple else{return}
        let key=discoveryKey
        do {
            let formula=try selectedPine()
            let history=try await MarketDataService.backtestHistory(symbol:symbol,period:period,count:601)
            let closed=Array(history.dropLast())
            let market=PineChartSnapshot(symbol:symbol,period:period,tick:tick,multiplier:multiplier,bars:closed)
            let request=try market.request(for:formula)
            let frame=try await PineFormulaRuntime().evaluate(request)
            let outputs=try PineBacktestSignals.outputs(frame:frame,timestamps:request.bars.map(\.openTime))
            guard !Task.isCancelled,key==discoveryKey else{return}
            availableSignals=outputs.map{.init(id:$0.name,label:$0.name)}
            if availableSignals.isEmpty{signalDiscoveryError="没有可映射的数值输出"}
        }catch{
            guard !Task.isCancelled,key==discoveryKey else{return}
            signalDiscoveryError=error.localizedDescription
        }
    }
    @State private var risk = 1000.0
    @State private var target = 2.0
    @State private var protectProfit = true
    @State private var historyCount = 500
    @State private var resultTimes: [Int64] = []
    @State private var phase = ""
    @State private var running = false
    @State private var result: BacktestResult?
    @State private var error: String?
    @State private var coverage = ""
    @State private var task: Task<Void,Never>?

    init(instruments: [FuturesInstrument], favoriteIDs: [String], mainCodes: [String:String], formulas: [FormulaDefinition]) {
        self.instruments=instruments; self.favoriteIDs=favoriteIDs; self.mainCodes=mainCodes; self.formulas=formulas
    }

    var body: some View {
        QihuiPageStack {
            backtestForm
            .scrollContentBackground(.hidden)
            .background(backgroundStyle.raised.ignoresSafeArea())
            .scrollDismissesKeyboard(.immediately)
            .onSubmit { dismissInput() }
            .navigationTitle("策略中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inPageStack {
                    ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismissInput(); dismiss() } }
                }
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("完成") { dismissInput() }.fontWeight(.semibold)
                }
            }
            .task(id: productID) { await loadContracts(productID) }
            .task(id: discoveryKey) { await discoverSignals() }
            .onAppear { restoreParameters(for: strategyID) }
            .onChange(of: strategyID) { old, value in
                persistParameters(for: old)
                if value == "default" { source = "//@version=6\nindicator(\"EMA20/50 cross\")\nfast = ta.ema(close,20)\nslow = ta.ema(close,50)\nplot(ta.crossover(fast,slow) ? 1 : 0, \"LONG\")\nplot(ta.crossunder(fast,slow) ? 1 : 0, \"SHORT\")" }
                else if let formula = formulas.first(where: { $0.id.uuidString == value }) { source = formula.source }
                restoreParameters(for: value)
                result = nil; error = nil
            }
            .onChange(of: parameterSnapshot) { _, _ in
                result = nil; error = nil
                persistParameters(for:strategyID)
            }
            .onChange(of: source) { _, _ in result = nil; error = nil }
            .onChange(of: symbol) { _, _ in result = nil; error = nil }
            .onChange(of: period) { _, _ in result = nil; error = nil }
            .onDisappear { persistParameters(for: strategyID); task?.cancel() }
        }
    }

    private var parameterSnapshot: StrategyParameters {
        StrategyParameters(risk:risk,target:target,protectProfit:protectProfit,
            longSignal:longSignal,shortSignal:shortSignal,stopSeries:stopSeries,
            crossA:crossA,crossB:crossB,crossMode:crossMode,reverse:reverse,
            reverseCross:reverseCross,capital:initial,contracts:lots,history:historyCount)
    }

    private var backtestForm: some View {
            Form {
                Section("回测条件") {
                    Picker("策略", selection: $strategyID) {
                        Text("EMA20/50 交叉").tag("default")
                        ForEach(formulas.filter{$0.pine==true}) { formula in Text(formula.name).tag(formula.id.uuidString) }
                        Text("自定义策略").tag("custom")
                    }
                    Picker("品种", selection: $productID) {
                        Text("请选择").tag("")
                        ForEach(sortedProducts) { item in Text(item.name).tag(item.id) }
                    }
                    if loadingContracts { ProgressView("读取合约") }
                    if let contractError {
                        Text(contractError).font(.caption).foregroundStyle(.red)
                        Button("重试") { Task { await loadContracts(productID) } }
                    }
                    Picker("合约", selection: $symbol) {
                        Text("请选择").tag("")
                        ForEach(contracts) { contract in
                            Text(contract.code + (contract.code == mainCodes[productID] ? " · 主力" : "")).tag(contract.code)
                        }
                    }.disabled(loadingContracts || contracts.isEmpty)
                    Picker("周期", selection: $period) {
                        ForEach([60,180,300,600,900,1800,3600,7200,86400,604800], id: \.self) { seconds in
                            Text(seconds == 86400 ? "日线" : seconds == 604800 ? "周线" : "\(seconds/60)分钟").tag(seconds)
                        }
                    }

                }.disabled(running)
                if strategyID == "custom" {
                    Section("自定义策略") {
                        TextEditor(text: $source).font(.system(size:12,design:.monospaced))
                            .focused($focusedField,equals:"source").frame(minHeight:110)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        Text("Pine v5/v6：plot 数值输出 LONG / SHORT 入场、EXIT 平仓、STOP 结构止损；信号须明确输出 0 或 1。").font(.caption)
                    }.disabled(running)
                }
                if mapped { mappingSection }
                Section("策略参数") {
                    Group {
                        HStack {
                            Text("计划净亏损上限")
                            Spacer()
                            TextField("风险", value: $risk, format: .number).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing).frame(width:100)
                        }
                        HStack {
                            Text("止盈倍数")
                            Spacer()
                            TextField("倍数", value: $target, format: .number).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing).frame(width:90)
                        }
                        Toggle("盈利回撤归零离场", isOn: $protectProfit)
                        Toggle("反向信号平仓后反手",isOn:$reverse)
                    }
                }.disabled(running)
                Section("资金与历史数据") {
                    LabeledContent("初始本金") { TextField("本金",value:$initial,format:.number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    LabeledContent("交易手数") { TextField("手数",value:$lots,format:.number).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    LabeledContent("历史K线（根）") {
                        TextField("数量",value:$historyCount,format:.number)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                }.disabled(running)
                Section {
                    Button(running ? "正在回测…" : "开始回测") { start() }
                        .disabled(running || chosen == nil || loadingContracts)
                    if running {
                        ProgressView(phase)
                        Button("取消回测",role:.cancel) { task?.cancel() }
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.caption) }
                }
                if let result {
                    Section("回测结果") {
                        LabeledContent("期末权益",value:result.final.formatted(.currency(code:"CNY")))
                        LabeledContent("理论盈亏",value:(result.final-result.initial).formatted(.currency(code:"CNY")))
                        LabeledContent("收益率",value:((result.final/result.initial)-1).formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("胜率",value:result.winRate.map{$0.formatted(.percent.precision(.fractionLength(1)))} ?? "无成交")
                        LabeledContent("交易次数",value:String(result.trades.count))
                        LabeledContent("盈利 / 亏损 / 保本",value:"\(result.wins) / \(result.losses) / \(result.breakevens)")
                        LabeledContent("盈利因子",value:result.profitFactor.map{$0.formatted(.number.precision(.fractionLength(2)))} ?? "—")
                        LabeledContent("平均每笔R",value:result.averageR.map{$0.formatted(.number.precision(.fractionLength(2)))} ?? "—")
                        LabeledContent("最大回撤",value:result.maxDrawdown.formatted(.percent.precision(.fractionLength(2))))
                        LabeledContent("拒绝入场",value:String(result.rejected))
                        LabeledContent("同根止盈止损冲突",value:String(result.ambiguous))
                        Text("每边1跳滑点；手续费为0；采用Backtrader撮合及资金限制").font(.caption).foregroundStyle(.secondary)
                        if result.trades.count < 30 { Text("交易样本较少").font(.caption).foregroundStyle(.orange) }
                        Text(coverage).font(.caption).foregroundStyle(.secondary)
                        Chart(Array(result.equity.enumerated()),id:\.offset) { item in
                            LineMark(x:.value("K线",item.offset),y:.value("权益",item.element))
                        }
                        .chartYScale(domain:.automatic(includesZero:false))
                        .frame(height:150)
                    }
                    Section("最近成交") {
                        DisclosureGroup("交易明细", isExpanded: $showTrades) {
                        ForEach(result.trades.suffix(50)) { trade in
                            VStack(alignment:.leading) {
                                Text("\(trade.side > 0 ? "多" : "空") · \(trade.reason)")
                                Text("\(barTime(trade.entryIndex)) → \(barTime(trade.exitIndex))")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text("成交 \(trade.entry.formatted()) → \(trade.exit.formatted()) · \(trade.net.formatted(.currency(code:"CNY")))")
                                    .font(.caption)
                                Text("初始止损 \(trade.initialStop.formatted()) · 计划风险 \(trade.plannedRisk.formatted(.currency(code:"CNY"))) · \(trade.realizedR.formatted(.number.precision(.fractionLength(2))))R")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        }
                    }
                }
            }
    }

    private var mappingSection: some View {
        Section("交易信号") {
            if let signalDiscoveryError { Text(signalDiscoveryError).font(.caption).foregroundStyle(.red) }
            Picker("信号类型",selection:$crossMode) {
                Text("指标信号").tag(false)
                Text("输出线交叉").tag(true)
            }
            if crossMode {
                seriesPicker("第一条线",selection:$crossA)
                seriesPicker("第二条线",selection:$crossB)
                Picker("开多方向",selection:$reverseCross) {
                    Text("第一条上穿第二条").tag(false)
                    Text("第一条下穿第二条").tag(true)
                }
            } else {
                Picker("开多信号",selection:$longSignal) {
                    Text("不使用").tag("")
                    ForEach(signalChoices){Text($0.label).tag($0.id)}
                }
                Picker("开空信号",selection:$shortSignal) {
                    Text("不使用").tag("")
                    ForEach(signalChoices){Text($0.label).tag($0.id)}
                }
            }
            seriesPicker("结构止损（可选）",selection:$stopSeries)
            Text("反向信号平仓；结构止损只在入场时取值，并受金额上限约束。").font(.caption).foregroundStyle(.secondary)
        }.disabled(running)
    }
    private func seriesPicker(_ title:String,selection:Binding<String>)->some View {
        Picker(title,selection:selection) {
            Text("不使用").tag("")
            ForEach(seriesChoices){Text($0.label).tag($0.id)}
        }
    }

    private func restoreParameters(for id: String) {
        let all = (try? JSONDecoder().decode([String: StrategyParameters].self, from: savedParameters)) ?? [:]
        let p = all[id] ?? StrategyParameters()
        risk = p.risk; target = p.target; protectProfit = p.protectProfit
        initial=p.capital ?? 50000;lots=p.contracts ?? 1;historyCount=p.history ?? 500;reverse=p.reverse ?? false;reverseCross=p.reverseCross ?? false
        let unchanged = p.sourceSnapshot == sourceIdentity(for:id)
        longSignal=unchanged ? (p.longSignal ?? "") : "";shortSignal=unchanged ? (p.shortSignal ?? "") : "";stopSeries=unchanged ? (p.stopSeries ?? "") : ""
        crossA=unchanged ? (p.crossA ?? "") : "";crossB=unchanged ? (p.crossB ?? "") : "";crossMode=unchanged ? (p.crossMode ?? false) : false
        if id == "custom" {
            source = p.customSource ?? "//@version=6\nindicator(\"EMA20/50 cross\")\nfast = ta.ema(close,20)\nslow = ta.ema(close,50)\nplot(ta.crossover(fast,slow) ? 1 : 0, \"LONG\")\nplot(ta.crossunder(fast,slow) ? 1 : 0, \"SHORT\")"
        }
    }

    private func persistParameters(for id: String) {
        guard risk.isFinite, risk > 0, target.isFinite, (0...100).contains(target) else { return }
        var all = (try? JSONDecoder().decode([String: StrategyParameters].self, from: savedParameters)) ?? [:]
        all[id] = StrategyParameters(risk: risk, target: target, protectProfit: protectProfit,
                                     customSource: id == "custom" ? source : nil,
            longSignal:longSignal,shortSignal:shortSignal,stopSeries:stopSeries,crossA:crossA,crossB:crossB,crossMode:crossMode,reverse:reverse,reverseCross:reverseCross,capital:initial,contracts:lots,history:historyCount,sourceSnapshot:sourceIdentity(for:id))
        if let data = try? JSONEncoder().encode(all) { savedParameters = data }
    }

    private func dismissInput() {
        focusedField = nil
        IndicatorKeyboard.dismiss()
    }

    private func barTime(_ index:Int) -> String {
        guard resultTimes.indices.contains(index) else { return "—" }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier:"Asia/Shanghai")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from:Date(timeIntervalSince1970:Double(resultTimes[index])))
    }

    @MainActor private func loadContracts(_ id: String) async {
        contracts = []; symbol = ""; contractError = nil
        guard !id.isEmpty else { loadingContracts = false; return }
        loadingContracts = true
        defer { if productID == id { loadingContracts = false } }
        do {
            let rows = try await MarketDataService.listedContracts(for: id)
            guard !Task.isCancelled, productID == id else { return }
            contracts = rows
            symbol = rows.first(where: { $0.code == mainCodes[id] })?.code ?? rows.first?.code ?? ""
            if rows.isEmpty { contractError = "暂无挂牌合约" }
        } catch {
            guard !Task.isCancelled, productID == id else { return }
            contractError = error.localizedDescription
        }
    }
    private func start() {
        guard !running else { return }
        dismissInput()
        guard let chosen, let m = chosen.volumeMultiple, let t = chosen.priceTick else {
            error = "缺少合约乘数或最小变动价位，请核对合约数据。"; return
        }
        var parameters = BacktestParameters(initial:initial,multiplier:m,tick:t,marginRate:1,feePerSide:0,
                                   slippageTicks:1,lots:lots,stopRisk:risk,targetR:target)
        parameters.ignoreMargin = true
        parameters.breakEvenAfterProfit = protectProfit
        parameters.reverseOnSignal = reverse
        let p = parameters
        let requested = historyCount
        let useDefault = strategyID == "default"
        let definition: FormulaDefinition?
        do { definition = useDefault ? nil : try selectedPine() }
        catch { self.error=error.localizedDescription;return }
        let warmup=PineBacktestSignals.warmup
        let maximumBars=useDefault ? 20_000 : PineBacktestSignals.maximumBars
        guard p.valid,requested>=50,requested<=maximumBars-warmup else {
            error="回测参数无效，样本须为50～\(maximumBars-warmup)根（另留指标预热数据）";return
        }
        persistParameters(for: strategyID)
        let executionPeriod = period, executionSymbol = symbol
        let useMapping=mapped, useCross=crossMode, long=longSignal, short=shortSignal, stop=stopSeries, a=crossA,b=crossB, direction=reverseCross
        if useMapping && (useCross ? (a.isEmpty || b.isEmpty || a==b) : (long.isEmpty && short.isEmpty)) { error="请选择交易信号";return }
        running = true; error = nil; result = nil; resultTimes = []; phase = "获取历史K线"
        task = Task {
            defer { running = false }
            do {
                let history = try await MarketDataService.backtestHistory(symbol:executionSymbol,period:executionPeriod,count:requested+warmup+1)
                try Task.checkCancellation()
                // Exclude newest bar conservatively, including when market
                // is closed, to avoid accidental unfinished-bar signals.
                let closed = Array(history.dropLast().suffix(requested + warmup))
                guard closed.count >= 50 else { throw FormulaFailure("有效历史不足50根") }
                // Preserve at least 50 tradable bars when the exchange
                // returns less history than requested; never invent data.
                guard closed.count >= warmup + 50 else {
                    throw FormulaFailure("实际历史仅\(closed.count)根，建议预热\(warmup)根并至少保留50根有效样本；无法可靠回测")
                }
                let startIndex = max(warmup, closed.count-requested)
                let testCount = closed.count-startIndex
                guard testCount >= 50 else { throw FormulaFailure("有效回测样本不足50根") }
                phase = "计算信号与模拟成交"
                let calculation = Task.detached(priority:.utility) {
                    let signals:[BacktestSignal]
                    if let definition {
                        let market=PineChartSnapshot(symbol:executionSymbol,period:executionPeriod,tick:t,multiplier:m,bars:closed)
                        let request=try market.request(for:definition)
                        signals=try await PineBacktestSignals.auditedSignals(request:request,startIndex:startIndex) { outputs,count in
                            if useMapping {
                                return try FuturesBacktest.mappedSignals(outputs:outputs,count:count,long:useCross ? "":long,short:useCross ? "":short,stop:stop,crossA:useCross ? a:"",crossB:useCross ? b:"",reverseCross:direction)
                            }
                            return try FuturesBacktest.formulaSignals(outputs:outputs,count:count)
                        }
                    }else{
                        signals=try PineBacktestSignals.defaultSignals(closed.map(\.close))
                    }
                    let replay = closed.map { FuturesBacktest.ReplayBar(time:$0.time,open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:Double($0.volume)) }
                    return try FuturesBacktest.request(bars:replay,signals:signals,p:p,startIndex:startIndex)
                }
                let payload = try await withTaskCancellationHandler {
                    try await calculation.value
                } onCancel: { calculation.cancel() }
                try Task.checkCancellation()
                let response = try await MarketDataService.executeBacktest(payload)
                let value = response.result
                let researchNote = response.note
                try Task.checkCancellation()
                resultTimes = closed.map(\.time)
                result = value
                let formatter = DateFormatter()
                formatter.timeZone = TimeZone(identifier:"Asia/Shanghai")
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                if let first = closed.dropFirst(startIndex).first, let last = closed.last {
                    coverage = "目标样本\(requested)根，实际\(testCount)根，预热\(startIndex)/\(warmup)根，排除最新一根。\(formatter.string(from:Date(timeIntervalSince1970:Double(first.time)))) 至 \(formatter.string(from:Date(timeIntervalSince1970:Double(last.time))))。预热为估算，动态引用及递推初值仍可能受历史覆盖影响。样本内结果，不代表未来收益。\(researchNote)"
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
