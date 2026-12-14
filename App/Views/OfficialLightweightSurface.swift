import protocol SwiftUI.UIViewRepresentable
import UIKit
import LightweightCharts

/// Official, unmodified TradingView iOS wrapper. No custom WebView, Canvas
/// renderer, or synchronous Swift callbacks in the chart's formatting path.
struct OfficialLightweightSurface: UIViewRepresentable {
    let payload: VelaPayload
    let interactive: Bool
    let onCrosshair: (Int64?) -> Void
    let onError: (String?) -> Void
    let onHistory: (Int64,Int) async throws -> [VelaBar]
    let onSwipe: (Int) -> Void
    let onApplied: (Int64,Double) -> Void
    let onViewport: (Int64,Int64) -> Void
    let onInputProbe: (String) -> Void
    let contractPaging: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> LightweightCharts {
        let chart=LightweightCharts(options: Coordinator.options(payload),loadDelegate:context.coordinator)
        chart.accessibilityIdentifier="lightweight.chart.surface"
        #if DEBUG
        if payload.viewportProbe {NSLog("LW_ROUTE_CREATE symbol=\(payload.symbol) bars=\(payload.bars.count) active=\(interactive)")}
        #endif
        chart.clearWebViewBackground()
        context.coordinator.attach(chart)
        return chart
    }
    func updateUIView(_ view: LightweightCharts, context: Context) {
        context.coordinator.update(self)
    }
    static func dismantleUIView(_ view: LightweightCharts,coordinator:Coordinator) {
        coordinator.stop()
        view.remove()
    }

    @MainActor
    final class Coordinator: NSObject, LightweightChartsDelegate, TimeScaleDelegate, JavaScriptErrorDelegate, UIGestureRecognizerDelegate {
        private var parent:OfficialLightweightSurface
        private weak var chart:LightweightCharts?
        private var candles:CandlestickSeries?
        private var scale:(any TimeScaleApi)?
        private var sent:VelaPayload?
        private var rows:[MarketBar]=[]
        private var ready=false,closed=false,dragging=false,pinching=false,exhausted=false
        private var interacting:Bool {dragging || pinching}
        private var interactionResume:Task<Void,Never>?
        private var deferHeavyWork:Bool {interacting || interactionResume != nil}
        private var range:LogicalRange?
        private var epoch=UUID()
        private var tailFlushTask:Task<Void,Never>?
        private var dataVersion:UInt64=0
        private var structureVersion:UInt64=0
        private struct PendingStudy {
            let result:LightweightPreviewStudies.Result
            let version,structure:UInt64
        }
        private var studyResults:[String:LightweightPreviewStudies.Result]=[:]
        private var studyVersions:[String:UInt64]=[:]
        private var pendingStudyResults:[String:PendingStudy]=[:]
        private var studyFlushTask:Task<Void,Never>?
        private var paneAssignments:[String:Int]=[:]
        private var historyTask:Task<Void,Never>?
        private var historyRun:UUID?
        private var formulaTask:Task<Void,Never>?
        private var crosshairTask:Task<Void,Never>?
        private var headerFlushTask:Task<Void,Never>?
        private var lastHeaderTime:Int64?
        private var pendingHeaderTime:Int64?
        private var lastHeaderEmit = -Double.infinity
        private var pendingFormula=false
        private var initialStudies=true
        private var auditTask:Task<Void,Never>?
        private var lastAudit = -Double.infinity
        private var pan:UIPanGestureRecognizer?
        private var pinch:UIPinchGestureRecognizer?
        private var lines:[String:LineSeries]=[:]
        private var histograms:[String:HistogramSeries]=[:]
        private var lineData:[String:[LineData]]=[:]
        private var histogramData:[String:[HistogramData]]=[:]
        private var paints:[Int64:NativePineVisualProjection.PaintedCandle]=[:]
        private var drawingCommand:UUID?
        init(_ parent:OfficialLightweightSurface) { self.parent=parent }

