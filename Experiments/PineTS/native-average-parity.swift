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
        print("Native moving average parity: \(compared) aligned-series comparisons passed")
    }
}
