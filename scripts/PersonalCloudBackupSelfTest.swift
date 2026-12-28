import Foundation

// Isolated fixture. A real account, Keychain, or production endpoint is never used.
struct TradeSavedLogin: Codable, Equatable {
    let key, username, password, brokerAccount, brokerPassword: String
    var manuallyLoggedOut = false
    var complete: Bool { !key.isEmpty && !username.isEmpty && !password.isEmpty && !brokerAccount.isEmpty && !brokerPassword.isEmpty }
}
enum MarketAccessKey {
    static func load() -> String { "fixture" }
    static func save(_ value: String) -> Bool { true }
}
@MainActor enum CloudTradeBackupAccess {
    static func capture(_ address: String) -> TradeSavedLogin? { nil }
    static var canRestore: Bool { true }
    static func restore(_ value: TradeSavedLogin?, address: String) -> Bool { true }
}
@main struct Test {
    static func main() throws {
        let key = String(repeating: "a", count: 64)
        let crypto = try PersonalCloudCrypto(code: key)
        let other = try PersonalCloudCrypto(code: String(repeating: "b", count: 64))
        let existing = try PersonalCloudCrypto(code: "Existing-Trade-Access-Key-CaseSensitive!")
        let changedCase = try PersonalCloudCrypto(code: "existing-trade-access-key-casesensitive!")
        precondition(existing.token != changedCase.token)
        let values: [String: Any] = ["favorite-product-order": ["SH", "CF"], "qihui.klc.formulas.v1": Data("PINE".utf8)]
        let plist = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let payload = PersonalCloudSnapshot(version: 1, preferences: plist, marketAccess: "market-fixture", trade: TradeSavedLogin(key: "gateway", username: "fixture", password: "password-fixture", brokerAccount: "account-fixture", brokerPassword: "broker-password-fixture"), tradeAddress: "https://example.invalid")
        let json = try JSONEncoder().encode(payload)
        let data = try crypto.seal(json)
        precondition(data.starts(with: Data("QHC1".utf8)))
        precondition(data.range(of: Data("password-fixture".utf8)) == nil)
        let roundTrip = try crypto.open(data)
        precondition(roundTrip == json)
        precondition(crypto.token == "65aba298597467668800313c2bfa885cc7cc4eb05ddbd536fd559ec57f5d803f")
        do { _ = try other.open(data); fatalError("wrong key accepted") } catch {}
        var corrupt = data; corrupt[corrupt.count-1] ^= 1
        do { _ = try crypto.open(corrupt); fatalError("tamper accepted") } catch {}
        let decoded = try JSONDecoder().decode(PersonalCloudSnapshot.self, from: roundTrip)
        precondition(decoded.trade?.brokerPassword == "broker-password-fixture")
        precondition(payload.sameConfiguration(as: decoded))
        precondition(payload.hasPersonalData)
        precondition(PersonalCloudSnapshot.includes("favorite-product-order"))
        precondition(PersonalCloudSnapshot.includes("qihui.vela.drawings.v1.SH"))
        precondition(!PersonalCloudSnapshot.includes("qihui.personal-cloud.etag.v1"))
        precondition(!PersonalCloudSnapshot.includes("qihui.futures.catalog.cache.v1"))
        precondition(!PersonalCloudSnapshot.includes("AppleLanguages"))
        print("PERSONAL_CLOUD_CRYPTO_OK")
    }
}
