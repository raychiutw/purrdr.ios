import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 連線方式的 adapter 實作(#1383)。這個檔只放兩個型別與正式組合:
/// - `TokenAdapter`:HTTPS 與 SSH(Tailscale SSH、OpenSSH)——兩者的差異只是資料(家族、沿用規則、撤銷管道),不需要兩個型別;沒有撥號互斥。
/// - `RelayAdapter`:中繼——多了撥號互斥(app 金鑰的值)與附屬憑證(這支裝置的 app 金鑰)。
/// 撤銷管道(開臨時連線)在 `RevocationChannels`,由 composition root 在 `CredentialAdapters.standard(environment:)` 注入給它們。
@MainActor
struct TokenAdapter: CredentialAdapter {
    var family: CredentialFamily
    var survives: @MainActor (HostConfiguration.Connection, HostConfiguration.Connection) -> Bool
    var revoke: @MainActor (RetiringCredential) -> RevocationPlan

    func exclusivityKey(for slot: ConnectionSlot, revoking: RetiringCredential?) -> ExclusivityKey? { nil }

    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool { survives(old, new) }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan { revoke(credential) }
}

/// 中繼:附屬憑證是這台裝置的 app 金鑰(存 Keychain,依主機)。
@MainActor
struct RelayAdapter: CredentialAdapter {
    var appKeys: any RelayAppKeyStore
    var revoke: @MainActor (RetiringCredential) -> RevocationPlan

    var family: CredentialFamily { .relay }

    /// 主連線撥號用的是這台主機存著的 app 金鑰;撤銷連線實際用的金鑰:明確帶的(剛換新、或要丟掉的別台主機的),沒帶就是存著的。
    /// 沒有金鑰就沒有互斥。
    func exclusivityKey(for slot: ConnectionSlot, revoking: RetiringCredential?) -> ExclusivityKey? {
        let key = revoking?.attachments.relayAppKey ?? ((try? appKeys.appKey(for: slot.host)) ?? nil)
        guard let key, !key.isEmpty else { return nil }
        return .relayAppKey(host: slot.host, value: key)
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

    /// 刪除主機:撤銷工作在建立時已帶著 app 金鑰的副本,這支裝置的金鑰這時可以清掉。
    func hostRemoved(_ host: UUID) { try? appKeys.setAppKey(nil, for: host) }
}

extension CredentialAdapters {
    /// 正式組合:撤銷管道由 `RevocationChannels` 包著(token 庫、中繼 runtime、SSH 通道工廠、推播服務都來自 composition root 的環境)。
    @MainActor
    static func standard(environment: HostAdapterEnvironment) -> CredentialAdapters {
        let channels = RevocationChannels(environment: environment)
        return CredentialAdapters(
            https: TokenAdapter(
                family: .https,
                survives: { old, new in
                    guard let old = old.hostService, let new = new.hostService else { return false }
                    return old == new
                },
                revoke: { channels.https($0) }),
            ssh: TokenAdapter(
                family: .ssh,
                survives: { old, new in
                    guard let old = old.ssh, let new = new.ssh else { return false }
                    return old.endpoint.host == new.endpoint.host && old.endpoint.port == new.endpoint.port
                },
                revoke: { channels.ssh($0) }),
            relay: RelayAdapter(appKeys: environment.hostService.relayAppKeys, revoke: { channels.relay($0) }))
    }

    /// 只認 HTTPS 的撤銷、其他連線方式沒有管道的組合:單獨使用的流程(沒有 `HostsModel` 的連線編輯器與引導、測試)。
    @MainActor
    static func httpsOnly(hostService: HostServiceAccess) -> CredentialAdapters {
        let channels = HTTPSOnlyRevocation(pairing: hostService.pairing)
        let https = TokenAdapter(
            family: .https,
            survives: { old, new in
                guard let old = old.hostService, let new = new.hostService else { return false }
                return old == new
            },
            revoke: { channels.revoke($0) })
        let unavailable = TokenAdapter(family: .ssh, survives: { _, _ in false }, revoke: { _ in .unavailable(.noRevocationPath) })
        return CredentialAdapters(
            https: https, ssh: unavailable,
            relay: RelayAdapter(appKeys: hostService.relayAppKeys, revoke: { _ in .unavailable(.noRevocationPath) }))
    }
}

private struct HTTPSOnlyRevocation {
    let pairing: HostServicePairing

    @MainActor
    func revoke(_ credential: RetiringCredential) -> RevocationPlan {
        guard let address = credential.via.hostService, let token = credential.token else { return .unavailable(.noRevocationPath) }
        let pairing = pairing
        return .attempt({ _ in try await pairing.revoke(address: address, deviceToken: token, traffic: nil) })
    }
}
