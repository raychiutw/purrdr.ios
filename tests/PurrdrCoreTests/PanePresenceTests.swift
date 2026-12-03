import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 在場回報(#783、purrdr.host#174):`pane.report_presence`,唯讀裝置也能送;seq 必須單調遞增。
@Suite("在場回報", .timeLimit(.minutes(1)))
struct PanePresenceTests {
    private static func make(features: [String] = ["pane_presence"], readOnly: Bool = false) -> (HTTPSHostConnection, InMemoryHostService) {
        let service = InMemoryHostService(readOnly: readOnly, features: features) { message in
            guard case .paneReportPresence(let presence) = message else { return [] }
            return [.paneReportPresenceResult(.init(requestId: presence.requestId))]
        }
        return (HTTPSHostConnection(transport: service, deviceToken: { "t" }), service)
    }

    @Test("送 pane_id、model、seq;唯讀裝置也送得出去")
    func sendsPresence() async throws {
        let (connection, service) = Self.make(readOnly: true)
        try await connection.reportPresence(paneID: "w1:p1", model: "Opus", seq: 42)
        guard case .paneReportPresence(let presence) = try #require(service.requests(of: "pane.report_presence").first) else { return }
        #expect(presence.paneId == "w1:p1" && presence.model == "Opus" && presence.seq == 42)
    }

    @Test("主機沒宣告 pane_presence:不送、要求更新主機服務")
    func skipsWhenUnsupported() async throws {
        let (connection, service) = Self.make(features: [])
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.panePresence, installedVersion: InMemoryHostService.currentHostServiceVersion)) {
            try await connection.reportPresence(paneID: "w1:p1", model: nil, seq: 1)
        }
        #expect(service.requests(of: "pane.report_presence").isEmpty)
    }

    @Test("PresenceSequence:同一個實例每次都比上一次大,即使時鐘倒退或同一毫秒")
    func sequenceIsStrictlyIncreasing() {
        var sequence = PresenceSequence()
        let times: [UInt64] = [1_000, 1_000, 999, 500, 2_000, 2_000]
        let values = times.map { sequence.next(nowMilliseconds: $0) }
        #expect(values == [1_000, 1_001, 1_002, 1_003, 2_000, 2_001])
    }
}
