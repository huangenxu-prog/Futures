import Foundation

// Shared indicator data contracts. User source executes only in PineFormulaRuntime.
struct FormulaFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    let range: NSRange?
    init(_ message: String, range: NSRange? = nil) { self.message = message; self.range = range }
}

struct FormulaBar: Sendable {
    let open, high, low, close: Double
    let volume: Double?
    let openInterest: Double?
    let closeInterest: Double?
    init(open: Double, high: Double, low: Double, close: Double, volume: Double?,
         openInterest: Double? = nil, closeInterest: Double? = nil) {
        self.open = open; self.high = high; self.low = low; self.close = close
        self.volume = volume; self.openInterest = openInterest; self.closeInterest = closeInterest
    }
}
enum FormulaDisplayPlacement: String, Codable, CaseIterable, Sendable {
    case pane, overlay, attached
    var title:String {
        switch self {
        case .pane:return "副图"
        case .overlay:return "主图叠加"
        case .attached:return "主图叠加（K线附属）"
        }
    }
    var isOverlay:Bool {self != .pane}
    var participatesInAutoscale:Bool {self != .attached}
}

struct FormulaDefinition: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = "自定义指标"
    var source = ""
    var overlay = true
    // Optional for backwards-compatible decoding of saved Pine definitions.
    var displayPlacement: FormulaDisplayPlacement? = nil
    var resolvedPlacement:FormulaDisplayPlacement {displayPlacement ?? (overlay ? .overlay:.pane)}
    mutating func selectPlacement(_ value:FormulaDisplayPlacement) {
        displayPlacement=value
        overlay=value.isOverlay
    }
    var enabled = false
    var parameters: String? = nil
    var pine: Bool? = nil
    var parameterText: String { parameters ?? "" }
    var compilationIdentity: String {
        [parameterText, source].map { "\($0.utf8.count):\($0)" }.joined()
    }
}

struct FormulaOutput: Sendable {
    let name: String
    let values: [Double?]
    let color: String?
    let width: Double
    let histogram: Bool
    var dash: [Double] = []
}

struct FormulaSignalChoice: Identifiable, Sendable {
    let id: String
    let label: String
}
