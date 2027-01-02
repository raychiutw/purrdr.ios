import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 低於最低版本的主機仍能從 app 檢查更新、更新(其他功能照舊要求最低版本)。三種連線跑同一組。
/// 各版本的回應欄位照 purrdr.host 對應 tag 的 `protocol.rs`(host-service-v0.6.1、v0.19.0、v0.26.0、v0.29.1)。
@Suite("主機太舊時仍可從 app 更新：HTTPS、中繼、SSH 橋接")
struct OutdatedHostUpdateTests {
    enum Route: String, CaseIterable, CustomTestStringConvertible {
        case https, relay, sshBridge
        var testDescription: String { rawValue }
    }

    struct Connected {
        var connection: HTTPSHostConnection
        var finish: @Sendable () async -> Void
    }

    static func connect(_ route: Route, to service: FakeHostService) async throws -> Connected {
        switch route {
        case .https, .sshBridge:
            let connected = try await HostServiceTransportContractTests.connect(route == .https ? .https : .sshBridge, to: service)
            return Connected(connection: connected.connection) { await connected.finish() }
        case .relay:
            let relay = FakeRelay(service: service)
            let connection = HTTPSHostConnection(
                transport: RelayHostServiceTransport(
                    hostPublicKey: relay.hostPublicKey, credentials: relay, connecting: relay, handshakeTimeout: .seconds(120)),
                deviceToken: { "token-ok" }, appVersion: "9.9.9")
            return Connected(connection: connection) { await connection.disconnect() }
        }
    }

    /// 主機服務 `version` 的 `host_service.status` 回應。
    static func status(_ version: String) -> String {
        // 0.19.0 起多 `agents_working`,0.23.0 起多 `channel`。
        let extra = switch version {
        case "0.6.1": ""
        case "0.19.0": #","agents_working":true"#
        default: #","agents_working":true,"channel":"stable""#
        }
        return #"{"type":"host_service.status.result","installed_version":"\#(version)","latest_version":"0.30.1","update_available":true,"auto_update":false\#(extra)}"#
    }

    static func service(_ version: String) async throws -> FakeHostService {
        try await FakeHostService.start(.init(
            hostServiceVersion: version, hostServiceStatusReply: status(version),
            hostServiceUpdateReply: #"{"type":"host_service.update.result","outcome":"started","from_version":"\#(version)","to_version":"0.30.1"}"#))
    }

    @Test("檢查更新與更新:送得出去、讀得懂回應", arguments: Route.allCases, ["0.6.1", "0.19.0", "0.26.0", "0.29.1", "0.30.0"])
    func statusAndUpdate(route: Route, version: String) async throws {
        let service = try await Self.service(version)
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        let status = try? await connected.connection.hostServiceUpdateStatus()
        let start = try? await connected.connection.updateHostService()
        await connected.finish()

        #expect(status?.installedVersion == version)
        #expect(status?.updateAvailable == true)
        #expect(start == .started(from: version, to: "0.30.1"))
        #expect(service.messages(ofType: "host_service.update").count == 1)
    }

    @Test("其他功能照舊要求最低版本:不送出、說明要更新", arguments: Route.allCases, ["0.19.0", "0.29.1"])
    func otherFeaturesStayGated(route: Route, version: String) async throws {
        let service = try await Self.service(version)
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)
        let connection = connected.connection

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.hostServiceManagement, installedVersion: version)) {
            try await connection.setHostServiceAutoUpdate(true)
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.hostServiceManagement, installedVersion: version)) {
            try await connection.setHostServiceChannel(.beta)
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.pairedDevices, installedVersion: version)) {
            _ = try await connection.pairedDevices()
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.gitChanges, installedVersion: version)) {
            try await connection.requireHostService(.gitChanges)
        }
        await connected.finish()

        #expect(service.log.messages.count == 1, "只有握手,沒有其他訊息")
    }

    @Test("還沒有管理指令的版本(0.6.0 以前)與看不懂的版本:不送出、說明要更新", arguments: Route.allCases, ["0.6.0", "0.4.1", "garbage"])
    func tooOldToManage(route: Route, version: String) async throws {
        let service = try await Self.service(version)
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.hostServiceManagement, installedVersion: version)) {
            _ = try await connected.connection.hostServiceUpdateStatus()
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.hostServiceManagement, installedVersion: version)) {
            _ = try await connected.connection.updateHostService()
        }
        await connected.finish()

        #expect(service.log.messages.count == 1, "只有握手,沒有其他訊息")
    }

    @Test("唯讀裝置不能更新太舊的主機,狀態仍可看", arguments: Route.allCases)
    func readOnlyDeviceCannotUpdate(route: Route) async throws {
        let service = try await Self.service("0.29.1")
        service.update { $0.readOnlyTokens = ["token-ok"] }
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        #expect(try await connected.connection.hostServiceUpdateStatus().installedVersion == "0.29.1")
        await #expect(throws: HostServiceError.readOnlyDevice) { _ = try await connected.connection.updateHostService() }
        await connected.finish()
    }

    @Test("權杖已撤銷:太舊的主機也不能更新", arguments: Route.allCases)
    func revokedDeviceCannotUpdate(route: Route) async throws {
        let service = try await Self.service("0.29.1")
        service.update { $0.validTokens = []; $0.revokedTokens = ["token-ok"] }
        defer { Task { await service.stop() } }
        let connected = try await Self.connect(route, to: service)

        await #expect(throws: HostServiceError.deviceTokenRevoked) { _ = try await connected.connection.updateHostService() }
        await connected.finish()

        #expect(service.messages(ofType: "host_service.update").isEmpty)
    }
}
