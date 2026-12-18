import SwiftUI

final class Favorites: ObservableObject {
    // Existing product IDs stay unchanged in storage. A fixed entry keeps the
    // SDK symbol and delivery month separately (CZCE symbols can use three digits).
    struct Delivery {
        let product: String
        let code: String
        let month: String

        var id: String { [product, code, month].joined(separator: "|") }

        init(product: String, code: String, month: String) {
            self.product = product
            self.code = code
            self.month = month
        }

        init?(id: String) {
            let parts = id.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty,
                  parts[2].count == 4, parts[2].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            self.init(product: String(parts[0]), code: String(parts[1]), month: String(parts[2]))
        }

        var identity: MarketDataService.ContractQuote {
            .init(code: code, month: month, last: nil, settlement: nil, bid: nil, ask: nil,
                  volume: nil, interest: nil, priceTick: nil, volumeMultiple: nil,
                  bidVolume: nil, askVolume: nil, time: nil)
        }
    }

    @Published private(set) var entries: [String] {
        didSet { UserDefaults.standard.set(entries, forKey: "favorite-product-order") }
    }
    init() {
        entries = UserDefaults.standard.stringArray(forKey: "favorite-product-order") ?? FuturesInstrument.catalog.map(\.id)
    }
    // Existing trading/settings consumers still receive product IDs only.
    var ids: [String] { entries.filter { !$0.contains("|") } }

    func toggle(_ id: String) {
        if entries.contains(id) { entries.removeAll { $0 == id } } else { entries.append(id) }
    }
    func move(_ id: String, to index: Int) {
        guard let from = entries.firstIndex(of: id), entries.indices.contains(index), from != index else { return }
        // Publish and persist only the final order. The native List must
        // never observe a transient list missing the row being moved.
        var reordered = entries
        reordered.remove(at: from)
        reordered.insert(id, at: index)
        entries = reordered
    }
}
