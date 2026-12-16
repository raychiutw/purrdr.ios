import Foundation
import PurrdrCore

@testable import PurrdrFeatures

extension ConnectionMethodsModelTests.RevocationLog {
    /// 真的 adapter(互斥鍵、改設定後是否沿用的規則照正式的),撤銷計畫換成記錄:
    /// `result` 為 `true`/`false` 時撤銷成功/失敗,`nil` 是沒有結果可看(當成成功,只看呼叫紀錄)。
    @MainActor
    func adapters(appKeys: any RelayAppKeyStore = InMemoryRelayAppKeyStore()) -> CredentialAdapters {
        .recording(appKeys: appKeys) { credential in
            guard let token = credential.token else { return .notNeeded(.revoked) }
            self.calls.append((credential.via, token))
            guard let result = self.result else { return .notNeeded(.revoked) }
            return .attempt({ _ in if !result { throw RevocationFailure() } })
        }
    }

    struct RevocationFailure: Error {}
}

extension CredentialAdapters {
    /// 三種真 adapter,撤銷計畫都換成同一個 `revoke`(只認 token 與位址的測試用)。
    @MainActor
    static func recording(
        appKeys: any RelayAppKeyStore = InMemoryRelayAppKeyStore(), revoke: @escaping @MainActor (RetiringCredential) -> RevocationPlan
    ) -> CredentialAdapters {
        let https = TokenAdapter(
            family: .https, survives: { old, new in old.hostService != nil && old.hostService == new.hostService }, revoke: revoke)
        let ssh = TokenAdapter(
            family: .ssh,
            survives: { old, new in
                guard let old = old.ssh, let new = new.ssh else { return false }
                return old.endpoint.host == new.endpoint.host && old.endpoint.port == new.endpoint.port
            }, revoke: revoke)
        return CredentialAdapters(https: https, ssh: ssh, relay: RelayAdapter(appKeys: appKeys, revoke: revoke))
    }
}
