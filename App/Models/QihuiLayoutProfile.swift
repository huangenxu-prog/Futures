import Foundation

/// Display parameters only; never part of chart or trade identity.
enum QihuiLayoutProfile: Equatable {
    case phonePortrait, phoneLandscape, padPortrait, padLandscape

    static func resolve(isPad: Bool, width: CGFloat, height: CGFloat) -> Self {
        let landscape = width > 0 && height > 0 && width > height
        if isPad { return landscape ? .padLandscape : .padPortrait }
        return landscape ? .phoneLandscape : .phonePortrait
    }
    var isLandscape: Bool { self == .phoneLandscape || self == .padLandscape }
    var compactTrade: Bool { self == .phoneLandscape }
    var scale: CGFloat {
        switch self {
        case .padPortrait: return 1.25
        case .padLandscape: return 1.15
        default: return 1
        }
    }
    var detailTop: CGFloat { self == .phonePortrait ? -8 : 0 }
    var detailExtendsBottom: Bool { self == .phonePortrait }
    var detailHeaderHeight: CGFloat { isLandscape ? 54 : 46 * scale }
    func termChartHeight(available: CGFloat) -> CGFloat {
        if self == .phonePortrait { return 190 }
        if self == .phoneLandscape { return min(190, max(70, available * 0.40)) }
        return min(190 * scale, max(100, available * 0.40))
    }
}
