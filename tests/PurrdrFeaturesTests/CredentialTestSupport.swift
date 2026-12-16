import Foundation
import PurrdrCore

@testable import PurrdrFeatures

extension ConnectionMethodsModelTests.RevocationLog {
    /// 真的三種 adapter(互斥鍵、改設定後是否沿用的規則照正式的),撤銷工作換成記錄:
    /// `result` 為 `true`/`false` 時撤銷成功/失敗,`nil` 是沒有結果可看(當成成功,只看呼叫紀錄)。
    @MainActor
    func registry(appKeys: any RelayAppKeyStore = InMemoryRelayAppKeyStore()) -> CredentialAdapterRegistry {
        let revoke: @MainActor (RetiringCredential) -> RevocationPlan = { credential in
            self.calls.append((credential.via, credential.token))
            guard let result = self.result else { return .notNeeded(.revoked) }
            return .attempt { if !result { throw RevocationFailure() } }
        }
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

    struct RevocationFailure: Error {}
}
