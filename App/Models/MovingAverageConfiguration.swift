import Foundation

enum MovingAverageType: String, Codable, CaseIterable, Identifiable, Sendable {
    // Keep the historical raw value SMA for old saved simple averages.
    case sma = "SMA"
    case ema = "EMA"
    case wma = "WMA"
    case ema2 = "EMA2"
    case hma = "HMA"
    case dema = "DEMA"
    case tema = "TEMA"
    case smoothSMA = "SMA_WEIGHTED"
    case dma = "DMA"
    case wilder = "WILDER"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sma: return "MA"
        case .smoothSMA: return "SMA"
        default: return rawValue
        }
    }
}

struct AdditionalMovingAverage: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var type: MovingAverageType = .ema
    var period: Int = 100
    var enabled = true
    // Optional fields preserve all old saved settings.
    var weight: Int? = nil
    var alpha: Double? = nil

    var smoothingWeight: Int {
        get { weight ?? 1 }
        set { weight = newValue }
    }
    var dynamicAlpha: Double {
        get { alpha ?? 0.2 }
        set { alpha = newValue }
    }
    private var alphaLiteral: String {
        String(format:"%.12f",locale:Locale(identifier:"en_US_POSIX"),dynamicAlpha)
    }
    var isValid: Bool {
        if type == .dma { return dynamicAlpha.isFinite && (0...1).contains(dynamicAlpha) }
        guard (2...500).contains(period) else { return false }
        return type != .smoothSMA || (1...period).contains(smoothingWeight)
    }
    var key: String {
        switch type {
        case .sma: return "SMA:\(period)"
        case .ema2: return "WMA:\(period)"
        case .smoothSMA: return "SMA_WEIGHTED:\(period):\(smoothingWeight)"
        case .dma: return "DMA:\(alphaLiteral)"
        default: return "\(type.rawValue):\(period)"
        }
    }
    var label: String {
        switch type {
        case .dma: return "DMA(\(String(format:"%.4g",dynamicAlpha)))"
        case .smoothSMA: return "SMA(\(period),\(smoothingWeight))"
        default: return "\(type.title)\(period)"
        }
    }
    /// The native MA/EMA/WMA retain their original initialization convention.
    /// New choices reuse the tested formula engine and the close price.
    func expression() throws -> String {
        guard isValid else { throw FormulaFailure("均线参数无效") }
        switch type {
        case .dma: return "DMA(C,\(alphaLiteral))"
        case .smoothSMA: return "SMA(C,\(period),\(smoothingWeight))"
        default: return "\(type.title)(C,\(period))"
        }
    }
}


/// Fixed, owner-configured moving averages only. No script execution.
/// Matches the old MA/EMA/WMA/extended average warm-up and gap semantics;
/// TradingChart's existing native MA/EMA/WMA remain unchanged.
extension AdditionalMovingAverage {
    func nativeValues(_ closes:[Double?]) throws -> [Double?] {
        guard isValid else { throw FormulaFailure("均线参数无效") }
        let n=period
        switch type {
        case .sma: return Self.rolling(closes,n:n,weighted:false)
        case .wma,.ema2: return Self.rolling(closes,n:n,weighted:true)
        case .ema: return Self.smooth(closes,seed:n,alpha:2/Double(n+1))
        case .hma:
            let fast=Self.rolling(closes,n:max(1,n/2),weighted:true)
            let slow=Self.rolling(closes,n:n,weighted:true)
            let delta:[Double?]=zip(fast,slow).map{ a,b in
                guard let a,let b else{return nil};return 2*a-b
            }
            return Self.rolling(delta,n:max(1,Int(Double(n).squareRoot())),weighted:true)
        case .dema,.tema:
            let factor=2/Double(n+1)
            let first=Self.smooth(closes,seed:n,alpha:factor)
            let second=Self.smooth(first,seed:n,alpha:factor)
            if type == .dema {
                return zip(first,second).map{a,b in
                    guard let a,let b else{return nil};return 2*a-b
                }
            }
            let third=Self.smooth(second,seed:n,alpha:factor)
            return closes.indices.map{i in
                guard let a=first[i],let b=second[i],let c=third[i] else{return nil}
                return c+3*(a-b)
            }
        case .smoothSMA: return Self.smooth(closes,seed:1,alpha:Double(smoothingWeight)/Double(n))
        case .wilder: return Self.smooth(closes,seed:n,alpha:1/Double(n))
        case .dma:
            // The old Lua expression formatted alpha to 12 decimal places.
            guard let a=Double(alphaLiteral) else{throw FormulaFailure("均线参数无效")}
            return Self.smooth(closes,seed:1,alpha:a)
        }
    }

    private static func smooth(_ input:[Double?],seed:Int,alpha:Double)->[Double?]{
        var out=[Double?](repeating:nil,count:input.count)
        var count=0,sum=0.0,previous:Double?
        for i in input.indices {
            guard let x=input[i],x.isFinite else{count=0;sum=0;previous=nil;continue}
            if let p=previous {
                let value=p+alpha*(x-p)
                previous=value;out[i]=value.isFinite ? value:nil
            }else{
                count+=1;sum+=x
                if count==seed{
                    let value=sum/Double(seed)
                    previous=value;out[i]=value.isFinite ? value:nil
                }
            }
        }
        return out
    }

    private static func rolling(_ input:[Double?],n:Int,weighted:Bool)->[Double?]{
        var out=[Double?](repeating:nil,count:input.count)
        let divisor=weighted ? Double(n*(n+1))/2:Double(n)
        var count=0,sum=0.0,weightedSum=0.0
        for i in input.indices{
            guard let x=input[i],x.isFinite else{count=0;sum=0;weightedSum=0;continue}
            if count<n {
                count+=1;sum+=x;weightedSum+=Double(count)*x
            }else{
                guard let old=input[i-n] else{preconditionFailure("rolling window invariant")}
                weightedSum += Double(n)*x-sum
                sum += x-old
            }
            if count==n {
                // Periodically rebase to prevent cancellation error on long windows.
                if i%1024==0 {
                    sum=0;weightedSum=0
                    for j in 0..<n {
                        let value=input[i-n+1+j]!
                        sum+=value;weightedSum+=Double(j+1)*value
                    }
                }
                let v=(weighted ? weightedSum:sum)/divisor
                if v.isFinite{out[i]=v}
            }
        }
        return out
    }
}
