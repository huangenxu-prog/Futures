import SwiftUI
import CandleKit

struct IndicatorSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    @State private var draft:ChartDisplaySettings
    let engine:QihuiChartEngine
    @AppStorage(QihuiCandlePreferences.toolbarKey) private var candleToolbarRaw=QihuiCandlePreferences.defaultToolbar
    @AppStorage("qihui.native-chart.candle.indicators") private var candleActiveRaw="ma,macd"
    @AppStorage("qihui.native-chart.candle.volume") private var candleVolume=true
    @State private var main=true
    @State private var route:Route?
    private var backgroundStyle=MarketBackgroundStyle()
    let pineMarket: PineChartSnapshot?
    let previewBars:[FormulaBar]
    let onSave:(ChartDisplaySettings)->Void
    var onExit:(()->Void)?=nil
    private enum Route:Hashable {
        case candle(String)
        case average(MovingAverageType)
        case builtIn(ChartIndicatorKind)
        case formula(UUID)
        case newFormula
    }
    init(settings:ChartDisplaySettings,engine:QihuiChartEngine = .resolve(UserDefaults.standard.string(forKey:QihuiChartEngine.storageKey) ?? ""),previewBars:[FormulaBar]=[],pineMarket:PineChartSnapshot?=nil,onExit:(()->Void)?=nil,onSave:@escaping(ChartDisplaySettings)->Void) {
        self.engine=engine
        _draft=State(initialValue:settings)
        self.previewBars=previewBars
        self.pineMarket=pineMarket
        self.onExit=onExit
        self.onSave=onSave
    }
    var body:some View {
        // Explicitly owned child path. The settings parent controls its own presentation.
        if inPageStack { workspace }
        else { NavigationStack { workspace } }
    }
    private var workspace:some View {
        VStack(spacing:12) {
            HStack(spacing:4) { tab("主图指标",true);tab("副图指标",false) }
                .padding(4).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
            List {
                Section {
                    if engine == .candleKit {
                        if !main {row("VOL",detail:"成交量",visible:candleVisibility("volume")){route = .candle("volume")}}
                        ForEach(IndicatorCatalog.full.entries.filter{QihuiCandlePreferences.isMain($0)==main}){entry in
                            row(QihuiCandlePreferences.title(entry),detail:"",visible:candleVisibility(entry.identifier)){route = .candle(entry.identifier)}
                        }
                    } else {
                    if main {
                        ForEach(MovingAverageType.allCases) { type in
                            row(type.title,detail:description(type),visible:Binding(get:{draft.toolbarAverages.contains(type)},set:{draft.setToolbarAverage(type,$0)})) { route = .average(type) }
                        }
                    }
                    ForEach(main ? ChartDisplaySettings.mainKinds : ChartDisplaySettings.subKinds) { kind in
                        row(kind.title,detail:"",visible:Binding(get:{draft.toolbarKinds.contains(kind)},set:{draft.setToolbarKind(kind,$0)})) { route = .builtIn(kind) }
                    }
                    }
                } header:{Text("内置指标")} footer:{Text("开关仅控制K线底栏入口，绘制状态由底栏控制。")}
                Section("公式指标") {
                    ForEach(draft.formulas.filter{$0.overlay==main}) { formula in
                        row(formula.name,detail:"公式",visible:Binding(get:{draft.toolbarFormulas.contains(formula.id)},set:{draft.setToolbarFormula(formula.id,$0)})) { route = .formula(formula.id) }
                            .swipeActions { Button("删除",role:.destructive) { draft.formulas.removeAll{$0.id==formula.id};draft.toolbarFormulas.remove(formula.id) } }
                    }
                    if !draft.formulas.contains(where:{$0.overlay==main}) { Text("暂无公式指标").foregroundStyle(MarketPalette.muted) }
                }
            }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
            Button { route = .newFormula } label:{
                Label("新建公式指标",systemImage:"plus").foregroundStyle(.white).frame(maxWidth:.infinity).padding(13)
                    .background(MarketPalette.accent,in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(.plain).disabled(draft.formulas.count>=12).padding(.horizontal,16)
        }.padding(.top,8).padding(.bottom,12)
        .background(backgroundStyle.raised.ignoresSafeArea()).navigationTitle("指标管理").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !inPageStack { ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}} }

        }
        .onChange(of:draft){_,updated in if updated.isValid { updated.save(); onSave(updated) } }
        .navigationDestination(item:$route) { current in
                switch current {
                case .candle(let identifier):
                    QihuiCandleParameterView(identifier:identifier)
                case .average(let type):
                    BuiltInIndicatorEditor(settings:draft,type:type,kind:nil,bars:previewBars,onSave:{ commit($0) })
                case .builtIn(let kind):
                    BuiltInIndicatorEditor(settings:draft,type:nil,kind:kind,bars:previewBars,onSave:{ commit($0) })
                case .formula(let id):
                    if let formula=draft.formulas.first(where:{$0.id==id}) { formulaEditor(formula) }
                case .newFormula:
                    formulaEditor(newFormula)
                }
        }.tint(MarketPalette.accent)
    }
    private func candleVisibility(_ id:String)->Binding<Bool> {
        Binding(get:{Set(candleToolbarRaw.split(separator:",").map(String.init)).contains(id)},set:{visible in
            var ids=Set(candleToolbarRaw.split(separator:",").map(String.init))
            if visible{ids.insert(id)}else{ids.remove(id);var active=Set(candleActiveRaw.split(separator:",").map(String.init));active.remove(id);candleActiveRaw=active.sorted().joined(separator:",");if id=="volume"{candleVolume=false}}
            candleToolbarRaw=ids.sorted().joined(separator:",")
        })
    }
    private func commit(_ updated:ChartDisplaySettings) {
        guard updated.isValid else { return }
        updated.save()
        draft=updated
        onSave(updated)
    }
    private var newFormula:FormulaDefinition { var f=FormulaDefinition();f.overlay=main;return f }
    private func formulaEditor(_ formula:FormulaDefinition)->some View {
        FormulaEditorView(draft:formula,onSave:{updated in
            if let i=draft.formulas.firstIndex(where:{$0.id==updated.id}) { draft.formulas[i]=updated }
            else if draft.formulas.count<12 { draft.formulas.append(updated);draft.toolbarFormulas.insert(updated.id) }
            commit(draft)
            route=nil
        },market:pineMarket,onExit:{route=nil}).environment(\.qihuiInPageStack,true)
    }
    private func row(_ name:String,detail:String,visible:Binding<Bool>,action:@escaping()->Void)->some View {
        HStack(spacing:10) {
            Image(systemName:"chart.xyaxis.line").foregroundStyle(MarketPalette.accent).frame(width:24)
            Button(action:action) { HStack { Text(name).font(.subheadline.weight(.semibold));Text(detail).font(.caption).foregroundStyle(MarketPalette.muted);Spacer(minLength:0) }.foregroundStyle(.primary).contentShape(Rectangle()) }.buttonStyle(.plain)
            Toggle("底栏显示 "+name,isOn:visible).labelsHidden().scaleEffect(0.82).fixedSize()
            Button(action:action){Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(MarketPalette.muted)}.buttonStyle(.plain)
        }
    }
    private func tab(_ title:String,_ value:Bool)->some View {
        Button {main=value} label:{Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(main==value ? Color.white : MarketPalette.muted).frame(maxWidth:.infinity).padding(.vertical,11).background(main==value ? MarketPalette.accent : Color.clear,in:RoundedRectangle(cornerRadius:9))}.buttonStyle(.plain)
    }
    private func description(_ type:MovingAverageType)->String {
        switch type {
        case .sma:return "简单移动平均"
        case .ema:return "指数移动平均"
        case .wma:return "加权移动平均"
        case .ema2:return "线性加权别名"
        case .hma:return "赫尔均线"
        case .dema:return "双重指数均线"
        case .tema:return "三重指数均线"
        case .smoothSMA:return "平滑移动平均"
        case .dma:return "动态移动平均"
        case .wilder:return "威尔德均线"
        }
    }
}
