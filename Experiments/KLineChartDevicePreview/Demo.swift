import SwiftUI
import WebKit

// Independent device preview. No production feed, account or order access.
@main struct KLCDevicePreviewApp: App {
    var body: some Scene { WindowGroup { PreviewScreen() } }
}

final class PreviewBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var web: WKWebView?
    @Published var tools: [String] = []
    @Published var crosshair = "长按查看行情"
    @Published var status = "加载本地图表…"
    @Published var ready = false
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let value = message.body as? [String: Any], let kind = value["kind"] as? String else { return }
        switch kind {
        case "ready":
            tools = value["tools"] as? [String] ?? []
            status = "离线样本 · KLineChart 10.1.1"
            ready = true
        case "crosshair":
            if let time = value["time"] as? NSNumber, let close = value["close"] as? NSNumber {
                let date = Date(timeIntervalSince1970: time.doubleValue)
                let format = DateFormatter()
                format.timeZone = TimeZone(identifier: "Asia/Shanghai")
                format.dateFormat = "MM/dd HH:mm"
                crosshair = format.string(from: date) + "  " + String(format: "%.2f", close.doubleValue)
            } else { crosshair = "长按查看行情" }
        case "error":
            status = value["message"] as? String ?? "图表错误"
        default: break
        }
    }
    func command(_ action: String, name: String = "") {
        guard ready, let web else { return }
        web.callAsyncJavaScript("return window.candidateCommand(action,name);",
            arguments: ["action": action, "name": name], in: nil, in: .page) { [weak self] result in
                if case .failure(let error) = result { self?.status = error.localizedDescription }
            }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        status = error.localizedDescription
    }
}

struct PreviewScreen: View {
    @StateObject private var bridge = PreviewBridge()
    @State private var confirmClear = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(bridge.status).font(.caption)
                Spacer()
                Text(bridge.crosshair).font(.caption.monospacedDigit())
            }.padding(8)
            PreviewSurface(bridge: bridge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Menu("画线") {
                    ForEach(bridge.tools, id: \.self) { name in
                        Button(name) { bridge.command("draw", name: name) }
                    }
                }
                Spacer()
                Button("取消") { bridge.command("cancel") }
                Button("删除") { bridge.command("delete") }
                Button("清空") { confirmClear = true }
                Spacer()
                Button("最新") { bridge.command("latest") }
            }.font(.subheadline).padding(12).disabled(!bridge.ready)
        }.background(Color.black)
            .preferredColorScheme(.dark)
            .confirmationDialog("清空预览画线？", isPresented: $confirmClear) {
                Button("清空", role: .destructive) { bridge.command("clear") }
            }
    }
}

struct PreviewSurface: UIViewRepresentable {
    @ObservedObject var bridge: PreviewBridge
    func makeCoordinator() -> PreviewBridge { bridge }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "candidate")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        context.coordinator.web = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            context.coordinator.status = "缺少本地图表资源"
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: PreviewBridge) {
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "candidate")
        coordinator.web = nil
    }
}
