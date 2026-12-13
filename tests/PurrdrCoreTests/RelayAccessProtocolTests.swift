import Foundation
import Testing

@testable import PurrdrCore

@Suite("relay.access 協定")
struct RelayAccessProtocolTests {
    @Test("relay_access 能力只在 welcome 宣告時才用")
    func capabilityName() {
        #expect(HostServiceFeature.relayAccess.capabilityName == "relay_access")
        #expect(HostServiceFeature.relayAccess.isAdvertised(in: ["relay_mode", "relay_access"]))
        #expect(!HostServiceFeature.relayAccess.isAdvertised(in: ["relay_mode"]))
        #expect(!HostServiceFeature.relayAccess.isAdvertised(in: nil))
    }

    @Test("relay.access 請求編碼成協定訊息,不帶任何秘密欄位")
    func encodesRequest() throws {
        let data = try JSONEncoder().encode(HostServiceProtocol.ClientMessage.relayAccess(.init(requestId: "r1")))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["type"] as? String == "relay.access")
        #expect(object["request_id"] as? String == "r1")
        #expect(object.count == 2)
    }

    @Test("relay.access.result 解出房間資訊與新的 app 金鑰;沒設中繼時只有 paired=false")
    func decodesResult() throws {
        let granted = Data(#"{"type":"relay.access.result","request_id":"r1","paired":true,"relay_url":"https://x.workers.dev","room_id":"ab","app_key":"cd"}"#.utf8)
        let notSet = Data(#"{"type":"relay.access.result","request_id":"r2","paired":false}"#.utf8)

        guard case .relayAccessResult(let first) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: granted),
              case .relayAccessResult(let second) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: notSet)
        else {
            Issue.record("不是 relay.access.result")
            return
        }
        #expect(first.paired && first.roomId == "ab" && first.appKey == "cd" && first.relayUrl == "https://x.workers.dev")
        #expect(!second.paired && second.appKey == nil)
    }
}
