import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 每個 ADE 的狀態與版本(#1700、purrdr.host#509):SSH 橋接、中繼與 HTTPS 共用。
@Suite("ADE 狀態:主機服務")
struct HTTPSADEStatusTests {
    private static func connection(
        _ ades: [HostServiceProtocol.Ade], features: [String] = ["ade_status"], system: String? = "windows"
    ) -> HTTPSHostConnection {
        let service = InMemoryHostService(features: features) { message in
            guard case .adeStatus(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.adeStatusResult(.init(requestId: request.requestId, ades: ades))]
        }
        service.setHerdrState(.ready, system: system)
        return service.connection()
    }

    @Test("狀態、版本與系統照主機給的;不認得的狀態是未知,不說成沒安裝", arguments: [
        (HostServiceProtocol.AdeState.available, ADEStatus.State.available), (.notRunning, .notRunning),
        (.reconnectRequired, .reconnectRequired), (.unsupportedVersion, .unsupportedVersion), (.notPaired, .notPaired),
        (.notInstalled, .notInstalled), (.unknown, .unknown), (.unrecognized, .unknown),
    ])
    func states(_ wire: HostServiceProtocol.AdeState, _ expected: ADEStatus.State) async throws {
        let report = try await Self.connection([.init(id: "orca", name: "Orca", state: wire, version: "1.4.324")]).readADEs()

        #expect(report == ADEReport(
            ades: [ADEStatus(id: "orca", name: "Orca", state: expected, version: "1.4.324")], system: .windows,
            hasUnrecognizedValue: wire == .unrecognized))
    }

    @Test("主機服務沒有這項查詢:回 nil,不送出")
    func outdatedHostService() async throws {
        #expect(try await Self.connection([], features: []).readADEs() == nil)
    }

    @Test("Demo 主機:herdr 沒裝時沒有版本,裝好後換成可用")
    func demo() async throws {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(scenario: .herdrMissing, sleep: { _ in })), deviceToken: { "demo-device-token" })
        #expect(try await connection.readADEs()?.ades == [
            ADEStatus(id: "herdr", name: "herdr", state: .notInstalled), ADEStatus(id: "orca", name: "Orca", state: .notInstalled),
        ])

        _ = try await connection.startHerdrSetup()
        _ = try await connection.herdrSetupStatus()
        _ = try await connection.herdrSetupStatus()
        #expect(try await connection.readADEs()?.ades.first == ADEStatus(id: "herdr", name: "herdr", state: .available, version: "0.9.5"))
    }
}
