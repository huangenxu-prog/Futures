import Foundation

enum ThemeAppearancePreferences {
    enum Role: String, CaseIterable {
        case quoteUp, quoteDown, candleUp, candleDown, risingHollow, fallingHollow
        var isColor: Bool { self != .risingHollow && self != .fallingHollow }
    }
    static let modes = ["dark","light","gray","black"]
    static let revisionKey = "qihui.theme.revision.v1"
    static let migratedKey = "qihui.theme.market-style.migrated.v2"
    static func resolve(_ raw: String, light: Bool) -> String {
        if raw == "system" { return light ? "light" : "dark" }
        return modes.contains(raw) ? raw : "dark"
    }
    static func key(_ role: Role, _ mode: String) -> String {
        "qihui.theme.market-style.v2." + mode + "." + role.rawValue
    }
    static func defaultValue(_ role: Role, _ mode: String) -> Int {
        switch role {
        case .risingHollow: return 1
        case .fallingHollow: return 0
        case .quoteUp, .candleUp:
            return mode == "light" ? 0xD43B4A : mode == "gray" ? 0xFF6268 : 0xFF5B5B
        case .quoteDown, .candleDown:
            return mode == "light" ? 0x0F9166 : mode == "gray" ? 0x29C9C3 : 0x23C6C8
        }
    }
    static func valid(_ value: Int, _ role: Role) -> Bool {
        role.isColor ? (0...0xFFFFFF).contains(value) : (0...1).contains(value)
    }
    static func overrideValue(_ role: Role, _ mode: String, defaults: UserDefaults = .standard) -> Int {
        guard modes.contains(mode), let value=defaults.object(forKey:key(role,mode)) as? Int,valid(value,role) else {return -1}
        return value
    }
    static func value(_ role: Role, _ mode: String, defaults: UserDefaults = .standard) -> Int {
        let stored=overrideValue(role,mode,defaults:defaults)
        return stored < 0 ? defaultValue(role,mode) : stored
    }
    static func bump(_ defaults: UserDefaults) {
        defaults.set(defaults.integer(forKey:revisionKey) &+ 1,forKey:revisionKey)
    }
    static func set(_ value: Int, role: Role, mode: String, defaults: UserDefaults = .standard) {
        guard modes.contains(mode) else {return}
        if valid(value,role) { defaults.set(value,forKey:key(role,mode)) }
        else {defaults.removeObject(forKey:key(role,mode))}
        bump(defaults)
    }
    static func reset(_ roles: [Role], mode: String, defaults: UserDefaults = .standard) {
        guard modes.contains(mode) else {return}
        for role in roles { defaults.removeObject(forKey:key(role,mode)) }
        bump(defaults)
    }
    static func resetAll(defaults: UserDefaults = .standard) {
        defaults.set(true,forKey:migratedKey)
        for mode in modes { for role in Role.allCases { defaults.removeObject(forKey:key(role,mode)) } }
        bump(defaults)
    }
    static func migrate(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey:migratedKey) else {return}
        let oldUp="qihui.klc.candle-up-rgb.v1",oldDown="qihui.klc.candle-down-rgb.v1"
        let oldRising="qihui.klc.rising-hollow.v1",oldFalling="qihui.klc.falling-hollow.v1"
        let hadShape=defaults.object(forKey:oldRising) != nil || defaults.object(forKey:oldFalling) != nil
        let rising=defaults.object(forKey:oldRising) as? Bool ?? true
        let falling=defaults.object(forKey:oldFalling) as? Int ?? -1
        for mode in modes {
            let prefix=mode == "light" ? "light" : "dark"
            let keys: [(Role,String)] = [
                (.quoteUp,"qihui.quote.\(prefix)-up-rgb.v1"),(.quoteDown,"qihui.quote.\(prefix)-down-rgb.v1"),
                (.candleUp,oldUp),(.candleDown,oldDown)
            ]
            for (role,old) in keys {
                if defaults.object(forKey:key(role,mode)) == nil,
                   let value=defaults.object(forKey:old) as? Int,valid(value,role) {
                    defaults.set(value,forKey:key(role,mode))
                }
            }
            if hadShape {
                if defaults.object(forKey:key(.risingHollow,mode)) == nil {defaults.set(rising ? 1 : 0,forKey:key(.risingHollow,mode))}
                if defaults.object(forKey:key(.fallingHollow,mode)) == nil {defaults.set(falling == -1 ? (rising ? 1 : 0) : (falling == 1 ? 1 : 0),forKey:key(.fallingHollow,mode))}
            }
        }
        defaults.set(true,forKey:migratedKey)
        bump(defaults)
    }
}
