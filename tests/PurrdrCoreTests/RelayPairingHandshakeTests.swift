import Foundation
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 純中繼配對的握手對拍(#1044、purrdr.host ADR-0030):以 `fixtures/relay-handshake/vectors.json`
/// (purrdr.host PR #264 commit 66684f1)確認主機公鑰取自明文回覆的 `host_public_key`,先以 QR 指紋核對。
@Suite("純中繼配對:握手取得主機公鑰並核對指紋")
struct RelayPairingHandshakeTests {
    private let vectors: RelayHandshakeVectorTests.Vectors

    init() throws { vectors = try RelayHandshakeVectorTests.Vectors() }

    private func initiator(_ caseName: String) throws -> RelayHandshake {
        try RelayHandshake(
            offeredSuites: vectors.suites(caseName), kemSeed: vectors.input("app_kem_seed_d_z"),
            noiseEphemeral: vectors.input("app_noise_ephemeral_secret"))
    }

    @Test("指紋相符:取回的公鑰當遠端靜態公鑰,Noise 第一則與向量一致")
    func matchingFingerprint() throws {
        var handshake = try initiator("success")
        let fingerprint = try #require(vectors.inputs["host_fingerprint"])

        let message1 = try handshake.receive(reply: vectors.text("success", "host_reply"), expectedHostFingerprint: fingerprint)

        #expect(message1 == vectors.bytes("success", "noise_message_1"))
        #expect(handshake.prologue == vectors.bytes("success", "prologue"))
    }

    @Test("QR 指紋不是這台主機的(fingerprint_mismatch):中止,不產生 Noise 第一則")
    func mismatchAbortsBeforeNoise() throws {
        var handshake = try initiator("fingerprint_mismatch")
        let qrFingerprint = vectors.text("fingerprint_mismatch", "qr_host_fingerprint")
        #expect(vectors.text("fingerprint_mismatch", "outcome") == "app_aborted_before_noise_message_1")

        #expect(throws: RelayPairingError.hostFingerprintMismatch) {
            _ = try handshake.receive(reply: vectors.text("fingerprint_mismatch", "host_reply"), expectedHostFingerprint: qrFingerprint)
        }
        // 沒有進到 Noise:prologue 沒算、finish 無法進行。
        #expect(handshake.prologue.isEmpty)
        #expect(throws: RelayHandshakeError.handshakeFailed) {
            _ = try handshake.finish(message2: vectors.bytes("success", "noise_message_2"))
        }
    }

    @Test("回覆沒有 host_public_key:無法開始握手")
    func missingKeyCannotStart() throws {
        var handshake = try initiator("success")
        let reply = vectors.text("success", "host_reply")
        let stripped = reply.replacingOccurrences(of: #","host_public_key":"[0-9a-f]{64}""#, with: "", options: .regularExpression)
        #expect(stripped != reply)
        let fingerprint = try #require(vectors.inputs["host_fingerprint"])

        #expect(throws: RelayPairingError.hostPublicKeyMissing) {
            _ = try handshake.receive(reply: stripped, expectedHostFingerprint: fingerprint)
        }
        #expect(handshake.prologue.isEmpty)
    }

    @Test("host_public_key 不是 64 位小寫 hex(大寫、太短、非 hex):擋下")
    func invalidKeyIsRejected() throws {
        let reply = vectors.text("success", "host_reply")
        let fingerprint = try #require(vectors.inputs["host_fingerprint"])
        let key = try #require(vectors.inputs["host_static_public"])
        let bad = [key.uppercased(), String(key.dropLast(2)), String(key.dropLast(2)) + "zz"]
        for value in bad {
            var handshake = try initiator("success")
            let tampered = reply.replacingOccurrences(of: key, with: value)
            #expect(tampered != reply)

            #expect(throws: RelayPairingError.hostPublicKeyInvalid) {
                _ = try handshake.receive(reply: tampered, expectedHostFingerprint: fingerprint)
            }
            #expect(handshake.prologue.isEmpty)
        }
    }

    @Test("主機的明文錯誤碼照一般握手處理")
    func plaintextErrorsPassThrough() throws {
        var handshake = try RelayHandshake()
        let reply = #"{"v":1,"error":{"code":"relay_device_limit","message":"x"}}"#

        #expect(throws: RelayHandshakeError.deviceLimit) {
            _ = try handshake.receive(reply: reply, expectedHostFingerprint: String(repeating: "0", count: 64))
        }
    }
}
