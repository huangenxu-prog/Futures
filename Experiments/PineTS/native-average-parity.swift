import Foundation

@main struct NativeAverageParity {
    static func main() throws {
        var state:UInt64=20261201
        var price=5000.0
        let random=(0..<9000).map{_ -> Double? in
            state=state &* 6364136223846793005 &+ 1
            price+=(Double(state>>33)/Double(UInt64(1)<<31)-0.5)*100
            return price
        }
        var gaps=Array(random.prefix(700))
        for i in gaps.indices where i%113==0{gaps[i]=nil}
        let flat=Array(repeating:Optional(5000.0),count:800)
        var compared=0
        for input in [[],Array(random.prefix(1)),Array(random.prefix(600)),random,gaps,flat] {
            let bars=input.map{v in
                let c=v ?? .nan
                return FormulaBar(open:c,high:c,low:c,close:c,volume:1)
            }
            for n in [2,3,20,500] {
                for type in MovingAverageType.allCases {
                    var average=AdditionalMovingAverage(type:type,period:n)
                    average.weight=min(3,n);average.alpha=0.123456789012345
                    let result=try average.nativeValues(input)
                    let expression:String
                    switch type {
                    case .dma: expression="DMA(C,"+String(format:"%.12f",locale:Locale(identifier:"en_US_POSIX"),average.dynamicAlpha)+")"
                    case .smoothSMA: expression="SMA(C,\(n),\(average.smoothingWeight))"
                    default: expression="\(type.title)(C,\(n))"
                    }
                    let source="plot('A',"+expression+",'auto',1)"
                    let expected=try FormulaProgram(luaSource:source).evaluate(bars)[0].values
                    guard result.count==expected.count else{throw FormulaFailure("Average size mismatch")}
                    for i in result.indices {
                        switch(result[i],expected[i]){
                        case(nil,nil):continue
                        case(let x?,let y?) where abs(x-y)<=max(1e-8,abs(y)*1e-10):continue
                        default:throw FormulaFailure("\(type) n=\(n) i=\(i) candidate=\(String(describing:result[i])) reference=\(String(describing:expected[i]))")
                        }
                    }
                    compared+=1
                }
            }
        }
        // Independent hand-computed references, not just parity with legacy.
        let input: [Double?] = [1,2,3,4,nil,5,6,7]
        func check(_ type: MovingAverageType, _ expected: [Double?]) throws {
            let actual=try AdditionalMovingAverage(type:type,period:3).nativeValues(input)
            precondition(actual.count==expected.count)
            for (a,b) in zip(actual,expected) {
                switch(a,b) {
                case(nil,nil): break
                case(let x?,let y?): precondition(abs(x-y)<1e-10)
                default: preconditionFailure("Unexpected warm-up/gap: "+type.rawValue)
                }
            }
        }
        try check(.sma,[nil,nil,2,3,nil,nil,nil,6])
        try check(.wma,[nil,nil,14.0/6,20.0/6,nil,nil,nil,38.0/6])
        try check(.ema2,[nil,nil,14.0/6,20.0/6,nil,nil,nil,38.0/6])
        try check(.ema,[nil,nil,2,3,nil,nil,nil,6])
        try check(.wilder,[nil,nil,2,8.0/3,nil,nil,nil,6])
        // No future bar may affect an existing prefix. Replacing the forming
        // bar may affect only its own output; append is a separate operation.
        let prefix=Array(random.prefix(2049))
        var changed=prefix
        changed[changed.count-1]=6500
        let appended=prefix+[6600.0]
        for n in [2,20,500] {
            for type in MovingAverageType.allCases {
                let avg=AdditionalMovingAverage(type:type,period:n)
                let a=try avg.nativeValues(prefix)
                let b=try avg.nativeValues(changed)
                let c=try avg.nativeValues(appended)
                precondition(a.count==prefix.count && b.count==a.count && c.count==a.count+1)
                precondition(Array(b.dropLast())==Array(a.dropLast()),"Tail edit changed prior "+type.rawValue)
                precondition(Array(c.dropLast())==a,"Append changed prior "+type.rawValue)
            }
        }
        print("Native moving average parity: \(compared) aligned-series comparisons passed; independent arithmetic and live-prefix checks passed")
    }
}
