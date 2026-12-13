import SwiftUI

final class Favorites: ObservableObject {
    @Published private(set) var ids: [String] {
        didSet { UserDefaults.standard.set(ids, forKey: "favorite-product-order") }
    }
    init() {
        ids = UserDefaults.standard.stringArray(forKey: "favorite-product-order") ?? FuturesInstrument.catalog.map(\.id)
    }
    func toggle(_ id: String) {
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
    }
    func move(_ id: String, to index: Int) {
        guard let from = ids.firstIndex(of: id), ids.indices.contains(index), from != index else { return }
        // Publish and persist only the final order. The native List must
        // never observe a transient list missing the row being moved.
        var reordered = ids
        reordered.remove(at: from)
        reordered.insert(id, at: index)
        ids = reordered
    }
}
