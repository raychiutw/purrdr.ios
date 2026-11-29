#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 一台主機的狀態本身(#669):配對、主機服務版本門檻、更新提示、唯讀,不經畫面與連線。
@MainActor
@Suite("主機狀態(HostState,#669)")
struct HostStateTests {
    @Test("預設:已配對、沒有版本、沒有關閉的提示、不是唯讀")
    func defaults() {
        let state = HostState()
        #expect(state.isPaired)
        #expect(state.hostServiceVersion == nil)
        #expect(state.dismissedUpdate == nil)
        #expect(!state.readOnly.isReadOnly)
    }

    @Test("配對:setPaired 切換")
    func pairing() {
        let state = HostState()
        state.setPaired(false)
        #expect(!state.isPaired)
        state.setPaired(true)
        #expect(state.isPaired)
    }

    @Test("supports:還不知道版本時一律可用(送出時才說明要更新)")
    func supportsWhenVersionUnknown() {
        let state = HostState()
        for feature in HostServiceFeature.allCases { #expect(state.supports(feature), "\(feature)") }
    }

    @Test("supports:依 minimumVersion 的門檻,剛好等於門檻可用、低一版不可用")
    func supportsFollowsMinimumVersion() {
        let state = HostState()
        for feature in HostServiceFeature.allCases {
            let minimum = feature.minimumVersion
            state.setHostServiceVersion(minimum.description)
            #expect(state.supports(feature), "\(feature) @ \(minimum)")
            let below: HostServiceVersion? =
                minimum.patch > 0 ? HostServiceVersion(minimum.major, minimum.minor, minimum.patch - 1)
                : minimum.minor > 0 ? HostServiceVersion(minimum.major, minimum.minor - 1, 999) : nil
            if let below {
                state.setHostServiceVersion(below.description)
                #expect(!state.supports(feature), "\(feature) @ \(below)")
            }
        }
    }

    @Test("看不懂的版本字串:parsedHostServiceVersion 是 nil")
    func unparsableVersion() {
        let state = HostState()
        state.setHostServiceVersion("not-a-version")
        #expect(state.parsedHostServiceVersion == nil)
        state.setHostServiceVersion("0.13.1")
        #expect(state.parsedHostServiceVersion == HostServiceVersion(0, 13, 1))
    }

    @Test("更新提示:記住關閉的版本,可清掉")
    func dismissedUpdate() {
        let state = HostState()
        state.dismissUpdate("0.10.0")
        #expect(state.dismissedUpdate == "0.10.0")
        state.dismissUpdate(nil)
        #expect(state.dismissedUpdate == nil)
    }

    @Test("唯讀:送出或回答被拒就維持唯讀,輪詢讀到可寫入不解除;明確回報可解除")
    func readOnlySignals() {
        let state = HostState()
        state.readOnly.observe(.reported(true))
        #expect(state.readOnly.isReadOnly)
        state.readOnly.observe(.reported(false))
        #expect(state.readOnly.isReadOnly)
        state.readOnly.replace(isReadOnly: false)
        #expect(!state.readOnly.isReadOnly)
        state.readOnly.observe(.sendRejected)
        #expect(state.readOnly.isReadOnly)
    }

    @Test("聊天與概況頁共用同一份唯讀:概況頁讀到唯讀,聊天也唯讀;反之亦然")
    func chatSharesReadOnlyWithMember() {
        let member = HostMemberScreensTests.member()
        let route = ChatRoute(host: member.host, paneID: "w1:p1")
        let chat = member.conversation(route, sessionID: nil)
        #expect(!chat.isReadOnly)

        member.state.readOnly.observe(.reported(true))
        #expect(chat.isReadOnly)
        let later = member.conversation(ChatRoute(host: member.host, paneID: "w2:p1"), sessionID: nil)
        #expect(later.isReadOnly, "之後開的聊天也是唯讀")

        member.state.readOnly.replace(isReadOnly: false)
        #expect(!chat.isReadOnly)
    }
}
#endif
