import SwiftUI
import WebKit

@main
struct PilotApp: App {
    var body: some Scene {
        WindowGroup { PilotScreen().preferredColorScheme(.dark) }
    }
}
struct PilotScreen: View {
    @State private var status = "正在加载离线图表"
    #if TV_PILOT
    private let engine = "tv"
    #else
    private let engine = "klc"
    #endif
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("期汇 · " + (engine == "tv" ? "TradingView" : "KLineChart"))
                    .font(.headline)
                Spacer()
                Text("离线试验").font(.caption).foregroundStyle(.secondary)
            }.padding(12)
            PilotWeb(engine: engine, status: $status)
            Text(status).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(8)
        }.background(.black)
    }
}
struct PilotWeb: UIViewRepresentable {
    let engine: String
    @Binding var status: String
    func makeCoordinator() -> Coordinator { Coordinator(status: $status) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "report")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        guard let page = Bundle.main.url(forResource: engine, withExtension: "html", subdirectory: "Web") else {
            DispatchQueue.main.async { status = "本地图表资源缺失" }
            return view
        }
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "report")
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var status: Binding<String>
        init(status: Binding<String>) { self.status = status }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            status.wrappedValue = error.localizedDescription
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            status.wrappedValue = error.localizedDescription
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let result = message.body as? [String: Any], JSONSerialization.isValidJSONObject(result) else { return }
            status.wrappedValue = (result["ok"] as? Bool == true) ? "离线检查通过 · 可手动滑动缩放" : "检查失败 · " + (result["error"] as? String ?? "")
            do {
                let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                let dir = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                try data.write(to: dir.appendingPathComponent("chart-pilot.json"), options: .atomic)
            } catch { status.wrappedValue = error.localizedDescription }
        }
    }
}
