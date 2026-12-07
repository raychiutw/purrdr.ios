import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 後台還沒給中繼網址時(#1047):畫面上的說明是白話、一句話,不出現技術名詞。
@Suite("中繼模式:拿不到中繼網址的說明")
struct RelayEndpointTextTests {
    @Test("後台還沒開通中繼網址:給白話說明")
    func notProvisionedHasPlainText() {
        let text = HostErrorText.message(for: RelayEndpointError.notProvisioned, connection: .relay)

        #expect(text == "Relay Mode isn’t ready yet. Please try again later.")
    }
}
