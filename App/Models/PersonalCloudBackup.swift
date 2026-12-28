import Foundation
import CryptoKit
import Security

struct PersonalCloudSnapshot: Codable {
    let version: Int
    let preferences: Data
    let marketAccess: String
    let trade: TradeSavedLogin?
    let tradeAddress: String

    static func includes(_ key: String) -> Bool {
        key == "favorite-product-order" || (key.hasPrefix("qihui.") && !key.hasPrefix("qihui.personal-cloud.") && !key.hasPrefix("qihui.futures.catalog.cache."))
    }

    @MainActor static func capture() throws -> Self {
        guard let bundle = Bundle.main.bundleIdentifier else { throw PersonalCloudError.invalid }
        let defaults = UserDefaults.standard
        let values = (defaults.persistentDomain(forName: bundle) ?? [:]).filter { includes($0.key) }
        let plist = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let address = defaults.string(forKey: "qihui.trade.endpoint.v1") ?? "https://43.143.5.184"
        return Self(version: 1, preferences: plist, marketAccess: MarketAccessKey.load(), trade: CloudTradeBackupAccess.capture(address), tradeAddress: address)
    }

    @MainActor func restore() throws {
        guard version == 1, let bundle = Bundle.main.bundleIdentifier,
              let values = try PropertyListSerialization.propertyList(from: preferences, options: [], format: nil) as? [String: Any],
              values.keys.allSatisfy(Self.includes),
              (values["qihui.trade.endpoint.v1"] as? String ?? "https://43.143.5.184") == tradeAddress,
              trade == nil || trade?.complete == true else { throw PersonalCloudError.invalid }
        // Never replace credentials during a live session; restored credentials require explicit login.
        guard CloudTradeBackupAccess.canRestore else { throw PersonalCloudError.tradeActive }
        let oldMarket = MarketAccessKey.load()
        guard MarketAccessKey.save(marketAccess) else { throw PersonalCloudError.storage }
        if !CloudTradeBackupAccess.restore(trade, address: tradeAddress) {
            _ = MarketAccessKey.save(oldMarket)
            throw PersonalCloudError.storage
        }
        let defaults = UserDefaults.standard
        var domain = defaults.persistentDomain(forName: bundle) ?? [:]
        for key in Array(domain.keys) where Self.includes(key) { domain.removeValue(forKey: key) }
        for (key, value) in values { domain[key] = value }
        defaults.setPersistentDomain(domain, forName: bundle)
    }
}

enum PersonalCloudError: LocalizedError {
    case invalid, unauthorized, noBackup, changed, transport, storage, tradeActive, badCode
    var errorDescription: String? {
        switch self {
        case .invalid: return "备份无效或恢复码不匹配"
        case .unauthorized: return "恢复码不正确或云端未配置"
        case .noBackup: return "云端还没有备份"
        case .changed: return "云端已有其他备份，请先恢复，避免覆盖"
        case .transport: return "云端连接失败，请检查服务器配置"
        case .storage: return "本机配置保存失败"
        case .tradeActive: return "请先退出交易账户再恢复配置"
        case .badCode: return "请输入服务器生成的64位恢复码"
        }
    }
}

struct PersonalCloudCrypto {
    private let key: SymmetricKey
    let token: String
    init(code: String) throws {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.count == 64, code.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw PersonalCloudError.badCode }
        let secret = Data(code.utf8)
        key = SymmetricKey(data: SHA256.hash(data: Data("qihui-config-encryption-v1:".utf8) + secret))
        token = SHA256.hash(data: Data("qihui-config-authorization-v1:".utf8) + secret).map { String(format: "%02x", $0) }.joined()
    }
    func seal(_ plain: Data) throws -> Data {
        guard let box = try AES.GCM.seal(plain, using: key).combined else { throw PersonalCloudError.invalid }
        return Data("QHC1".utf8) + box
    }
    func open(_ encrypted: Data) throws -> Data {
        guard encrypted.starts(with: Data("QHC1".utf8)) else { throw PersonalCloudError.invalid }
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(encrypted.dropFirst(4))), using: key) }
        catch { throw PersonalCloudError.invalid }
    }
}

private final class PersonalCloudNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct PersonalCloudClient {
    static let etagKey = "qihui.personal-cloud.etag.v1"
    static let session = URLSession(configuration: .ephemeral, delegate: PersonalCloudNoRedirect(), delegateQueue: nil)
    let crypto: PersonalCloudCrypto
    private func request(method: String) throws -> URLRequest {
        let base = (Bundle.main.object(forInfoDictionaryKey: "QIHUI_API_BASE_URL") as? String) ?? "https://43.143.5.184"
        guard let url = URL(string: base), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw PersonalCloudError.transport }
        var request = URLRequest(url: url.appendingPathComponent("v1").appendingPathComponent("personal-config"), cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("Bearer " + crypto.token, forHTTPHeaderField: "Authorization")
        return request
    }
    private func validate(_ response: URLResponse) throws -> String {
        guard let http = response as? HTTPURLResponse else { throw PersonalCloudError.transport }
        switch http.statusCode {
        case 200:
            guard let tag = http.value(forHTTPHeaderField: "ETag"), !tag.isEmpty else { throw PersonalCloudError.invalid }
            return tag
        case 401, 403: throw PersonalCloudError.unauthorized
        case 404: throw PersonalCloudError.noBackup
        case 412: throw PersonalCloudError.changed
        default: throw PersonalCloudError.transport
        }
    }
    func backup(_ snapshot: PersonalCloudSnapshot, etag: String?) async throws -> String {
        var r = try request(method: "PUT")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let etag, !etag.isEmpty { r.setValue(etag, forHTTPHeaderField: "If-Match") }
        else { r.setValue("*", forHTTPHeaderField: "If-None-Match") }
        let body = try crypto.seal(JSONEncoder().encode(snapshot))
        let (_, response) = try await Self.session.upload(for: r, from: body)
        return try validate(response)
    }
    func fetch() async throws -> (PersonalCloudSnapshot, String) {
        let (data, response) = try await Self.session.data(for: request(method: "GET"))
        let tag = try validate(response)
        return (try JSONDecoder().decode(PersonalCloudSnapshot.self, from: crypto.open(data)), tag)
    }
}

// The recovery code is stored separately from the backup, never included in the payload.
enum PersonalCloudCodeStore {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "qihui.personal-cloud", kSecAttrAccount as String: "recovery-code"]
    static func load() -> String {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ value: String) -> Bool {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
