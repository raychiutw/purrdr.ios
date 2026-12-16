import Foundation
import PurrdrCore

/// 四種連線方式的憑證生命週期差異(#1383、Strategy)。撤銷工作本身由各 `HostAdapter.revocation` 提供(連線能力那邊本來就有臨時連線的做法),
/// 這裡只決定:撥號互斥鍵、改設定後舊權杖是否沿用、附屬憑證怎麼寫。新增第五種連線方式 = 新增一個 adapter、在 `ConnectionCredentials.registry` 加一行。
///
/// `revoke` 由 `HostsModel` 接上:把「這一組當成目前使用的單組設定」交給該連線方式的 `HostAdapter`。
@MainActor
struct HTTPSCredentialAdapter: CredentialAdapter {
    var revoke: @MainActor (RetiringCredential) -> RevocationPlan

    func exclusivityKey(for slot: ConnectionSlot) -> ExclusivityKey? { nil }

    /// 同一個主機服務位址才沿用。
    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool {
        guard let old = old.hostService, let new = new.hostService else { return false }
        return old == new
    }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan { revoke(credential) }
}

/// Tailscale SSH 與 OpenSSH 共用(兩者的撤銷都是臨時 SSH 橋接加 `device.revoke_self`)。
@MainActor
struct SSHCredentialAdapter: CredentialAdapter {
    var revoke: @MainActor (RetiringCredential) -> RevocationPlan

    func exclusivityKey(for slot: ConnectionSlot) -> ExclusivityKey? { nil }

    /// 同一台 SSH 主機(位址與埠)才沿用。
    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool {
        guard let old = old.ssh, let new = new.ssh else { return false }
        return old.endpoint.host == new.endpoint.host && old.endpoint.port == new.endpoint.port
    }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan { revoke(credential) }
}

/// 中繼:撥號互斥鍵是 app 金鑰(同一把金鑰的第二條連線,中繼會以 4000 取代前一條,purrdr.server `relay/src/room.ts`);
/// 附屬憑證是這台裝置的 app 金鑰(存 Keychain,依主機)。
@MainActor
struct RelayCredentialAdapter: CredentialAdapter {
    var appKeys: any RelayAppKeyStore
    var revoke: @MainActor (RetiringCredential) -> RevocationPlan

    /// 這組撥號用的是這台主機存著的 app 金鑰;沒有金鑰就沒有互斥。
    func exclusivityKey(for slot: ConnectionSlot) -> ExclusivityKey? {
        guard let key = (try? appKeys.appKey(for: slot.host)) ?? nil, !key.isEmpty else { return nil }
        return .appKey(host: slot.host, value: key)
    }

    /// 撤銷連線實際用的金鑰:明確帶的(剛換新、或要丟掉的別台主機的),沒帶就是存著的。
    func exclusivityKey(forRevoking credential: RetiringCredential) -> ExclusivityKey? {
        let key = credential.attachments.relayAppKey ?? ((try? appKeys.appKey(for: credential.slot.host)) ?? nil)
        guard let key, !key.isEmpty else { return nil }
        return .appKey(host: credential.slot.host, value: key)
    }

    /// 同一個房間(金鑰雜湊)、同一把釘住的主機公鑰才沿用。
    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool {
        guard let old = old.relay, let new = new.relay else { return false }
        return old.keyHash == new.keyHash && old.hostPublicKey.lowercased() == new.hostPublicKey.lowercased()
    }

    func stageAttachments(_ attachments: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation {
        guard let appKey = attachments.relayAppKey else { return .none }
        let appKeys = appKeys
        let host = slot.host
        let previous = (try? appKeys.appKey(for: host)) ?? nil
        try appKeys.setAppKey(appKey, for: host)
        guard try appKeys.appKey(for: host) == appKey else {
            try? appKeys.setAppKey(previous, for: host)
            throw CredentialInstallError.readBackMismatch
        }
        return Compensation { try? appKeys.setAppKey(previous, for: host) }
    }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan { revoke(credential) }
}

/// 三種 adapter 組成的登錄表(撤銷工作由呼叫端給):`HostsModel` 正式組合、沒接上時的備用、測試共用。
@MainActor
func credentialRegistry(
    appKeys: any RelayAppKeyStore = InMemoryRelayAppKeyStore(), revoke: @escaping @MainActor (RetiringCredential) -> RevocationPlan
) -> CredentialAdapterRegistry {
    let https = HTTPSCredentialAdapter(revoke: revoke)
    let ssh = SSHCredentialAdapter(revoke: revoke)
    let relay = RelayCredentialAdapter(appKeys: appKeys, revoke: revoke)
    return CredentialAdapterRegistry { method in
        switch method {
        case .https: https
        case .tailscaleSSH, .openSSH: ssh
        case .relay: relay
        }
    }
}
