import SwiftUI

struct HoldingProtectionPreviewInput: Identifiable {
    let id = UUID()
    let symbol: String
    let name: String
    let isLong: Bool
    let heldLots: Int
    let openingAverage: Double?
}

struct HoldingProtectionPreview: View {
    let symbol: String
    let name: String
    let isLong: Bool
    let heldLots: Int
    let openingAverage: Double?
    @Environment(\.dismiss) private var dismiss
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
                    Text("仅预览，实盘保护未启用")
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("protection.preview.disabled")
                    Text("这里不会保存条件或发送委托。触发价格不等于成交价格。")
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
