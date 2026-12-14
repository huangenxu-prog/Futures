import SwiftUI
import UIKit
import WebKit

@main struct IsolationProbeApp: App {
    var body: some Scene { WindowGroup { IsolationScreen() } }
}
struct IsolationScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> IsolationController { IsolationController() }
    func updateUIViewController(_ uiViewController: IsolationController, context: Context) {}
}
final class IsolationController: UIViewController, WKNavigationDelegate {
    private let web=WKWebView(frame:.zero,configuration:WKWebViewConfiguration())
    private let status=UILabel()
    private var timer: Timer?
    private var reading=false
    override func viewDidLoad(){
        super.viewDidLoad()
        view.backgroundColor = .white
        status.accessibilityIdentifier="probe.status"
        status.isAccessibilityElement=true
        status.text="loading"
        status.translatesAutoresizingMaskIntoConstraints=false
        web.translatesAutoresizingMaskIntoConstraints=false
        web.navigationDelegate=self
        view.addSubview(status);view.addSubview(web)
        NSLayoutConstraint.activate([
            status.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor),
            status.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            status.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            status.heightAnchor.constraint(equalToConstant:32),
            web.topAnchor.constraint(equalTo:status.bottomAnchor),
            web.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        guard let root=Bundle.main.resourceURL?.appendingPathComponent("ChartProbe") else {status.text="missing bundle";return}
        web.loadFileURL(root.appendingPathComponent("index.html"),allowingReadAccessTo:root)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        timer?.invalidate()
        let t=Timer(timeInterval:0.25,repeats:true){[weak self] _ in self?.poll()}
        timer=t;RunLoop.main.add(t,forMode:.common)
        poll()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        status.accessibilityLabel="{\"done\":true,\"pass\":false,\"error\":\"Web content process terminated\"}"
        timer?.invalidate()
    }
    private func poll(){
        guard !reading else{return};reading=true
        web.evaluateJavaScript("JSON.stringify(window.labState || {done:false})"){[weak self] value,error in
            guard let self else{return}
            self.reading=false
            if let json=value as? String {
                self.status.text="lab state"
                self.status.accessibilityLabel=json
                if let data=json.data(using:.utf8),let row=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],row["done"] as? Bool == true {self.timer?.invalidate()}
            } else if let error {
                self.status.text="JS evaluation error"
                self.status.accessibilityLabel=error.localizedDescription
            }
        }
    }
    deinit{timer?.invalidate()}
}
