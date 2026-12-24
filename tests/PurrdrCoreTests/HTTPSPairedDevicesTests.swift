import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機頁(ⓘ)的已配對裝置(#291):`HTTPSHostConnection` 以主機服務的 `devices.list`／`devices.revoke` 實作 `PairedDevicesManaging`。
@Suite("HTTPS 主機已配對裝置")
struct HTTPSPairedDevicesTests {
    static let listReply = #"{"type":"devices.list.result","devices":[{"device_id":"3f9a1c0e7b2d4a58","name":"Ray 的 iPhone","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":true},{"device_id":"a07c55e19d3b6f21","name":"Ray 的 iPad","read_only":true,"paired_at":"2026-11-10T12:00:05Z","current":false}]}"#

    private static func start(
        _ replies: [String: [String]], hostServiceVersion: String = FakeHostService.currentVersion, features: [String]? = nil
    ) async throws -> FakeHostService {
        try await FakeHostService.start(.init(deviceReplies: replies, hostServiceVersion: hostServiceVersion, features: features))
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("列出已配對裝置：名稱、唯讀、配對時間、是不是這支裝置")
    func listsPairedDevices() async throws {
        let service = try await Self.start(["devices.list": [Self.listReply]])
        defer { Task { await service.stop() } }

        let devices = try await Self.connection(service).pairedDevices()

        #expect(devices == [
            PairedDeviceRecord(
                id: "3f9a1c0e7b2d4a58", name: "Ray 的 iPhone", isReadOnly: false,
                pairedAt: Date(timeIntervalSince1970: 1_793_521_800), isCurrentDevice: true),
            PairedDeviceRecord(
                id: "a07c55e19d3b6f21", name: "Ray 的 iPad", isReadOnly: true,
                pairedAt: Date(timeIntervalSince1970: 1_794_312_005), isCurrentDevice: false),
        ])
    }

    @Test("connected_transports:缺欄位是 nil、空陣列是沒連線、多值照主機給的順序、不認得的值保留原字串(#1221)")
    func decodesConnectedTransports() async throws {
        func devices(_ json: String) async throws -> [PairedDeviceRecord] {
            let service = try await Self.start(["devices.list": [json]])
            defer { Task { await service.stop() } }
            return try await Self.connection(service).pairedDevices()
        }
        // 舊主機:缺欄位
        #expect(try await devices(Self.listReply).map(\.connectedTransports) == [nil, nil])
        // 單值與空陣列、多值(取自 host 的範例檔形狀)
        let single = #"{"type":"devices.list.result","devices":[{"device_id":"a","name":"A","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":true,"connected_transports":["relay"]},{"device_id":"b","name":"B","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":false,"connected_transports":[]}]}"#
        #expect(try await devices(single).map(\.connectedTransports) == [[.relay], []])
        let multiple = #"{"type":"devices.list.result","devices":[{"device_id":"a","name":"A","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":true,"connected_transports":["https","relay","ssh"]}]}"#
        #expect(try await devices(multiple).map(\.connectedTransports) == [[.https, .relay, .ssh]])
        let unknown = #"{"type":"devices.list.result","devices":[{"device_id":"a","name":"A","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":true,"connected_transports":["quic","ssh"]}]}"#
        #expect(try await devices(unknown).map(\.connectedTransports) == [[.unknown("quic"), .ssh]])
    }

    @Test("主機有 paired_device_details:最後連線時間、從未連線、授權時的傳輸都解出來;不認得的授權傳輸當作不知道(purrdr.host#480)",
          arguments: HostServiceTransportContractTests.Route.allCases)
    func decodesLastConnectionAndAuthorizedTransport(route: HostServiceTransportContractTests.Route) async throws {
        let json = #"{"type":"devices.list.result","devices":[{"device_id":"a","name":"iPhone 17 · Purrdr","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":true,"connected_transports":["relay"],"last_connected_at":"2026-11-10T12:00:05Z","authorized_transport":"relay"},{"device_id":"b","name":"B","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":false,"connected_transports":[],"authorized_transport":"https"},{"device_id":"c","name":"C","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":false,"authorized_transport":"ssh"},{"device_id":"d","name":"D","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":false,"authorized_transport":"quic"},{"device_id":"e","name":"E","read_only":false,"paired_at":"2026-11-01T08:30:00Z","current":false}]}"#
        let service = try await Self.start(["devices.list": [json]], features: ["paired_device_details"])
        defer { Task { await service.stop() } }
        let connected = try await HostServiceTransportContractTests.connect(route, to: service)

        let devices = try await connected.connection.pairedDevices()
        await connected.finish()

        #expect(devices.map(\.lastConnection) == [.at(Date(timeIntervalSince1970: 1_794_312_005)), .never, .never, .never, .never])
        #expect(devices.map(\.authorizedTransport) == [.relay, .https, .ssh, nil, nil])
    }

    @Test("主機沒宣告 paired_device_details:最後連線是不知道,不當成從未連線")
    func olderHostLeavesLastConnectionUnknown() async throws {
        let service = try await Self.start(["devices.list": [Self.listReply]], features: [])
        defer { Task { await service.stop() } }

        let devices = try await Self.connection(service).pairedDevices()

        #expect(devices.map(\.lastConnection) == [.unknown, .unknown])
        #expect(devices.map(\.authorizedTransport) == [nil, nil])
    }

    @Test("ConnectedTransport 由 wire 字串轉出:認得 https／ssh／relay,其餘保留原字串")
    func connectedTransportFromWire() {
        #expect(ConnectedTransport("https") == .https)
        #expect(ConnectedTransport("ssh") == .ssh)
        #expect(ConnectedTransport("relay") == .relay)
        #expect(ConnectedTransport("quic") == .unknown("quic"))
    }

    @Test("撤銷送出 devices.revoke 與那支裝置的 id")
    func revokeSendsDeviceID() async throws {
        let service = try await Self.start([
            "devices.revoke": [#"{"type":"devices.revoke.result","device_id":"a07c55e19d3b6f21"}"#],
        ])
        defer { Task { await service.stop() } }

        try await Self.connection(service).revokePairedDevice("a07c55e19d3b6f21")

        let sent = try #require(service.messages(ofType: "devices.revoke").first)
        #expect(sent["device_id"] as? String == "a07c55e19d3b6f21")
    }

    @Test("主機不認得這支裝置：deviceUnknown")
    func unknownDeviceThrowsDeviceUnknown() async throws {
        let service = try await Self.start([
            "devices.revoke": [#"{"type":"error","code":"device_unknown","message":"no paired device has this id"}"#],
        ])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.deviceUnknown) {
            try await Self.connection(service).revokePairedDevice("0000")
        }
    }

    @Test("0.7.0 之前的主機服務沒有裝置管理：要求更新主機服務，不送出")
    func olderHostServiceRequiresUpdate() async throws {
        let service = try await Self.start([:], hostServiceVersion: "0.6.0")
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.pairedDevices, installedVersion: "0.6.0")) {
            try await Self.connection(service).pairedDevices()
        }
        #expect(service.messages(ofType: "devices.list").isEmpty)
    }
}
