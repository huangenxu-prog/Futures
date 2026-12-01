// Native built-in calculations, verified against the previous TA-Lib implementation.
// Preserve the existing TA-Lib KDJ/ATR/SAR initialization and reversal rules.
// SAR recurrence adapted from the vendored TA-Lib implementation.
// Copyright (c) 1999-2024, Mario Fortier
// 
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are met:
// 
// 1. Redistributions of source code must retain the above copyright notice, this
//    list of conditions and the following disclaimer.
// 
// 2. Redistributions in binary form must reproduce the above copyright notice,
//    this list of conditions and the following disclaimer in the documentation
//    and/or other materials provided with the distribution.
// 
// 3. Neither the name of the copyright holder nor the names of its
//    contributors may be used to endorse or promote products derived from
//    this software without specific prior written permission.
// 
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
// FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
// DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
// SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
// CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
// OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
import Foundation

enum NativeFuturesIndicatorMath {
    enum Function: CaseIterable { case ema, maximum, minimum }
    typealias OHLC = FuturesIndicatorMath.OHLC

    /// Reset on missing/nonfinite data, exactly like the previous TA-Lib adapter.
    static func calculate(_ values:[Double?],period:Int,function:Function)->[Double?] {
        var out=[Double?](repeating:nil,count:values.count)
        guard (1...20_000).contains(period) else{return out}
        var ema:Double?, segmentStart=0, head=0
        var deque=[Int]()
        deque.reserveCapacity(values.count)
        for i in values.indices {
            guard let x=values[i],x.isFinite else {
                ema=nil;segmentStart=i+1;deque.removeAll(keepingCapacity:true);head=0
                continue
            }
            if period==1{out[i]=x;continue}
            switch function {
            case .ema:
                let previous=ema ?? x
                let next=previous+(x-previous)*(2/Double(period+1))
                ema=next
                if next.isFinite{out[i]=next}
            case .maximum,.minimum:
                while head<deque.count && deque[head]<=i-period{head+=1}
                while deque.count>head,let last=deque.last,let v=values[last],
                    function == .maximum ? v<=x : v>=x {deque.removeLast()}
                deque.append(i)
                if i-segmentStart+1>=period{out[i]=values[deque[head]]}
            }
        }
        return out
    }
    static func kdj(_ bars:[OHLC],period:Int,kPeriod:Int,dPeriod:Int)->(k:[Double?],d:[Double?],j:[Double?]){
        let empty=[Double?](repeating:nil,count:bars.count)
        guard (1...20_000).contains(period),(1...10_000).contains(kPeriod),(1...10_000).contains(dPeriod),
              bars.count>=period,bars.allSatisfy({$0.high.isFinite && $0.low.isFinite && $0.close.isFinite}) else{return(empty,empty,empty)}
        let highs=calculate(bars.map{Optional($0.high)},period:period,function:.maximum)
        let lows=calculate(bars.map{Optional($0.low)},period:period,function:.minimum)
        let rsv:[Double?]=bars.indices.dropFirst(period-1).map{i in
            guard let h=highs[i],let l=lows[i] else{return nil}
            return h>l ? 100*(bars[i].close-l)/(h-l):50
        }
        let k=Array(repeating:Optional<Double>.none,count:period-1)+calculate([50]+rsv,period:2*kPeriod-1,function:.ema).dropFirst()
        let dTail=calculate([50]+Array(k.dropFirst(period-1)),period:2*dPeriod-1,function:.ema).dropFirst()
        let d=Array(repeating:Optional<Double>.none,count:period-1)+dTail
        let j:[Double?]=zip(k,d).map{a,b in
            guard let a,let b else{return nil};return 3*a-2*b
        }
        return(k,d,j)
    }
    static func atr(_ bars:[OHLC],period:Int)->[Double?]{
        var out=[Double?](repeating:nil,count:bars.count)
        guard (1...20_000).contains(period),bars.count>period,bars.count<=20_000,
              bars.allSatisfy({$0.high.isFinite && $0.low.isFinite && $0.close.isFinite}) else{return out}
        func range(_ i:Int)->Double {
            let b=bars[i],previous=bars[i-1].close
            return max(b.high-b.low,abs(b.high-previous),abs(b.low-previous))
        }
        var atr=(1...period).reduce(0.0){$0+range($1)}/Double(period)
        if atr.isFinite{out[period]=atr}
        for i in (period+1)..<bars.count{
            atr=(atr*Double(period-1)+range(i))/Double(period)
            if atr.isFinite{out[i]=atr}
        }
        return out
    }
    static func sar(_ bars:[OHLC],step:Double,maximum:Double)->[Double?]{
        var out=[Double?](repeating:nil,count:bars.count)
        guard bars.count>=2,bars.count<=20_000,step.isFinite,maximum.isFinite,
              step>0,maximum>=step,maximum<=3e37,
              bars.allSatisfy({$0.high.isFinite && $0.low.isFinite && $0.close.isFinite}) else{return out}
        let up=bars[1].high-bars[0].high,down=bars[0].low-bars[1].low
        var long = !(down>0 && down>up)
        var af=step,ep=long ? bars[1].high:bars[1].low
        var sar=long ? bars[0].low:bars[0].high
        var previous=bars[1]
        for i in 1..<bars.count{
            let current=bars[i]
            if long && current.low<=sar {
                long=false
                sar=max(ep,previous.high,current.high)
                out[i]=sar
                af=step;ep=current.low
            } else if !long && current.high>=sar {
                long=true
                sar=min(ep,previous.low,current.low)
                out[i]=sar
                af=step;ep=current.high
            }else{
                out[i]=sar
                if long && current.high>ep{ep=current.high;af=min(maximum,af+step)}
                if !long && current.low<ep{ep=current.low;af=min(maximum,af+step)}
            }
            sar += af*(ep-sar)
            sar=long ? min(sar,previous.low,current.low):max(sar,previous.high,current.high)
            previous=current
        }
        return out.map{v in v.flatMap{$0.isFinite ? $0:nil}}
    }
}
