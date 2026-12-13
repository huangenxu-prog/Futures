import SwiftUI

private struct QihuiThemeRevisionKey: EnvironmentKey { static let defaultValue=0 }
extension EnvironmentValues {
    var qihuiThemeRevision: Int {
        get { self[QihuiThemeRevisionKey.self] }
        set { self[QihuiThemeRevisionKey.self]=newValue }
    }
}

private struct MainContractsKey: EnvironmentKey {
    static let defaultValue: [String: MarketDataService.MainContract] = [:]
}

private struct FuturesCatalogKey: EnvironmentKey {
    static let defaultValue: [FuturesInstrument] = FuturesInstrument.catalog
}

extension EnvironmentValues {
    var futuresCatalog: [FuturesInstrument] {
        get { self[FuturesCatalogKey.self] }
        set { self[FuturesCatalogKey.self] = newValue }
    }
}

extension EnvironmentValues {
    var mainContracts: [String: MarketDataService.MainContract] {
        get { self[MainContractsKey.self] }
        set { self[MainContractsKey.self] = newValue }
    }
}

struct ContentView: View {
    @StateObject private var favorites = Favorites()
    @AppStorage("qihui.appearance.mode.v1") private var appearanceMode = AppAppearanceMode.dark.rawValue
    @AppStorage(ThemePalette.revisionKey) private var themeRevision=0
    @Environment(\.scenePhase) private var scenePhase
    @State private var contracts = savedIdentities()
    @State private var quoteProducts: [String] = []
    @State private var catalog = savedCatalog()
    private static let catalogKey = "qihui.futures.catalog.cache.v1"

    private static func savedCatalog() -> [FuturesInstrument] {
        guard let data = UserDefaults.standard.data(forKey: catalogKey),
              let items = try? JSONDecoder().decode([FuturesInstrument].self, from: data),
              !items.isEmpty else { return FuturesInstrument.catalog }
        return items
    }

    private static let identityKey = "main-contract-identities"

    private static func savedIdentities() -> [String: MarketDataService.MainContract] {
        guard let data = UserDefaults.standard.data(forKey: identityKey) else { return [:] }
        return (try? JSONDecoder().decode([String: MarketDataService.MainContract].self, from: data)) ?? [:]
    }
    var body: some View {
        // The current market home owns navigation to quote and trade screens.
        LightMarketView(quoteProducts: $quoteProducts)
            .preferredColorScheme((AppAppearanceMode(rawValue: appearanceMode) ?? .dark).colorScheme)
            .environment(\.qihuiThemeRevision,themeRevision)
            .environment(\.mainContracts, contracts)
            .environment(\.futuresCatalog, catalog)
            .environmentObject(favorites)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if let loaded = try? await MarketDataService.catalogProducts() {
                catalog = loaded
                if let data = try? JSONEncoder().encode(loaded) {
                    UserDefaults.standard.set(data, forKey: Self.catalogKey)
                }
            }
        }
        .task(id: "\(scenePhase)/\(quoteProducts.joined(separator: ","))") {
            let products = quoteProducts
            guard scenePhase == .active, !products.isEmpty else { return }
            var retryDelay = 10.0
            while !Task.isCancelled {
                do {
                    try await MarketDataService.streamQuotes(products: products) { live in
                        guard !Task.isCancelled, scenePhase == .active, quoteProducts == products else { return }
                        retryDelay = 10
                        applyContracts(live, products: products)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, scenePhase == .active, quoteProducts == products else { return }
                    // Only recover the requested scope. Never poll the full board.
                    for start in stride(from: 0, to: products.count, by: 12) {
                        let batch = Array(products[start..<min(start+12, products.count)])
                        if let fallback = try? await MarketDataService.selectedProductQuotes(batch),
                           !Task.isCancelled, scenePhase == .active, quoteProducts == products {
                            applyContracts(fallback, products: batch)
                        }
                        guard !Task.isCancelled, quoteProducts == products else { return }
                    }
                    do { try await Task.sleep(for: .seconds(retryDelay + Double.random(in: 0...0.5))) } catch { return }
                    retryDelay = min(30, retryDelay * 2)
                }
            }
        }
    }
    @MainActor
    private func applyContracts(_ incoming: [String: MarketDataService.MainContract], products: [String]) {
        // Only this subscription's image is authoritative. Keep other cached
        // rows for navigation but remove unavailable rows within this scope.
        let scope = Set(products)
        let received = incoming.filter { scope.contains($0.key) }
        let retained = contracts.filter { !scope.contains($0.key) }
        // The gateway has already assembled the authoritative scoped board.
        // Do not override missing fields or a newer identity with old prices.
        let merged = retained.merging(received) { _, new in new }
        let oldIDs = contracts.mapValues { $0.code + "/" + $0.month }
        let newIDs = merged.mapValues { $0.code + "/" + $0.month }
        if oldIDs != newIDs {
            let identities = merged.mapValues(\.identity)
            if let data = try? JSONEncoder().encode(identities) {
                UserDefaults.standard.set(data, forKey: Self.identityKey)
            }
        }
        // Equal snapshots do not need to invalidate the shared SwiftUI state.
        // Keep the existing notification path, including equal received rows.
        if contracts != merged { contracts = merged }
        // Only actual received rows may drive live chart updates.
        NotificationCenter.default.post(name: .qihuiLiveQuotes, object: received)
    }

}

extension Notification.Name {
    static let qihuiDetailVisibility = Notification.Name("qihuiDetailVisibility")
    static let qihuiLiveQuotes = Notification.Name("qihuiLiveQuotes")
}

