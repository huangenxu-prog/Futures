import SwiftUI

struct PaperContractPicker:View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    let instruments:[FuturesInstrument]
    let favoriteIDs:[String]
    let mainCodes:[String:String]
    var optionsOnly = false
    let onPick:(PaperContract)->Void
    @State private var search = ""
    private var matching:[FuturesInstrument] {
        let filtered = instruments.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search)}
        return filtered.sorted{ a,b in
            let ai = favoriteIDs.firstIndex(of:a.id) ?? Int.max
            let bi = favoriteIDs.firstIndex(of:b.id) ?? Int.max
            return ai == bi ? a.name.localizedCompare(b.name) == .orderedAscending : ai < bi
        }
    }
    var body:some View{
        QihuiPageStack {
            List{
                ForEach(matching){item in
                    NavigationLink {
                        PaperContractList(instrument:item,mainCode:mainCodes[item.id],optionsOnly:optionsOnly,onPick:onPick)
                    } label:{
                        HStack {
                            Text(item.name)
                            Spacer()
                            if let main = mainCodes[item.id] {Text(main).font(.caption).foregroundStyle(MarketPalette.muted)}
                        }
                    }
                }
            }
            .searchable(text:$search,prompt:"搜索品种")
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("选择交易合约")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !inPageStack { ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } } } }
        }
    }
}
private struct PaperContractList:View {
    let instrument:FuturesInstrument
    let mainCode:String?
    let optionsOnly:Bool
    let onPick:(PaperContract)->Void
    @State private var quotes:[MarketDataService.ContractQuote] = []
    @State private var loading = true
    @State private var error:String?
    var body:some View{
        List{
            if loading{ProgressView("读取挂牌合约")}
            if let error{Text(error).font(.caption);Button("重试"){Task{await load()}}}
            ForEach(quotes.sorted { a,b in
                if a.code == mainCode {return b.code != mainCode}
                if b.code == mainCode {return false}
                return a.code < b.code
            }){q in
                let contract = PaperContract(symbol:q.code,name:instrument.name,tick:q.priceTick,multiplier:q.volumeMultiple,last:q.last,bid:q.bid,ask:q.ask)
                if optionsOnly {
                    NavigationLink {
                        TradeOptionPicker(underlying: q.code, name: instrument.name, onPick: onPick)
                    } label: { contractRow(q) }
                } else {
                    Button { onPick(contract) } label: { contractRow(q) }.disabled(!contract.hasMetadata)
                }
            }
        }.navigationTitle(instrument.name).qihuiPadEdgeReturn().task{await load()}
    }
    private func contractRow(_ q: MarketDataService.ContractQuote) -> some View {
        HStack {
            Text(q.code)
            if q.code == mainCode { Text("主力").font(.caption).foregroundStyle(MarketPalette.accent) }
            Spacer()
            Text(q.last.map { $0.formatted() } ?? "--").foregroundStyle(.secondary)
        }
    }
    @MainActor private func load()async{
        loading = true;error = nil;defer{loading = false}
        do{quotes = try await MarketDataService.listedContracts(for:instrument.id);if quotes.isEmpty{error = "暂无挂牌合约"}}
        catch{self.error = error.localizedDescription}
    }
}

// Entry and read-only layout only. No bank credentials, API calls, fake
// transfers, or changes to the paper ledger.

struct TradeOptionPicker: View {
    let underlying: String
    let name: String
    let onPick: (PaperContract) -> Void
    @State private var rows: [MarketDataService.OptionQuote] = []
    @State private var loading = true
    @State private var error: String?
    private var strikes: [Double] { Array(Set(rows.map(\.strike))).sorted() }
    var body: some View {
        List {
            HStack {
                Text("认购").frame(maxWidth: .infinity)
                Text("行权价").frame(width: 82)
                Text("认沽").frame(maxWidth: .infinity)
            }.font(.subheadline.weight(.semibold)).foregroundStyle(MarketPalette.muted)
            if loading { ProgressView("读取期权合约") }
            if let error { Text(error).font(.caption); Button("重试") { Task { await load() } } }
            ForEach(strikes, id: \.self) { strike in
                HStack(spacing: 8) {
                    optionCell(rows.first { $0.strike == strike && $0.side == "CALL" })
                    Text(strike.formatted(.number.grouping(.never))).font(.subheadline).monospacedDigit().frame(width: 82)
                    optionCell(rows.first { $0.strike == strike && $0.side == "PUT" })
                }
            }
        }.navigationTitle(name + " 期权").qihuiPadEdgeReturn().task { await load() }
    }
    @ViewBuilder private func optionCell(_ quote: MarketDataService.OptionQuote?) -> some View {
        if let quote {
            let contract = quote.paperContract(underlying: underlying, name: name)
            Button { onPick(contract) } label: {
                Text(quote.last.map { $0.formatted(.number.grouping(.never)) } ?? "--")
                    .monospacedDigit().frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.borderless).disabled(!contract.hasMetadata)
        } else {
            Text("--").foregroundStyle(MarketPalette.muted).frame(maxWidth: .infinity)
        }
    }
    @MainActor private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let values = try await MarketDataService.options(for: underlying)
            guard !Task.isCancelled else { return }
            rows = values
            if rows.isEmpty { error = "暂无挂牌期权" }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
