import SwiftUI

struct IndicatorSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    @State private var draft:ChartDisplaySettings
    let engine:QihuiChartEngine
    @State private var route:Route?
    private var backgroundStyle=MarketBackgroundStyle()
    let pineMarket: PineChartSnapshot?
    let previewBars:[FormulaBar]
    let onSave:(ChartDisplaySettings)->Void
    var onExit:(()->Void)?=nil
    private enum Route:Hashable {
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
            List {
                Section {
                    ForEach(MovingAverageType.allCases) { type in
                        row(type.title,detail:description(type)+" · 主图",visible:Binding(get:{draft.activeAverages.contains(type)},set:{ active in
                            if active { draft.setToolbarAverage(type,true);draft.activeAverages.insert(type) }
                            else { draft.activeAverages.remove(type) }
                        })) { route = .average(type) }
                    }
                    ForEach(ChartDisplaySettings.mainKinds+ChartDisplaySettings.subKinds) { kind in
                        row(kind.title,detail:ChartDisplaySettings.mainKinds.contains(kind) ? "主图":"副图",visible:Binding(get:{draft.enabled.contains(kind)},set:{ active in
                            if active { draft.setToolbarKind(kind,true);draft.enabled.insert(kind) }
                            else { draft.enabled.remove(kind) }
                        })) { route = .builtIn(kind) }
                    }
                    ForEach(draft.formulas) { formula in
                        row(formula.name,detail:placementLabel(formula),visible:Binding(get:{draft.formulas.first(where:{$0.id==formula.id})?.enabled ?? false},set:{active in
                            if let index=draft.formulas.firstIndex(where:{$0.id==formula.id}) {
                                if active { draft.setToolbarFormula(formula.id,true) }
                                draft.formulas[index].enabled=active
                            }
                        })) { route = .formula(formula.id) }
                            .swipeActions { Button("删除",role:.destructive) { draft.formulas.removeAll{$0.id==formula.id};draft.toolbarFormulas.remove(formula.id) } }
                    }
                } footer:{Text("开关控制绘制状态。启用时自动加入K线底栏，点击指标名称可修改参数。")}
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
                case .average(let type):
                    BuiltInIndicatorEditor(settings:draft,type:type,kind:nil,bars:previewBars,market:pineMarket,onSave:{ commit($0) })
                case .builtIn(let kind):
                    BuiltInIndicatorEditor(settings:draft,type:nil,kind:kind,bars:previewBars,market:pineMarket,onSave:{ commit($0) })
                case .formula(let id):
                    if let formula=draft.formulas.first(where:{$0.id==id}) { formulaEditor(formula) }
                case .newFormula:
                    formulaEditor(newFormula)
                }
        }.tint(MarketPalette.accent)
    }
    private func commit(_ updated:ChartDisplaySettings) {
        guard updated.isValid else { return }
        updated.save()
        draft=updated
        onSave(updated)
    }
    private var newFormula:FormulaDefinition { var f=FormulaDefinition();f.overlay=true;return f }
    private func placementLabel(_ formula:FormulaDefinition)->String {
        switch formula.resolvedPlacement {
        case .overlay:return "公式 · 主图"
        case .pane:return "公式 · 副图"
        case .attached:return "公式 · K线附加"
        }
    }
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
            Toggle("启用 "+name,isOn:visible).labelsHidden().scaleEffect(0.82).fixedSize()
            Button(action:action){Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(MarketPalette.muted)}.buttonStyle(.plain)
        }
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
