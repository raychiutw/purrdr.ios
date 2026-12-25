import Foundation
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼握手對拍(#979、purrdr.host#ADR-0027):以 purrdr.host 的 `vectors.json` 逐欄比對 app 端的
/// ML-KEM-768 與手寫 Noise NKpsk0。向量固定所有亂數,所以每個位元組都要一致。
@Suite("中繼握手:對拍 purrdr.host 的測試向量")
struct RelayHandshakeVectorTests {
    struct Vectors {
        let root: [String: Any]

        init() throws {
            root = try #require(try JSONSerialization.jsonObject(with: Fixtures.relayHandshakeVectors()) as? [String: Any])
        }

        var inputs: [String: String] { root["inputs"] as? [String: String] ?? [:] }
        func input(_ key: String) -> Data { Data(hex: inputs[key] ?? "") }
        func testCase(_ name: String) -> [String: Any] { (root["cases"] as? [String: Any])?[name] as? [String: Any] ?? [:] }
        func text(_ name: String, _ key: String) -> String { testCase(name)[key] as? String ?? "" }
        func bytes(_ name: String, _ key: String) -> Data { Data(hex: text(name, key)) }
        func suites(_ name: String) -> [String] { testCase(name)["offered_suites"] as? [String] ?? [] }
    }

    private func initiator(_ vectors: Vectors, caseName: String) throws -> RelayHandshake {
        try RelayHandshake(
            offeredSuites: vectors.suites(caseName), kemSeed: vectors.input("app_kem_seed_d_z"),
            noiseEphemeral: vectors.input("app_noise_ephemeral_secret"))
    }

    @Test("由種子產生的 ML-KEM-768 公鑰與向量一致,第一則明文逐字一致", arguments: ["success", "success_with_extra_suites"])
    func helloMatches(caseName: String) throws {
        let vectors = try Vectors()
        let handshake = try initiator(vectors, caseName: caseName)

        #expect(handshake.kemPublicKey == vectors.input("app_kem_public_key"))
        #expect(handshake.kemPublicKey.count == 1184)
        #expect(handshake.hello == vectors.text(caseName, "hello_sent_by_app"))
    }

    @Test("解封裝、prologue、Noise 第一則、handshake hash、第一個加密訊息都與向量一致", arguments: ["success", "success_with_extra_suites"])
    func successMatches(caseName: String) throws {
        let vectors = try Vectors()
        var handshake = try initiator(vectors, caseName: caseName)

        let message1 = try handshake.receive(reply: vectors.text(caseName, "host_reply"), hostPublicKey: vectors.input("host_static_public"))
        #expect(handshake.kemSharedSecret == vectors.bytes(caseName, "kem_shared_secret"))
        #expect(handshake.prologue == vectors.bytes(caseName, "prologue"))
        #expect(message1 == vectors.bytes(caseName, "noise_message_1"))

        var channel = try handshake.finish(message2: vectors.bytes(caseName, "noise_message_2"))
        #expect(channel.handshakeHash == vectors.bytes(caseName, "handshake_hash"))

        // 傳輸模式:app 的第 0 則是裝置權杖(Auth),主機的第 0 則是文字。
        let auth = try channel.seal(.auth(vectors.inputs["device_token"] ?? ""))
        #expect(auth == [vectors.bytes(caseName, "app_first_encrypted_auth_frame")])
        let hostText = try channel.open(vectors.bytes(caseName, "host_first_encrypted_text_frame"))
        #expect(hostText == .text(#"{"type":"hello"}"#))
    }

    @Test(
        "中繼服務動了主機看到的 suites 列表:app 端的 prologue 與第一則與向量一致(主機端 prologue 不同,握手失敗)",
        arguments: ["relay_added_a_suite", "relay_reordered_suites"])
    func tamperedListIsBoundByPrologue(caseName: String) throws {
        let vectors = try Vectors()
        var handshake = try initiator(vectors, caseName: caseName)

        let message1 = try handshake.receive(reply: vectors.text(caseName, "host_reply"), hostPublicKey: vectors.input("host_static_public"))
        #expect(handshake.prologue == vectors.bytes(caseName, "app_prologue"))
        #expect(message1 == vectors.bytes(caseName, "noise_message_1"))
        #expect(vectors.text(caseName, "outcome") == "handshake_failed")
    }

    @Test("沒有共同 suite:明確報錯並帶主機支援的列表,不退回")
    func unsupportedSuiteIsExplicit() throws {
        var handshake = try RelayHandshake(offeredSuites: ["something-else-v1"])
        let reply = #"{"v":1,"error":{"code":"relay_unsupported_suite","message":"x","supported":["mlkem768-nkpsk0-x25519-chachapoly-sha256-v1"]}}"#

        #expect(throws: RelayHandshakeError.unsupportedSuite(supported: [RelayHandshake.suite])) {
            _ = try handshake.receive(reply: reply, hostPublicKey: Data(repeating: 1, count: 32))
        }
    }

    @Test("主機選了 app 沒送出的 suite:擋下(不接受降級)")
    func unexpectedSelectedSuiteIsRejected() throws {
        var handshake = try RelayHandshake()
        let reply = #"{"v":1,"suite":"weaker-v1","kem_ciphertext":"AAAA"}"#

        #expect(throws: RelayHandshakeError.unexpectedSuite("weaker-v1")) {
            _ = try handshake.receive(reply: reply, hostPublicKey: Data(repeating: 1, count: 32))
        }
    }

    @Test("主機公鑰不符:Noise 第二則驗證不過,握手失敗")
    func wrongHostKeyFails() throws {
        let vectors = try Vectors()
        var handshake = try initiator(vectors, caseName: "success")
        var wrongKey = vectors.input("host_static_public")
        wrongKey.update(at: 0) { $0 ^= 0x01 }

        _ = try handshake.receive(reply: vectors.text("success", "host_reply"), hostPublicKey: wrongKey)
        #expect(throws: RelayHandshakeError.handshakeFailed) {
            _ = try handshake.finish(message2: vectors.bytes("success", "noise_message_2"))
        }
    }

    @Test("密文被竄改:ML-KEM 隱式拒絕,失敗出現在 Noise 層")
    func tamperedKEMCiphertextFails() throws {
        let vectors = try Vectors()
        var handshake = try initiator(vectors, caseName: "success")
        // 改 base64 開頭的一個字元,密文長度不變。
        let reply = vectors.text("success", "host_reply").replacingOccurrences(of: "\"kem_ciphertext\":\"jj", with: "\"kem_ciphertext\":\"jk")
        #expect(reply != vectors.text("success", "host_reply"))

        _ = try handshake.receive(reply: reply, hostPublicKey: vectors.input("host_static_public"))
        #expect(handshake.kemSharedSecret != vectors.bytes("success", "kem_shared_secret"))
        #expect(throws: RelayHandshakeError.handshakeFailed) {
            _ = try handshake.finish(message2: vectors.bytes("success", "noise_message_2"))
        }
    }

    @Test("主機的明文錯誤碼各是各的錯誤")
    func hostErrorCodes() throws {
        let cases: [(String, RelayHandshakeError)] = [
            ("relay_unsupported_version", .unsupportedVersion),
            ("relay_handshake_failed", .handshakeFailed),
            ("relay_device_limit", .deviceLimit),
            ("relay_overloaded", .overloaded),
            ("relay_invalid_hello", .hostRejected(code: "relay_invalid_hello")),
        ]
        for (code, expected) in cases {
            var handshake = try RelayHandshake()
            #expect(throws: expected) {
                _ = try handshake.receive(
                    reply: #"{"v":1,"error":{"code":"\#(code)","message":"m"}}"#, hostPublicKey: Data(repeating: 1, count: 32))
            }
        }
    }
}

extension Data {
    /// 小寫 hex(測試向量用)。
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex, let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        self.init(bytes)
    }
}
