import Foundation
import CTALib

/// Local official TA-Lib functions with Qihui's existing warm-up and nil rules.
enum TALibMath {
    enum Function: Equatable { case ma, wma, ema, maximum, minimum, sum }
    private static let initialized = TA_Initialize() == TA_SUCCESS

    static func calculate(_ values: [Double?], period: Int, function: Function) -> [Double?] {
        var result = [Double?](repeating: nil, count: values.count)
        guard initialized, (1...20_000).contains(period), !values.isEmpty else { return result }
        if period == 1 { return values.map { $0.flatMap { $0.isFinite ? $0 : nil } } }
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
}
