import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 主機的 TLS 金鑰換了(purrdr.ios#1568、purrdr.host ADR-0036):說明要引導使用者重新配對。
@Suite("TLS 金鑰已更換的說明")
struct TLSKeyChangedTextTests {
    @Test("說明:金鑰已更換,請重新配對")
    func messageTellsToPairAgain() {
        #expect(HostErrorText.hostServiceMessage(.tlsKeyChanged) == "The host’s TLS key has changed. Pair again.")
    }

    @Test("新增或編輯 HTTPS 主機時的連線測試也用同一句")
    func flowMessageIsTheSame() {
        #expect(HostErrorText.hostServiceFlowMessage(.tlsKeyChanged) == HostErrorText.hostServiceMessage(.tlsKeyChanged))
    }
}
