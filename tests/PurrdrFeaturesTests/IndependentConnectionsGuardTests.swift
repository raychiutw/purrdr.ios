import Foundation
import Testing

/// #1379 J3/K4:同一組連線的驗證行為與備援開關無關。
/// 結構保證是 `SSHBridgeTarget`(建構 SSH 橋接連線的路徑只收這一組的值);這裡再守住所有 adapter 檔不得出現備援開關。
@Suite("連線方式各自獨立(守門)")
struct IndependentConnectionsGuardTests {
    @Test("所有 adapter 檔都不看備援開關:驗證行為不隨開關改變(J3)")
    func adaptersIgnoreFailoverSwitch() throws {
        let names = ["HostAdapters.swift", "CredentialAdapters.swift", "RevocationChannels.swift", "HostServiceAccess.swift"]
        let files = try names.map { try SourceScan.file($0) }
        #expect(files.count == names.count)
        let hits = SourceScan.find(["automaticFailover", "allowsRelayFailover"], in: files)
        #expect(hits.isEmpty, "adapter 不得讀備援設定:\n\(SourceScan.report(hits))")
    }

    @Test("HTTPS 與 SSH 建構主機服務連線的路徑都只收單組的值(L2)")
    func buildersTakeOnlyThePathsOwnValues() throws {
        let adapters = try SourceScan.file("HostAdapters.swift")
        let access = try SourceScan.file("HostServiceAccess.swift")
        #expect(SourceScan.find(["private func makeConnection(_ target: HostServiceTarget)"], in: [adapters]).count == 1)
        #expect(SourceScan.find(["connection(for slot: ConnectionSlot, address:", "connection(for slot: ConnectionSlot, relay:"], in: [access]).count == 2)
        #expect(SourceScan.find(["connection(for host: HostConfiguration"], in: [access]).isEmpty, "HostServiceAccess 不得收整台主機設定")
    }
}
