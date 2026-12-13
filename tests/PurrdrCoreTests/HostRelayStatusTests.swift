import Foundation
import PurrdrCore
import Testing

@Suite("主機回報的中繼狀態:需要更新標示(purrdr.ios#1312)")
struct HostRelayStatusTests {
    private func decode(_ json: String) throws -> HostRelayStatus {
        let result = try JSONDecoder().decode(HostServiceProtocol.RelayStatusResult.self, from: Data(json.utf8))
        return HostRelayStatus(result)
    }

    @Test("主機標註 update_required:需要更新,帶最低中繼版本與金鑰雜湊")
    func updateRequiredFlagAndMinimumVersion() throws {
        let status = try decode(
            #"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":1,"key_hash":"ab","update_required":true,"min_relay_version":"1.2.0"}"#)

        #expect(status.updateRequired)
        #expect(status.minRelayVersion == "1.2.0")
        #expect(status.keyHash == "ab")
    }

    @Test("舊版主機沒有 update_required:視為不需要更新")
    func missingFlagMeansNoUpdate() throws {
        let status = try decode(#"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":0}"#)

        #expect(status.updateRequired == false)
        #expect(status.minRelayVersion == nil)
        #expect(status.keyHash == nil)
    }

    @Test("update_required 為 false:不需要更新,即使帶了最低版本也不採用")
    func explicitFalseIgnoresMinimumVersion() throws {
        let status = try decode(
            #"{"type":"relay.status.result","request_id":"r1","paired":true,"state":"connected","apps":0,"update_required":false,"min_relay_version":"1.2.0"}"#)

        #expect(status.updateRequired == false)
        #expect(status.minRelayVersion == nil)
    }
}
