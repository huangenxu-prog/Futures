import Foundation

@main struct ProtectionPreviewSelfTest {
    static func main() {
        func check(_ side: ProtectionPreview.Side, _ trigger: Decimal, stop: Bool = true, concede: Bool = true,
                   lower: Decimal? = 7500, upper: Decimal? = 8500) -> ProtectionPreview? {
            ProtectionPreview.make(side: side, isStop: stop, concedeOneTick: concede, trigger: trigger,
                                   cost: 8000, lots: 2, tick: 1, multiplier: 10,
                                   lower: lower, upper: upper)
        }
        precondition(check(.long,7900)?.limit == 7899)
        precondition(check(.long,7900)?.estimatedPnL == -2020)
        precondition(check(.short,8100)?.limit == 8101)
        precondition(check(.short,8100)?.estimatedPnL == -2020)
        precondition(check(.long,8100,stop: false)?.estimatedPnL == 2000)
        precondition(check(.long,7900,concede: false)?.limit == 7900)
        precondition(check(.long,7900,lower: 7900)?.concessionClipped == true)
        precondition(check(.long,7900,lower: nil) == nil)
        precondition(check(.long,7900.5) == nil)
        precondition(ProtectionPreview.parse(" 7900.5 ") == 7900.5)
        precondition(ProtectionPreview.parse("7900abc") == nil)
        print("PROTECTION_PREVIEW_OK")
    }
}
