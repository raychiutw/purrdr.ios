import Foundation
import PurrdrCore
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 中繼主機不提供登入 Shell(GLOSSARY、中繼設定畫面都這樣寫):不論主機宣告什麼能力,app 端一律不列入口。
@MainActor
@Suite("中繼模式:沒有登入 Shell")
struct RelayLoginShellTests {
    static func relayModel() -> (HostsModel, HostConfiguration) {
        let host = HostEditorRelayTests.relayHost()
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        return (model, host)
    }

    @Test("挑選鈕:能力還沒讀到時也不列中繼主機")
    func pickerDoesNotOfferRelayBeforeFactsKnown() {
        let (model, host) = Self.relayModel()

        #expect(model.offersLoginShell(host) == false)
    }

    @Test("總頁:主機即使宣告有 login_shell,中繼主機也不顯示登入 Shell")
    func overviewHidesLoginShellEvenWhenAdvertised() {
        let host = HostEditorRelayTests.relayHost()
        let state = HostState()
        state.setHasLoginShell(true)

        #expect(HostsModel.showsLoginShell(host, isReady: true, state: state) == false)
    }
}
