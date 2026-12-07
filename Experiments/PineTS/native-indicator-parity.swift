import Foundation

@main struct NativeIndicatorParity {
    static func compare(_ a:[Double?],_ b:[Double?],_ tag:String) throws {
        guard a.count==b.count else{throw NSError(domain:tag,code:1)}
        for i in a.indices{
            switch(a[i],b[i]){
            case(nil,nil):continue
            case(let x?,let y?) where abs(x-y)<=max(1e-9,abs(y)*1e-11):continue
            default:throw NSError(domain:"\(tag) index=\(i) candidate=\(String(describing:a[i])) reference=\(String(describing:b[i]))",code:2)
            }
        }
    }
    static func main() throws {
        typealias B=FuturesIndicatorMath.OHLC
        var state:UInt64=20261201
        func next()->Double {
            state=state &* 6364136223846793005 &+ 1
            return Double(state>>33)/Double(UInt64(1)<<31)
        }
        var price=5000.0
        let random=(0..<9000).map{_ -> B in
            price+=(next()-0.5)*80
            return B(high:price+next()*30,low:price-next()*30,close:price)
        }
        let flat=Array(repeating:B(high:10,low:10,close:10),count:600)
        let trend=(0..<600).map{i -> B in
            let c=100+Double(i%100)*(i/100%2==0 ? 1:-1)
            return B(high:c+2,low:c-2,close:c)
        }
        var comparisons=0
        for bars in [[],Array(random.prefix(1)),Array(random.prefix(2)),Array(random.prefix(33)),random,flat,trend] {
            for n in [1,2,9,14,50,500,20_000]{
                var samples=bars.map{Optional($0.close)}
                for i in samples.indices where i%97==0{samples[i]=nil}
                for i in samples.indices where i%193==0{samples[i]=Double.nan}
                for (a,b) in [(NativeFuturesIndicatorMath.Function.ema,TALibMath.Function.ema),(.maximum,.maximum),(.minimum,.minimum)]{
                    try compare(NativeFuturesIndicatorMath.calculate(samples,period:n,function:a),TALibMath.calculate(samples,period:n,function:b),"kernel \(a) n=\(n)")
                    comparisons+=1
                }
                try compare(FuturesIndicatorMath.atr(bars,period:n),LegacyFuturesIndicatorReference.atr(bars,period:n),"ATR \(n)")
                let a=FuturesIndicatorMath.kdj(bars,period:n,kPeriod:3,dPeriod:3)
                let b=LegacyFuturesIndicatorReference.kdj(bars,period:n,kPeriod:3,dPeriod:3)
                try compare(a.k,b.k,"KDJ K \(n)");try compare(a.d,b.d,"KDJ D \(n)");try compare(a.j,b.j,"KDJ J \(n)")
                comparisons+=4
            }
            for (step,maxAF) in [(0.02,0.2),(0.01,0.1),(0.05,0.05),(0.2,0.8)]{
                try compare(FuturesIndicatorMath.sar(bars,step:step,maximum:maxAF),LegacyFuturesIndicatorReference.sar(bars,step:step,maximum:maxAF),"SAR \(step)/\(maxAF)")
                comparisons+=1
            }
        }
        // Independent reference for ATR Wilder smoothing and KDJ warm-up.
        let sample=[B(high:11,low:9,close:10),B(high:13,low:11,close:12),
                    B(high:14,low:12,close:13),B(high:17,low:14,close:16)]
        try compare(FuturesIndicatorMath.atr(sample,period:2),[nil,nil,2.5,3.25],"ATR hand reference")
        let kdj=FuturesIndicatorMath.kdj(sample,period:2,kPeriod:3,dPeriod:3)
        precondition(kdj.k[0]==nil && kdj.d[0]==nil && kdj.j[0]==nil)
        try compare(Array(kdj.k.prefix(2)),[nil,50+25.0/3],"KDJ K hand reference")
        try compare(Array(kdj.d.prefix(2)),[nil,50+25.0/9],"KDJ D hand reference")
        // Test historical stability when the forming bar changes and a
        // new candle arrives, including the first valid output boundary.
        let prefix=Array(random.prefix(601))
        var changed=prefix
        changed[600]=B(high:6502,low:6498,close:6500)
        let appended=prefix+[B(high:6602,low:6598,close:6600)]
        func verify(_ a:[Double?],_ b:[Double?],_ c:[Double?],_ label:String) throws {
            try compare(Array(a.dropLast()),Array(b.dropLast()),label+" tail")
            try compare(a,Array(c.dropLast()),label+" append")
        }
        for n in [2,9,14,500] {
            try verify(FuturesIndicatorMath.atr(prefix,period:n),FuturesIndicatorMath.atr(changed,period:n),FuturesIndicatorMath.atr(appended,period:n),"ATR live")
            let a=FuturesIndicatorMath.kdj(prefix,period:n,kPeriod:3,dPeriod:3)
            let b=FuturesIndicatorMath.kdj(changed,period:n,kPeriod:3,dPeriod:3)
            let c=FuturesIndicatorMath.kdj(appended,period:n,kPeriod:3,dPeriod:3)
            try verify(a.k,b.k,c.k,"KDJ K live")
            try verify(a.d,b.d,c.d,"KDJ D live")
            try verify(a.j,b.j,c.j,"KDJ J live")
        }
        try verify(FuturesIndicatorMath.sar(prefix,step:0.02,maximum:0.2),FuturesIndicatorMath.sar(changed,step:0.02,maximum:0.2),FuturesIndicatorMath.sar(appended,step:0.02,maximum:0.2),"SAR live")
        print("Native built-in indicator parity: \(comparisons) aligned-series comparisons passed; independent arithmetic and live-prefix checks passed")
    }
}
