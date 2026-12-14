import SwiftUI
import UIKit
import WebKit

@main struct LightweightInputProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeScreen().ignoresSafeArea(.container, edges: .bottom) }
    }
}

struct ProbeScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ProbeController { ProbeController() }
    func updateUIViewController(_ uiViewController: ProbeController, context: Context) {}
}

final class ProbeController: UIViewController, WKNavigationDelegate {
    private let status = UILabel()
    private let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    private var timer: Timer?
    private var reading = false
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        status.text = "loading"
        status.accessibilityIdentifier = "probe.status"
        status.isAccessibilityElement = true
        status.font = .systemFont(ofSize: 9)
        status.textColor = .white
        status.numberOfLines = 2
        web.accessibilityIdentifier = "probe.web"
        web.navigationDelegate = self
        // Match the actual detail surface; scrolling belongs to Vela's controller.
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        view.addSubview(web)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            status.heightAnchor.constraint(equalToConstant: 32),
            web.topAnchor.constraint(equalTo: status.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        // Bundled offline resources only; no loopback server.
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("ChartProbe"),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path) else {
            status.text = "missing bundled ChartProbe"
            return
        }
        let brt = ProcessInfo.processInfo.arguments.contains("-probe-brt")
        var url = URLComponents(url: root.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "interaction", value: "vela"),
                          URLQueryItem(name: "fixture", value: brt ? "brt" : "basic")]
        web.loadFileURL(url.url!, allowingReadAccessTo: root)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        timer?.invalidate()
        let pollTimer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer = pollTimer
        RunLoop.main.add(pollTimer, forMode: .common)
        poll()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        status.text = "navigation error: \(error.localizedDescription)"
        NSLog("LW_IOS_NAVIGATION_ERROR %@", error.localizedDescription)
    }
    private func poll() {
        guard !reading else { return }
        reading = true
        web.evaluateJavaScript("JSON.stringify(window.qihuiIOSProbe ? window.qihuiIOSProbe() : {ready:false})") { [weak self] value, error in
            guard let self else { return }
            self.reading = false
            if let json = value as? String {
                // Keep the JSON accessibility contract without laying out
                // a growing event trace on every poll.
                if self.status.text != "probe state" { self.status.text = "probe state" }
                if self.status.accessibilityLabel != json { self.status.accessibilityLabel = json }
            } else if let error {
                self.status.text = "poll error: \(error.localizedDescription)"
            }
        }
    }
    deinit { timer?.invalidate() }
}
