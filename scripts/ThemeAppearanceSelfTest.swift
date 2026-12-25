import Foundation
@main struct ThemeAppearanceSelfTest {
    static func main() {
        let name="qihui.appearance.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:name)!
        defer {defaults.removePersistentDomain(forName:name)}
        typealias P=ThemeAppearancePreferences
        func value(_ role:P.Role,_ mode:String)->Int {P.value(role,mode,defaults:defaults)}
        assert(P.modes == ["dark","classic","wenhua","navy"])
        assert(P.resolve("gray",light:false)=="dark" && P.resolve("black",light:false)=="dark")
        assert(P.resolve("wenhua",light:false)=="wenhua")
        assert(P.resolve("light",light:true)=="classic" && P.resolve("classic",light:false)=="classic")
        defaults.set("gray",forKey:"qihui.appearance.mode.v1")
        defaults.set(0x111111,forKey:"qihui.klc.candle-down-rgb.v1")
        P.migrate(defaults:defaults)
        assert(defaults.string(forKey:"qihui.appearance.mode.v1")=="dark")
        assert(value(.quoteUp,"dark")==0xFF5B5B && value(.quoteDown,"dark")==0x23C6C8)
        assert(value(.quoteUp,"classic")==0xFF5B5B && value(.quoteDown,"classic")==0x23C6C8)
        assert(value(.quoteUp,"wenhua")==0xE60000 && value(.quoteDown,"wenhua")==0x00E600)
        assert(value(.candleDown,"dark")==0x111111 && value(.candleDown,"classic")==0x23C6C8)
        // Legacy light selection and its custom colors must not reach the new theme.
        defaults.set("light",forKey:"qihui.appearance.mode.v1")
        defaults.set(0x123456,forKey:P.key(.candleUp,"light"))
        P.migrate(defaults:defaults)
        assert(defaults.string(forKey:"qihui.appearance.mode.v1")=="classic")
        for role in P.Role.allCases {assert(value(role,"classic")==P.defaultValue(role,"dark"))}
        assert(value(.candleUp,"wenhua")==0xFF0000 && value(.candleDown,"wenhua")==0x00FCFC)
        assert(value(.risingHollow,"wenhua")==1 && value(.fallingHollow,"wenhua")==0)
        P.set(0xABCDEF,role:.candleUp,mode:"classic",defaults:defaults)
        P.set(0,role:.risingHollow,mode:"classic",defaults:defaults)
        P.set(1,role:.fallingHollow,mode:"wenhua",defaults:defaults)
        P.set(0x111111,role:.quoteUp,mode:"wenhua",defaults:defaults)
        assert(value(.candleUp,"classic")==0xABCDEF && value(.candleUp,"dark")==0xFF5B5B)
        assert(value(.risingHollow,"classic")==0 && value(.risingHollow,"dark")==1)
        assert(value(.fallingHollow,"wenhua")==1 && value(.fallingHollow,"classic")==0)
        assert(value(.quoteUp,"wenhua")==0xE60000)
        P.migrate(defaults:defaults)
        assert(value(.candleUp,"classic")==0xABCDEF)
        P.reset([.candleUp,.risingHollow],mode:"classic",defaults:defaults)
        assert(value(.candleUp,"classic")==0xFF5B5B && value(.risingHollow,"classic")==1)
        P.resetAll(defaults:defaults)
        for mode in P.modes {for role in P.Role.allCases {assert(value(role,mode)==P.defaultValue(role,mode))}}
        assert(ThemeColorRole.surface.rgb("dark")==0x000000)
        assert(ThemeColorRole.raised.rgb("dark")==0x191F29)
        assert(ThemeColorRole.control.effectiveRGB("dark",override:{_ in -1})==0x000000)
        assert(ThemeColorRole.dialog.rgb("dark")==0x242838)
        assert(ThemeColorRole.accent.rgb("dark")==0x0A84FF)
        let classicExpected: [ThemeColorRole:Int] = [.surface:0x111318,.chart:0x111318,.raised:0x191F29,
            .control:0x111318,.dialog:0x242838,.ink:0xE6EAF0,.muted:0x8994A6,.divider:0x292F39,
            .accent:0x508FFF,.contractName:0xE6EAF0,.detailContractName:0xE6EAF0,.periodFill:0x508FFF,.periodInk:0xFFFFFF]
        for role in ThemeColorRole.allCases {
            assert(role.effectiveRGB("classic",override:{_ in -1})==classicExpected[role])
        }
        assert(ThemeColorRole.chart.effectiveRGB("dark",override:{_ in -1})==0x000000)
        assert(ThemeColorRole.ink.rgb("dark")==0xFFFFFF && ThemeColorRole.muted.rgb("dark")==0x9E9E9E)
        assert(ThemeColorRole.divider.rgb("dark")==0x2E2E2E)
        assert(ThemeColorRole.surface.rgb("classic")==0x111318)
        assert(ThemeColorRole.raised.rgb("classic")==0x191F29)
        assert(ThemeColorRole.accent.rgb("classic")==0x508FFF)
        assert(value(.candleUp,"classic")==0xFF5B5B && value(.candleDown,"classic")==0x23C6C8)
        assert(value(.risingHollow,"classic")==1 && value(.fallingHollow,"classic")==0)
        assert(ThemeColorRole.contractName.rgb("wenhua")==ThemeColorRole.ink.rgb("wenhua"))
        assert(ThemeColorRole.detailContractName.rgb("wenhua")==ThemeColorRole.ink.rgb("wenhua"))
        assert(ThemeColorRole.contractName.rgb("wenhua")==0xF0F0F0)
        assert(ThemeColorRole.surface.rgb("wenhua")==0x151515 && ThemeColorRole.accent.rgb("wenhua")==0xE96300)
        assert(P.resolve("navy",light:false)=="navy" && P.resolve("navy",light:true)=="navy")
        defaults.set("navy",forKey:"qihui.appearance.mode.v1")
        P.migrate(defaults:defaults)
        assert(defaults.string(forKey:"qihui.appearance.mode.v1")=="navy")
        assert(ThemeColorRole.surface.rgb("navy")==0x131C2D)
        assert(ThemeColorRole.chart.effectiveRGB("navy",override:{_ in -1})==0x131C2D)
        assert(ThemeColorRole.dialog.rgb("navy")==0x192438)
        assert(ThemeColorRole.divider.rgb("navy")==0x263247 && ThemeColorRole.accent.rgb("navy")==0x388CE7)
        assert(value(.quoteUp,"navy")==0xDF4778 && value(.quoteDown,"navy")==0x65C9AF)
        assert(value(.candleUp,"navy")==0xDF4778 && value(.candleDown,"navy")==0x65C9AF)
        assert(value(.quoteUp,"dark")==0xFF5B5B && value(.quoteDown,"dark")==0x23C6C8)
        assert(value(.quoteUp,"classic")==0xFF5B5B && value(.quoteDown,"classic")==0x23C6C8)
        assert(value(.quoteUp,"wenhua")==0xE60000 && value(.quoteDown,"wenhua")==0x00E600)
        P.set(0x123456,role:.candleUp,mode:"navy",defaults:defaults)
        assert(value(.candleUp,"navy")==0x123456 && value(.candleUp,"dark")==0xFF5B5B)
        P.reset([.candleUp],mode:"navy",defaults:defaults)
        assert(value(.candleUp,"navy")==0xDF4778)
        assert(P.prefersLightText(on:0x131C2D))
        assert(P.prefersLightText(on:0x000000) && !P.prefersLightText(on:0xFFFFFF))
        print("THEME_APPEARANCE_TEST_OK")
    }
}
