import SwiftUI
import WebKit
import UIKit

/// Opt-in actual detail route. Existing transport, settings, header and
/// surrounding UI remain in VelaChartHost. All Lightweight selections use the
/// pinned official 5.4 standalone bundle and verified offline resources.
struct LightweightWorkerDetailSurface: UIViewRepresentable {
    let payload: VelaPayload
    let interactive: Bool
    let onCrosshair: (Int64?) -> Void
    let onError: (String?) -> Void
    let onHistory: (Int64, Int) async throws -> [VelaBar]
    let onSwipe: (Int) -> Void
    let contractPaging: Bool
    let onApplied: (Int64, Double) -> Void
    let onViewport: (Int64, Int64) -> Void
    let onInputProbe: (String) -> Void
    let onDrawingProbe: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "qihuiLightweight")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.accessibilityIdentifier = "lightweight.chart.surface"
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = false
        view.backgroundColor = .clear
        context.coordinator.web = view
        if let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ChartAssets/PineRuntime/LightweightWorker") {
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        } else {
            DispatchQueue.main.async { onError("Lightweight Worker 验收资源缺失") }
        }
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.flush()
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.closed = true
        coordinator.cancelHistory()
        coordinator.cancelTailFlush()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "qihuiLightweight")
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: LightweightWorkerDetailSurface
        weak var web: WKWebView?
        var closed = false
        private var ready = false, sending = false
        private var sent: VelaPayload?
        private var epoch = UUID()
        private var revision: UInt64 = 0
        private var lastCrosshair: Int64?
        private var historyRows: [MarketBar] = []
        private var submittedRows: [MarketBar] = []
        private var historyTask: Task<Void, Never>?
        private var historyRun: UUID?
        private var exhausted = false
        private var historyVersion: UInt64 = 0
        private var sentHistoryVersion: UInt64 = 0
        private var drawingRestoreEpoch: UUID?
        private var sentPaging: Bool?
        private var acknowledgedRevision: UInt64?
        private var acknowledgedPine = false
        private var tailFlushTask: Task<Void, Never>?
        private var lastBridgeSend: TimeInterval = 0
        #if DEBUG
        private var injectedRecovery = false
        #endif
        private var documentGeneration = UUID()
        private var recoveryAttempts = 0
        private var lastDrawingCommandID: UUID?
        private var marketIdentity: (key: String?, symbol: String, timeframe: String)?
        init(_ parent: LightweightWorkerDetailSurface) { self.parent = parent }

        private struct Job: Encodable {
            let id, title, source, placement: String
            let inputJSON: String?
            let cacheable: Bool
        }
        private struct Theme: Encodable {
            let dark, hollow: Bool
            let up, down, background: String
            let tick: Double?
            let downHollow: Bool?
            let appearanceMode: String?
            let paneWeights: [Double]?
            let paneResizeEnabled: Bool
        }
        // A presentation-only snapshot contains real opening timestamps and
        // OHLCV, never fabricated Pine metadata or close-time boundaries.
        private struct ChartOnlyMarket: Encodable {
            struct Bar: Encodable {
                let openTime: Int64
                let open, high, low, close, volume: Double
                init(_ row: MarketBar) {
                    openTime = row.time * 1000
                    open = row.open; high = row.high; low = row.low
                    close = row.close; volume = Double(row.volume)
                }
            }
            let epoch, revision, symbol, timeframe: String
            let bars: [Bar]
            let renderOnly = true
        }
        private enum ChartMarket: Encodable {
            case pine(LightweightPineWorker.Market)
            case chartOnly(ChartOnlyMarket)
            func encode(to encoder: Encoder) throws {
                switch self {
                case .pine(let market): try market.encode(to: encoder)
                case .chartOnly(let market): try market.encode(to: encoder)
                }
            }
        }
        private struct Envelope: Encodable {
            let market: ChartMarket
            let studies: [Job]
            let theme: Theme
            let warnings: [String]
            let drawingPersistence: Bool
            let drawingDocument: String?
            let drawingCommand: VelaDrawingCommand?
            let drawingSymbol: String
            let contractPaging: Bool
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !closed else { return }
            ready = true
            NSLog("LW_ROUTE_WORKER_READY")
            flush()
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.onError(error.localizedDescription)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            recoverDocument("Lightweight WebContent 进程已终止")
        }
        private func recoverDocument(_ reason: String) {
            guard !closed else { return }
            ready = false; sending = false; sent = nil; drawingRestoreEpoch = nil; sentPaging = nil
            acknowledgedRevision = nil; acknowledgedPine = false
            documentGeneration = UUID(); epoch = UUID(); revision = 0
            cancelHistory(); cancelTailFlush()
            parent.onError(reason)
            guard recoveryAttempts < 2, let web,
                  let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ChartAssets/PineRuntime/LightweightWorker") else { return }
            recoveryAttempts += 1
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        func flush() {
            guard !closed, ready, !sending, let web else { return }
            let p = parent.payload
            if !parent.interactive || p.historyLimit == 0 { cancelHistory() }
            if let old = marketIdentity, old.key != p.sourceKey || old.symbol != p.symbol || old.timeframe != p.timeframe {
                cancelHistory(); cancelTailFlush(); historyRows = []; submittedRows = []; exhausted = false
                historyVersion = 0; sentHistoryVersion = 0
                epoch = UUID(); revision = 0; sent = nil
                acknowledgedRevision = nil; acknowledgedPine = false
            }
            marketIdentity = (p.sourceKey, p.symbol, p.timeframe)
            guard !p.bars.isEmpty, sent?.matches(p) != true || historyVersion != sentHistoryVersion || sentPaging != (parent.interactive && parent.contractPaging) else { return }
            // Only an acknowledged Pine snapshot and the existing source
            // revision proof allow a same-forming-bar bridge update.
            if sendTailIfPossible(p, web: web) { return }
            cancelTailFlush()
            // History is strictly earlier than the live authoritative window.
            // Live corrections win; retain the existing 8964 candle cap.
            let first = p.bars[0].time
            // [项目设计] A rolling 200-bar SSE window drops its oldest bar on
            // rollover. Keep the overlapping prefix so recursive seeds survive.
            // Never join disjoint windows across a reconnect or contract switch.
            if let prior = submittedRows.first, first > prior.time {
                if let index = submittedRows.firstIndex(where: { $0.time == first }) {
                    // A concurrent provider result may already extend left of
                    // submittedRows. Keep that new page exactly once.
                    let pendingPrefix = historyRows.prefix { $0.time < prior.time }
                    historyRows = Array((Array(pendingPrefix) + Array(submittedRows.prefix(index))).suffix(8964))
                } else {
                    cancelHistory(); historyRows.removeAll(); exhausted = false
                }
            }
            // [项目设计] Same 8964-row envelope as qihuiLWInstall, including history.
            let rows = Array((historyRows.filter { $0.time < first } + p.bars).suffix(8964))
            do {
                let period: Int
                switch p.timeframe {
                case "1D": period = 86400
                case "1W": period = 604800
                case "1M": period = 2592000
                default: period = (Int(p.timeframe) ?? 0)*60
                }
                // Reuse the existing exact native preview request conversion.
                // This placeholder is used only to obtain metadata/market;
                // it is never evaluated or passed as a study.
                let placeholder = FormulaDefinition(name: "Market envelope", source: "", overlay: false, enabled: true, parameters: nil, pine: true)
                var jobs: [Job] = [], warnings: [String] = []
                revision &+= 1
                let chartMarket: ChartMarket
                var isPine = false
                do {
                    let request = try PineChartSnapshot(symbol: p.symbol, period: period, tick: p.tick,
                        multiplier: p.multiplier, bars: rows).request(for: placeholder)
                    chartMarket = .pine(.init(request, epoch: epoch, revision: revision))
                    isPine = true
                    for s in p.studies {
                        guard let source = s.nativeType == nil ? s.source : LightweightPreviewStudies.nativeSource(s) else {
                            warnings.append(s.title + ": 暂未适配"); continue
                        }
                        jobs.append(.init(id: s.id, title: s.title, source: source, placement: s.nativeType == "volume" ? "attached" : s.placement,
                            inputJSON: s.nativeType == nil ? s.inputJSON : nil, cacheable: s.nativeType != nil))
                    }
                } catch {
                    // A missing Pine prerequisite must not blank a valid chart.
                    // No indicator is evaluated until the real metadata exists.
                    chartMarket = .chartOnly(.init(epoch: epoch.uuidString, revision: String(revision),
                        symbol: p.symbol.replacingOccurrences(of: ".", with: ":"), timeframe: p.timeframe,
                        bars: rows.map { ChartOnlyMarket.Bar($0) }))
                    if !p.studies.isEmpty { warnings.append("指标暂不可计算：" + error.localizedDescription) }
                }
                let envelope = Envelope(market: chartMarket, studies: jobs,
                    theme: .init(dark: p.dark, hollow: p.hollow, up: p.up, down: p.down, background: p.background, tick: p.tick,
                        downHollow: p.downHollow, appearanceMode: p.appearanceMode, paneWeights: p.paneWeights, paneResizeEnabled: p.paneResizeEnabled), warnings: warnings,
                    drawingPersistence: p.drawingPersistence, drawingDocument: drawingRestoreEpoch == epoch ? nil : VelaDrawingStore.load(p.symbol),
                    drawingCommand: p.drawingCommand?.id == lastDrawingCommandID ? nil : p.drawingCommand, drawingSymbol: p.symbol,
                    contractPaging: parent.interactive && parent.contractPaging)
                let json = try JSONEncoder().encode(envelope)
                guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw PineRuntimeFailure(message: "图表数据编码失败") }
                sending = true; sent = p; submittedRows = rows; sentHistoryVersion = historyVersion
                lastBridgeSend = ProcessInfo.processInfo.systemUptime
                sentPaging = parent.interactive && parent.contractPaging
                let submittedEpoch = epoch, generation = documentGeneration, submittedRevision = revision, submittedPine = isPine
                if let command = envelope.drawingCommand { lastDrawingCommandID = command.id }
                if DevicePerformanceCapture.shared.running, let newest = rows.last {
                    DevicePerformanceCapture.shared.record("LW_PRICE_SEND kind=full symbol=\(p.symbol) timeframe=\(p.timeframe) revision=\(submittedRevision) bar_start=\(newest.time) close=\(newest.close)")
                }
                // No full indicator output crosses the Swift/JS boundary.
                // This short call only acknowledges authoritative input.
                web.callAsyncJavaScript("return window.qihuiNativeSubmit(envelope)", arguments: ["envelope": object],
                    in: nil, in: .page) { [weak self] result in
                    guard let self, !closed, documentGeneration == generation else { return }
                    sending = false
                    // A completed WebKit call is not necessarily an accepted input.
                    // Recover through the existing bounded document reload, including
                    // when no subsequent market event arrives to trigger flush().
                    switch result {
                    case .success(let value) where (value as? Bool) == true:
                        break
                    case .failure(let error):
                        recoverDocument(error.localizedDescription); return
                    default:
                        recoverDocument("Lightweight 行情快照未确认"); return
                    }
                    acknowledgedRevision = submittedRevision; acknowledgedPine = submittedPine
                    drawingRestoreEpoch = submittedEpoch
                    flush()
                }
            } catch {
                parent.onError(error.localizedDescription)
            }
        }
        private func sendTailIfPossible(_ p: VelaPayload, web: WKWebView) -> Bool {
            guard acknowledgedPine, let base = acknowledgedRevision, base == revision,
                  drawingRestoreEpoch == epoch, let old = sent,
                  historyVersion == sentHistoryVersion,
                  sentPaging == (parent.interactive && parent.contractPaging),
                  let changed = p.tailUpdate(after: old),
                  submittedRows.last?.time == changed.time / 1000,
                  let newest = p.bars.last else { return false }
            // 16.67 ms budget for display-only same-candle replacements. Never
            // queue a full snapshot or a new candle behind this timer.
            let delay = 1.0 / 60.0 - (ProcessInfo.processInfo.systemUptime - lastBridgeSend)
            if delay > 0 {
                if tailFlushTask == nil {
                    tailFlushTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        guard !Task.isCancelled, let self else { return }
                        self.tailFlushTask = nil
                        self.flush()
                    }
                }
                return true
            }
            cancelTailFlush()
            let period: Int
            switch p.timeframe {
            case "1D": period = 86400
            case "1W": period = 604800
            default:
                guard let minutes = Int(p.timeframe), minutes > 0, minutes < 1440 else { return false }
                period = minutes * 60
            }
            guard let boundary = try? PineChartSnapshot.closeBoundary(open: newest.time, period: period, nextOpen: nil) else { return false }
            let bar = PineRuntimeBar(open: newest.open, high: newest.high, low: newest.low, close: newest.close,
                                     volume: Double(newest.volume), openTime: newest.time * 1000, closeTime: boundary * 1000)
            guard let json = try? JSONEncoder().encode(bar),
                  let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return false }
            revision &+= 1
            let next = revision, generation = documentGeneration
            sending = true; sent = p
            lastBridgeSend = ProcessInfo.processInfo.systemUptime
            submittedRows[submittedRows.count - 1] = newest
            if DevicePerformanceCapture.shared.running {
                DevicePerformanceCapture.shared.record("LW_PRICE_SEND kind=tail symbol=\(p.symbol) timeframe=\(p.timeframe) revision=\(next) bar_start=\(newest.time) close=\(newest.close)")
            }
            web.callAsyncJavaScript("return window.qihuiNativeTail(epoch, base, revision, bar)",
                arguments: ["epoch": epoch.uuidString, "base": String(base), "revision": String(next), "bar": object],
                in: nil, in: .page) { [weak self] result in
                guard let self, !closed, documentGeneration == generation else { return }
                sending = false
                if case .success(let value) = result, (value as? Bool) == true {
                    acknowledgedRevision = next
                } else {
                    // A rejected delta forces a full authoritative snapshot.
                    acknowledgedRevision = nil; acknowledgedPine = false; sent = nil
                }
                flush()
            }
            return true
        }
        func cancelTailFlush() { tailFlushTask?.cancel(); tailFlushTask = nil }
        func cancelHistory() {
            historyRun = nil
            historyTask?.cancel(); historyTask = nil
        }
        private func loadHistory(_ requested: Int) {
            guard !closed, !exhausted, historyTask == nil, parent.interactive, parent.payload.historyLimit > 0,
                  let first = submittedRows.first?.time, submittedRows.count < 8964 else { return }
            let token = epoch, run = UUID(), request = parent.onHistory
            // [项目设计] Ask for actual viewport/warm-up demand only, bounded
            // by the existing Worker snapshot capacity. One provider call in flight.
            let count = min(requested, 8964 - submittedRows.count)
            guard count > 0 else { return }
            let sourceKey = parent.payload.sourceKey, symbol = parent.payload.symbol, timeframe = parent.payload.timeframe
            historyRun = run
            historyTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if historyRun == run { historyTask = nil; historyRun = nil } }
                do {
                    let page = try await request(first, count)
                    guard !Task.isCancelled, !closed, epoch == token, historyRun == run,
                          parent.interactive, parent.payload.historyLimit > 0,
                          parent.payload.sourceKey == sourceKey, parent.payload.symbol == symbol,
                          parent.payload.timeframe == timeframe, submittedRows.first?.time == first else { return }
                    let older = page.filter { $0.time / 1000 < first }.map { b in
                        MarketBar(time: b.time / 1000, open: b.open, high: b.high, low: b.low,
                            close: b.close, preSettlement: nil, volume: b.volume,
                            openInterest: b.openInterest, closeInterest: b.closeInterest)
                    }
                    if older.isEmpty { exhausted = true; return }
                    let inserted = Array(older.suffix(max(0, 8964 - submittedRows.count)))
                    guard !inserted.isEmpty else { return }
                    guard let liveFirst = parent.payload.bars.first?.time else { return }
                    historyRows = (inserted + submittedRows).filter { $0.time < liveFirst }
                    historyVersion &+= 1
                    NSLog("LW_ROUTE_WORKER_HISTORY inserted=%d", inserted.count)
                    flush()
                } catch is CancellationError {} catch {
                    if !Task.isCancelled, epoch == token, historyRun == run { parent.onError(error.localizedDescription) }
                }
            }
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !closed, let b = message.body as? [String: Any], let type = b["type"] as? String else { return }
            if (b["epoch"] as? String) != epoch.uuidString { return }
            switch type {
            case "applied":
                guard let t = b["time"] as? NSNumber,
                      sent?.sourceKey == parent.payload.sourceKey, sent?.symbol == parent.payload.symbol,
                      sent?.timeframe == parent.payload.timeframe else { return }
                if DevicePerformanceCapture.shared.running,
                   b["revision"] as? String == String(revision),
                   let source = b["sourceClose"] as? NSNumber,
                   let candle = b["candleClose"] as? NSNumber,
                   let line = b["linePrice"] as? NSNumber {
                    DevicePerformanceCapture.shared.record("LW_PRICE_APPLIED symbol=\(parent.payload.symbol) timeframe=\(parent.payload.timeframe) revision=\(revision) bar_start=\(t.int64Value) source_close=\(source) chart_close=\(candle) line_price=\(line)")
                }
                parent.onApplied(t.int64Value, 0)
            case "viewport":
                if let a = b["from"] as? NSNumber, let z = b["to"] as? NSNumber, a.int64Value < z.int64Value {
                    parent.onViewport(a.int64Value, z.int64Value)
                }
                // Ignore stale viewport requests after a prepend; same-bar ticks
                // share the same exclusive boundary even when revision advances.
                if let before = b["before"] as? NSNumber, before.int64Value == submittedRows.first?.time,
                   let demand = b["historyDemand"] as? NSNumber, demand.intValue > 0 {
                    loadHistory(demand.intValue)
                }
            case "crosshair":
                guard parent.interactive else { return }
                let t = (b["time"] as? NSNumber)?.int64Value
                if t != lastCrosshair { lastCrosshair = t; parent.onCrosshair(t) }
            case "swipe":
                guard parent.interactive, parent.contractPaging,
                      sent?.sourceKey == parent.payload.sourceKey,
                      let dx = b["dx"] as? NSNumber, let dy = b["dy"] as? NSNumber,
                      let direction = ContractPageSwipe.direction(CGPoint(x: dx.doubleValue, y: dy.doubleValue)) else { return }
                parent.onSwipe(direction)
            case "drawingProbe":
                guard ProcessInfo.processInfo.arguments.contains("-lightweight-drawing-probe"),
                      let value = b["value"] as? String else { return }
                parent.onDrawingProbe(value)
            case "drawings":
                guard parent.payload.drawingPersistence, let symbol = b["symbol"] as? String,
                      symbol == parent.payload.symbol, let document = b["document"] as? String else { return }
                VelaDrawingStore.save(document, symbol: symbol)
            case "paneWeights":
                guard parent.interactive, parent.payload.immersiveNavigation, parent.payload.paneResizeEnabled,
                      sent?.sourceKey == parent.payload.sourceKey,
                      let weights = b["weights"] as? [Double] else { return }
                VelaPanePreferences.save(weights, studies: parent.payload.studies)
            case "workerFatal":
                recoverDocument(b["message"] as? String ?? "Lightweight Worker 异常")
            case "studies":
                guard b["revision"] as? String == String(revision) else { return }
                let warning = b["warning"] as? String ?? ""
                let count = (b["count"] as? NSNumber)?.intValue ?? 0
                let rows = (b["rows"] as? NSNumber)?.intValue ?? 0
                if warning.isEmpty { recoveryAttempts = 0 }
                parent.onError(warning.isEmpty ? nil : warning)
                var probe = "rows=\(rows) lightweight studies=\(count) painted=0 pending=\(warning)"
                #if DEBUG
                if parent.interactive, parent.payload.viewportProbe, warning.isEmpty, count > 0,
                   ProcessInfo.processInfo.arguments.contains("-lightweight-recovery-probe"), let web {
                    if !injectedRecovery {
                        injectedRecovery = true
                        parent.onInputProbe("recovery=loading"); parent.onDrawingProbe("")
                        // Simulate the public delegate callback, not an actual OS process kill.
                        webViewWebContentProcessDidTerminate(web)
                        return
                    }
                    probe += " recovery=1"
                }
                #endif
                parent.onInputProbe(probe)
                NSLog("LW_ROUTE_WORKER_STUDIES rows=%d studies=%d", rows, count)
            case "error": parent.onError(b["message"] as? String ?? "Lightweight Worker 错误")
            default: break
            }
        }
    }
}
