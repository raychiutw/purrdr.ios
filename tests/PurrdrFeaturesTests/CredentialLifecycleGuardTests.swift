import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 憑證生命週期的結構守門(#1383):沒有備援的注入點、沒有第二份撥號租約、對 `ConnectionMethod` 只有一處 exhaustive switch。
@Suite("憑證生命週期:結構守門")
struct CredentialLifecycleGuardTests {
    @Test("舊的接線與型別不再出現在 src/")
    func removedSeamsStayRemoved() {
        let files = SourceScan.files(.features) + SourceScan.files(.core)
        let hits = SourceScan.find(
            [
                "fallbackLifecycle", "attachTokenLifecycle", "tokenLifecycle", "dialLeases", "DialLeaseTable", "DialDeferred",
                "RetiredDeviceRevocation", "reconnectAfterRetirement", "cleanUpAfterRemoval", "revocationConfiguration",
                "useCredentialAdapters", "credentialRegistry", "recordUnrevokedRemovedHost",
            ], in: files)
        #expect(files.count > 50)
        #expect(hits.isEmpty, "\n\(SourceScan.report(hits))")
    }

    @Test("家族與互斥鍵是型別,不是整數或字串")
    func familyAndKeyAreTyped() {
        let files = SourceScan.files(.features) + SourceScan.files(.core)
        let hits = SourceScan.find(["family: Int"], in: files)
        #expect(hits.isEmpty, "\n\(SourceScan.report(hits))")
    }

    @Test("憑證生命週期的程式對 ConnectionMethod 只有一處 switch(CredentialAdapters.adapter(for:));adapter 與撤銷管道不再分連線方式")
    func oneSwitchOverConnectionMethodInTheLifecycle() throws {
        let names = ["ConnectionCredentials.swift", "CredentialAdapters.swift", "RevocationChannels.swift"]
        let counts = try names.map { try SourceScan.file($0).matches("case .tailscaleSSH, .openSSH").count }
        #expect(counts == [1, 0, 0])
    }

    @Test("撥號閘門只有中繼傳輸呼叫:HostServiceAccess 的 StoredRelayCredentials 取憑證前 permit")
    func relayCredentialsAskTheGate() throws {
        let file = try SourceScan.file("HostServiceAccess.swift")
        #expect(file.matches("gate?.permit(ref)").count == 1)
    }
}
