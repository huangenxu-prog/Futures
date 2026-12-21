import SwiftUI

struct HoldingProtectionPreviewInput: Identifiable {
    let id = UUID()
    let symbol: String
    let name: String
    let isLong: Bool
    let heldLots: Int
    let openingAverage: Double?
    let generation: UUID
}

struct HoldingProtectionTransport {
    let generation: UUID
    let isCurrent: @MainActor () -> Bool
    let capability: @MainActor () async throws -> ProtectionCapability
    let current: @MainActor (String, String) async throws -> ProtectionCurrent
    let arm: @MainActor (ProtectionArmRequest) async throws -> ProtectionStatus
    let disarm: @MainActor (String) async throws -> ProtectionStatus
}

struct HoldingProtectionPreview: View {
    let symbol: String
    let name: String
    let isLong: Bool
    let heldLots: Int
    let openingAverage: Double?
    @Environment(\.dismiss) private var dismiss
    let transport: HoldingProtectionTransport
    @State private var online = false
    @State private var busy = false
    @State private var status: ProtectionStatus?
    @State private var statusKnown = false
    @State private var statusMessage: String?
    @State private var pendingRule: ProtectionArmRequest?
    @State private var pendingGeneration: UUID?
    @State private var showConfirmation = false
    @State private var offset = "CLOSE"
    private var splitPosition: Bool { symbol.hasPrefix("SHFE.") || symbol.hasPrefix("INE.") }
    private var sideText: String { isLong ? "long" : "short" }
    @State private var stop = ""
    @State private var target = ""
    @State private var lots = 1
    @State private var oneTick = false
    @State private var quote: MarketDataService.ContractQuote?
    @State private var quoteFailed = false

