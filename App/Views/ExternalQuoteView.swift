import SwiftUI

/// Single observation page. No domestic feed, shared indicator settings,
/// drawing persistence, account, order, option, or server configuration.
struct ExternalQuoteView: View {
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @State private var instrument = ExternalQuoteInstrument.items[0]
    @State private var period = ExternalQuotePeriod.fifteen
    @State private var snapshot: ExternalQuoteSnapshot?
    @State private var snapshotKey: String?
    @State private var issue: String?
    @State private var chartIssue: String?
    private let backgroundStyle = MarketBackgroundStyle()
    private let candleAppearance = CandleAppearanceStyle()
    private static let brtSource: String? = {
        guard let url = Bundle.main.url(forResource:"brt",withExtension:"pine",subdirectory:"ChartAssets/ExternalQuote") else { return nil }
        return try? String(contentsOf:url,encoding:.utf8)
    }()
    private static let macdSource: String? = {
        guard let url = Bundle.main.url(forResource:"macd",withExtension:"pine",subdirectory:"ChartAssets/ExternalQuote") else { return nil }
        return try? String(contentsOf:url,encoding:.utf8)
    }()
    private var key: String { instrument.id + "/" + period.timeframe }
    private var taskKey: String { key + "/" + String(describing:scene) }
    private var current: ExternalQuoteSnapshot? { snapshotKey == key ? snapshot : nil }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Menu {
                    ForEach(ExternalQuoteInstrument.items) { item in
                        Button(item.name) { instrument = item }
                    }
                } label: {
                    HStack(spacing:4) {
                        Text(instrument.name).font(.system(size:17,weight:.semibold))
                        Image(systemName:"chevron.down").font(.system(size:10))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("选择外盘品种")
                .accessibilityValue(instrument.name)
                Spacer()
                if let current {
                    Text(current.lastPrice).font(.system(size:23,weight:.semibold)).monospacedDigit()
                }
            }
            .padding(.horizontal,12).padding(.vertical,6)
            HStack(spacing:6) {
                Text("东方财富 · 延时行情")
                Spacer()
                if let current { Text(current.lastLabel) }
            }
            .font(.caption2).foregroundStyle(MarketPalette.muted)
            .padding(.horizontal,12).padding(.bottom,4)
            HStack(spacing:0) {
                ForEach(ExternalQuotePeriod.allCases) { choice in
                    Button { period = choice } label: {
                        Text(choice.title).font(.system(size:13,weight:choice == period ? .semibold : .regular))
                            .foregroundStyle(choice == period ? MarketPalette.accent : MarketPalette.muted)
                            .frame(maxWidth:.infinity,minHeight:30)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal,8)
            Divider()
            if let current, let brt = Self.brtSource, let macd = Self.macdSource {
                chart(current,brt,macd).id(key)
                    .frame(maxHeight:.infinity)
            } else {
                VStack(spacing:10) {
                    if let issue { Text(issue).font(.caption).foregroundStyle(MarketPalette.muted) }
                    else if Self.brtSource == nil || Self.macdSource == nil { Text("外盘指标资源缺失").font(.caption).foregroundStyle(MarketPalette.muted) }
                    else { ProgressView() }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if current != nil, let issue = issue ?? chartIssue {
                Text(issue).font(.caption2).foregroundStyle(MarketPalette.muted)
                    .padding(.vertical,4)
            }
        }
        .foregroundStyle(MarketPalette.ink)
        .background(backgroundStyle.chart)
        .navigationTitle("外盘")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible,for:.navigationBar)
        .task(id:taskKey) {
            guard scene == .active else { return }
            let requested = key, selected = instrument, interval = period
            issue=nil;chartIssue=nil
            while !Task.isCancelled {
                do {
                    let result = try await ExternalQuoteData.load(selected,interval)
                    guard !Task.isCancelled, requested == key else { return }
                    if result != current { snapshot=result;snapshotKey=requested }
                    issue=nil
                } catch {
                    guard !Task.isCancelled, requested == key else { return }
                    issue="外盘更新失败：" + error.localizedDescription
                }
                // [项目设计·本轮] 此前提出15秒刷新延时外盘；仅当前可见品种，
                // SwiftUI task 随离页、切换周期/品种及后台取消；不预取其他合约。
                do { try await Task.sleep(for:.seconds(15)) } catch { return }
            }
        }
    }

    private func chart(_ snapshot:ExternalQuoteSnapshot,_ brt:String,_ macd:String) -> some View {
        let dark=scheme == .dark
        let mode=ThemeAppearancePreferences.resolve(ThemePalette.storedMode,light:!dark)
        let payload=VelaPayload(symbol:instrument.id,timeframe:period.timeframe,bars:snapshot.bars,
            studies:[.init(id:"external.brt",title:"BRT",source:brt,placement:"overlay"),
                     .init(id:"external.macd",title:"MACD 流焰",source:macd,placement:"pane")],
            tick:snapshot.displayQuantum,multiplier:nil,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(backgroundStyle.chart,dark:dark),
            drawingToolbar:false,drawingPersistence:false,initialVisibleBars:100,
            rememberLiveZoom:false,hostAttribution:true,compactDetail:true,
            downHollow:candleAppearance.downHollow,appearanceMode:mode,
            paneWeights:[4,1],paneResizeEnabled:false)
        return VelaSurface(payload:payload,interactive:true,onCrosshair:{_ in},
            onError:{chartIssue=$0},onSwipe:{_ in},onApplied:{_,_ in})
    }
}
