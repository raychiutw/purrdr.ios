import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 憑證生命週期的結構守門(#1383):沒有備援的注入點、沒有第二份撥號租約、憑證模組內對 `ConnectionMethod` 只有一處 exhaustive switch、
/// 全 app 只有一個憑證模組(composition root 建立、以 initializer 傳入,沒有換實例的入口)。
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
                // 換實例與先建後設的入口、已搬走的測試接點與孤兒操作(#1383 複審)。
                "useCredentials", "ConnectionCredentials!", "HTTPSOnlyRevocation", "httpsOnly(hostService", "dialGate",
                "waitUntilDialWaiting", "waitingDialCount", "acknowledgeOrphans", "dismissRemovedHostNotice",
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

    @Test("憑證模組內(ConnectionCredentials、CredentialAdapters、RevocationChannels)對 ConnectionMethod 只有一處 switch;adapter 與撤銷管道不再分連線方式")
    func oneSwitchOverConnectionMethodInTheLifecycle() throws {
        let names = ["ConnectionCredentials.swift", "CredentialAdapters.swift", "RevocationChannels.swift"]
        let counts = try names.map { try SourceScan.file($0).matches("case .tailscaleSSH, .openSSH").count }
        #expect(counts == [1, 0, 0])
    }

    @Test("撥號閘門三種傳輸都呼叫:HTTPS(DeviceTokenSource.token)、SSH 橋接(取權杖前 permit)、中繼(取憑證前 permit)")
    func everyTransportAsksTheGate() throws {
        let access = try SourceScan.file("HostServiceAccess.swift")
        // 唯一的閘門呼叫在 DeviceTokenSource;HTTPS 的預設與正式連線用 `source.token()`(先問閘門再讀權杖),中繼的憑證來源 `source.permit()`。
        #expect(access.matches("gate.permit(ref)").count == 1)
        #expect(access.matches("source.token()").count == 2)
        #expect(access.matches("source.permit()").count == 1)
        let adapters = try SourceScan.file("HostAdapters.swift")
        #expect(adapters.matches("source.permit()").count == 1)
    }

    @Test("全 app 只有一個憑證模組:ConnectionCredentials 只在 CredentialWiring 建構,assemble 只在 composition root(與測試用的退路),沒有換實例的入口")
    func oneCredentialModuleBuiltAtTheRoot() throws {
        let files = SourceScan.files(.features) + SourceScan.files(.core) + SourceScan.files(.app)
        let constructions = Set(SourceScan.find(["ConnectionCredentials ("], in: files).map { $0.file })
        #expect(constructions == ["CredentialWiring.swift"])
        let assembles = Set(SourceScan.find(["ConnectionCredentials . assemble ("], in: files).map { $0.file })
        #expect(assembles == ["ProductionEnvironment.swift", "UITestingEnvironment.swift", "HostsModel.swift"])
        // 兩個環境各建立一次、不多不少。
        #expect(try SourceScan.file("ProductionEnvironment.swift", in: .app).matches("ConnectionCredentials . assemble (").count == 1)
        #expect(try SourceScan.file("UITestingEnvironment.swift", in: .app).matches("ConnectionCredentials . assemble (").count == 1)
        // 沒有 composition root 的流程才自建(只有連線流程的測試用退路)。
        let standalone = Set(SourceScan.find(["ConnectionCredentials . standalone ("], in: files).map { $0.file })
        #expect(standalone.isSubset(of: ["HostConnectionFlow.swift"]))
        // 流程持有的是建構時給的那一個,不能換。
        let flow = try SourceScan.file("HostConnectionFlow.swift")
        #expect(flow.contains("let lifecycle : ConnectionCredentials"))
        #expect(!flow.contains("var lifecycle"))
    }
}
