import Foundation

// Shared formula data contracts; execution is delegated exclusively to official Lua.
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
// Stored source labels remain decodable; they do not select an execution engine.
enum FormulaPlatform: String, Codable, CaseIterable, Sendable {
    case native, tongdaxin, hexin, wenhua
    var title: String {
        switch self {
        case .native: return "期汇原生"
        case .tongdaxin: return "通达信"
        case .hexin: return "同花顺期货通"
        case .wenhua: return "文华财经"
        }
    }

}

struct FormulaDefinition: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = "自定义指标"
    var source = ""
    var overlay = true
    var enabled = false
    var composition: FormulaComposition? = nil
    var platform: FormulaPlatform? = nil
    var parameters: String? = nil
    var effectivePlatform: FormulaPlatform { platform ?? .native }
    var parameterText: String { parameters ?? "" }
    func program() throws -> FormulaProgram {
        if let composition { return try FormulaProgram(luaSource:composition.validatedSource()) }
        return try FormulaProgram(luaSource:source)
    }
    var compilationIdentity: String {
        [effectivePlatform.rawValue, parameterText, source].map { "\($0.utf8.count):\($0)" }.joined()
    }
}

/// Only ASCII letters/underscore and Han ideographs are allowed to start
/// a variable. ASCII digits are allowed subsequently. No punctuation,
/// spaces, invisible controls or executable constructs are introduced.
enum FormulaIdentifier {
    static func isStart(_ c:Character) -> Bool {
        if c.isASCII { return c.isLetter || c == "_" }
        guard c.unicodeScalars.count == 1,let scalar = c.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v)
            || (0x20000...0x2FA1F).contains(v) || (0x30000...0x323AF).contains(v)
    }
    static func isPart(_ c:Character) -> Bool { isStart(c) || (c.isASCII && c.isNumber) }
    static func valid(_ name:String) -> Bool {
        guard let first = name.first,isStart(first),name.allSatisfy(isPart) else { return false }
        return name.uppercased() != "AND" && name.uppercased() != "OR"
    }
}

struct FormulaSegment: Sendable, Equatable {
    let startIndex: Int
    let endIndex: Int
    let startValue: Double
    let endValue: Double
}

enum FormulaDrawing: Sendable {
    case stick(starts: [Double?], width: Double, hollow: Bool)
    case signal(text: String)
    case segments([FormulaSegment])
}

struct FormulaOutput: Sendable {
    let name: String
    let values: [Double?]
    let color: String?
    let width: Double
    let histogram: Bool
    var drawing: FormulaDrawing? = nil
    var fontSize: Double? = nil
    var dash: [Double] = []
    var legendOnly: Bool = false
}

struct FormulaSignalChoice: Identifiable, Sendable {
    let id: String
    let label: String
}

/// Single formula execution path. All source is Lua; no dialect parser or fallback.
struct FormulaProgram: Sendable {
    private let source: String
    private let choices: [FormulaSignalChoice]
    static let maximumBars = 20_000

    init(luaSource source: String) throws {
        self.source = source
        let outputs = try LuaFormulaRuntime.evaluate(source,bars:[])
        choices = outputs.map { FormulaSignalChoice(id:$0.name,label:$0.name) }
    }

    // Raw Lua can compute periods dynamically; 500 is a baseline, not
    // a proof of convergence. Missing signals are rejected by backtest.
    var suggestedWarmup: Int { 500 }
    var signalChoices: [FormulaSignalChoice] { choices }
    var seriesChoices: [FormulaSignalChoice] { choices }

    func evaluate(_ bars: [FormulaBar], signalConditions: Bool = false) throws -> [FormulaOutput] {
        let outputs = try LuaFormulaRuntime.evaluate(source,bars:bars)
        guard outputs.map(\.name) == choices.map(\.id) else {
            throw FormulaFailure("Lua 输出名称或顺序随数据变化")
        }
        return outputs
    }
}
