import Foundation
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
        check(.ema,[10,50.0/3,230.0/9,nil,40,140.0/3,500.0/9])
        check(.maximum,[nil,20,30,nil,nil,50,60])
        check(.minimum,[nil,10,20,nil,nil,40,50])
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
        print("TA-Lib KDJ kernels and seeded EMA fixtures OK")
    }
}
