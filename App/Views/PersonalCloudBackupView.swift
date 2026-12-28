import SwiftUI

struct PersonalCloudBackupView: View {
    @State private var code = ""
    @State private var busy = false
    @State private var message = ""
    @State private var pending: PersonalCloudSnapshot?
    @State private var pendingTag = ""
    @State private var confirmRestore = false
    @State private var restoreFinished = false
    private var configuredCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        Form {
            Section("腾讯云个人配置") {
                SecureField("云备份恢复码", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("自选、全部指标、画线、主题及账户配置均在手机加密后备份。请自己保存恢复码，重装时需要它；不要将恢复码发给他人。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("备份到云端") { Task { await backup() } }.disabled(busy || configuredCode.isEmpty || restoreFinished)
                Button("从云端恢复") { Task { await fetch() } }.disabled(busy || configuredCode.isEmpty || restoreFinished)
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).font(.footnote) }
            }
            Section { Text("恢复配置前请退出交易账户。恢复完成后重新打开期汇，账号信息会预填，仍须主动登录。首次新装不会自动覆盖云端旧备份。")
                .font(.caption).foregroundStyle(.secondary) }
        }
        .navigationTitle("云端备份")
        .onAppear { if code.isEmpty { code = PersonalCloudCodeStore.load() } }
        .alert("恢复云端配置？", isPresented: $confirmRestore) {
            Button("恢复", role: .destructive) { apply() }
            Button("取消", role: .cancel) { pending = nil; pendingTag = "" }
        } message: { Text("以云端备份替换本机个人配置。恢复后请重新打开期汇。") }
    }
    @MainActor private func backup() async {
        busy = true; defer { busy = false }
        do {
            let secret = configuredCode.lowercased()
            let crypto = try PersonalCloudCrypto(code: secret)
            let snapshot = try PersonalCloudSnapshot.capture()
            let defaults = UserDefaults.standard
            let tag = PersonalCloudCodeStore.load() == secret ? defaults.string(forKey: PersonalCloudClient.etagKey) : nil
            let newTag = try await PersonalCloudClient(crypto: crypto).backup(snapshot, etag: tag)
            guard PersonalCloudCodeStore.save(secret) else { throw PersonalCloudError.storage }
            defaults.set(newTag, forKey: PersonalCloudClient.etagKey)
            message = "备份成功。请保留恢复码。"
        } catch { message = error.localizedDescription }
    }
    @MainActor private func fetch() async {
        busy = true; defer { busy = false }
        do {
            guard CloudTradeBackupAccess.canRestore else { throw PersonalCloudError.tradeActive }
            let crypto = try PersonalCloudCrypto(code: configuredCode)
            let (snapshot, tag) = try await PersonalCloudClient(crypto: crypto).fetch()
            pending = snapshot; pendingTag = tag; confirmRestore = true
        } catch { message = error.localizedDescription }
    }
    @MainActor private func apply() {
        defer { pending = nil; pendingTag = "" }
        guard let pending else { return }
        do {
            try pending.restore()
            guard PersonalCloudCodeStore.save(configuredCode.lowercased()) else { throw PersonalCloudError.storage }
            UserDefaults.standard.set(pendingTag, forKey: PersonalCloudClient.etagKey)
            restoreFinished = true
            message = "恢复成功，请完全退出后重新打开期汇。"
        } catch { message = error.localizedDescription }
    }
}
