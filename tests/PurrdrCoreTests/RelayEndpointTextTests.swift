import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 主機沒有記中繼服務網址時(舊設定):畫面上的說明是白話、一句話,不出現技術名詞。
@Suite("中繼模式:拿不到中繼網址的說明")
struct RelayEndpointTextTests {
    @Test("沒有中繼服務網址:給白話說明")
    func notConfiguredHasPlainText() {
        let text = HostErrorText.message(for: RelayEndpointError.notConfigured, connection: .relay)

        #expect(text == "Relay Mode needs to be set up on this host again.")
    }
}
