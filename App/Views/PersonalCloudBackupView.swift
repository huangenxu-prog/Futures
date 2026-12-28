import SwiftUI
import Combine

extension Notification.Name {
    static let qihuiPersonalConfigChanged = Self("qihui-personal-config-changed")
}

// Local settings remain the only source for ordinary UI and trading. Automatic
// backup uses the already configured private trade gateway identity, never a new password.
@MainActor final class PersonalCloudSync: ObservableObject {
    static let shared = PersonalCloudSync()
    @Published private(set) var message = "等待同步"
    @Published private(set) var busy = false
    @Published private(set) var restoreGeneration = 0
    @Published private(set) var canUseExistingIdentity = false
    private var lastSnapshot: PersonalCloudSnapshot?
    private var pending: Task<Void, Never>?
    private var repeatAfterCurrent = false
    private var conflict = false

    // Changes are coalesced only for this preferences backup, never market or order data.
    func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            pending = nil
            await synchronize()
        }
    }
    func synchronize(force: Bool = false) async {
        guard !busy else { repeatAfterCurrent = true; return }
        busy = true
        defer {
            busy = false
            if repeatAfterCurrent { repeatAfterCurrent = false; schedule() }
        }
        do {
            let local = try PersonalCloudSnapshot.capture()
            guard let credential = local.trade?.key, !credential.isEmpty else {
                canUseExistingIdentity = false; message = "等待配置交易网关"; return
            }
            canUseExistingIdentity = true
            let crypto = try PersonalCloudCrypto(code: credential)
            let client = PersonalCloudClient(crypto: crypto)
            let defaults = UserDefaults.standard
            let known = defaults.string(forKey: PersonalCloudClient.identityKey) == crypto.identity
            let tag = known ? defaults.string(forKey: PersonalCloudClient.etagKey) : nil
            if conflict && !force { return }
            if known, !force, let lastSnapshot, local.sameConfiguration(as: lastSnapshot) { return }
            if tag == nil {
                do {
                    let (cloud, remoteTag) = try await client.fetch()
                    if local.sameConfiguration(as: cloud) {
                        finish(local, tag: remoteTag, identity: crypto.identity)
                    } else if !local.hasPersonalData && CloudTradeBackupAccess.canRestore {
                        try cloud.restore()
                        finish(try PersonalCloudSnapshot.capture(), tag: remoteTag, identity: crypto.identity)
                        restoreGeneration += 1
                    } else {
                        conflict = true; message = "云端已有配置，可直接恢复"
                    }
                    return
                } catch PersonalCloudError.noBackup {
                    // First backup only if the authenticated endpoint reports no data.
                }
            }
            let newTag = try await client.backup(local, etag: tag)
            finish(local, tag: newTag, identity: crypto.identity)
        } catch PersonalCloudError.changed {
            conflict = true; message = "云端已有更新，可直接恢复"
        } catch { message = error.localizedDescription }
    }
    func restore(existingKey: String = "") async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            guard CloudTradeBackupAccess.canRestore else { throw PersonalCloudError.tradeActive }
            let local = try PersonalCloudSnapshot.capture()
            let key = existingKey.isEmpty ? (local.trade?.key ?? "") : existingKey
            let crypto = try PersonalCloudCrypto(code: key)
            let (snapshot, tag) = try await PersonalCloudClient(crypto: crypto).fetch()
            try snapshot.restore()
            finish(try PersonalCloudSnapshot.capture(), tag: tag, identity: crypto.identity)
            canUseExistingIdentity = true
            restoreGeneration += 1
        } catch { message = error.localizedDescription }
    }
    private func finish(_ snapshot: PersonalCloudSnapshot, tag: String, identity: String) {
        lastSnapshot = snapshot; conflict = false
        let defaults = UserDefaults.standard
        if defaults.string(forKey: PersonalCloudClient.etagKey) != tag { defaults.set(tag, forKey: PersonalCloudClient.etagKey) }
        if defaults.string(forKey: PersonalCloudClient.identityKey) != identity { defaults.set(identity, forKey: PersonalCloudClient.identityKey) }
        message = "已同步至腾讯云"
    }
}

@MainActor struct PersonalCloudSyncHost: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var sync = PersonalCloudSync.shared
    func body(content: Content) -> some View {
        content.id(sync.restoreGeneration)
            .onAppear { sync.schedule() }
            .onChange(of: phase) { _, phase in if phase == .active { sync.schedule() } }
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in sync.schedule() }
            .onReceive(NotificationCenter.default.publisher(for: .qihuiPersonalConfigChanged)) { _ in sync.schedule() }
    }
}

@MainActor struct PersonalCloudBackupView: View {
    @ObservedObject private var sync = PersonalCloudSync.shared
    @State private var existingKey = ""
    @State private var confirmRestore = false
    var body: some View {
        Form {
            Section("腾讯云同步") {
                LabeledContent("状态", value: sync.message)
                if sync.busy { ProgressView() }
                Button("立即同步") { Task { await sync.synchronize(force: true) } }.disabled(sync.busy)
                if !sync.canUseExistingIdentity {
                    SecureField("原交易网关访问密钥（仅重装时）", text: $existingKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button("恢复云端配置") { confirmRestore = true }.disabled(sync.busy || (!sync.canUseExistingIdentity && existingKey.isEmpty))
            }
            Section { Text("本地照常保存，已配置的期汇会自动备份。无需创建或记忆新密码。")
                .font(.caption).foregroundStyle(.secondary) }
        }
        .navigationTitle("云端同步")
        .onAppear { sync.schedule() }
        .alert("恢复云端配置？", isPresented: $confirmRestore) {
            Button("恢复", role: .destructive) { Task { await sync.restore(existingKey: existingKey); existingKey = "" } }
            Button("取消", role: .cancel) {}
        } message: { Text("替换本机个人配置；如已登录交易账户，请先退出。") }
    }
}
