import Foundation
import PurrdrCore
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 改用中繼模式再改回其他連線方式(#1208 C):先前的設定預填、不必重新配對、備份不堆疊、權杖不撤銷。
@MainActor
@Suite("編輯主機:從中繼改回其他連線方式")
struct HostEditorRelayReturnTests {
    static let relay = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!)

    static func editor(
        editing host: HostConfiguration, tokens: InMemoryDeviceTokenStore = InMemoryDeviceTokenStore(), store: MemoryHostStore = MemoryHostStore(),
        secrets: MemorySecretStore = MemorySecretStore(), connections: HostServiceConnections = HostServiceConnections()
    ) -> HostEditorModel {
        HostEditorModel(
            store: store, editing: host, credentials: HostCredentials(secrets: secrets),
            hostService: connections.access(tokens: tokens), makeChannel: ChannelFactory().make)
    }

    static func relayHost(previous: HostConfiguration) -> HostConfiguration {
        previous.switchingConnection(to: relay)
    }

    @Test("先前是 HTTPS:選回 HTTPS,位址與 Port 預填,不要配對碼(裝置權杖還在),可直接測試")
    func httpsPrefilled() throws {
        let https = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net:8443")))
        let host = Self.relayHost(previous: https)
        let tokens = InMemoryDeviceTokenStore(tokens: [host.id: "token"])
        let model = Self.editor(editing: host, tokens: tokens)

        #expect(model.previousConnectionMethods == [.https])
        model.connectionMethod = .https

        #expect(model.address == "mac.tail1234.ts.net")
        #expect(model.port == "8443")
        #expect(model.needsPairingCode == false)
        #expect(model.canTest)
    }

    @Test("先前是 Tailscale SSH:位址、Port、使用者名稱預填;OpenSSH 連登入方式也預填")
    func sshPrefilled() {
        let tailscale = HostConfiguration(name: "Mac", endpoint: SSHEndpoint(host: "mac", port: 2222, username: "ray"))
        let model = Self.editor(editing: Self.relayHost(previous: tailscale))
        model.connectionMethod = .tailscaleSSH
        #expect(model.address == "mac")
        #expect(model.port == "2222")
        #expect(model.username == "ray")
        #expect(model.canTest)

        let open = HostConfiguration(
            name: "Mac", endpoint: SSHEndpoint(host: "mac", username: "ray"), openSSH: .importedKey)
        let openModel = Self.editor(editing: Self.relayHost(previous: open))
        openModel.connectionMethod = .openSSH
        #expect(openModel.authentication == .importedKey)
        #expect(openModel.username == "ray")
        // 私鑰還在 Keychain:沿用,不必重新貼上。
        #expect(openModel.hasStoredSecret)
    }

    @Test("沒有先前的紀錄:欄位空白,沒有提示")
    func withoutRecordStaysBlank() {
        let host = HostConfiguration(name: "Mac", connection: Self.relay)
        let model = Self.editor(editing: host)
        model.connectionMethod = .tailscaleSSH

        #expect(model.previousConnectionMethods.isEmpty)
        #expect(model.address.isEmpty)
        #expect(model.username.isEmpty)
    }

    @Test("使用者改過預填的內容後切到別種再切回來,不被預填蓋掉")
    func prefillHappensOnce() {
        let tailscale = HostConfiguration(name: "Mac", endpoint: SSHEndpoint(host: "mac", username: "ray"))
        let model = Self.editor(editing: Self.relayHost(previous: tailscale))
        model.connectionMethod = .tailscaleSSH
        model.address = "other"
        model.connectionMethod = .https
        model.connectionMethod = .tailscaleSSH

        #expect(model.address == "other")
    }

    @Test("一般(非中繼)主機的編輯器不預填、不顯示先前連線")
    func nonRelayHostUnaffected() {
        var tailscale = HostConfiguration(name: "Mac", endpoint: SSHEndpoint(host: "mac", username: "ray"))
        tailscale.alternateConnections = [HostConfiguration(name: "x", hostService: HostServiceAddress("x.ts.net")!).connection]
        let model = Self.editor(editing: tailscale)

        #expect(model.previousConnectionMethods.isEmpty)
        model.connectionMethod = .https
        // 只有中繼主機才用先前連線預填:位址維持編輯器原本的(SSH 的 mac),不是備份裡的 x.ts.net。
        #expect(model.address == "mac")
    }

    @Test("改回 HTTPS 測試通過並儲存:連線方式換回、同種類的備份清掉、裝置權杖保留不撤銷")
    func savingBackToHTTPSKeepsTokenAndClearsBackup() async throws {
        let https = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        let host = Self.relayHost(previous: https)
        let tokens = InMemoryDeviceTokenStore(tokens: [host.id: "token"])
        let store = MemoryHostStore()
        store.hosts = [host]
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(
            store: store, editing: host, hostService: connections.access(tokens: tokens, http: http), makeChannel: ChannelFactory().make)
        model.connectionMethod = .https

        await model.test()
        let saved = try #require(model.save())

        #expect(saved.id == host.id)
        #expect(saved.connectionMethod == .https)
        #expect(saved.hostService?.hostName == "mac.tail1234.ts.net")
        #expect(saved.previousConnection(.https) == nil)
        #expect(try tokens.deviceToken(for: host.id) == "token")
        #expect(http.requests.isEmpty)
    }

    @Test("改成別種連線:其他種類的先前連線仍保留")
    func otherBackupsSurvive() throws {
        let https = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        var host = Self.relayHost(previous: https)
        host.connection = HostConfiguration(name: "Mac", endpoint: SSHEndpoint(host: "mac", username: "ray")).connection
        host = host.switchingConnection(to: Self.relay)
        #expect(Set(host.previousConnectionMethods) == [.https, .tailscaleSSH])

        let back = host.switchingConnection(to: https.connection)
        #expect(back.previousConnectionMethods == [.tailscaleSSH])
    }
}
