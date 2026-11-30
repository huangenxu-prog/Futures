import Foundation
import CLuaFormula

/// The only user-authored script runtime. Lua interprets text and TA-Lib
/// owns the numerical kernels; a new bounded VM is created for each evaluation.
enum LuaFormulaRuntime {
    static func evaluate(_ source:String,bars:[FormulaBar]) throws -> [FormulaOutput] {
        try Task.checkCancellation()
        guard TALibMath.initialized, !source.isEmpty, source.utf8.count <= 32_768,
              bars.count <= 20_000 else { throw FormulaFailure("Lua 公式或数据超限") }
        let inputs = bars.flatMap { [$0.open,$0.high,$0.low,$0.close,$0.volume ?? .nan,$0.openInterest ?? .nan,$0.closeInterest ?? .nan] }
        var plots = [QHLuaPlot](repeating:QHLuaPlot(),count:48)
        var values = [Double](repeating:.nan,count:max(1,bars.count*48))
        var error = [CChar](repeating:0,count:1024)
        let code = source.withCString { script in
            inputs.withUnsafeBufferPointer { data in
                plots.withUnsafeMutableBufferPointer { metadata in
                    values.withUnsafeMutableBufferPointer { result in
                        error.withUnsafeMutableBufferPointer { diagnostic in
                            qh_lua_formula(script,source.utf8.count,data.baseAddress,Int32(bars.count),metadata.baseAddress,result.baseAddress,48,diagnostic.baseAddress,diagnostic.count)
                        }
                    }
                }
            }
        }
        try Task.checkCancellation()
        guard code > 0 && code <= 48 else {
            let message = error.withUnsafeBufferPointer { String(cString:$0.baseAddress!) }
            throw FormulaFailure(message.isEmpty ? "Lua 计算失败" : "Lua: "+message)
        }
        let palette = ["yellow":"F5A623","green":"23C6C8","red":"FF5B5B","blue":"4C8DFF","white":"FFFFFF","cyan":"23C6C8","purple":"D77DFF","black":"000000"]
        return try (0..<Int(code)).map { i in
            var p = plots[i]
            let name = withUnsafePointer(to:&p.name) { $0.withMemoryRebound(to:CChar.self,capacity:128) { String(validatingUTF8:$0) } }
            let color = withUnsafePointer(to:&p.color) { $0.withMemoryRebound(to:CChar.self,capacity:16) { String(validatingUTF8:$0) } }
            guard let name, let color else { throw FormulaFailure("Lua 输出文字无效") }
            let hex = color.hasPrefix("#") ? String(color.dropFirst()) : color
            let resolved = palette[hex.lowercased()] ?? (hex.count == 6 && UInt32(hex,radix:16) != nil ? hex.uppercased() : nil)
            guard resolved != nil || color == "auto" else { throw FormulaFailure("Lua 绘图颜色无效："+color) }
            let row = values[(i*bars.count)..<((i+1)*bars.count)].map { $0.isFinite ? Optional($0) : nil }
            let dash: [Double] = p.style == 1 ? [5,3] : p.style == 2 ? [1,3] : []
            return FormulaOutput(name:name,values:row,color:resolved,width:p.width,histogram:p.style == 3,dash:dash)
        }
    }
}
