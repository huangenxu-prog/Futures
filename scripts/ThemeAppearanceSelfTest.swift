import Foundation
@main struct ThemeAppearanceSelfTest {
    static func main() {
        let name="qihui.appearance.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:name)!
        defer {defaults.removePersistentDomain(forName:name)}
        typealias P=ThemeAppearancePreferences
        func value(_ role:P.Role,_ mode:String)->Int {P.value(role,mode,defaults:defaults)}
        assert(P.modes == ["dark","light","wenhua"])
        assert(P.resolve("gray",light:false)=="dark" && P.resolve("black",light:false)=="dark")
        assert(P.resolve("wenhua",light:false)=="wenhua")
        defaults.set("gray",forKey:"qihui.appearance.mode.v1")
        defaults.set(0x111111,forKey:"qihui.klc.candle-down-rgb.v1")
        P.migrate(defaults:defaults)
        assert(defaults.string(forKey:"qihui.appearance.mode.v1")=="dark")
        assert(value(.quoteUp,"dark")==0xFF5B5B && value(.quoteDown,"dark")==0x23C6C8)
        assert(value(.quoteUp,"light")==0xEA5458 && value(.quoteDown,"light")==0x0F9363)
        assert(value(.quoteUp,"wenhua")==0xE60000 && value(.quoteDown,"wenhua")==0x00E600)
        assert(value(.candleDown,"dark")==0x111111 && value(.candleDown,"light")==0x111111)
        assert(value(.candleUp,"wenhua")==0xFF0000 && value(.candleDown,"wenhua")==0x00FCFC)
        assert(value(.risingHollow,"wenhua")==1 && value(.fallingHollow,"wenhua")==0)
        P.set(0xABCDEF,role:.candleUp,mode:"light",defaults:defaults)
        P.set(0,role:.risingHollow,mode:"light",defaults:defaults)
        P.set(1,role:.fallingHollow,mode:"wenhua",defaults:defaults)
        P.set(0x111111,role:.quoteUp,mode:"wenhua",defaults:defaults)
        assert(value(.candleUp,"light")==0xABCDEF && value(.candleUp,"dark")==0xFF5B5B)
        assert(value(.risingHollow,"light")==0 && value(.risingHollow,"dark")==1)
        assert(value(.fallingHollow,"wenhua")==1 && value(.fallingHollow,"light")==0)
        assert(value(.quoteUp,"wenhua")==0xE60000)
        P.migrate(defaults:defaults)
        assert(value(.candleUp,"light")==0xABCDEF)
        P.reset([.candleUp,.risingHollow],mode:"light",defaults:defaults)
        assert(value(.candleUp,"light")==0xEA5458 && value(.risingHollow,"light")==1)
        P.resetAll(defaults:defaults)
        for mode in P.modes {for role in P.Role.allCases {assert(value(role,mode)==P.defaultValue(role,mode))}}
        assert(ThemeColorRole.surface.rgb("dark")==0x111318)
        assert(ThemeColorRole.raised.rgb("dark")==0x191F29)
        assert(ThemeColorRole.control.effectiveRGB("dark",override:{_ in -1})==0x111318)
        assert(ThemeColorRole.dialog.rgb("dark")==0x242838)
        assert(ThemeColorRole.accent.rgb("dark")==0x508FFF)
        assert(ThemeColorRole.surface.rgb("light")==0xFFFFFF)
        assert(ThemeColorRole.raised.rgb("light")==0xF8F8F8)
        assert(ThemeColorRole.control.effectiveRGB("light",override:{_ in -1})==0xF0F0F0)
        assert(ThemeColorRole.periodFill.rgb("light")==0xFC7F4D && ThemeColorRole.periodInk.rgb("light")==0xFFFFFF)
        assert(ThemeColorRole.contractName.rgb("light")==0x414141 && ThemeColorRole.detailContractName.rgb("light")==0xD1981C)
        assert(ThemeColorRole.accent.rgb("light")==0xC65325)
        assert(ThemeColorRole.contractName.rgb("wenhua")==0xF0C010)
        assert(ThemeColorRole.surface.rgb("wenhua")==0x151515 && ThemeColorRole.accent.rgb("wenhua")==0xE96300)
        assert(P.prefersLightText(on:0x000000) && !P.prefersLightText(on:0xFFFFFF))
        print("THEME_APPEARANCE_TEST_OK")
    }
}
