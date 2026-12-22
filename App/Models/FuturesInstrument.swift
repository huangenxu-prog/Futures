import Foundation

struct FuturesInstrument: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let exchange: String
    // [项目设计·用户2026-12-22明确授权] Only market browsing/search and
    // automatic prewarming are filtered. Never filter account/positions/orders.
    private static let hiddenMarketProducts: Set<String> = [
        "CFFEX.T", "CFFEX.TF", "CFFEX.TL", "CFFEX.TS",
        "CZCE.CY", "CZCE.JR", "CZCE.PF", "CZCE.PM", "CZCE.RI", "CZCE.WH", "CZCE.ZC",
        "DCE.bb", "DCE.fb", "DCE.lg", "DCE.rr",
        "GFEX.pd", "GFEX.pt", "SHFE.ad", "SHFE.op", "SHFE.wr"
    ]
    private static let unprewarmedMarketProducts = hiddenMarketProducts.union([
        "CFFEX.IC", "CFFEX.IF", "CFFEX.IH", "CFFEX.IM"
    ])

    private static func marketProductID(_ id: String) -> String {
        // A favorite can be an exact delivery ID (product|symbol|month).
        id.split(separator: "|", maxSplits: 1).first.map(String.init) ?? id
    }

    static func isMarketVisible(_ id: String) -> Bool {
        !hiddenMarketProducts.contains(marketProductID(id))
    }

    static func shouldPrewarm(_ id: String) -> Bool {
        !unprewarmedMarketProducts.contains(marketProductID(id))
    }

    static let catalog: [FuturesInstrument] = [
        .init(id: "SHFE.rb", name: "螺纹钢", exchange: "SHFE"),
        .init(id: "DCE.m", name: "豆粕", exchange: "DCE"),
        .init(id: "CZCE.MA", name: "甲醇", exchange: "CZCE"),
        .init(id: "GFEX.lc", name: "碳酸锂", exchange: "GFEX"),
        .init(id: "DCE.p", name: "棕榈油", exchange: "DCE"),
        .init(id: "CZCE.SR", name: "白糖", exchange: "CZCE"),
        .init(id: "SHFE.cu", name: "沪铜", exchange: "SHFE"),
        .init(id: "SHFE.au", name: "沪金", exchange: "SHFE"),
        .init(id: "INE.sc", name: "原油", exchange: "INE"),
        .init(id: "CZCE.TA", name: "PTA", exchange: "CZCE"),
        .init(id: "CZCE.SA", name: "纯碱", exchange: "CZCE"),
        .init(id: "DCE.jm", name: "焦煤", exchange: "DCE"),
        .init(id: "DCE.c", name: "玉米", exchange: "DCE"),
        .init(id: "CZCE.RM", name: "菜粕", exchange: "CZCE"),
        .init(id: "DCE.y", name: "豆油", exchange: "DCE"),
        .init(id: "CZCE.CF", name: "棉花", exchange: "CZCE")
    ]
}
