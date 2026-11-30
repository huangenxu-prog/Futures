import Foundation
import CTALib
@main
struct TALibMathSelfTest {
    static func main() {
        let x: [Double?] = [10, 20, 30, nil, 40, 50, 60]
        func check(_ fn: TALibMath.Function, _ expected: [Double?]) {
            let y = TALibMath.calculate(x, period: 2, function: fn)
            precondition(y.count == expected.count)
            for (a,b) in zip(y,expected) {
                if let a, let b { precondition(abs(a-b)<1e-9) }
                else { precondition(a == nil && b == nil) }
            }
        }
        check(.ma,[nil,15,25,nil,nil,45,55])
        check(.wma,[nil,50.0/3,80.0/3,nil,nil,140.0/3,170.0/3])
        check(.ema,[10,50.0/3,230.0/9,nil,40,140.0/3,500.0/9])
        check(.maximum,[nil,20,30,nil,nil,50,60])
        check(.minimum,[nil,10,20,nil,nil,40,50])
        check(.sum,[nil,30,50,nil,nil,90,110])
        check(.variance,[nil,25,25,nil,nil,25,25])
        check(.highestDistance,[nil,0,0,nil,nil,0,0])
        check(.lowestDistance,[nil,1,1,nil,nil,1,1])
        let simple: [Double?] = [1,2,3,4,nil,6,7]
        let smooth = TALibMath.smooth(simple,alpha:1.0/3)
        precondition(abs(smooth[1]!-4.0/3)<1e-10 && smooth[4] == nil && smooth[5] == 6)
        let wilder = TALibMath.smooth(simple,alpha:1.0/3,seedPeriod:3)
        precondition(wilder[0] == nil && wilder[1] == nil && wilder[2] == 2)
        precondition(abs(wilder[3]!-8.0/3)<1e-10 && wilder[6] == nil)
        let high: [Double?] = [100_000_000,100_000_001,100_000_002]
        let variance = TALibMath.calculate(high,period:3,function:.variance)
        // Upstream cancellation at large price levels is recorded, not corrected.
        let native = high.compactMap { $0 }
        var output = [Double](repeating: 0, count: native.count)
        var begin: Int32 = 0, count: Int32 = 0
        let status = native.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                TA_VAR(0, 2, source.baseAddress, 3, 1.0, &begin, &count, target.baseAddress)
            }
        }
        precondition(status == TA_SUCCESS && begin == 2 && count == 1)
        precondition(variance[2] == (output[0].isFinite ? output[0] : nil))
        let long = (0..<20_000).map { Optional(Double(100_000 + ($0*17)%137)) }
        let started = ProcessInfo.processInfo.systemUptime
        let rolling = TALibMath.calculate(long,period:500,function:.variance)
        precondition(rolling.compactMap{$0}.count == 19_501 && rolling.compactMap{$0}.allSatisfy{$0.isFinite && $0 >= 0})
        print("TA-Lib native VAR 20,000 bars / 500 period: \((ProcessInfo.processInfo.systemUptime-started)*1000) ms")
        let bars = (0..<1000).map { Double(5000 + ($0 * 17) % 137) }
        func reference(_ x: [Double], _ n: Int) -> [Double] {
            var previous = x[0]
            return x.map { value in previous += 2.0/Double(n+1)*(value-previous); return previous }
        }
        let e20 = TALibMath.calculate(bars.map(Optional.some), period: 20, function: .ema)
        let e50 = TALibMath.calculate(bars.map(Optional.some), period: 50, function: .ema)
        let line1 = TALibMath.calculate(e20, period: 50, function: .ema)
        let expected1 = reference(reference(bars,20),50)
        let expected2 = reference(bars,50)
        for i in bars.indices {
            precondition(abs(line1[i]!-expected1[i])<1e-8)
            precondition(abs(e50[i]!-expected2[i])<1e-8)
        }
        print("TA-Lib fixed windows and native double-line fixtures OK")
    }
}