        static func options(_ p:VelaPayload)->ChartOptions {
            let ink=ChartColor(rawValue:p.dark ? "#a8adb8":"#666c78")
            return ChartOptions(autoSize:true,
                layout:.init(background:.solid(p.background),textColor:ink,fontSize:10,attributionLogo:true),
                timeScale:TimeScaleOptions(rightOffset:1,barSpacing:6,minBarSpacing:0.5,borderVisible:false,
                    timeVisible:true,secondsVisible:false),
                localization:LocalizationOptions(locale:"zh-CN"),
                handleScroll:.options(.init(pressedMouseMove:true,horzTouchDrag:true,vertTouchDrag:false)))
        }
        private func applyLocalTimeFormatters(_ chart:LightweightCharts) {
            // WebKit async bootstrap cannot bridge a JS function completion
            // value. Install these supported options after createChart succeeds.
            // Execute date formatting locally in JavaScript, never via a
            // synchronous WebKit prompt into the Swift main actor.
            let stamp="(()=>{const f=new Intl.DateTimeFormat('zh-CN',{timeZone:'Asia/Shanghai',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});return t=>f.format(new Date(t*1000))})()"
            let tick="(()=>{const f=[{year:'numeric'},{month:'2-digit'},{month:'2-digit',day:'2-digit'},{hour:'2-digit',minute:'2-digit',hourCycle:'h23'}].map(o=>new Intl.DateTimeFormat('zh-CN',{...o,timeZone:'Asia/Shanghai'}));return (t,k)=>f[Math.min(3,k)].format(new Date(t*1000))})()"
            chart.applyOptions(options:.init(timeScale:.init(tickMarkFormatter:.javaScript(tick)),
                localization:.init(locale:"zh-CN",timeFormatter:.javaScript(stamp))))
        }
        private func candleOptions(_ p:VelaPayload)->CandlestickSeriesOptions {
            let up=ChartColor(rawValue:p.up),down=ChartColor(rawValue:p.down)
            let tick=p.tick.flatMap{$0.isFinite && $0>0 ? $0:nil}
            return .init(priceFormat:tick.map{.builtIn(.init(type:.price,minMove:$0))},
                upColor:p.hollow ? ChartColor(UIColor.clear):up,downColor:down,
                wickVisible:true,borderVisible:true,borderUpColor:up,borderDownColor:down,wickUpColor:up,wickDownColor:down)
        }
        private func data(_ b:MarketBar)->CandlestickData {
            let p=parent.payload, up=b.close>b.open
            let neutral=b.close==b.open
            let tone=ChartColor(rawValue:neutral ? (p.dark ? "#eeeeee":"#777777") : (up ? p.up:p.down))
            let raw=paints[b.time]
            // Never replace exchange OHLC with synthetic formula candles.
            let paint=raw.flatMap{ $0.open==b.open && $0.high==b.high && $0.low==b.low && $0.close==b.close ? $0:nil }
            return .init(time:.utc(timestamp:Double(b.time)),open:b.open,high:b.high,low:b.low,close:b.close,
                color:up && p.hollow ? ChartColor(UIColor.clear):paint?.bodyColor.map(ChartColor.init(rawValue:)) ?? tone,
                borderColor:paint?.borderColor.map(ChartColor.init(rawValue:)) ?? tone,
                wickColor:paint?.wickColor.map(ChartColor.init(rawValue:)) ?? tone)
        }
        func attach(_ view:LightweightCharts) {
            chart=view
            view.errorDelegate=self
            let recognizer=UIPanGestureRecognizer(target:self,action:#selector(panned(_:)))
            recognizer.maximumNumberOfTouches=1;recognizer.cancelsTouchesInView=false
            recognizer.delegate=self;view.addGestureRecognizer(recognizer);pan=recognizer
            recognizer.isEnabled=parent.interactive
            // Passive observer only: the official WebView handles the actual zoom.
            #if DEBUG
            if parent.payload.viewportProbe,ProcessInfo.processInfo.arguments.contains("-lightweight-no-pinch-observer") {
                NSLog("LW_ROUTE_PINCH_OBSERVER_DISABLED")
                return
            }
            #endif
            let zoom=UIPinchGestureRecognizer(target:self,action:#selector(pinched(_:)))
            zoom.cancelsTouchesInView=false;zoom.delegate=self;view.addGestureRecognizer(zoom)
            zoom.isEnabled=parent.interactive;pinch=zoom
        }
        func lightweightChartsDidLoad(_ chart:LightweightCharts) {
            guard !closed,!ready else{return}
            #if DEBUG
            if parent.payload.viewportProbe {NSLog("LW_ROUTE_LOAD symbol=\(parent.payload.symbol) bars=\(parent.payload.bars.count) active=\(parent.interactive)") }
            #endif
            self.chart=chart
            applyLocalTimeFormatters(chart)
            candles=chart.addCandlestickSeries(options:candleOptions(parent.payload))
            let scale=chart.timeScale();self.scale=scale;scale.delegate=self
            scale.subscribeVisibleLogicalRangeChange()
            if parent.payload.viewportProbe {scale.subscribeVisibleTimeRangeChange()}
            crosshairTask=Task { @MainActor [weak self,weak chart] in
                guard let chart else{return}
                for await event in chart.crosshairMoveEvents {
                    guard let self,!Task.isCancelled,!closed else{return}
                    guard parent.interactive,!rows.isEmpty else{continue}
                    if case let .utc(timestamp)?=event.time,let t=Int64(exactly:timestamp),
                       let first=rows.first?.time,let last=rows.last?.time,t>=first,t<=last { publishHeader(t) }
                    else { publishHeader(nil) }
                }
            }
            ready=true;flush()
        }
        // Official chart owns the actual crosshair. Only SwiftUI's selected
        // candle readout is coalesced: keep the latest value and clear promptly.
        private func publishHeader(_ time:Int64?) {
            guard !closed,parent.interactive else{return}
            pendingHeaderTime=time
            if time==nil {
                headerFlushTask?.cancel();headerFlushTask=nil
                if lastHeaderTime != nil {lastHeaderTime=nil;parent.onCrosshair(nil)}
                lastHeaderEmit = -Double.infinity
                return
            }
            let now=ProcessInfo.processInfo.systemUptime
            if now-lastHeaderEmit>=0.05 && headerFlushTask==nil {
                flushHeader();return
            }
            guard headerFlushTask==nil,lastHeaderTime != time else{return}
            let token=epoch
            let delay=max(0,0.05-(now-lastHeaderEmit))
            headerFlushTask=Task { @MainActor [weak self] in
                do {try await Task.sleep(for:.seconds(delay))}catch{return}
                guard let self,!Task.isCancelled,!closed,epoch==token else{return}
                headerFlushTask=nil
                guard parent.interactive else{return}
                flushHeader()
            }
        }
        private func flushHeader() {
            guard lastHeaderTime != pendingHeaderTime else{return}
            lastHeaderTime=pendingHeaderTime
            lastHeaderEmit=ProcessInfo.processInfo.systemUptime
            parent.onCrosshair(lastHeaderTime)
        }
        private func resetHeader() {
            headerFlushTask?.cancel();headerFlushTask=nil
            pendingHeaderTime=nil
            lastHeaderTime=nil
            lastHeaderEmit = -Double.infinity
        }
        func lightweightCharts(_ chart:LightweightCharts,didFailLoadWithError error:Error) {
            #if DEBUG
            if parent.payload.viewportProbe {NSLog("LW_ROUTE_BOOTSTRAP_ERROR \(String(describing:error))")}
            #endif
            parent.onError(error.localizedDescription)
        }
        func didFailEvaluateScript(_ script:String,withError error:Error) {
            guard !closed else{return}
            parent.onError(error.localizedDescription)
            #if DEBUG
            if parent.payload.viewportProbe {NSLog("LW_ROUTE_BRIDGE_ERROR \(String(describing:error))")}
            #endif
            DevicePerformanceCapture.shared.record("LIGHTWEIGHT_OFFICIAL_BRIDGE_ERROR "+error.localizedDescription)
        }
        func update(_ next:OfficialLightweightSurface) {
            let old=parent.payload, wasInteractive=parent.interactive
            parent=next
            if pan?.isEnabled != next.interactive {pan?.isEnabled=next.interactive}
            if pinch?.isEnabled != next.interactive {pinch?.isEnabled=next.interactive}
            if !next.interactive {dragging=false;pinching=false;interactionResume?.cancel();interactionResume=nil;resetHeader()}
            if old.sourceKey != next.payload.sourceKey || old.symbol != next.payload.symbol || old.timeframe != next.payload.timeframe || (!old.bars.isEmpty && next.payload.bars.isEmpty) {
                epoch=UUID();resetHeader();interactionResume?.cancel();interactionResume=nil;cancelTailFlush();cancelHistory();formulaTask?.cancel();formulaTask=nil
                dataVersion=0;structureVersion=0;resetStudyResults()
                rows=[];sent=nil;range=nil;paints=[:];exhausted=false;pendingFormula=false;initialStudies=true
                auditTask?.cancel();auditTask=nil;lastAudit = -Double.infinity
                clearStudies();candles?.setData(data:[CandlestickData]())
            }
            if !next.interactive || next.payload.historyLimit==0 {cancelHistory()}
            if old.studies != next.payload.studies || old.tick != next.payload.tick || old.multiplier != next.payload.multiplier {
                initialStudies=true;structureVersion &+= 1
                // Preserve unchanged indicator execution caches in the worker;
                // remove obsolete visual results on the next scheduled apply.
                let unchanged:Set<String> = old.tick == next.payload.tick && old.multiplier == next.payload.multiplier
                    ? Set(next.payload.studies.filter{old.studies.contains($0)}.map(\.id)) : []
                studyResults=studyResults.filter{unchanged.contains($0.key)}
                studyVersions=studyVersions.filter{unchanged.contains($0.key)}
                pendingStudyResults.removeAll()
                cancelStudyFlush()
                if ready,!closed {applyStudies(orderedStudyResults(),dirty:[])}
            }
            requestFlush()
            // A preloaded neighbor may already have submitted identical bars.
            // Activation must resume its pending studies even when flush is a no-op.
            if !wasInteractive && next.interactive {
                scheduleStudyFlush()
                if pendingFormula {scheduleStudies()}
            }
        }
        private func cancelTailFlush() {
            tailFlushTask?.cancel();tailFlushTask=nil
        }
        private func requestFlush() {
            guard ready,!closed else{return}
            let p=parent.payload
            guard sent?.matches(p) != true else{return}
            // Only same-candle authoritative deltas may be coalesced. An SDK
            // full frame (including rollover/correction) is a barrier and
            // contains the final previous candle; never discard that frame.
            if let prior=sent,p.tailUpdate(after:prior) != nil {
                guard tailFlushTask==nil else{return}
                let token=epoch
                tailFlushTask=Task { @MainActor [weak self] in
                    do {try await Task.sleep(for:.milliseconds(50))}catch{return}
                    guard let self,!Task.isCancelled,!closed,epoch==token else{return}
                    tailFlushTask=nil;flush()
                }
                return
            }
            cancelTailFlush();flush()
        }
        private func flush() {
            guard ready,!closed,let candles,let chart else{return}
            let p=parent.payload
            guard sent?.matches(p) != true else{return}
            let previous=sent
            let first=rows.isEmpty
            let colorChanged=previous.map{$0.up != p.up || $0.down != p.down || $0.hollow != p.hollow || $0.dark != p.dark} ?? true
            let layoutChanged=previous.map{$0.background != p.background || $0.dark != p.dark} ?? true
            let priceFormatChanged=previous.map{$0.tick != p.tick} ?? true
            let sourceChanged=previous.map { prior in
                prior.sourceRevision != p.sourceRevision || prior.bars.count != p.bars.count ||
                prior.bars.last != p.bars.last || (p.sourceRevision == nil && prior.bars != p.bars)
            } ?? true
            sent=p
            // Theme changes must not reset zoom, scroll or the time axis.
            if layoutChanged {chart.applyOptions(options:.init(layout:.init(background:.solid(p.background),textColor:ChartColor(rawValue:p.dark ? "#a8adb8":"#666c78"),fontSize:10,attributionLogo:true)))}
            if colorChanged || priceFormatChanged {candles.applyOptions(options:candleOptions(p))}
            guard !p.bars.isEmpty else {if !rows.isEmpty {rows=[];candles.setData(data:[CandlestickData]())};return}
            let started=ProcessInfo.processInfo.systemUptime
            if sourceChanged,!colorChanged,let prior=previous,p.tailUpdate(after:prior) != nil,let b=p.bars.last,rows.last?.time==b.time {
                dataVersion &+= 1
                let old=rows[rows.count-1]
                rows[rows.count-1]=b
                // Volume-only deltas still feed Pine, but cannot change OHLC.
                if old.open != b.open || old.high != b.high || old.low != b.low || old.close != b.close {candles.update(bar:data(b))}
            }else if sourceChanged || colorChanged {
                let older=rows.prefix{ $0.time < p.bars[0].time }
                let next=Array((Array(older)+p.bars).suffix(8964))
                // An append or forming-bar correction does not recreate the
                // series, its scale, or the chart viewport.
                if next != rows {
                    dataVersion &+= 1
                    structureVersion &+= 1
                }
                if !colorChanged,next != rows,!rows.isEmpty,next.count>=rows.count,
                   next.prefix(rows.count-1).elementsEqual(rows.dropLast()),
                   next[rows.count-1].time==rows.last?.time {
                    let oldLast=rows.last!
                    for b in next.dropFirst(rows.count-1) where b != oldLast {candles.update(bar:data(b))}
                }else if colorChanged || next != rows {candles.setData(data:next.map(data))}
                rows=next
            }
            if first {
                scale?.setVisibleLogicalRange(range:.init(from:Double(max(0,rows.count-52)),to:Double(rows.count+1)))
                #if DEBUG
                if p.viewportProbe {NSLog("LW_ROUTE_FIRST symbol=\(p.symbol) bars=\(rows.count) active=\(parent.interactive)")}
                #endif
            }
            if sourceChanged {
                let latest=rows.last!.time, token=epoch,version=dataVersion
                DispatchQueue.main.async { [weak self] in
                    guard let self,!closed,epoch==token,version==dataVersion,parent.payload.sourceKey==p.sourceKey,!parent.payload.bars.isEmpty else{return}
                    parent.onApplied(latest,(ProcessInfo.processInfo.systemUptime-started)*1000)
                }
            }
            if let cmd=p.drawingCommand,cmd.id != drawingCommand {
                drawingCommand=cmd.id
                parent.onError("官方封装对照版：画线工具尚未适配")
            }
            // Viewport/drawing-only updates do not require another Pine pass.
            let studiesChanged=previous.map { prior in
                prior.studies != p.studies || prior.tick != p.tick || prior.multiplier != p.multiplier || sourceChanged
            } ?? true
            if studiesChanged {scheduleStudies()}
            sampleOfficialTail()
        }
        // The official wrapper owns rendering. Read its own series only when
        // opt-in diagnostics are active, never synthesize a price from Quote SSE.
        private func sampleOfficialTail() {
            guard DevicePerformanceCapture.shared.running, auditTask==nil,
                  let expected=rows.last,let scale,let candles else{return}
            let now=ProcessInfo.processInfo.systemUptime
            guard now-lastAudit>=1 else{return}
            lastAudit=now
            let token=epoch,symbol=parent.payload.symbol,timeframe=parent.payload.timeframe
            auditTask=Task { @MainActor [weak self] in
                guard let self else{return}
                defer{if epoch==token {auditTask=nil}}
                do{
                    guard let index=try await scale.timeToIndex(time:.utc(timestamp:Double(expected.time)),findNearest:false),
                          let actual=try await candles.dataByIndex(logicalIndex:index,mismatchDirection:nil) else{
                        if !Task.isCancelled,epoch==token {DevicePerformanceCapture.shared.record("LIGHTWEIGHT_TAIL_READBACK_MISSING symbol=\(symbol) timeframe=\(timeframe) time=\(expected.time)")}
                        return
                    }
                    guard !Task.isCancelled,epoch==token else{return}
                    // An intervening SSE event makes this comparison inconclusive.
                    guard rows.last==expected else{return}
                    let same=actual.time == .utc(timestamp:Double(expected.time)) && actual.open==expected.open && actual.high==expected.high && actual.low==expected.low && actual.close==expected.close
                    DevicePerformanceCapture.shared.record("LIGHTWEIGHT_TAIL_READBACK symbol=\(symbol) timeframe=\(timeframe) time=\(expected.time) sdk_close=\(expected.close) official_close=\(actual.close.map{String($0)} ?? "nil") match=\(same)")
                }catch is CancellationError {} catch {
                    if !Task.isCancelled,epoch==token {DevicePerformanceCapture.shared.record("LIGHTWEIGHT_TAIL_READBACK_ERROR "+error.localizedDescription)}
                }
            }
        }
        private func clearStudies() {
            if let chart {for s in lines.values {chart.removeSeries(seriesApi:s)};for s in histograms.values {chart.removeSeries(seriesApi:s)}}
            lines=[:];histograms=[:];lineData=[:];histogramData=[:]
        }
        private func cancelStudyFlush() {
            studyFlushTask?.cancel();studyFlushTask=nil
        }
        private func resetStudyResults() {
            cancelStudyFlush();pendingStudyResults.removeAll()
            studyResults.removeAll();studyVersions.removeAll();paneAssignments.removeAll()
        }
        private func orderedStudyResults()->[LightweightPreviewStudies.Result] {
            parent.payload.studies.compactMap{studyResults[$0.id]}
        }
        private func enqueueStudy(_ result:LightweightPreviewStudies.Result,token:UUID,version:UInt64,structure:UInt64,payload:VelaPayload) {
            guard !closed,epoch==token,structure==structureVersion,
                  payload.studies==parent.payload.studies,payload.tick==parent.payload.tick,
                  payload.multiplier==parent.payload.multiplier,version<=dataVersion,
                  version >= (studyVersions[result.id] ?? 0),
                  version >= (pendingStudyResults[result.id]?.version ?? 0) else{return}
            // Retain the newest valid completed result during a gesture.
            // Do not discard it and repeat the formula after every swipe.
            pendingStudyResults[result.id] = .init(result:result,version:version,structure:structure)
            scheduleStudyFlush()
        }
        private func scheduleStudyFlush() {
            guard !closed,parent.interactive,!deferHeavyWork,studyFlushTask==nil,!pendingStudyResults.isEmpty else{return}
            let token=epoch
            studyFlushTask=Task { @MainActor [weak self] in
                do {try await Task.sleep(for:.milliseconds(50))}catch{return}
                guard let self,!Task.isCancelled,epoch==token else{return}
                studyFlushTask=nil
                // The gesture may have started during the coalescing window.
                // Keep valid results until the last finger leaves the chart.
                guard !closed,parent.interactive,!deferHeavyWork else{return}
                let batch=pendingStudyResults
                pendingStudyResults.removeAll()
                var dirty=Set<String>()
                for (id,item) in batch where item.structure==structureVersion && item.version >= (studyVersions[id] ?? 0) {
                    guard parent.payload.studies.contains(where:{$0.id==id}) else{continue}
                    studyVersions[id]=item.version;studyResults[id]=item.result;dirty.insert(id)
                }
                if !dirty.isEmpty {applyStudies(orderedStudyResults(),dirty:dirty)}
            }
        }
        private func scheduleStudies() {
            pendingFormula=true
            guard !deferHeavyWork,formulaTask==nil,!closed,parent.interactive,!rows.isEmpty else{return}
            let token=epoch
            formulaTask=Task { @MainActor [weak self] in
                guard let self else{return}
                defer {if epoch==token {formulaTask=nil;if pendingFormula && !deferHeavyWork {scheduleStudies()}}}
                // Initial load/contract change is not a high-frequency tick.
                if !initialStudies {do {try await Task.sleep(for:.milliseconds(50))}catch{return}}
                while pendingFormula && !Task.isCancelled && epoch==token && !deferHeavyWork && parent.interactive {
                    pendingFormula=false
                    let payload=parent.payload,snapshot=rows,version=dataVersion,structure=structureVersion
                    await LightweightPreviewStudies.evaluate(payload,rows:snapshot,epoch:token,revision:version) { [weak self] result in
                        await self?.enqueueStudy(result,token:token,version:version,structure:structure,payload:payload)
                    }
                    guard !Task.isCancelled,epoch==token else{return}
                    if !parent.interactive {pendingFormula=true;return}
                    // Reject old structural frames, parameter changes and any
                    // result older than the latest indicator batch. For a
                    // continuously forming candle allow monotonic results;
                    // requiring exact equality would starve slow Pine studies.
                    if structure != structureVersion || payload.studies != parent.payload.studies || payload.tick != parent.payload.tick || payload.multiplier != parent.payload.multiplier {
                        pendingFormula=true;continue
                    }
                    initialStudies=false
                    if version != dataVersion {pendingFormula=true}
                    if pendingFormula {do{try await Task.sleep(for:.milliseconds(50))}catch{return}}
                }
            }
        }
        private func applyStudies(_ results:[LightweightPreviewStudies.Result],dirty:Set<String>) {
            guard let chart,let candles else{return}
            // Preserve the configured order even when a fast later study
            // arrives first. Recreate series only if pane topology changes.
            var assignments:[String:Int]=[:],nextPane=1
            for r in results where r.projection != nil {
                assignments[r.id]=r.placement=="pane" ? nextPane:0
                if r.placement=="pane" {nextPane+=1}
            }
            let topologyChanged=paneAssignments.contains { id,index in
                assignments[id].map{$0 != index} ?? false
            }
            if topologyChanged {clearStudies()}
            paneAssignments=assignments
            let changed=topologyChanged ? Set(results.map(\.id)):dirty
            var liveLines=Set<String>(),liveHist=Set<String>(),newPaints:[Int64:NativePineVisualProjection.PaintedCandle]=[:],warnings:[String]=[]
            for r in results {
                guard let p=r.projection else{warnings.append(r.title+": "+(r.error ?? "无结果"));continue}
                if !p.unsupported.isEmpty || !p.gradients.isEmpty || !p.labels.isEmpty || !p.tables.isEmpty || !p.markers.isEmpty || !p.glyphs.isEmpty || !p.levels.isEmpty || !p.circles.isEmpty {
                    warnings.append(r.title+": 部分高级绘图待适配")
                }
                let pi=assignments[r.id] ?? 0
                let scaleID=r.placement=="attached" ? "": "right"
                for l in p.lines {
                    let key=r.id+"."+l.id
                    liveLines.insert(key)
                    if !changed.contains(r.id),lines[key] != nil {continue}
                    let series=lines[key] ?? chart.addLineSeries(options:.init(lastValueVisible:false,priceScaleId:scaleID,priceLineVisible:false,crosshairMarkerVisible:false),paneIndex:pi)
                    lines[key]=series
                    let data=(r.linePoints[l.id] ?? []).compactMap { point -> LineData? in
                        guard r.times.indices.contains(point.index) else{return nil}
                        return .init(time:.utc(timestamp:Double(r.times[point.index])),value:point.value,color:point.color.map(ChartColor.init(rawValue:)))
                    }
                    if let old=lineData[key],!old.isEmpty,data.count>=old.count,data.prefix(old.count-1).elementsEqual(old.dropLast()),data[old.count-1].time==old.last?.time {
                        for d in data.dropFirst(old.count-1) where old.last != d {series.update(bar:d)}
                    }else if lineData[key] != data {series.setData(data:data)}
                    lineData[key]=data
                }
                for (index,h) in p.histograms.enumerated() {
                    let key=r.id+".hist."+String(index)
                    liveHist.insert(key)
                    if !changed.contains(r.id),histograms[key] != nil {continue}
                    let series=histograms[key] ?? chart.addHistogramSeries(options:.init(lastValueVisible:false,priceScaleId:scaleID,priceLineVisible:false),paneIndex:pi)
                    histograms[key]=series
                    let data=h.points.compactMap{ point -> HistogramData? in
                        guard r.times.indices.contains(point.index) else{return nil}
                        return .init(time:.utc(timestamp:Double(r.times[point.index])),value:point.value,color:point.color.map(ChartColor.init(rawValue:)))
                    }
                    if let old=histogramData[key],!old.isEmpty,data.count>=old.count,data.prefix(old.count-1).elementsEqual(old.dropLast()),data[old.count-1].time==old.last?.time {
                        for d in data.dropFirst(old.count-1) where old.last != d {series.update(bar:d)}
                    }else if histogramData[key] != data {series.setData(data:data)}
                    histogramData[key]=data
                }
                for paint in p.paintedCandles where r.times.indices.contains(paint.index){newPaints[r.times[paint.index]]=paint}
            }
            for key in Array(lines.keys) where !liveLines.contains(key){if let s=lines.removeValue(forKey:key){chart.removeSeries(seriesApi:s)};lineData[key]=nil}
            for key in Array(histograms.keys) where !liveHist.contains(key){if let s=histograms.removeValue(forKey:key){chart.removeSeries(seriesApi:s)};histogramData[key]=nil}
            if paints != newPaints {
                let changed=Set(paints.keys).union(newPaints.keys).filter{paints[$0] != newPaints[$0]}
                paints=newPaints
                if changed.count==1,let last=rows.last,changed.contains(last.time) {candles.update(bar:data(last))}
                else {candles.setData(data:rows.map(data))}
            }
            parent.onError(warnings.isEmpty ? nil:warnings.joined(separator:"；"))
            if parent.payload.viewportProbe {parent.onInputProbe("rows=\(rows.count) lightweight studies=\(results.filter{$0.projection != nil}.count) painted=\(paints.count) pending=\(warnings.joined(separator:";"))")}
        }
        func didVisibleLogicalRangeChange(onTimeScale timeScale:any TimeScaleApi,parameters:LogicalRange?) {
            range=parameters
            if let parameters,parameters.from<300 {loadHistory()}
        }
        func didVisibleTimeRangeChange(onTimeScale timeScale:any TimeScaleApi,parameters:TimeRange?) {
            guard let p=parameters,case let .utc(a)=p.from,case let .utc(b)=p.to,let x=Int64(exactly:a*1000),let y=Int64(exactly:b*1000),x<y else{return}
            #if DEBUG
            if parent.payload.viewportProbe {NSLog("LW_ROUTE_VIEWPORT \(x),\(y)")}
            #endif
            parent.onViewport(x,y)
        }
        func didReceiveTimeScaleSizeChangeWithParameters(onTimeScale timeScale:any TimeScaleApi,parameters:Rectangle?) {}
        private func cancelHistory() {
            historyRun=nil
            historyTask?.cancel();historyTask=nil
        }
        private func loadHistory() {
            guard !closed,!exhausted,historyTask==nil,parent.interactive,parent.payload.historyLimit>0,
                  let first=rows.first?.time,rows.count<8964 else{return}
            let token=epoch,request=parent.onHistory,run=UUID()
            historyRun=run
            historyTask=Task { @MainActor [weak self] in
                guard let self else{return}
                defer{if epoch==token && historyRun==run {historyRun=nil;historyTask=nil}}
                do{
                    let page=try await request(first,min(2000,8964-rows.count))
                    guard !Task.isCancelled,epoch==token,historyRun==run,parent.interactive,parent.payload.historyLimit>0,rows.first?.time==first else{return}
                    let older=page.filter{$0.time/1000<first}.map{b in MarketBar(time:b.time/1000,open:b.open,high:b.high,low:b.low,close:b.close,preSettlement:nil,volume:b.volume,openInterest:b.openInterest,closeInterest:b.closeInterest)}
                    if older.isEmpty {exhausted=true;return}
                    // Official time-scale API: preserve the viewport using
                    // logical index shift, not repeated get/set time ranges.
                    while deferHeavyWork && !Task.isCancelled {try await Task.sleep(for:.milliseconds(60))}
                    guard !Task.isCancelled,epoch==token,historyRun==run,parent.interactive,parent.payload.historyLimit>0,rows.first?.time==first else{return}
                    // Live rollover can consume capacity while the page is in flight.
                    let inserted=Array(older.suffix(max(0,8964-rows.count)))
                    guard !inserted.isEmpty else{return}
                    let view=range
                    rows=inserted+rows
                    dataVersion &+= 1;structureVersion &+= 1
                    candles?.setData(data:rows.map(data))
                    if let view {scale?.setVisibleLogicalRange(range:.init(from:view.from+Double(inserted.count),to:view.to+Double(inserted.count)))}
                    scheduleStudies()
                }catch is CancellationError {} catch {
                    if !Task.isCancelled,epoch==token,historyRun==run {parent.onError(error.localizedDescription)}
                }
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer)->Bool {
            guard parent.interactive,!closed else{return false}
            if gestureRecognizer is UIPinchGestureRecognizer {return true}
            guard let g=gestureRecognizer as? UIPanGestureRecognizer,let view=g.view else{return false}
            // Leave physical left-edge navigation to the enclosing page.
            let point=g.location(in:view),delta=g.translation(in:view)
            return point.x-delta.x>20
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool {
            !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        private func resumeAfterGesture() {
            guard !interacting else{return}
            interactionResume?.cancel()
            let token=epoch
            interactionResume=Task { @MainActor [weak self] in
                // Allow the official renderer to settle before expensive pane/series work.
                do {try await Task.sleep(for:.milliseconds(100))}catch{return}
                guard let self,!Task.isCancelled,!closed,epoch==token else{return}
                interactionResume=nil
                guard !interacting,parent.interactive else{return}
                scheduleStudyFlush()
                if pendingFormula {scheduleStudies()}
            }
        }
        @objc private func panned(_ g:UIPanGestureRecognizer) {
            switch g.state {
            case .began,.changed:
                dragging=true;interactionResume?.cancel();interactionResume=nil
            case .ended,.cancelled,.failed:
                dragging=false
                if !pinching,g.state == .ended,parent.contractPaging,let d=ContractPageSwipe.direction(g.translation(in:g.view)){parent.onSwipe(d)}
                resumeAfterGesture()
            default:break
            }
        }
        @objc private func pinched(_ g:UIPinchGestureRecognizer) {
            #if DEBUG
            if parent.payload.viewportProbe,g.state != .changed {NSLog("LW_ROUTE_PINCH_OBSERVER state=\(g.state.rawValue) scale=\(g.scale)")}
            #endif
            switch g.state {
            case .began,.changed:
                pinching=true;interactionResume?.cancel();interactionResume=nil
            case .ended,.cancelled,.failed:
                pinching=false;resumeAfterGesture()
            default:break
            }
        }
        func stop() {
            closed=true;epoch=UUID();resetHeader();resetStudyResults();cancelTailFlush();cancelHistory();formulaTask?.cancel();crosshairTask?.cancel();auditTask?.cancel()
            interactionResume?.cancel();interactionResume=nil
            if let pan {chart?.removeGestureRecognizer(pan)}
            if let pinch {chart?.removeGestureRecognizer(pinch)}
            chart?.errorDelegate=nil
            scale?.delegate=nil;scale=nil
        }
    }
}
