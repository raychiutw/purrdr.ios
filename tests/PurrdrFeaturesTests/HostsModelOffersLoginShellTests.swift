import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 回報指定登入 Shell 能力的主機服務連線;其餘操作轉給底下的假連線。
private struct ShellCapableConnection: ForwardingHostConnection, LoginShellHosting {
    let base: any HostConnection
    let capability: Bool
    func supportsLoginShell() async throws -> Bool { capability }
    func openLoginShell(columns: Int, rows: Int) async throws -> LoginShellConnection { throw CancellationError() }
    func attachLoginShell(id: String, columns: Int, rows: Int) async throws -> LoginShellConnection { throw CancellationError() }
    func listLoginShells() async throws -> [LoginShellSummary] { [] }
    func closeLoginShell(id: String) async throws {}
}

/// `HostsModel.offersLoginShell`:登入 Shell 挑選鈕列不列某台主機。
@MainActor
@Suite("HostsModel.offersLoginShell")
struct HostsModelOffersLoginShellTests {
    static let host = HostConfiguration(name: "Build Box", hostService: HostServiceAddress("buildbox.tail1234.ts.net")!)

    /// `capability` 為 `nil` 時連線沒有登入 Shell 能力可讀(模擬還沒讀到);`readOnly` 讓假連線回報唯讀。
    static func model(capability: Bool?, readOnly: Bool = false) async -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [host]
        let fake = FakeHostConnection()
        await fake.setReadOnlyDevice(readOnly)
        let connection: any HostConnection = capability.map { ShellCapableConnection(base: fake, capability: $0) } ?? fake
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let tokens = InMemoryDeviceTokenStore(tokens: [host.id: "token"])
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens), makeChannel: ChannelFactory().make)
        model.load()
        await model.refreshOverviewFacts(for: .host(host.id))
        return model
    }

    @Test("HTTPS 主機:還沒讀到能力(nil)時先列出")
    func listedWhenCapabilityUnknown() async {
        let model = await Self.model(capability: nil)
        #expect(model.offersLoginShell(Self.host))
    }

    @Test("HTTPS 主機:確認有 login_shell 時列出")
    func listedWhenSupported() async {
        let model = await Self.model(capability: true)
        #expect(model.offersLoginShell(Self.host))
    }

    @Test("HTTPS 主機:確認沒有 login_shell(false)時不列出")
    func hiddenWhenConfirmedMissing() async {
        let model = await Self.model(capability: false)
        #expect(model.offersLoginShell(Self.host) == false)
    }

    @Test("唯讀裝置不列出,即使主機服務有 login_shell")
    func hiddenWhenReadOnly() async {
        let model = await Self.model(capability: true, readOnly: true)
        #expect(model.offersLoginShell(Self.host) == false)
    }

    @Test("中繼主機不列出(另見 RelayLoginShellTests)")
    func hiddenForRelay() {
        let (model, host) = RelayLoginShellTests.relayModel()
        #expect(model.offersLoginShell(host) == false)
    }
}
