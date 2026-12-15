import UIKit
import SwiftUI
import WebKit

struct OverseasInstrument: Identifiable, Hashable {
    let name: String
    let symbol: String
    var id: String { symbol }
    static let all: [Self] = [
        .init(name: "WTI原油", symbol: "NYMEX:CL1!"),
        .init(name: "布伦特原油", symbol: "ICEEUR:BRN1!"),
        .init(name: "马来西亚棕榈油", symbol: "MYX:FCPO1!"),
        .init(name: "纽约黄金", symbol: "COMEX:GC1!"),
        .init(name: "纽约白银", symbol: "COMEX:SI1!"),
        .init(name: "伦敦铜", symbol: "LME:CA1!"),
        .init(name: "伦敦镍", symbol: "LME:NI1!"),
        .init(name: "伦敦铝", symbol: "LME:AH1!"),
        .init(name: "美国大豆", symbol: "CBOT:ZS1!"),
        .init(name: "美国豆粕", symbol: "CBOT:ZM1!"),
        .init(name: "美国豆油", symbol: "CBOT:ZL1!"),
        .init(name: "美国玉米", symbol: "CBOT:ZC1!"),
        .init(name: "美国原糖", symbol: "ICEUS:SB1!"),
        .init(name: "美元指数", symbol: "TVC:DXY")
    ]
}

struct OverseasMarketBoard: View {
    @Environment(\.colorScheme) private var scheme
    let onSelect: (OverseasInstrument) -> Void
    var body: some View {
        OverseasWidget(
            kind: "market-overview",
            configuration: [
                "colorTheme": scheme == .dark ? "dark" : "light",
                "locale": "zh_CN", "isTransparent": true,
                "width": "100%", "height": "100%",
                "showChart": false, "showSymbolLogo": false,
                "showFloatingTooltip": false,
                "largeChartUrl": "https://qihui.invalid/overseas",
                "tabs": [["title": "外盘", "symbols": OverseasInstrument.all.map { ["s": $0.symbol, "d": $0.name] }]]
            ],
            attribution: "https://www.tradingview.com/markets/",
            onSelect: onSelect
        )
        .background(MarketPalette.background)
        .accessibilityIdentifier("overseas.board")
    }
}

struct OverseasChartView: View {
    @Environment(\.colorScheme) private var scheme
    let instrument: OverseasInstrument
    var body: some View {
        OverseasWidget(
            kind: "advanced-chart",
            configuration: [
                "autosize": true, "symbol": instrument.symbol,
                "interval": "15", "timezone": "Asia/Shanghai",
                "theme": scheme == .dark ? "dark" : "light",
                "style": "1", "locale": "zh_CN",
                "allow_symbol_change": false, "hide_side_toolbar": true,
                "hide_legend": false, "hide_volume": true,
                "studies": ["STD;MACD"]
            ],
            attribution: "https://www.tradingview.com/",
            onSelect: nil
        )
        .background(MarketPalette.background)
        .navigationTitle(instrument.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .accessibilityIdentifier("overseas.chart")
    }
}

// Official display widgets only. No extraction of TradingView market data.
private struct OverseasWidget: UIViewRepresentable {
    let kind: String
    let configuration: [String: Any]
    let attribution: String
    let onSelect: ((OverseasInstrument) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }
    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.onSelect = onSelect
        guard let data = try? JSONSerialization.data(withJSONObject: configuration, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        let key = kind + json
        guard key != context.coordinator.key else { return }
        context.coordinator.key = key
        let dark = (configuration["theme"] as? String ?? configuration["colorTheme"] as? String) == "dark"
        let foreground = dark ? "#b2b5be" : "#555b65"
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:transparent;color:\(foreground);font:12px -apple-system,sans-serif}
        .tradingview-widget-container{height:100%;display:flex;flex-direction:column}
        .tradingview-widget-container__widget{flex:1;min-height:0}
        .tradingview-widget-copyright{text-align:center;padding:4px}
        a{color:inherit}</style></head><body>
        <div class="tradingview-widget-container"><div class="tradingview-widget-container__widget"></div>
        <div class="tradingview-widget-copyright"><a href="\(attribution)" target="_blank" rel="noopener">TradingView</a></div>
        <script type="text/javascript" src="https://s3.tradingview.com/external-embedding/embed-widget-\(kind).js" async>\(json)</script>
        </div></body></html>
        """
        web.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var key = ""
        var onSelect: ((OverseasInstrument) -> Void)?
        init(onSelect: ((OverseasInstrument) -> Void)?) { self.onSelect = onSelect }
        private func handle(_ url: URL) -> Bool {
            guard url.host == "qihui.invalid" else { return false }
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let symbol = parts?.queryItems?.first(where: { $0.name == "tvwidgetsymbol" || $0.name == "symbol" })?.value
            if let item = OverseasInstrument.all.first(where: { $0.symbol == symbol }) {
                onSelect?(item)
            }
            return true
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, handle(url) {
                decisionHandler(.cancel)
            } else if navigationAction.navigationType == .linkActivated,
                      let url = navigationAction.request.url, url.scheme == "https" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url, !handle(url), url.scheme == "https" {
                UIApplication.shared.open(url)
            }
            return nil
        }
    }
}
