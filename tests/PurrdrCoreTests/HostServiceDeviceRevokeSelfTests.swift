import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 裝置撤銷自己的權杖 `device.revoke_self`(#871、raychiutw/purrdr.host#182)。
@Suite("撤銷自己的權杖:主機服務", .timeLimit(.minutes(1)))
struct HostServiceDeviceRevokeSelfTests {
    private static func revoker(
        features: [String] = ["device_revoke_self"]
    ) -> (revoker: HostServiceDeviceRevokeSelf, service: InMemoryHostService) {
        let service = InMemoryHostService(features: features) { message in
            guard case .deviceRevokeSelf(let request) = message else { return [] }
            return [.deviceRevokeSelfResult(.init(requestId: request.requestId, deviceId: "device-1"))]
        }
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "token-ok" })
        return (HostServiceDeviceRevokeSelf(connection: connection), service)
    }

    @Test("功能旗標:device_revoke_self 可用於要求更新主機服務")
    func featureExists() {
        #expect(HostServiceFeature.deviceRevokeSelf.rawValue == "deviceRevokeSelf")
    }

    @Test("送 device.revoke_self,回主機報的 device_id")
    func sendsRevokeSelf() async throws {
        let (revoker, service) = Self.revoker()

        let deviceID = try await revoker.revoke()

        #expect(deviceID == "device-1")
        #expect(service.requests(of: "device.revoke_self").count == 1)
    }

    @Test("主機服務沒宣告 device_revoke_self:要求更新主機服務,不送訊息")
    func outdatedHostServiceSendsNothing() async throws {
        let (revoker, service) = Self.revoker(features: [])

        do {
            _ = try await revoker.revoke()
            Issue.record("應該丟錯誤")
        } catch HostServiceError.hostServiceUpdateRequired(let feature, _) {
            #expect(feature == .deviceRevokeSelf)
        }
        #expect(service.requests(of: "device.revoke_self").isEmpty)
    }

    @Test("device_token_invalid 與 internal_error 轉成錯誤", arguments: [
        HostServiceProtocol.ErrorCode.deviceTokenInvalid, .internalError,
    ])
    func errorCodesThrow(code: HostServiceProtocol.ErrorCode) async throws {
        let (revoker, service) = Self.revoker()
        service.fail("device.revoke_self", code: code)

        await #expect(throws: (any Error).self) { _ = try await revoker.revoke() }
    }

    @Test("主機回結果後以 1000 關閉連線:revoke 正常回傳,不是錯誤")
    func closeAfterResultIsNotAnError() async throws {
        let service = try await FakeHostService.start(.init(features: ["device_revoke_self"]))
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9")

        let deviceID = try await HostServiceDeviceRevokeSelf(connection: connection).revoke()

        #expect(!deviceID.isEmpty)
        #expect(service.messages(ofType: "device.revoke_self").count == 1)
        await connection.disconnect()
    }
}