    private func decimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
    }

    private func format(_ value: Decimal, digits: Int = 8) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    private func result(_ text: String, isStop: Bool) -> ProtectionPreview? {
        guard let trigger = ProtectionPreview.parse(text), let cost = decimal(openingAverage),
              let tick = decimal(quote?.priceTick), let multiplier = decimal(quote?.volumeMultiple) else { return nil }
        return ProtectionPreview.make(side: isLong ? .long : .short, isStop: isStop,
                                      concedeOneTick: oneTick, trigger: trigger, cost: cost,
                                      lots: lots, tick: tick, multiplier: multiplier,
                                      lower: decimal(quote?.lowerLimit), upper: decimal(quote?.upperLimit))
    }

    private var reversedPair: Bool {
        guard let a = ProtectionPreview.parse(stop), let b = ProtectionPreview.parse(target) else { return false }
        return isLong ? a >= b : a <= b
    }

    var body: some View {
        QihuiPageStack {
            Form {
                Section {
                    Text(online ? (status?.label ?? (statusKnown ? "暂无条件单" : "状态未核实")) : "仅预览，实盘保护未启用")
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("protection.preview.disabled")
                    Text(online ? "触发只发一次限价平仓单，不追价。挂单不等于成交。" :
                         "这里不会保存条件或发送委托。触发价格不等于成交价格。")
                        .font(.footnote).foregroundStyle(MarketPalette.muted)
                }
                Section("持仓") {
                    LabeledContent("合约", value: name)
                    LabeledContent("方向", value: isLong ? "平多" : "平空")
                    LabeledContent("开仓均价", value: decimal(openingAverage).map { format($0) } ?? "—")
                    Stepper("预览平仓手数：\(lots)", value: $lots, in: 1...max(1, heldLots))
                    LabeledContent("最小跳动", value: decimal(quote?.priceTick).map { format($0) } ?? "—")
                }
                Section("止损") {
                    TextField("止损触发价", text: $stop).keyboardType(.decimalPad)
                    Toggle("触发后让 1 跳", isOn: $oneTick)
                    if oneTick {
                        Text(isLong ? "卖平限价比触发价低 1 跳，不越跌停。" : "买平限价比触发价高 1 跳，不越涨停。")
                            .font(.footnote).foregroundStyle(MarketPalette.muted)
                    }
                    previewRows(result(stop, isStop: true), hasInput: !stop.isEmpty)
                }
                Section("止盈") {
                    TextField("止盈触发价", text: $target).keyboardType(.decimalPad)
                    previewRows(result(target, isStop: false), hasInput: !target.isEmpty)
                }
                if reversedPair {
                    Text(isLong ? "平多的止损价必须低于止盈价。" : "平空的止损价必须高于止盈价。")
                        .font(.footnote).foregroundStyle(MarketPalette.down)
                }
                if online {
                    Section("条件单") {
                        if splitPosition {
                            Picker("平仓类型", selection: $offset) {
                                Text("平昨").tag("CLOSE")
                                Text("平今").tag("CLOSETODAY")
                            }
                        }
                        if let status, let filled = status.filled, let quantity = status.quantity {
                            LabeledContent("成交", value: "\(filled) / \(quantity) 手")
                        }
                        Button("刷新状态") { Task { await refreshProtection() } }.disabled(busy)
                        if let status, status.canDisarm {
                            Button("停用未触发条件", role: .destructive) {
                                Task { await disarm(status.id) }
                            }.disabled(busy)
                        } else if status?.unresolved != true {
                            Button("确认设置条件单") {
                                pendingGeneration = transport.generation
                                pendingRule = draft()
                                showConfirmation = pendingRule != nil
                            }.disabled(draft() == nil || busy || !statusKnown)
                        }
                    }
                }
                if let statusMessage {
                    Text(statusMessage).font(.footnote).foregroundStyle(MarketPalette.muted)
                }
                if quoteFailed {
                    Text("合约行情不可用，暂不能估算挂单价及盈亏。")
                        .font(.footnote).foregroundStyle(MarketPalette.muted)
                }
            }
            .navigationTitle("止盈止损预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .tint(MarketPalette.accent)
        .task(id: transport.generation) { await refreshProtection() }
        .confirmationDialog("设置限价平仓条件", isPresented: $showConfirmation, titleVisibility: .visible) {
            if let rule = pendingRule, let pendingGeneration {
                Button("本人确认启用") { Task { await arm(rule, confirmedGeneration: pendingGeneration) } }
            }
            Button("取消", role: .cancel) { pendingRule = nil }
        } message: {
            if let rule = pendingRule {
                Text(name + (isLong ? " 平多 " : " 平空 ") + "\(rule.lots) 手｜止损 " +
                     (rule.stop ?? "未设置") + "｜止盈 " + (rule.target ?? "未设置") +
                     (rule.stop_one_tick ? "｜止损让 1 跳" : "") + "\n只发一次限价单，不保证成交。")
            }
        }
        .task(id: symbol) {
            quote = nil
            quoteFailed = false
            do {
                let next = try await MarketDataService.contractQuote(symbol: symbol)
                guard !Task.isCancelled else { return }
                guard next.code == symbol else { quoteFailed = true; return }
                quote = next
            } catch {
                if !Task.isCancelled { quoteFailed = true }
            }
        }
    }

    private func draft() -> ProtectionArmRequest? {
        let a = stop.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!a.isEmpty || !b.isEmpty), !reversedPair,
              a.isEmpty || result(a, isStop: true) != nil,
              b.isEmpty || result(b, isStop: false) != nil else { return nil }
        return .init(symbol: symbol, side: sideText, lots: lots, offset: offset,
                     stop: a.isEmpty ? nil : a, target: b.isEmpty ? nil : b,
                     stop_one_tick: !a.isEmpty && oneTick, confirmed: true)
    }

    @MainActor private func refreshProtection() async {
        online = false
        statusKnown = false
        status = nil
        guard transport.isCurrent() else { return }
        do {
            let capability = try await transport.capability()
            guard capability.enabled, !Task.isCancelled, transport.isCurrent() else { return }
            online = true
            let response = try await transport.current(symbol, sideText)
            guard !Task.isCancelled, transport.isCurrent() else { return }
            status = response.rule
            statusKnown = true
        } catch {
            if online && !Task.isCancelled && transport.isCurrent() {
                statusMessage = "无法核对条件单状态，刷新前不能再次设置。"
            }
        }
    }

    @MainActor private func arm(_ rule: ProtectionArmRequest, confirmedGeneration: UUID) async {
        guard online, statusKnown, !busy, rule.symbol == symbol, confirmedGeneration == transport.generation, transport.isCurrent() else { return }
        busy = true
        statusKnown = false
        pendingRule = nil
        pendingGeneration = nil
        defer { busy = false }
        do {
            let result = try await transport.arm(rule)
            status = result
            statusKnown = true
            statusMessage = nil
        } catch {
            if !Task.isCancelled && transport.isCurrent() {
                statusMessage = "设置结果未确认。请先刷新状态，不会自动重试。"
            }
        }
    }

    @MainActor private func disarm(_ id: String) async {
        guard online, statusKnown, !busy, status?.id == id, status?.canDisarm == true, transport.isCurrent(),
              id.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else { return }
        busy = true
        statusKnown = false
        defer { busy = false }
        do {
            let result = try await transport.disarm(id)
            status = result
            statusKnown = true
            statusMessage = nil
        } catch {
            if !Task.isCancelled && transport.isCurrent() {
                statusMessage = "未能确认停用结果，请先刷新。停用不会撤销已经发出的委托。"
            }
        }
    }

    @ViewBuilder
    private func previewRows(_ preview: ProtectionPreview?, hasInput: Bool) -> some View {
        if let preview, !reversedPair {
            LabeledContent("触发后挂单价", value: format(preview.limit))
            LabeledContent("按该限价估算盈亏") {
                Text((preview.estimatedPnL > 0 ? "+" : "") + format(preview.estimatedPnL, digits: 2) + " 元")
                    .foregroundStyle(preview.estimatedPnL > 0 ? MarketPalette.up :
                                     preview.estimatedPnL < 0 ? MarketPalette.down : MarketPalette.muted)
                    .monospacedDigit()
            }
            Text(preview.concessionClipped ? "触及涨跌停限制，不能再让一跳。金额未扣手续费。" : "金额未扣手续费；不保证以该价成交。")
                .font(.footnote).foregroundStyle(MarketPalette.muted)
        } else if hasInput && !reversedPair {
            Text("—  检查价格跳点、涨跌停和持仓成本。")
                .font(.footnote).foregroundStyle(MarketPalette.muted)
        }
    }
}
