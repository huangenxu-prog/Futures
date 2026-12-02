import Foundation
@main struct ThemeAppearanceSelfTest {
    static func main() {
        let name="qihui.appearance.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:name)!
        defer {defaults.removePersistentDomain(forName:name)}
        typealias P=ThemeAppearancePreferences
        func value(_ role:P.Role,_ mode:String)->Int {P.value(role,mode,defaults:defaults)}
        assert(P.resolve("system",light:true)=="light" && P.resolve("system",light:false)=="dark")
        assert(value(.quoteUp,"dark")==0xFF5B5B && value(.quoteUp,"gray")==0xFF6268)
        assert(value(.fallingHollow,"dark")==0)
        defaults.set(0x123456,forKey:"qihui.quote.dark-up-rgb.v1")
        defaults.set(0x654321,forKey:"qihui.quote.light-up-rgb.v1")
        defaults.set(0x111111,forKey:"qihui.klc.candle-down-rgb.v1")
        defaults.set(true,forKey:"qihui.klc.rising-hollow.v1")
        P.migrate(defaults:defaults)
        assert(value(.quoteUp,"light")==0x654321 && value(.quoteUp,"gray")==0x123456)
        assert(value(.candleDown,"black")==0x111111 && value(.fallingHollow,"gray")==1)
        P.set(0xABCDEF,role:.quoteUp,mode:"gray",defaults:defaults)
        P.set(0,role:.risingHollow,mode:"gray",defaults:defaults)
        P.set(0x998877,role:.candleDown,mode:"black",defaults:defaults)
        assert(value(.quoteUp,"dark")==0x123456 && value(.quoteUp,"gray")==0xABCDEF)
        assert(value(.risingHollow,"dark")==1 && value(.risingHollow,"gray")==0)
        assert(value(.candleDown,"gray")==0x111111 && value(.candleDown,"black")==0x998877)
        P.migrate(defaults:defaults)
        assert(value(.quoteUp,"gray")==0xABCDEF)
        P.reset([.quoteUp,.quoteDown],mode:"gray",defaults:defaults)
        assert(value(.quoteUp,"gray")==0xFF6268 && value(.quoteUp,"dark")==0x123456)
        P.set(0x1000000,role:.quoteDown,mode:"gray",defaults:defaults)
        assert(value(.quoteDown,"gray")==0x29C9C3)
        P.resetAll(defaults:defaults)
        P.migrate(defaults:defaults)
        for mode in P.modes { for role in P.Role.allCases { assert(value(role,mode)==P.defaultValue(role,mode)) } }
        assert(ThemeColorRole.surface.effectiveRGB("black",override:{_ in -1})==0x000000)
        assert(ThemeColorRole.raised.effectiveRGB("black",override:{_ in -1})==0x101010)
        assert(ThemeColorRole.dialog.effectiveRGB("light",override:{_ in -1})==0xE7EBF0)
        assert(ThemeColorRole.dialog.effectiveRGB("dark",override:{_ in -1})==0x242838)
        assert(ThemeColorRole.chart.effectiveRGB("gray",override:{$0 == .surface ? 0x123456 : -1})==0x123456)
        assert(ThemeColorRole.control.effectiveRGB("dark",override:{$0 == .surface ? 0x123456 : -1})==0x123456)
        assert(ThemeColorRole.control.effectiveRGB("gray",override:{$0 == .surface ? 0x123456 : -1})==0x303A48)
        assert(ThemeColorRole.chart.effectiveRGB("gray",override:{$0 == .chart ? 0x222222 : 0x111111})==0x222222)
        assert(P.suggestedIndex(current:1,suggestions:[0,1,1],mode:"black")==2)
        assert(P.suggestedIndex(current:1,suggestions:[0,1,1],mode:"gray")==1)
        assert(P.suggestedIndex(current:2,suggestions:[0,1,1],mode:"dark")==nil)
        assert(P.prefersLightText(on:0x000000) && !P.prefersLightText(on:0xFFFFFF))
        print("THEME_APPEARANCE_TEST_OK")
    }
}
