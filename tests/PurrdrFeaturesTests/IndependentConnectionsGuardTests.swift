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

    static let additionScopes: [(file: String, keyword: String, name: String, allowed: Set<String>)] = [
        ("ConnectionAdditions.swift", "protocol", "ConnectionAdditionAdapter", []),
        ("ConnectionAdditions.swift", "class", "ConnectionAddition", []),
        ("ConnectionAdditions.swift", "class", "ConnectionAdditions", []),
        ("ConnectionAdditions.swift", "class", "RelayConnectionAddition", []),
        ("ConnectionAdditions.swift", "protocol", "FormConnectionAddition", []),
        ("ConnectionAdditions.swift", "class", "SSHConnectionAddition", []),
        ("ConnectionAdditions.swift", "class", "HTTPSConnectionAddition", []),
        ("HostScreens.swift", "func", "relayConnectionAddition", ["connections"]),
        ("HostScreens.swift", "func", "sshConnectionAddition", []),
        ("HostScreens.swift", "func", "httpsConnectionAddition", []),
    ]

    static let otherConnectionAccess: Set<String> = [
        "tokens", "deviceToken", "setDeviceToken", "copyDeviceToken", "tokenSource", "relayAppKeys", "appKey", "setAppKey",
        "secrets", "secret", "setSecret", "credentialLifecycle", "connectionCredentials", "sshCredentials", "makeConnection",
        "makeBridgeConnection", "makeRelayConnection", "relayAccess", "member", "members", "connections", "currentConnectionID",
        "currentIdentityPin", "identityPin", "hostKeyPin", "selectingConnection", "switchingConnection", "alternateConnections",
        "connectionProbes", "failovers",
    ]

    static func otherConnectionHits(in slice: SourceSlice) -> [SourceMatch] {
        slice.matches(where: { tokens, index in
            tokens[index].kind == .identifier && otherConnectionAccess.contains(tokens[index].text)
        }) + slice.matches("host . connection")
    }

    @Test("新增流程的 adapter 不讀其他組的憑證、連線或身分(#1441)")
    func additionAdaptersStayInTheirOwnConnection() throws {
        var hits: [SourceMatch] = []
        for scope in Self.additionScopes {
            let file = try SourceScan.file(scope.file)
            let slice = try #require(file.declaration(scope.keyword, scope.name), "找不到 \(scope.keyword) \(scope.name)")
            #expect(slice.tokens.count > 10)
            hits += Self.otherConnectionHits(in: slice).filter { !scope.allowed.contains(slice.tokens[$0.range.lowerBound].text) }
        }
        #expect(hits.isEmpty, "新增流程只碰自己那一組:\n\(SourceScan.report(hits))")
    }

    @Test("掃描:adapter 讀權杖、目前使用那組或其他組的連線會被抓到")
    func additionScannerCatchesOtherConnectionAccess() {
        func hits(_ body: String) -> Int {
            let file = SourceFile(name: "T.swift", text: "final class SSHConnectionAddition { func end() { \(body) } }")
            return Self.otherConnectionHits(in: file.declaration("class", "SSHConnectionAddition")!).count
        }
        #expect(hits("_ = try? access.tokens.deviceToken(for: host)") == 2)
        #expect(hits("_ = host.currentConnectionID") == 1)
        #expect(hits("_ = host.connection.ssh") == 1)
        #expect(hits("_ = access.makeRelayConnection") == 1)
        #expect(hits("form.cancelTest(); form.discardUnsavedPairing()") == 0)
    }
}
