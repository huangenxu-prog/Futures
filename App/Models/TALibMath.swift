import Foundation
import CTALib

/// Remaining TA-Lib adapter for the existing KDJ indicator. Formula evaluation uses Lua.
enum TALibMath {
    enum Function: Equatable { case ema, maximum, minimum }
    static let initialized = TA_Initialize() == TA_SUCCESS

    static func calculate(_ values: [Double?], period: Int, function: Function) -> [Double?] {
        var result = [Double?](repeating: nil, count: values.count)
        guard initialized, (1...20_000).contains(period), !values.isEmpty else { return result }
        if period == 1 {
            return values.map { value in
                guard let value, value.isFinite else { return nil }
                return value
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
                let status = input.withUnsafeBufferPointer { source in
                    output.withUnsafeMutableBufferPointer { target -> TA_RetCode in
                        let last = Int32(input.count - 1), n = Int32(period)
                        switch function {
                        case .ema: return TA_EMA(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .maximum: return TA_MAX(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
                        case .minimum: return TA_MIN(0, last, source.baseAddress, n, &begin, &count, target.baseAddress)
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
