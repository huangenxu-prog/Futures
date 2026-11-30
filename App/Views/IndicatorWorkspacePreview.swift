import SwiftUI

/// Preview shares the official renderer and numerical pipeline.
struct IndicatorWorkspacePreview:View {
    let bars:[FormulaBar]
    let settings:ChartDisplaySettings
    @Environment(\.colorScheme) private var scheme
    @State private var output=KLineIndicatorData.Result()
    private var samples:[MarketBar] {
        bars.enumerated().map{i,b in
            MarketBar(time:1_700_000_000+Int64(i)*60,open:b.open,high:b.high,low:b.low,close:b.close,
                      preSettlement:nil,volume:Int64(exactly:b.volume ?? 0) ?? 0,openInterest:b.openInterest,closeInterest:b.closeInterest)
        }
    }
    var body:some View {
        let dark=scheme == .dark
        let p=KLineChartCandidate.Palette(dark:dark,hollow:true,up:"#FF4444",down:"#00B578",doji:dark ? "#FFFFFF":"#000000",background:dark ? "#101010":"#FFFFFF")
        KLineChartCandidate(symbol:"PREVIEW",period:60,bars:samples,palette:p,precision:2,
          indicators:output.indicators,nativeIndicators:KLineIndicatorData.native(settings),hasMoreHistory:false,preview:true,
          onCrosshair:{_ in},onHistory:{_ in .init(bars:[],more:false)})
          .allowsHitTesting(false)
          .task(id:try? JSONEncoder().encode(settings)){
              let data=samples,config=settings
              let result=await Task.detached(priority:.userInitiated){
                  KLineIndicatorData.calculate(data,settings:config,colors:["#FFD34E","#4C8DFF","#B57CFF"],up:p.up,down:p.down,neutral:p.doji)
              }.value
              if !Task.isCancelled{output=result}
          }
          .accessibilityLabel("指标预览")
    }
}
