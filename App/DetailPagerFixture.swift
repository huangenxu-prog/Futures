#if DEBUG
import SwiftUI
import UIKit

/// A three-row market with offline chart history for the simulator UI suite.
struct DetailPagerFixture: View {
    @StateObject private var favorites = Favorites()
    private static var catalog: [FuturesInstrument] {
        let base = FuturesInstrument.catalog.filter { ["DCE.m", "CZCE.SR", "SHFE.au"].contains($0.id) }
        guard ProcessInfo.processInfo.arguments.contains("-market-filter-probe") else { return base }
        return base + [
            .init(id: "CFFEX.IF", name: "沪深", exchange: "CFFEX"),
            .init(id: "CFFEX.T", name: "债十", exchange: "CFFEX"),
            .init(id: "CZCE.CY", name: "棉纱", exchange: "CZCE"),
            .init(id: "GFEX.pd", name: "钯", exchange: "GFEX"),
            .init(id: "SHFE.ad", name: "铝合金", exchange: "SHFE")
        ]
    }
    @State private var quotes = Self.marketQuotes(tick: 0)

    static func candles(period: Int, count: Int) -> [MarketBar] {
        // BRT visual acceptance uses the same oscillating synthetic data as
        // the passing standalone pilot, so both trend regimes and TP labels
        // are actually exercised. Ordinary UI regression data is unchanged.
        if ProcessInfo.processInfo.arguments.contains("-tradingchart-formula-probe"),
           ProcessInfo.processInfo.environment["QIHUI_TEST_PINE_SOURCE"] != nil {
            return (0..<count).map { i in
                let close = ((100 + 0.025 * Double(i) + 8 * sin(Double(i) * 0.23) + 2 * sin(Double(i) * 0.61)) * 100).rounded() / 100
                let open = ((close + 0.4 * cos(Double(i))) * 100).rounded() / 100
                let time = Int64(1_700_000_000) + Int64(i) * Int64(period) + Int64(i / 24) * 3600 + Int64(i / 120) * 86400
                return MarketBar(time: time, open: open, high: close + 1, low: close - 1,
                    close: close, preSettlement: nil, volume: Int64(100 + i))
            }
        }
        return (0..<count).map { i in
            let price = 3000 + Double(i % 37)
            return MarketBar(time: 1_735_700_400 + Int64(i * period), open: price, high: price + 4,
                             low: price - 2, close: price + 2, preSettlement: nil, volume: Int64(100 + i))
        }
    }

    static func delivery(product: String, month: String, price: Double,
                         stamp: String = "2026-12-08 10:00:01") -> MarketDataService.ContractQuote {
        .init(code: product + month, month: month, last: price, settlement: 3000,
              bid: price-1, ask: price+1, volume: 100, interest: 200, priceTick: 1,
              volumeMultiple: 10, bidVolume: 3, askVolume: 4, time: stamp)
    }

    private static func marketQuotes(tick: Int) -> [String: MarketDataService.MainContract] {
        Dictionary(uniqueKeysWithValues: Self.catalog.enumerated().map { index, item in
            let code = item.id + "2701"
            let price = 3000.0 + Double(tick == 0 ? 0 : (tick * (index + 1)) % 31)
            return (item.id, MarketDataService.MainContract(code: code, month: "2701",
                last: price, settlement: 2990, bid: price - 1, ask: price + 1, volume: 100 + Double(tick * (index + 1)), interest: nil,
                previousInterest: nil, bidVolume: nil, askVolume: nil, time: nil))
        })
    }

    var body: some View {
        LightMarketView()
            .environment(\.futuresCatalog, Self.catalog)
            .environment(\.mainContracts, quotes)
            .environmentObject(favorites)
            .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-test-light") ? .light : .dark)
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-home-menu-refresh-probe") else { return }
                var tick = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard !Task.isCancelled else { return }
                    tick = tick % 30 + 1
                    quotes = Self.marketQuotes(tick: tick)
                }
            }
    }
}
// Independent system-navigation control. No QihuiPageStack, Vela,
// navigation delegate overrides, gesture modifiers or trading session.
struct NativeNavigationControlFixture: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-native-control-uikit") {
            UIKitNavigationControlFixture()
        } else {
            swiftUIControl
        }
    }

    private var swiftUIControl: some View {
        NavigationStack {
            NavigationLink("Native control: trade") {
                Form {
                    NavigationLink("Native control: settings") {
                        Form {
                            Text("Native control: destination")
                        }
                        .navigationTitle("Native settings")
                        .toolbar(ProcessInfo.processInfo.arguments.contains("-native-control-hidden-destination") ? .hidden : .visible, for: .navigationBar)
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
                .navigationTitle("Native trade")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
            }
            .navigationTitle("Native home")
            .toolbar(ProcessInfo.processInfo.arguments.contains("-native-control-hidden-root") ? .hidden : .visible, for: .navigationBar)
        }
    }
}


/// DEBUG-only independent UIKit control. No gesture installation, delegate
/// override, navigation-bar hiding, chart, trading session or app routes.
private struct UIKitNavigationControlFixture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: UIKitNavigationControlPage(level: 0))
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

private final class UIKitNavigationControlPage: UIViewController {
    private let level: Int

    init(level: Int) {
        self.level = level
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = ["UIKit home", "UIKit trade", "UIKit settings"][level]
        navigationItem.largeTitleDisplayMode = .never
        if level < 2 {
            let button = UIButton(type: .system)
            button.setTitle(level == 0 ? "UIKit control: trade" : "UIKit control: settings", for: .normal)
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.navigationController?.pushViewController(
                    UIKitNavigationControlPage(level: self.level + 1), animated: true)
            }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        } else {
            let label = UILabel()
            label.text = "UIKit control: destination"
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        print("UIKIT_NATIVE_CONTROL level=\(level) depth=\(navigationController?.viewControllers.count ?? 0)")
    }
}

actor PinnedQuoteTestFeed {
    static let shared = PinnedQuoteTestFeed()
    private var attempts: [String: Int] = [:]
    func next(_ symbol: String) -> Int {
        attempts[symbol, default: 0] += 1
        return attempts[symbol]!
    }
}
#endif
