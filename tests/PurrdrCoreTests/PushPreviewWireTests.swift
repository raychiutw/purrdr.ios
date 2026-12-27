import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 通知帶內容(#961、#953):後台配對旗標 `includePreview` 的註冊、PATCH、GET,以及主機上配對檔的 `preview=1`。
@Suite("通知帶內容:旗標的 wire 與配對檔")
struct PushPreviewWireTests {
    typealias Backend = MemberSessionPushDevicesTests.FakeBackend
    static let device = PushDeviceID(rawValue: MemberSessionPushDevicesTests.thisDevice)!

    func makeSession(_ backend: Backend) throws -> MemberSession {
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        return MemberSession(transport: backend, tokenStore: tokens)
    }

    @Test("註冊配對:沒指定旗標時不帶欄位(預設關),指定才帶")
    func registrationOmitsFlagByDefault() async throws {
        let backend = Backend(["POST /v1/members/me/push-pairings": MemberSessionPushDevicesTests.json(201, #"{"registered":true}"#)])
        let session = try makeSession(backend)
        let identity = PushDeviceIdentity(id: Self.device, name: "iPhone", model: .iPhone)

        try await session.registerPushPairing(keyHash: "h1", deviceToken: "aa", environment: .production, device: identity)
        try await session.registerPushPairing(keyHash: "h2", deviceToken: "aa", environment: .production, device: identity, includePreview: true)

        #expect(try PushHostProfileWireTests.json(backend.requests.element(at: 0).body)["includePreview"] == nil)
        #expect(try PushHostProfileWireTests.json(backend.requests.element(at: 1).body)["includePreview"] as? Bool == true)
    }

    @Test("PATCH 旗標:只帶 includePreview,不動 kinds、name、icon")
    func patchesOnlyTheFlag() async throws {
        let backend = Backend(["PATCH /v1/members/me/push-pairings/h1": MemberSessionPushDevicesTests.json(
            200, #"{"pairing":{"keyHash":"h1","name":null,"icon":null,"kinds":["blocked"],"includePreview":true}}"#)])

        let saved = try await makeSession(backend).updatePushPairing(keyHash: "h1", includePreview: true)

        #expect(saved.includePreview)
        let body = try PushHostProfileWireTests.json(backend.requests.element(at: 0).body)
        #expect(body["includePreview"] as? Bool == true)
        #expect(body["kinds"] == nil)
        #expect(body["name"] == nil)
        #expect(body["icon"] == nil)
    }

    @Test("讀配對:includePreview 以後台為準;舊後台沒有這個欄位當作關")
    func readsFlagFromBackend() async throws {
        let backend = Backend(["GET /v1/members/me/push-pairings": MemberSessionPushDevicesTests.json(200, #"""
            {"pairings":[{"keyHash":"h1","kinds":["done"],"includePreview":true},
                         {"keyHash":"h2","kinds":["done"],"includePreview":false},
                         {"keyHash":"h3","kinds":["done"]}]}
            """#)])

        let pairings = try await makeSession(backend).pushPairings(deviceID: Self.device)

        #expect(pairings.map(\.includePreview) == [true, false, false])
    }

    @Test("配對檔:開了才多一行 preview=1;預設不寫;讀得回來")
    func pairingFilePreviewLine() throws {
        let endpoint = URL(string: "https://backend.test/v1/push")!
        let key = PushPairingKey.generate()
        let off = PushPairingFile(endpoint: endpoint, key: key)
        var on = off
        on.includePreview = true

        #expect(!String(decoding: off.contents, as: UTF8.self).contains("preview"))
        #expect(String(decoding: on.contents, as: UTF8.self).contains("preview=1\n"))
        #expect(PushPairingFile(contents: on.contents)?.includePreview == true)
        #expect(PushPairingFile(contents: off.contents)?.includePreview == false)
    }
}
