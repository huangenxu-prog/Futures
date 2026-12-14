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
        web.scrollView.bounces = false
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
        // Simulator-only loopback transport. No production service, market
        // credentials or externally reachable server is used by this probe.
        web.load(URLRequest(url: URL(string: "http://localhost:18765/?interaction=vela")!))
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("""
        (()=>{const s=document.createElement('script');s.src='./ios-fixture.js';document.head.appendChild(s);return true;})()
        """) { [weak self] _, error in
            if let error { self?.status.text = "inject error: \(error.localizedDescription)" }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.poll()
        }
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
                self.status.text = json
                self.status.accessibilityLabel = json
            } else if let error {
                self.status.text = "poll error: \(error.localizedDescription)"
            }
        }
    }
    deinit { timer?.invalidate() }
}
