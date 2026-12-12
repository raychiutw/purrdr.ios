import Foundation
import PurrdrCore
import Testing

@Suite("主機回報的中繼用量(purrdr.ios#1332、purrdr.host#333)")
struct RelayUsageTests {
    private func decode(_ json: String) throws -> HostRelayStatus {
        let result = try JSONDecoder().decode(HostServiceProtocol.RelayStatusResult.self, from: Data(json.utf8))
        return HostRelayStatus(result)
    }

    @Test("帶用量欄位:日期、收送訊息數與連線中的 app 數")
    func usageFieldsAreRead() throws {
        let status = try decode(
            #"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":2,"usage_date":"2026-12-13","messages_received_today":1200,"messages_sent_today":3400}"#)

        #expect(status.connectedApps == 2)
        #expect(status.usage == RelayUsage(date: "2026-12-13", messagesReceived: 1200, messagesSent: 3400))
    }

    @Test("舊版主機沒有用量欄位:沒有用量,仍讀得到 app 數")
    func missingUsageFieldsMeanNoUsage() throws {
        let status = try decode(#"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":1}"#)

        #expect(status.usage == nil)
        #expect(status.connectedApps == 1)
    }

    @Test("只有日期沒有數字、或只有數字沒有日期:不採用")
    func partialUsageFieldsAreIgnored() throws {
        let dateOnly = try decode(#"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":0,"usage_date":"2026-12-13"}"#)
        let countsOnly = try decode(#"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":0,"messages_received_today":5,"messages_sent_today":6}"#)

        #expect(dateOnly.usage == nil)
        #expect(countsOnly.usage == nil)
    }

    @Test("缺其中一個方向的數字:當成 0")
    func missingDirectionCountsAsZero() throws {
        let status = try decode(#"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":0,"usage_date":"2026-12-13","messages_sent_today":7}"#)

        #expect(status.usage == RelayUsage(date: "2026-12-13", messagesReceived: 0, messagesSent: 7))
    }

    @Test("Cloudflare 入站訊息估算:主機送出與 app 送來的都會進 Worker,兩個方向相加")
    func inboundMessagesAddBothDirections() {
        let usage = RelayUsage(date: "2026-12-13", messagesReceived: 1200, messagesSent: 3400)

        #expect(usage.estimatedInboundMessages == 4600)
    }

    @Test("免費額度:每天 100,000 requests、20 則入站訊息算 1 個 request,所以約 200 萬則")
    func freeTierMessagesPerDay() {
        #expect(RelayFreeTier.dailyInboundMessages == 2_000_000)
    }

    @Test("UTC 日期字串")
    func utcDateString() {
        let lateInUTC = Date(timeIntervalSince1970: 1_797_206_399)  // 2026-12-13T23:59:59Z
        #expect(RelayUsage.utcDateString(for: lateInUTC) == "2026-12-13")
        #expect(RelayUsage.utcDateString(for: lateInUTC.addingTimeInterval(1)) == "2026-12-14")
    }
}
