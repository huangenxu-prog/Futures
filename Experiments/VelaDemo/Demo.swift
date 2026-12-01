import SwiftUI
import WebKit

@main struct VelaDemoApp: App {
    var body: some Scene {
        WindowGroup { DemoWebView().background(Color(red:0.067,green:0.082,blue:0.106)).preferredColorScheme(.dark) }
    }
}
struct DemoWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let configuration=WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:.zero,configuration:configuration)
        view.isOpaque=false
        view.backgroundColor=UIColor(red:0.067,green:0.082,blue:0.106,alpha:1)
        view.scrollView.isScrollEnabled=false
        if let url=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"Web") {
            view.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
        }
        return view
    }
    func updateUIView(_ uiView: WKWebView,context:Context) {}
}
