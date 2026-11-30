import SwiftUI
import UIKit
import WebKit

/// Local, offline WKWebView transport; no quote retrieval or synthetic timestamps.
struct KLineChartCandidate: UIViewRepresentable {
    struct Palette: Encodable, Equatable {
        let dark: Bool
        let hollow: Bool
        let up: String
        let down: String
        let doji: String
        let background: String
    }
    struct Point: Encodable, Equatable {
        let time: Int64
        let value: Double
        let color: String?
    }
    struct Figure: Encodable, Equatable {
        let name: String
        let kind: String
        let color: String
        let width: Double
        let dash: [Double]
        let baseline: Double
        let points: [Point]
    }
    struct Indicator: Encodable, Equatable {
        let id: String
        let name: String
        let overlay: Bool
        let minimum: Double?
        let maximum: Double?
        let figures: [Figure]
    }
    struct Frame: Encodable, Equatable {
        let symbol: String
        let period: Int
        let bars: [MarketBar]
        let palette: Palette
        let precision: Int
        let indicators: [Indicator]
    }
    let symbol: String
    let period: Int
    let bars: [MarketBar]
    let palette: Palette
    let precision: Int
    let indicators: [Indicator]
    var onCrosshair: (Int64?) -> Void

    static func cssColor(_ color: Color?, dark: Bool) -> String {
        let resolved = UIColor(color ?? .white).resolvedColor(with:
            UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "#ffffff" }
        return String(format: "#%02x%02x%02x", Int((r*255).rounded()), Int((g*255).rounded()), Int((b*255).rounded()))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "chartCandidate")
        let web = WKWebView(frame: .zero, configuration: config)
        context.coordinator.web = web
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        if let page = Bundle.main.url(forResource: "chart", withExtension: "html", subdirectory: "ChartAssets") {
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        } else {
            context.coordinator.record(["ok": false, "error": "missing ChartAssets/chart.html"])
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onCrosshair = onCrosshair
        context.coordinator.submit(Frame(symbol: symbol, period: period, bars: bars,
                                         palette: palette, precision: precision, indicators: indicators))
    }
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.web = nil
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "chartCandidate")
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var web: WKWebView?
        var onCrosshair: ((Int64?) -> Void)?
        private var ready = false
        private var sending = false
        private var pending: Frame?
        private var sent: Frame?

        func submit(_ frame: Frame) {
            pending = frame
            drain()
        }
        private func drain() {
            guard ready, !sending, let web, let frame = pending else { return }
            pending = nil
            guard frame != sent else { return }
            do {
                let data = try JSONEncoder().encode(frame)
                guard let json = String(data: data, encoding: .utf8) else { return }
                sending = true
                // callAsyncJavaScript passes data as an argument, not executable text.
                let scope = frame.symbol + "/" + String(frame.period)
                let preferences = UserDefaults.standard.string(forKey: "qihui.klc.native." + scope) ?? "{}"
                web.callAsyncJavaScript("const frame=JSON.parse(payload); frame.nativePreferences=preferences; return window.QihuiChart.apply(frame);",
                    arguments: ["payload": json, "preferences": preferences], in: nil, in: .page) { [weak self] result in
                    guard let self else { return }
                    self.sending = false
                    switch result {
                    case .success:
                        self.sent = frame
                    case .failure(let error):
                        self.record(["ok": false, "error": error.localizedDescription])
                    }
                    self.drain()
                }
            } catch { record(["ok": false, "error": error.localizedDescription]) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            record(["ok": false, "error": error.localizedDescription])
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            record(["ok": false, "error": error.localizedDescription])
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? [String: Any], let kind = value["kind"] as? String else { return }
            switch kind {
            case "ready": ready = true; drain()
            case "crosshair": onCrosshair?((value["time"] as? NSNumber)?.int64Value)
            case "nativePreferences":
                guard let scope = value["scope"] as? String,
                      let preferences = value["preferences"] as? String,
                      preferences.utf8.count <= 2_000_000,
                      let frame = sent ?? pending,
                      scope == frame.symbol + "/" + String(frame.period),
                      frame.symbol != "REPLAY" else { return }
                UserDefaults.standard.set(preferences, forKey: "qihui.klc.native." + scope)
            case "applied", "error": record(value)
            default: break
            }
        }
        func record(_ result: [String: Any]) {
            #if DEBUG
            guard JSONSerialization.isValidJSONObject(result),
                  let data = try? JSONSerialization.data(withJSONObject: result) else { return }
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? data.write(to: dir.appendingPathComponent("klc-candidate.json"), options: .atomic)
            #endif
        }
    }
}
