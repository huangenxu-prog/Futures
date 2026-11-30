import Foundation
import CTALib

/// Local official TA-Lib functions with Qihui's existing warm-up and nil rules.
enum TALibMath {
    enum Function: Equatable { case ma, wma, ema, maximum, minimum, sum, variance, highestDistance, lowestDistance }
    static let initialized = TA_Initialize() == TA_SUCCESS

    static func calculate(_ values: [Double?], period: Int, function: Function) -> [Double?] {
        var result = [Double?](repeating: nil, count: values.count)
        guard initialized, (1...20_000).contains(period), !values.isEmpty else { return result }
        if period == 1 {
            return values.map { value in
                guard let value, value.isFinite else { return nil }
                return [.variance,.highestDistance,.lowestDistance].contains(function) ? 0 : value
            }
        }
        var start = 0
        while start < values.count {
            guard let first = values[start], first.isFinite else { start += 1; continue }
            var end = start + 1
            while end < values.count, let v = values[end], v.isFinite { end += 1 }
            let segment = values[start..<end].compactMap { $0 }
            // A constant prefix makes the upstream SMA seed equal to the first
            // defined value without changing the library's global settings.
            let padding = function == .ema ? period - 1 : 0
            let input = Array(repeating: first, count: padding) + segment
            if input.count >= period {
                var output = [Double](repeating: 0, count: input.count)
                var begin: Int32 = 0, count: Int32 = 0
                if function == .highestDistance || function == .lowestDistance {
                    var indexes = [Int32](repeating: 0, count: input.count)
                    let status = input.withUnsafeBufferPointer { source in
                        indexes.withUnsafeMutableBufferPointer { target in
                            if function == .highestDistance {
                                return TA_MAXINDEX(0, Int32(input.count-1), source.baseAddress, Int32(period), &begin, &count, target.baseAddress)
                            }
                            return TA_MININDEX(0, Int32(input.count-1), source.baseAddress, Int32(period), &begin, &count, target.baseAddress)
                        }
                    }
                    if status == TA_SUCCESS, begin >= 0, count >= 0, Int(begin)+Int(count) <= segment.count {
                        for i in 0..<Int(count) {
                            let offset = Int(begin)+i
                            let index = Int(indexes[i])
                            if index >= 0 && index <= offset {
                                result[start+offset] = Double(offset-index)
                            }
                        }
                    }
                    start = end
                    continue
                }
                let status = input.withUnsafeBufferPointer { source in
                    output.withUnsafeMutableBufferPointer { target -> TA_RetCode in
                        let last = Int32(input.count - 1), n = Int32(period)
                        switch function {
                        case .ma: return TA_SMA(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .wma: return TA_WMA(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .ema: return TA_EMA(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .maximum: return TA_MAX(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .minimum: return TA_MIN(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .sum: return TA_SUM(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .variance: return QH_CENTERED_VAR(source.baseAddress, Int32(input.count), n, &begin, &count, target.baseAddress)
                        case .highestDistance, .lowestDistance: return TA_BAD_PARAM
                        }
                    }
                }
                if status == TA_SUCCESS, begin >= 0, count >= 0, Int(count) <= output.count {
                    for i in 0..<Int(count) {
                        let offset = Int(begin) + i - padding
                        if offset >= 0, offset < segment.count, output[i].isFinite {
                            result[start + offset] = output[i]
                        }
                    }
                    if function == .ema { result[start] = first }
                }
            }
            start = end
        }
        return result
    }

    /// Explicit-alpha smoothing uses TA-Lib's same EMA kernel. With a
    /// seed period the seed itself comes from TA-Lib SMA (Wilder).
    static func smooth(_ values: [Double?], alpha: Double, seedPeriod: Int = 1) -> [Double?] {
        var result = [Double?](repeating: nil, count: values.count)
        guard initialized, alpha.isFinite, alpha > 0, alpha <= 1,
              (1...20_000).contains(seedPeriod) else { return result }
        let seeds = seedPeriod == 1 ? values : calculate(values, period: seedPeriod, function: .ma)
        var start = 0
        while start < values.count {
            guard let first = values[start], first.isFinite else { start += 1; continue }
            var end = start+1
            while end < values.count, let value = values[end], value.isFinite { end += 1 }
            let seedIndex = start+seedPeriod-1
            if seedIndex < end, let seed = seeds[seedIndex], seed.isFinite {
                let input = [seed, seed] + values[(seedIndex+1)..<end].compactMap { $0 }
                var output = [Double](repeating: 0, count: input.count)
                var begin: Int32 = 0, count: Int32 = 0
                let status = input.withUnsafeBufferPointer { source in
                    output.withUnsafeMutableBufferPointer { target in
                        QH_EMA_ALPHA(source.baseAddress, Int32(input.count), alpha, &begin, &count, target.baseAddress)
                    }
                }
                if status == TA_SUCCESS, begin == 1, count >= 0, Int(count) == end-seedIndex {
                    for i in 0..<Int(count) where output[i].isFinite {
                        result[seedIndex+i] = output[i]
                    }
                    result[seedIndex] = seedPeriod == 1 ? first : seed
                }
            }
            start = end
        }
        return result
    }
}
