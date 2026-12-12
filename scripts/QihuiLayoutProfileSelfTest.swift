import Foundation

@main
struct QihuiLayoutProfileSelfTest {
    static func main() {
        let phone = QihuiLayoutProfile.resolve(isPad: false, width: 393, height: 852)
        precondition(phone == .phonePortrait && phone.scale == 1)
        precondition(phone.detailTop == -8 && phone.detailHeaderHeight == 46)
        precondition(phone.detailExtendsBottom && phone.termChartHeight(available: 260) == 190)
        let landscape = QihuiLayoutProfile.resolve(isPad: false, width: 852, height: 393)
        precondition(landscape == .phoneLandscape && landscape.compactTrade)
        precondition(landscape.detailTop == 0 && !landscape.detailExtendsBottom)
        precondition(landscape.termChartHeight(available: 250) == 100)
        let pad = QihuiLayoutProfile.resolve(isPad: true, width: 810, height: 1080)
        precondition(pad == .padPortrait && pad.scale > 1 && !pad.compactTrade)
        let wide = QihuiLayoutProfile.resolve(isPad: true, width: 1080, height: 810)
        precondition(wide == .padLandscape && wide.isLandscape && !wide.compactTrade)
        precondition(QihuiLayoutProfile.resolve(isPad: false, width: 0, height: 0) == .phonePortrait)
        print("FOUR_LAYOUT_PROFILES_OK")
    }
}
