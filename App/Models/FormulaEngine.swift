import Foundation

// Sandboxed formula language. Only numeric arrays and a fixed function table.
// No JavaScript, dynamic execution, network, file I/O or future references.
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
// Explicit compiler dialect; non-native import is deliberately limited to
// verified subsets until their distinct window/drawing rules are implemented.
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

    fileprivate func resolve(_ name: String) throws -> String {
        if self == .native { return name }
        let common: Set<String> = ["ABS","MAX","MIN","SQRT","POW","STICKLINE","DRAWTEXT","IF","NOT","REF","CROSS"]
        switch self {
        case .native: return name
        case .tongdaxin:
            let mapped = ["STD":"#SAMPLESTD","STDP":"STD","VAR":"#SAMPLEVAR","VARP":"#POPVAR","EXPMA":"EMA"]
            if let fn = mapped[name] { return fn }
            if common.contains(name) || ["MA","EMA","SMA","WMA","DMA","IFN","IFF","EXP","LN","LOG","SIGN","FLOOR","CEILING","INTPART","SIN","COS","TAN","BETWEEN"].contains(name) { return name }
        case .wenhua:
            let mapped = ["EMA":"#WHEMA","HHV":"#WHHHV","LLV":"#WHLLV",
                          "SUM":"#WHSUM","COUNT":"#WHCOUNT","MA":"#WHMA",
                          "HV":"#WHHV","LV":"#WHLV","EVERY":"#WHEVERY","EXIST":"#WHEXIST",
                          "BARSLASTCOUNT":"#WHRUN","BARSSINCE":"#WHFIRST"]
            if let fn = mapped[name] { return fn }
            if common.contains(name) || ["BETWEEN","IFELSE","CROSS","CROSSUP","CROSSDOWN","BARSLAST","FILTER","STICK","RGB"].contains(name) { return name }
        case .hexin:
            if common.contains(name) || ["MA","EMA","SMA","CROSSUP","CROSSDOWN","RANGE"].contains(name) { return name }
        }
        throw FormulaFailure("\(title) 暂未验证函数：\(name)")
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
        try FormulaProgram(source, platform:effectivePlatform, parameters:parameterText)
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

private enum FormulaToken: Equatable {
    case name(String), number(Double), symbol(String), text(String), end
}
private indirect enum FormulaExpr: Sendable {
    case constant(Double), variable(String), text(String), unary(String, FormulaExpr)
    case binary(String, FormulaExpr, FormulaExpr)
    case call(String, [FormulaExpr])
}
private struct FormulaStatement: Sendable {
    let name: String
    let expr: FormulaExpr
    let visible: Bool
    let color: String?
    let width: Double
    let histogram: Bool
    let drawing: Bool
    let fontSize: Double?
    var dash: [Double] = []
    var legendOnly: Bool = false
    var sourceRange: NSRange = NSRange(location:0,length:0)
    var sourceNames: [String:[NSRange]] = [:]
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

struct FormulaProgram: Sendable {
    private let statements: [FormulaStatement]
    private let parameterConstants: [String:Double]
    static let maximumBars = 20_000

    init(_ source: String, platform: FormulaPlatform = .native, parameters: String = "") throws {
        parameterConstants = try Self.parseParameters(parameters)
        var parser = try FormulaParser(source, platform: platform)
        statements = try parser.parse()
        // Validate even an empty chart: functions and variables cannot be
        // deferred until live data happens to arrive.
        _ = try evaluate([])
    }

    private static func parseParameters(_ raw: String) throws -> [String:Double] {
        guard raw.utf8.count <= 1024 else { throw FormulaFailure("参数表过长") }
        var values: [String:Double] = [:]
        for entry in raw.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" }) {
            let pair = entry.split(separator:"=", omittingEmptySubsequences:false)
            guard pair.count == 2, FormulaIdentifier.valid(String(pair[0])),
                  !pair[1].isEmpty, pair[1].allSatisfy({ $0.isASCII && ($0.isNumber || ".-+".contains($0)) }),
                  let value = Double(pair[1]), value.isFinite else {
                throw FormulaFailure("参数请按 名称=数值 填写，例如 N=9 M1=3")
            }
            let name = String(pair[0]).uppercased()
            guard values[name] == nil else { throw FormulaFailure("参数重复定义："+name) }
            values[name] = value
            guard values.count <= 32 else { throw FormulaFailure("最多32个公式参数") }
        }
        return values
    }

    /// Conservative warm-up estimate, not a guarantee of convergence or
    /// coverage for data-dependent offsets and recursive formulas.
    var suggestedWarmup: Int {
        let cap = Self.maximumBars
        var constants = parameterConstants
        var dependencies: [String: Int] = [:]
        func add(_ a: Int, _ b: Int) -> Int { min(cap, a + b) }
        func length(_ expr: FormulaExpr) -> Int? {
            guard case .constant(let v) = expr, v.isFinite, v >= 0,
                  v.rounded() == v else { return nil }
            return Int(min(Double(cap),v))
        }
        func estimate(_ expr: FormulaExpr) -> Int {
            switch expr {
            case .constant, .text: return 0
            case .variable(let name): return dependencies[name] ?? 0
            case .unary(_,let value): return estimate(value)
            case .binary(_,let lhs,let rhs): return max(estimate(lhs),estimate(rhs))
            case .call(let name,let args):
                let base = args.map { estimate($0) }.max() ?? 0
                if ["CROSS","CROSSUP","CROSSDOWN"].contains(name) { return add(base,1) }
                if ["BARSLAST","VALUEWHEN","DMA","BARSCOUNT","#WHRUN","#WHFIRST"].contains(name) { return max(base,500) }
                if ["#WHHHV","#WHLLV","#WHSUM","#WHCOUNT","#WHHV","#WHLV"].contains(name),
                   args.count == 2, length(args[1]) == 0 { return cap }
                guard args.count >= 2 else { return base }
                let p = length(args[1])
                switch name {
                case "REF","FILTER","MA","WMA","EMA2","HHV","LLV","HHVBARS","LLVBARS","COUNT","EXIST","EVERY","SUM","STD","#SAMPLESTD","#SAMPLEVAR","#POPVAR",
                     "#WHHHV","#WHLLV","#WHSUM","#WHCOUNT","#WHMA","#WHEVERY","#WHEXIST":
                    return add(base,p ?? 500)
                case "#WHHV","#WHLV":
                    return add(base,add(p ?? 500,1))
                case "HMA":
                    let n = p ?? 500
                    return add(base,add(n,Int(sqrt(Double(n)))))
                case "EMA","#WHEMA","DEMA","TEMA","WILDER","SMA":
                    let n = p ?? 500
                    // Multiple time constants reduce seed sensitivity.
                    // Cascades use a longer heuristic, not exact equivalence.
                    let factor = name == "TEMA" ? 15 : name == "DEMA" ? 10 : 5
                    let effective: Int
                    if name == "SMA", args.count == 3, let m = length(args[2]), m > 0 {
                        effective = min(cap,Int(ceil(Double(n)/Double(m))))
                    } else { effective = n }
                    return add(base,min(cap,effective*factor))
                default: return base
                }
            }
        }
        var maximum = 500
        for statement in statements {
            let expr = Self.substitute(statement.expr,constants)
            let needed = estimate(expr)
            dependencies[statement.name] = needed
            maximum = max(maximum,needed)
            if case .constant(let value) = expr { constants[statement.name] = value }
        }
        return maximum
    }

    var signalChoices: [FormulaSignalChoice] {
        statements.enumerated().compactMap { index, statement in
            guard statement.drawing, case .call(let fn, let args) = statement.expr, args.count == 3 else { return nil }
            if fn == "DRAWTEXT", case .text(let label) = args[2] {
                return FormulaSignalChoice(id:"draw:\(index)",label:"\(label) · 第\(index+1)条")
            }
            if fn == "DRAWICON" {
                return FormulaSignalChoice(id:"draw:\(index)",label:"图标 · 第\(index+1)条")
            }
            return nil
        }
    }
    var seriesChoices: [FormulaSignalChoice] {
        statements.filter { !$0.drawing && ($0.visible || $0.legendOnly) }.map { FormulaSignalChoice(id:$0.name,label:$0.name) }
    }

    func evaluate(_ bars: [FormulaBar], signalConditions: Bool = false) throws -> [FormulaOutput] {
        guard bars.count <= Self.maximumBars else { throw FormulaFailure("K线数量超出公式计算上限") }
        let n = bars.count
        var env: [String: [Double?]] = [
            "OPEN": bars.map { $0.open }, "HIGH": bars.map { $0.high },
            "LOW": bars.map { $0.low }, "CLOSE": bars.map { $0.close },
            "VOL": bars.map { $0.volume }
        ]
        env["O"] = env["OPEN"]; env["H"] = env["HIGH"]
        env["L"] = env["LOW"]; env["C"] = env["CLOSE"]; env["V"] = env["VOL"]
        env["VOLUME"] = env["VOL"]
        env["ISUP"] = bars.map { $0.close > $0.open ? 1.0 : 0.0 }
        env["ISDOWN"] = bars.map { $0.close < $0.open ? 1.0 : 0.0 }
        env["ISEQUAL"] = bars.map { $0.close == $0.open ? 1.0 : 0.0 }
        env["DRAWNULL"] = Array(repeating: nil, count: n)
        env["OPEN_OI"] = bars.map { $0.openInterest }
        env["OPI"] = bars.map { $0.closeInterest }
        env["OI"] = env["OPI"]; env["CLOSE_OI"] = env["OPI"]
        env["OI_CHANGE"] = bars.map { bar in
            guard let opening = bar.openInterest, let closing = bar.closeInterest else { return nil }
            return closing - opening
        }
        env["HL2"] = bars.map { ($0.high+$0.low)/2 }
        env["HLC3"] = bars.map { ($0.high+$0.low+$0.close)/3 }
        env["OHLC4"] = bars.map { ($0.open+$0.high+$0.low+$0.close)/4 }
        for (name,value) in parameterConstants {
            guard env[name] == nil else { throw FormulaFailure("参数与行情字段冲突："+name) }
            env[name] = Array(repeating:value,count:n)
        }
        var results: [FormulaOutput] = []
        var constants = parameterConstants
        for (statementIndex,statement) in statements.enumerated() {
            try Task.checkCancellation()
            do {
            let expr = Self.substitute(statement.expr, constants)
            if statement.drawing {
                let resolved = FormulaStatement(name:statement.name,expr:expr,visible:statement.visible,color:statement.color,width:statement.width,histogram:statement.histogram,drawing:true,fontSize:statement.fontSize,dash:statement.dash,legendOnly:statement.legendOnly)
                var output = try Self.draw(resolved, env, n)
                if signalConditions, case .call(let fn,let args) = expr, ["DRAWTEXT","DRAWICON"].contains(fn) {
                    let conditions = try Self.eval(args[0],env,n)
                    results.append(FormulaOutput(name:"draw:\(statementIndex)",values:conditions,color:nil,width:1,histogram:false))
                }
                output.dash = statement.dash
                results.append(output)
                continue
            }
            guard env[statement.name] == nil else {
                throw FormulaFailure("变量重复定义：\(statement.name)")
            }
            let values = try Self.contains(expr, variable:statement.name)
                ? Self.evaluateRecursive(expr,name:statement.name,env:env,n:n)
                : Self.eval(expr,env,n)
            if case .constant(let value) = expr { constants[statement.name] = value }
            env[statement.name] = values
            if statement.visible || statement.legendOnly {
                results.append(FormulaOutput(name: statement.name, values: values,
                    color: statement.color, width: statement.width, histogram: statement.histogram,
                    dash: statement.dash, legendOnly: statement.legendOnly))
            }
            } catch let failure as FormulaFailure {
                if failure.range != nil { throw failure }
                let name = failure.message.components(separatedBy:"：").last ?? ""
                let matches = statement.sourceNames[name] ?? []
                throw FormulaFailure(failure.message,range:matches.count == 1 ? matches[0] : statement.sourceRange)
            }
        }
        return results
    }

    private static func contains(_ expr:FormulaExpr, variable name:String)->Bool {
        switch expr {
        case .variable(let v): return v == name
        case .unary(_,let a): return contains(a,variable:name)
        case .binary(_,let a,let b): return contains(a,variable:name) || contains(b,variable:name)
        case .call(_,let args): return args.contains { contains($0,variable:name) }
        default: return false
        }
    }

    // Compile independent series once, then evaluate the recursive expression
    // one bar at a time. No whole-history reevaluation or future references.
    private static func evaluateRecursive(_ expr:FormulaExpr,name:String,env:[String:[Double?]],n:Int) throws -> [Double?] {
        var inputs:[String:[Double?]] = [:]
        var lags:[String:[Double?]] = [:]
        var counter=0
        func slot()->String { counter += 1; return "#recursive\(counter)" }
        func compile(_ node:FormulaExpr) throws -> FormulaExpr {
            if !contains(node,variable:name) {
                let key=slot()
                inputs[key]=try eval(node,env,n)
                return .variable(key)
            }
            switch node {
            case .variable:
                throw FormulaFailure("自引用必须使用 REF(\(name),正整数)")
            case .unary(let op,let a):
                return .unary(op,try compile(a))
            case .binary(let op,let a,let b):
                return .binary(op,try compile(a),try compile(b))
            case .call(let fn,let args):
                if fn == "REF", args.count == 2, case .variable(let v)=args[0], v==name {
                    guard !contains(args[1],variable:name) else { throw FormulaFailure("自引用偏移不能依赖自身") }
                    if case .constant(let offset)=args[1] {
                        guard offset.isFinite,offset.rounded()==offset,offset>=1,offset<=20000 else {
                            throw FormulaFailure("自引用 REF 偏移必须为1～20000的整数")
                        }
                    } else if case .unary("-",.constant)=args[1] {
                        throw FormulaFailure("自引用 REF 不支持未来引用")
                    }
                    let offsets=try eval(args[1],env,n)
                    let key=slot();lags[key]=offsets
                    return .variable(key)
                }
                // Stateful functions may be used in independent subexpressions.
                // On the recursive path only pointwise functions are supported.
                guard ["IF","IFN","IFELSE","ABS","MAX","MIN","NOT","RANGE"].contains(fn) else {
                    throw FormulaFailure("递归表达式暂不支持在自身历史值外嵌套函数：\(fn)")
                }
                return .call(fn,try args.map { try compile($0) })
            default: throw FormulaFailure("无效自引用表达式")
            }
        }
        let compiled=try compile(expr)
        var row:[String:[Double?]]=[:]
        for key in inputs.keys { row[key]=[] }
        for key in lags.keys { row[key]=[] }
        _ = try eval(compiled,row,0)
        var output=[Double?](repeating:nil,count:n)
        for i in 0..<n {
            for (key,values) in inputs { row[key]=[values[i]] }
            for (key,offsets) in lags {
                var value:Double?
                if let offset=offsets[i] {
                    guard offset.isFinite,offset.rounded()==offset,offset>=1,offset<=20000 else {
                        throw FormulaFailure("自引用 REF 偏移必须为1～20000的整数")
                    }
                    if offset<=Double(i) { value=output[i-Int(offset)] }
                }
                row[key]=[value]
            }
            output[i]=try eval(compiled,row,1).first ?? nil
        }
        return output
    }

    private static func substitute(_ expr: FormulaExpr, _ constants: [String:Double]) -> FormulaExpr {
        switch expr {
        case .variable(let name): return constants[name].map { .constant($0) } ?? expr
        case .unary(let op,let v): return .unary(op,substitute(v,constants))
        case .binary(let op,let a,let b): return .binary(op,substitute(a,constants),substitute(b,constants))
        case .call(let name,let args): return .call(name,args.map { substitute($0,constants) })
        default: return expr
        }
    }

    private static func draw(_ statement: FormulaStatement, _ env: [String:[Double?]], _ n: Int) throws -> FormulaOutput {
        guard case .call(let name, let args) = statement.expr else { throw FormulaFailure("无效绘图语句") }
        let required = name == "STICKLINE" || name == "DRAWLINE" ? 5 : 3
        guard args.count == required else { throw FormulaFailure("\(name) 需要 \(required) 个参数") }
        let condition = try eval(args[0],env,n)
        let first = try eval(args[1],env,n)
        if name == "DRAWLINE" {
            let endCondition = try eval(args[2],env,n)
            let endValue = try eval(args[3],env,n)
            guard case .constant(let extend) = args[4], extend == 0 else {
                throw FormulaFailure("DRAWLINE 当前仅支持 EXTEND=0（不延长）")
            }
            // Pair the latest valid start with the first strictly later end.
            // A completed segment is historical annotation: it appears only
            // when its end is known, not as a signal at the earlier start.
            var start: (index:Int,value:Double)?
            var segments: [FormulaSegment] = []
            var values = [Double?](repeating:nil,count:n)
            for i in 0..<n {
                if let c = endCondition[i], c != 0, let value = endValue[i],
                   let pending = start, pending.index < i {
                    segments.append(FormulaSegment(startIndex:pending.index,endIndex:i,
                        startValue:pending.value,endValue:value))
                    values[i] = value
                    start = nil
                }
                if let c = condition[i], c != 0, let value = first[i] {
                    start = (i,value)
                }
            }
            return FormulaOutput(name:name,values:values,color:statement.color,width:statement.width,
                                 histogram:false,drawing:.segments(segments))
        }
        if name == "STICKLINE" {
            let second = try eval(args[2],env,n)
            guard case .constant(let width) = args[3], (0...10).contains(width),
                  case .constant(let empty) = args[4], empty == 0 || empty == 1 else {
                throw FormulaFailure("STICKLINE 宽度为0～10，空心参数为0或1")
            }
            var ends = [Double?](repeating:nil,count:n)
            var starts = ends
            for i in 0..<n {
                if let c = condition[i], c != 0, let a = first[i], let b = second[i],
                   a.isFinite, b.isFinite { starts[i] = a; ends[i] = b }
            }
            return FormulaOutput(name:name,values:ends,color:statement.color,width:width,histogram:false,
                                 drawing:.stick(starts:starts,width:width,hollow:empty == 1))
        }
        let label: String
        if name == "DRAWICON" {
            let icons: [Int:String] = [1:"↑",2:"↓",3:"●",4:"×"]
            guard case .constant(let code) = args[2], code >= 1, code <= 4,
                  code.rounded() == code, let icon = icons[Int(code)] else {
                throw FormulaFailure("DRAWICON 暂支持编号1～4（↑、↓、●、×）")
            }
            label = icon
        } else {
            guard case .text(let text) = args[2], !text.isEmpty, text.count <= 32 else {
                throw FormulaFailure("DRAWTEXT 文字需为引号内1～32个字符")
            }
            label = text
        }
        let values: [Double?] = zip(condition,first).map { c,v in
            guard let c, c != 0, let v, v.isFinite else { return nil }
            return v
        }
        return FormulaOutput(name:name,values:values,color:statement.color,width:statement.width,
                             histogram:false,drawing:.signal(text:label),fontSize:statement.fontSize)
    }

    private static func dynamicExtreme(_ x: [Double?], periods: [Double?], highest: Bool) -> [Double?] {
        guard !x.isEmpty else { return [] }
        func combine(_ a: Double?, _ b: Double?) -> Double? {
            guard let a, let b else { return nil }; return highest ? max(a,b) : min(a,b)
        }
        var table = [x], logs = Array(repeating:0,count:x.count+1)
        if x.count >= 2 { for i in 2...x.count { logs[i] = logs[i/2]+1 } }
        var span = 2
        while span <= x.count {
            let prev = table[table.count-1], half = span/2
            table.append((0...(x.count-span)).map { combine(prev[$0],prev[$0+half]) })
            span *= 2
        }
        return x.indices.map { i in
            guard let p = periods[i], p.isFinite, p.rounded() == p, p >= 1, p <= Double(i+1) else { return nil }
            let length = Int(p), level = logs[length], width = 1 << level
            return combine(table[level][i-length+1],table[level][i-width+1])
        }
    }

    private static func finite(_ x: Double) -> Double? { x.isFinite ? x : nil }

    private static func exponential(_ x: [Double?], alpha: Double) -> [Double?] {
        var previous: Double?
        return x.map { v in
            guard let v else { previous = nil; return nil }
            previous = finite(previous.map { $0 + alpha*(v-$0) } ?? v)
            return previous
        }
    }

    // Weighted rolling sum: each existing sample loses one unit of
    // weight when the window advances, then the newest gains weight N.
    private static func weightedAverage(_ x: [Double?], period p: Int) -> [Double?] {
        var sum = 0.0, weighted = 0.0, missing = 0
        let denominator = Double(p)*Double(p+1)/2
        return x.indices.map { i in
            if i >= p {
                weighted -= sum
                if let old = x[i-p] { sum -= old } else { missing -= 1 }
            }
            if let value = x[i] {
                sum += value
                weighted += Double(min(i+1,p))*value
            } else { missing += 1 }
            guard i >= p-1, missing == 0 else { return nil }
            return finite(weighted/denominator)
        }
    }

    // A two-stack sliding aggregate combines centered moments, never
    // E[x*x] - E[x]*E[x]. Removing an old observation does not subtract
    // nearly equal large sums. Each observation is moved at most once: O(n)
    // time and O(min(n,p)) memory, with no fabricated partial windows.
    private struct VarianceMoments {
        var count = 0
        var mean = 0.0
        var m2 = 0.0
        init() {}
        init(_ value: Double?) {
            if let value, value.isFinite { count = 1; mean = value }
        }
        func merged(_ other: Self) -> Self {
            if count == 0 { return other }
            if other.count == 0 { return self }
            let total = count + other.count
            let delta = other.mean - mean
            let weight = Double(other.count) / Double(total)
            var result = Self()
            result.count = total
            result.mean = mean + delta * weight
            result.m2 = m2 + other.m2 + delta * delta * (Double(count) * weight)
            return result
        }
    }

    private static func rollingDeviation(_ x: [Double?], period p: Int,
                                         sample: Bool = false, variance: Bool = false) -> [Double?] {
        let denominator = p - (sample ? 1 : 0)
        guard denominator > 0, p <= x.count else { return Array(repeating: nil, count: x.count) }
        typealias Entry = (value: Double?, aggregate: VarianceMoments)
        var front: [Entry] = [], back: [Entry] = []
        var result = [Double?]()
        result.reserveCapacity(x.count)
        for (i, value) in x.enumerated() {
            if i >= p {
                if front.isEmpty {
                    while let entry = back.popLast() {
                        let aggregate = VarianceMoments(entry.value).merged(front.last?.aggregate ?? VarianceMoments())
                        front.append((entry.value, aggregate))
                    }
                }
                _ = front.popLast()
            }
            let aggregate = (back.last?.aggregate ?? VarianceMoments()).merged(VarianceMoments(value))
            back.append((value, aggregate))
            let moments = (front.last?.aggregate ?? VarianceMoments()).merged(aggregate)
            if moments.count == p, moments.m2.isFinite, moments.m2 >= 0 {
                let value = moments.m2 / Double(denominator)
                result.append(finite(variance ? value : sqrt(value)))
            } else {
                result.append(nil)
            }
        }
        return result
    }

    private static func period(_ expr: FormulaExpr, zero: Bool = false) throws -> Int {
        guard case .constant(let value) = expr, value.isFinite,
              value.rounded() == value, value >= (zero ? 0 : 1),
              let result = Int(exactly: value), result < Int.max else {
            throw FormulaFailure("周期参数必须为\(zero ? "非负" : "正")整数常量，且可安全表示")
        }
        return result
    }

    private static func eval(_ expr: FormulaExpr, _ env: [String:[Double?]], _ n: Int) throws -> [Double?] {
        switch expr {
        case .constant(let x): return Array(repeating: x, count: n)
        case .text: throw FormulaFailure("文字只能用于 DRAWTEXT")
        case .variable(let name):
            guard let value = env[name] else { throw FormulaFailure("未知变量：\(name)") }
            return value
        case .unary(let op, let operand):
            return try eval(operand,env,n).map { v in
                guard let v else { return nil }
                return op == "-" ? finite(-v) : v
            }
        case .binary(let op, let lhs, let rhs):
            let a = try eval(lhs,env,n), b = try eval(rhs,env,n)
            return zip(a,b).map { x,y in
                guard let x, let y else { return nil }
                switch op {
                case "+": return finite(x+y)
                case "-": return finite(x-y)
                case "*": return finite(x*y)
                case "/": return y == 0 ? nil : finite(x/y)
                case ">": return x > y ? 1 : 0
                case "<": return x < y ? 1 : 0
                case ">=": return x >= y ? 1 : 0
                case "<=": return x <= y ? 1 : 0
                case "=", "==": return x == y ? 1 : 0
                case "!=", "<>": return x != y ? 1 : 0
                case "AND": return x != 0 && y != 0 ? 1 : 0
                case "OR": return x != 0 || y != 0 ? 1 : 0
                default: return nil
                }
            }
        case .call(let rawName, let args):
            // IFN reverses the condition branches (TDX official function list).
            if rawName == "IFN", args.count == 3 {
                return try eval(.call("IF",[args[0],args[2],args[1]]),env,n)
            }
            let aliases = ["EMA2":"WMA","CROSSUP":"CROSS","IFF":"IF","IFELSE":"IF"]
            if rawName == "CROSSDOWN", args.count == 2 { return try eval(.call("CROSS",[args[1],args[0]]),env,n) }
            let fn = aliases[rawName] ?? rawName
            let arity: [String:Int] = [
                "MA":2,"EMA":2,"SMA":3,"WMA":2,"HMA":2,"DEMA":2,"TEMA":2,"DMA":2,"WILDER":2,
                "HHV":2,"LLV":2,"SUM":2,"STD":2,
                "#SAMPLESTD":2,"#SAMPLEVAR":2,"#POPVAR":2,"#WHEMA":2,
                "#WHHHV":2,"#WHLLV":2,"#WHHV":2,"#WHLV":2,
                "#WHSUM":2,"#WHCOUNT":2,"#WHMA":2,"#WHEVERY":2,"#WHEXIST":2,
                "#WHRUN":1,"#WHFIRST":1,
                "REF":2,"COUNT":2,"IF":3,"CROSS":2,"BARSLAST":1,"ABS":1,"MAX":2,"MIN":2,
                "RANGE":3,"BETWEEN":3,"VALUEWHEN":2,"FILTER":2,"HHVBARS":2,"LLVBARS":2,"EXIST":2,"EVERY":2,"NOT":1,"BARSCOUNT":1,
                "SQRT":1,"POW":2,"EXP":1,"LN":1,"LOG":1,"SIGN":1,
                "FLOOR":1,"CEILING":1,"INTPART":1,"SIN":1,"COS":1,"TAN":1
            ]
            guard let expected = arity[fn] else { throw FormulaFailure("暂不支持函数：\(fn)") }
            guard args.count == expected else { throw FormulaFailure("\(fn) 需要 \(expected) 个参数") }
            let x = try eval(args[0],env,n)
            if fn == "RANGE" || fn == "BETWEEN" {
                let low = try eval(args[1],env,n), high = try eval(args[2],env,n)
                return x.indices.map { i in
                    guard let v = x[i], let a = low[i], let b = high[i] else { return nil }
                    // BETWEEN is inclusive and accepts reversed endpoints.
                    // RANGE retains its original exclusive, ordered meaning.
                    if fn == "BETWEEN" { return min(a,b) <= v && v <= max(a,b) ? 1 : 0 }
                    return v > a && v < b ? 1 : 0
                }
            }
            // Pure pointwise numeric functions shared by the import dialects.
            // Missing operands, invalid domains and nonfinite results stay nil.
            if ["SQRT","EXP","LN","LOG","SIGN","FLOOR","CEILING","INTPART","SIN","COS","TAN"].contains(fn) {
                return x.map { value in
                    guard let v = value, v.isFinite else { return nil }
                    switch fn {
                    case "SQRT": return v >= 0 ? finite(sqrt(v)) : nil
                    case "EXP": return finite(exp(v))
                    case "LN": return v > 0 ? finite(log(v)) : nil
                    case "LOG": return v > 0 ? finite(log10(v)) : nil
                    case "SIGN": return v > 0 ? 1 : (v < 0 ? -1 : 0)
                    case "FLOOR": return finite(floor(v))
                    case "CEILING": return finite(ceil(v))
                    case "INTPART": return finite(v.rounded(.towardZero))
                    case "SIN": return finite(sin(v))
                    case "COS": return finite(cos(v))
                    case "TAN": return finite(tan(v))
                    default: return nil
                    }
                }
            }
            if fn == "POW" {
                let y = try eval(args[1],env,n)
                return zip(x,y).map { a,b in
                    guard let a, let b, a.isFinite, b.isFinite else { return nil }
                    return finite(pow(a,b))
                }
            }
            if fn == "ABS" { return x.map { $0.map(abs) } }
            if fn == "NOT" { return x.map { $0.map { $0 == 0 ? 1.0 : 0.0 } } }
            if fn == "BARSCOUNT" {
                var count = 0
                return x.map { v in
                    guard v != nil else { return nil }
                    count += 1
                    return Double(count)
                }
            }
            if fn == "VALUEWHEN" {
                let values = try eval(args[1],env,n)
                var previous: Double?
                return x.indices.map { i in
                    guard let condition = x[i] else { return nil }
                    if condition != 0 { previous = values[i] }
                    return previous
                }
            }
            if fn == "REF" {
                // Literal offsets fail at validation if invalid. Dynamic
                // offsets may only reference present or earlier bars.
                if case .constant(let offset) = args[1] {
                    guard offset.rounded() == offset, (0...20_000).contains(offset) else {
                        throw FormulaFailure("REF 偏移必须是0～20000的整数")
                    }
                } else if case .unary("-",.constant) = args[1] {
                    throw FormulaFailure("REF 不支持未来引用")
                }
                let offsets = try eval(args[1],env,n)
                return x.indices.map { i in
                    guard let offset = offsets[i], offset.isFinite, offset.rounded() == offset,
                          offset >= 0, offset <= Double(i) else { return nil }
                    return x[i-Int(offset)]
                }
            }
            if fn == "FILTER" {
                let p = try period(args[1],zero:true)
                var last: Int?
                return x.indices.map { i in
                    guard let v = x[i] else { return nil }
                    guard v != 0 else { return 0 }
                    if let last, i-last <= p { return 0 }
                    last = i
                    return 1
                }
            }
            if fn == "BARSLAST" {
                var last: Int?
                return x.enumerated().map { i,v in
                    guard let v else { return nil }
                    if v != 0 { last = i }
                    return last.map { Double(i-$0) }
                }
            }
            if ["IF","CROSS","MAX","MIN"].contains(fn) {
                let y = try eval(args[1],env,n)
                if fn == "IF" {
                    let z = try eval(args[2],env,n)
                    return x.indices.map { i in x[i].flatMap { $0 != 0 ? y[i] : z[i] } }
                }
                if fn == "CROSS" {
                    return x.indices.map { i in
                        guard i > 0, let a = x[i], let b = y[i],
                              let pa = x[i-1], let pb = y[i-1] else { return nil }
                        return a > b && pa <= pb ? 1 : 0
                    }
                }
                return zip(x,y).map { a,b in
                    guard let a, let b else { return nil }
                    return fn == "MAX" ? max(a,b) : min(a,b)
                }
            }
            if fn == "DMA" {
                // Accept an arbitrary alpha series in [0,1]. Invalid or
                // missing samples yield missing output and reset the seed.
                let alpha = try eval(args[1],env,n)
                var previous: Double?
                return zip(x,alpha).map { v,a in
                    guard let v, let a, a.isFinite, (0...1).contains(a) else {
                        previous = nil; return nil
                    }
                    previous = finite(previous.map { $0 + a*(v-$0) } ?? v)
                    return previous
                }
            }
            if fn == "#WHRUN" || fn == "#WHFIRST" {
                var first: Int?, run = 0
                return x.enumerated().map { i, value in
                    guard let value, value.isFinite else { run = 0; return nil }
                    if fn == "#WHFIRST" {
                        if first == nil && value != 0 { first = i }
                        return first.map { Double(i-$0) }
                    }
                    run = value == 0 ? 0 : run + 1
                    return Double(run)
                }
            }
            if ["#WHHHV","#WHLLV","#WHHV","#WHLV","#WHSUM","#WHCOUNT","#WHMA","#WHEVERY","#WHEXIST"].contains(fn) {
                // WH8 permits series-valued N. Zero means all available history
                // for extrema/sum/count, but not a zero-length average.
                // Missing actual observations are never fabricated as zeros.
                if case .constant = args[1] { _ = try period(args[1],zero:true) }
                let lengths = try eval(args[1],env,n)
                let previous = fn == "#WHHV" || fn == "#WHLV"
                let full = ["#WHMA","#WHEVERY","#WHEXIST"].contains(fn)
                let boolean = ["#WHEVERY","#WHEXIST"].contains(fn)
                let extreme = ["#WHHHV","#WHLLV","#WHHV","#WHLV"].contains(fn)
                let highest = fn == "#WHHHV" || fn == "#WHHV"
                let input: [Double?] = previous && !x.isEmpty ? [nil] + Array(x.dropLast()) : x
                let clean = input.map { value in value.flatMap { $0.isFinite ? $0 : nil } }
                let startOfData = clean.firstIndex(where: { $0 != nil })
                func window(_ i: Int) -> Int? {
                    guard let raw = lengths[i], raw.isFinite, raw >= 0, raw.rounded() == raw else { return nil }
                    let available = i+1-(previous ? 1 : 0)
                    guard available > 0 else { return nil }
                    if full {
                        guard raw > 0, raw <= Double(available) else { return nil }
                        return Int(raw)
                    }
                    // Skip leading undefined values, not internal missing bars.
                    let from = max(startOfData ?? i+1, previous ? 1 : 0)
                    let usable = i+1-from
                    guard usable > 0 else { return nil }
                    return raw == 0 ? usable : Int(min(Double(usable),raw))
                }
                if extreme {
                    let periods = clean.indices.map { window($0).map(Double.init) }
                    return dynamicExtreme(clean,periods:periods,highest:highest)
                }
                // Prefix accumulators give bounded O(n) variable windows.
                // Overflow invalidates the corresponding computed result.
                var totals = [Double](repeating:0,count:n+1)
                var missing = [Int](repeating:0,count:n+1)
                let countTrue = fn == "#WHCOUNT" || boolean
                for i in clean.indices {
                    totals[i+1] = totals[i] + (clean[i].map { countTrue ? ($0 != 0 ? 1.0 : 0.0) : $0 } ?? 0)
                    missing[i+1] = missing[i] + (clean[i] == nil ? 1 : 0)
                }
                return clean.indices.map { i in
                    guard let p = window(i) else {
                        // WH8 explicitly defines insufficient/undefined N
                        // as false for EVERY/EXIST, not for numeric functions.
                        return boolean ? 0 : nil
                    }
                    let end = i+1, start = end-p
                    guard missing[end] == missing[start] else { return nil }
                    let total = totals[end]-totals[start]
                    if fn == "#WHMA" { return finite(total/Double(p)) }
                    if fn == "#WHEVERY" { return total == Double(p) ? 1 : 0 }
                    if fn == "#WHEXIST" { return total > 0 ? 1 : 0 }
                    return finite(total)
                }
            }
            if (fn == "HHV" || fn == "LLV"), case .constant = args[1] {} else if fn == "HHV" || fn == "LLV" {
                let periods = try eval(args[1],env,n)
                // Sparse table: O(n log n) construction, O(1) per variable window.
                return Self.dynamicExtreme(x,periods:periods,highest:fn == "HHV")
            }
            // Variable boolean windows use prefix counts, preserving the same
            // missing-value and full-window semantics as constant COUNT.
            if ["COUNT","EXIST","EVERY"].contains(fn) {
                if case .constant = args[1] {
                    // Keep the original constant-window validation and path.
                } else {
                    let periods = try eval(args[1],env,n)
                    var counts = [Int](repeating:0,count:n+1)
                    var missing = [Int](repeating:0,count:n+1)
                    for i in x.indices {
                        counts[i+1] = counts[i] + (x[i].map { $0 != 0 ? 1 : 0 } ?? 0)
                        missing[i+1] = missing[i] + (x[i] == nil ? 1 : 0)
                    }
                    return x.indices.map { i in
                        guard let length = periods[i], length.isFinite,
                              length.rounded() == length, length >= 1,
                              length <= Double(i+1) else { return nil }
                        let p = Int(length), start = i+1-p
                        guard missing[i+1] == missing[start] else { return nil }
                        let count = counts[i+1]-counts[start]
                        if fn == "EXIST" { return count > 0 ? 1 : 0 }
                        if fn == "EVERY" { return count == p ? 1 : 0 }
                        return Double(count)
                    }
                }
            }
            let p = try period(args[1],zero: fn == "REF")
            if fn == "HMA" {
                let half = max(1,p/2)
                let root = max(1,Int(sqrt(Double(p))))
                let short = weightedAverage(x,period:half)
                let long = weightedAverage(x,period:p)
                let difference: [Double?] = zip(short,long).map { a,b in
                    guard let a, let b else { return nil }
                    return finite(2*a-b)
                }
                return weightedAverage(difference,period:root)
            }
            if fn == "WMA" {
                return weightedAverage(x,period:p)
            }
            if fn == "DEMA" || fn == "TEMA" {
                let e1 = exponential(x,alpha:2/Double(p+1))
                let e2 = exponential(e1,alpha:2/Double(p+1))
                if fn == "DEMA" {
                    return zip(e1,e2).map { a,b in
                        guard let a, let b else { return nil }
                        return finite(2*a-b)
                    }
                }
                let e3 = exponential(e2,alpha:2/Double(p+1))
                return e1.indices.map { i in
                    guard let a = e1[i], let b = e2[i], let c = e3[i] else { return nil }
                    return finite(3*a-3*b+c)
                }
            }
            if fn == "WILDER" {
                var count = 0, sum = 0.0
                var previous: Double?
                return x.map { v in
                    guard let v else { count = 0; sum = 0; previous = nil; return nil }
                    if let old = previous {
                        previous = finite(old+(v-old)/Double(p))
                    } else {
                        count += 1; sum += v
                        if count == p { previous = finite(sum/Double(p)) }
                    }
                    return previous
                }
            }
            if fn == "#WHEMA" {
                // WH8 documented EMA warmup uses available observations.
                // Fixed positive period only in this migration stage.
                var previous: Double?, count = 0
                return x.map { value in
                    guard let value, value.isFinite else {
                        previous = nil; count = 0; return nil
                    }
                    count = min(p, count + 1)
                    let alpha = 2.0 / Double(count + 1)
                    previous = finite(previous.map { $0 + alpha * (value - $0) } ?? value)
                    return previous
                }
            }
            if fn == "EMA" || fn == "SMA" {
                var alpha = 2.0 / Double(p+1)
                if fn == "SMA" {
                    let m = try period(args[2])
                    guard m <= p else { throw FormulaFailure("SMA 的权重 M 不能大于 N") }
                    alpha = Double(m) / Double(p)
                }
                // Formula convention: first defined value initializes the recurrence.
                // This is distinct from the bundled TA-Lib EMA initialization.
                return exponential(x,alpha:alpha)
            }
            if ["HHV","LLV","HHVBARS","LLVBARS"].contains(fn) {
                let highest = fn == "HHV" || fn == "HHVBARS"
                let distance = fn == "HHVBARS" || fn == "LLVBARS"
                var queue: [Int] = [], head = 0, missing = 0
                return x.indices.map { i in
                    if x[i] == nil { missing += 1 }
                    if i >= p, x[i-p] == nil { missing -= 1 }
                    while head < queue.count, queue[head] <= i-p { head += 1 }
                    if let value = x[i] {
                        while queue.count > head {
                            guard let last = queue.last, let tail = x[last],
                                  highest ? tail <= value : tail >= value else { break }
                            queue.removeLast()
                        }
                        queue.append(i)
                    }
                    guard i >= p-1, missing == 0, head < queue.count else { return nil }
                    return distance ? Double(i-queue[head]) : x[queue[head]]
                }
            }
            if ["STD","#SAMPLESTD","#SAMPLEVAR","#POPVAR"].contains(fn) {
                return rollingDeviation(x, period:p, sample:fn == "#SAMPLESTD" || fn == "#SAMPLEVAR",
                                        variance:fn == "#SAMPLEVAR" || fn == "#POPVAR")
            }
            // Rolling sum, count and weighted mean in O(n).
            let booleanWindow = ["COUNT","EXIST","EVERY"].contains(fn)
            var sum = 0.0, weighted = 0.0, missing = 0
            return x.indices.map { i in
                let value = x[i].map { booleanWindow ? ($0 != 0 ? 1.0 : 0.0) : $0 }
                if i >= p {
                    weighted -= sum
                    if let old = x[i-p].map({ booleanWindow ? ($0 != 0 ? 1.0 : 0.0) : $0 }) {
                        sum -= old
                    } else { missing -= 1 }
                }
                if let value {
                    sum += value
                    weighted += Double(min(i+1,p))*value
                } else { missing += 1 }
                guard i >= p-1, missing == 0 else { return nil }
                switch fn {
                case "MA": return finite(sum/Double(p))
                case "SUM", "COUNT": return finite(sum)
                case "EXIST": return sum > 0 ? 1 : 0
                case "EVERY": return sum == Double(p) ? 1 : 0
                case "WMA": return finite(weighted/(Double(p)*Double(p+1)/2))
                default: return nil
                }
            }
        }
    }
}

private struct FormulaParser {
    private var tokens: [FormulaToken]
    private var ranges: [NSRange]
    private var index = 0
    private let platform: FormulaPlatform
    private var token: FormulaToken { tokens[index] }

    init(_ source: String, platform: FormulaPlatform = .native) throws {
        self.platform = platform
        guard source.utf8.count <= 32768 else { throw FormulaFailure("公式过长，上限32768字节") }
        let chars = Array(source)
        var result: [FormulaToken] = [], i = 0
        var locations: [NSRange] = []
        var offsets = [0]
        for c in chars { offsets.append(offsets.last! + String(c).utf16.count) }
        func span(_ a:Int,_ b:Int) -> NSRange { NSRange(location:offsets[a],length:offsets[b]-offsets[a]) }
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c == "/", i+1 < chars.count, chars[i+1] == "/" {
                i += 2; while i < chars.count, !chars[i].isNewline { i += 1 }; continue
            }
            let startToken = i
            if c == "{" {
                i += 1; while i < chars.count, chars[i] != "}" { i += 1 }
                guard i < chars.count else { throw FormulaFailure("注释未闭合",range:span(startToken,i)) }; i += 1; continue
            }
            if c == "'" || c == "\"" {
                let quote = c
                i += 1
                let start = i
                while i < chars.count, chars[i] != quote {
                    guard !chars[i].isNewline else { throw FormulaFailure("文字不能跨行",range:span(startToken,i)) }
                    i += 1
                }
                guard i < chars.count else { throw FormulaFailure("文字引号未闭合",range:span(startToken,i)) }
                result.append(.text(String(chars[start..<i])))
                i += 1
            } else if FormulaIdentifier.isStart(c) {
                let start = i; i += 1
                while i < chars.count, FormulaIdentifier.isPart(chars[i]) { i += 1 }
                let word = String(chars[start..<i]).uppercased()
                result.append(word == "AND" || word == "OR" ? .symbol(word) : .name(word))
            } else if c.isASCII && (c.isNumber || c == ".") {
                let start = i; i += 1
                while i < chars.count, chars[i].isASCII && (chars[i].isNumber || chars[i] == ".") { i += 1 }
                guard let value = Double(String(chars[start..<i])), value.isFinite else {
                    throw FormulaFailure("无效数字",range:span(startToken,i))
                }
                result.append(.number(value))
            } else {
                let pair = i+1 < chars.count ? String(chars[i...i+1]) : ""
                if pair == "&&" || pair == "||" { result.append(.symbol(pair == "&&" ? "AND" : "OR")); i += 2
                } else if c == ":" {
                    var j = i+1; while j < chars.count, chars[j].isWhitespace { j += 1 }
                    if j < chars.count, chars[j] == "=" { result.append(.symbol(":=")); i = j+1 }
                    else { result.append(.symbol(":")); i += 1 }
                } else if [">=","<=","<>","!=","=="].contains(pair) {
                    result.append(.symbol(pair)); i += 2
                } else if "+-*/(),;:><=".contains(c) {
                    result.append(.symbol(String(c))); i += 1
                } else { throw FormulaFailure("不支持的字符：\(c)",range:span(i,i+1)) }
            }
            locations.append(span(startToken,i))
            guard result.count <= 4096 else { throw FormulaFailure("公式表达式过于复杂") }
        }
        tokens = result + [.end]
        ranges = locations + [span(chars.count,chars.count)]
    }

    private mutating func take() -> FormulaToken {
        let t = token
        if t != .end { index += 1 }
        return t
    }
    private mutating func accept(_ s: String) -> Bool {
        guard token == .symbol(s) else { return false }
        index += 1; return true
    }
    private mutating func expect(_ s: String) throws {
        guard accept(s) else { throw FormulaFailure("缺少符号 \(s)",range:ranges[index]) }
    }

    mutating func parse() throws -> [FormulaStatement] {
        var statements: [FormulaStatement] = []
        while token != .end {
            let statementStart = index
            guard case .name(let name) = take() else { throw FormulaFailure("每条公式必须以变量名开头",range:ranges[statementStart]) }
            let drawing = (["STICKLINE","DRAWICON","DRAWTEXT","DRAWLINE"].contains(name) ||
                           (platform == .wenhua && name == "STICK")) && token == .symbol("(")
            var visible: Bool
            var color: String?
            let expr: FormulaExpr
            if drawing {
                // Rewind the function name so the ordinary expression parser
                // handles nested arguments, including quoted label text.
                index -= 1
                let call = try expression()
                guard case .call(let fn, var args) = call else { throw FormulaFailure("绘图函数必须独立成句") }
                if platform == .wenhua && (fn == "STICKLINE" || fn == "STICK") {
                    let colorIndex = fn == "STICK" ? 4 : 3
                    guard args.count == colorIndex+2 else {
                        throw FormulaFailure("文华 "+fn+" 参数数量错误",range:ranges[statementStart])
                    }
                    color = try Self.importColor(args.remove(at:colorIndex))
                    if fn == "STICKLINE" {
                        args.insert(.constant(10),at:3)
                    } else {
                        guard case .constant(let w) = args[3], (0...3).contains(w) else {
                            throw FormulaFailure("文华 STICK 暂支持宽度0～3，超过整根柱宽尚未适配",range:ranges[statementStart])
                        }
                        args[3] = .constant(w*(10.0/3.0))
                    }
                    // WH8 nonzero EMPTY is hollow. Accept signed numeric constants.
                    let flag: Double
                    switch args[4] {
                    case .constant(let value): flag = value
                    case .unary("-",.constant(let value)): flag = -value
                    default: throw FormulaFailure("文华柱线空心参数暂仅支持数值常量",range:ranges[statementStart])
                    }
                    args[4] = .constant(flag == 0 ? 0 : 1)
                    expr = .call("STICKLINE",args)
                } else if platform == .tongdaxin && fn == "STICKLINE" {
                    guard args.count == 5, case .constant(let w) = args[3], (0...4).contains(w),
                          case .constant(let empty) = args[4], empty == 0 || empty == 1 else {
                        throw FormulaFailure("通达信 STICKLINE 暂支持宽度0～4及实心0、实线空心1",range:ranges[statementStart])
                    }
                    args[3] = .constant(w*2.5)
                    expr = .call(fn,args)
                } else { expr = call }
                visible = true
            } else {
                if accept(":") { visible = true }
                else if accept(":=") { visible = false }
                else { throw FormulaFailure("\(name) 后需要 : 或 :=",range:ranges[index]) }
                expr = try expression()
            }
            var width = 1.5, histogram = false
            var fontSize: Double? = nil
            var dash: [Double] = []
            var legendOnly = false
            while accept(",") {
                let styleIndex = index
                guard case .name(let style) = take() else { throw FormulaFailure("绘图属性格式不正确",range:ranges[styleIndex]) }
                let colors = ["COLORRED":"FF5B5B","COLORGREEN":"23C6C8","COLORBLUE":"4C8DFF",
                              "COLORYELLOW":"F5A623","COLORWHITE":"FFFFFF","COLORMAGENTA":"D77DFF",
                              "COLORCYAN":"23C6C8","COLORBLACK":"000000"]
                if let value = (platform == .native ? colors : Self.importColors)[style] { color = value }
                else if style.hasPrefix("COLOR"), style.count == 11, UInt32(style.dropFirst(5),radix:16) != nil {
                    let hex = String(style.dropFirst(5))
                    if platform == .wenhua {
                        throw FormulaFailure("文华自定义颜色请使用 RGB(R,G,B)",range:ranges[styleIndex])
                    }
                    color = platform == .native ? hex : String(hex.suffix(2))+String(hex.dropFirst(2).prefix(2))+String(hex.prefix(2))
                }
                else if platform == .wenhua && style == "RGB" {
                    index -= 1
                    color = try Self.importColor(atom(depth:0))
                }
                else if style == "NODRAW" { legendOnly = visible && !drawing; visible = false }
                else if style == "DOT" || style == "POINTDOT" { dash = [1, 3] }
                else if style == "DASHLINE" { dash = [5, 3] }
                else if style.hasPrefix("FONTSIZE"), let size = Double(style.dropFirst(8)), (6...40).contains(size) { fontSize = size }
                else if style.hasPrefix("LINETHICK"), let value = Double(style.dropFirst(9)),
                        (1...5).contains(value) { width = value }
                else if style == "COLORSTICK" || style == "STICK" { histogram = true }
                else { throw FormulaFailure("暂不支持绘图属性：\(style)",range:ranges[styleIndex]) }
            }
            if token != .end { try expect(";") }
            if drawing && histogram { throw FormulaFailure("绘图函数不能再加柱状图属性") }
            if platform != .native && drawing && !visible {
                throw FormulaFailure("外部平台绘图调用暂不支持 NODRAW",range:ranges[statementStart])
            }
            var names: [String:[NSRange]] = [:]
            for j in statementStart..<index { if case .name(let word) = tokens[j] { names[word,default:[]].append(ranges[j]) } }
            let statementRange = NSUnionRange(ranges[statementStart],ranges[max(statementStart,index-1)])
            statements.append(.init(name:name,expr:expr,visible:visible,color:color,width:width,histogram:histogram,drawing:drawing,fontSize:fontSize,dash:dash,legendOnly:legendOnly,sourceRange:statementRange,sourceNames:names))
            guard statements.count <= 96, statements.filter({ $0.visible || $0.legendOnly }).count <= 48 else {
                throw FormulaFailure("最多96条语句、48条绘图输出")
            }
        }
        guard statements.contains(where: { $0.visible || $0.legendOnly }) else { throw FormulaFailure("至少需要一条绘图输出") }
        return statements
    }

    private static let importColors = ["COLORRED":"FF0000","COLORGREEN":"00FF00","COLORBLUE":"0000FF",
        "COLORYELLOW":"FFFF00","COLORWHITE":"FFFFFF","COLORMAGENTA":"FF00FF","COLORCYAN":"00FFFF","COLORBLACK":"000000"]

    private static func importColor(_ expr: FormulaExpr) throws -> String {
        if case .variable(let name) = expr, let color = importColors[name] { return color }
        guard case .call("RGB",let args) = expr, args.count == 3 else {
            throw FormulaFailure("颜色需要命名色或 RGB(R,G,B)")
        }
        return try args.map { arg in
            guard case .constant(let value) = arg, (0...255).contains(value), value.rounded() == value else {
                throw FormulaFailure("RGB 分量必须是0～255的整数常量")
            }
            return String(format:"%02X",Int(value))
        }.joined()
    }

    private func precedence(_ op: String) -> Int {
        switch op {
        case "OR": return 1
        case "AND": return 2
        case ">", "<", ">=", "<=", "=", "==", "!=", "<>": return 3
        case "+","-": return 4
        case "*","/": return 5
        default: return 0
        }
    }
    private mutating func expression(_ minimum: Int = 1, depth: Int = 0) throws -> FormulaExpr {
        guard depth < 64 else { throw FormulaFailure("表达式嵌套过深") }
        var lhs = try atom(depth:depth+1)
        while case .symbol(let op) = token, precedence(op) >= minimum {
            _ = take()
            let rhs = try expression(precedence(op)+1,depth:depth+1)
            lhs = .binary(op,lhs,rhs)
        }
        return lhs
    }
    private mutating func atom(depth: Int) throws -> FormulaExpr {
        guard depth < 64 else { throw FormulaFailure("表达式嵌套过深") }
        if accept("-") { return .unary("-",try atom(depth:depth+1)) }
        if accept("+") { return try atom(depth:depth+1) }
        if accept("(") {
            let expr = try expression(depth:depth+1)
            try expect(")")
            return expr
        }
        let atomIndex = index
        switch take() {
        case .number(let value): return .constant(value)
        case .text(let value): return .text(value)
        case .name(let name):
            guard accept("(") else { return .variable(name) }
            var args: [FormulaExpr] = []
            if !accept(")") {
                repeat { args.append(try expression(depth:depth+1)) } while accept(",")
                try expect(")")
            }
            do {
                return .call(try platform.resolve(name),args)
            } catch let failure as FormulaFailure {
                throw FormulaFailure(failure.message, range:ranges[atomIndex])
            }
        default: throw FormulaFailure("缺少有效表达式",range:ranges[atomIndex])
        }
    }
}
