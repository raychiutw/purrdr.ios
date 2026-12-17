import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 舊版主機(沒宣告 `delegation_info`)的委派卡提示:只看主機宣告的能力,不看結果文字。
@MainActor
@Suite("對話:委派資訊的能力判斷")
struct ConversationDelegationInfoSupportTests {
    private func model(advertising features: Set<HostServiceFeature>?) async -> ConversationModel {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures(features)
        return ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "w1:p1",
            knownSessionID: nil, cache: InMemoryConversationCache(), clock: ConversationClock(now: { Date(timeIntervalSince1970: 0) }))
    }

    @Test("主機明確沒宣告 delegation_info:提示更新", arguments: [Set<HostServiceFeature>(), [.pagedToolOutput]])
    func hostWithoutTheCapabilityLacksInfo(_ features: Set<HostServiceFeature>) async {
        let model = await model(advertising: features)
        await model.refreshDelegationInfoSupport()
        #expect(model.hostLacksDelegationInfo)
    }

    @Test("主機宣告了:不提示(結果看不懂時也不加這行,只記診斷)")
    func advertisedHostDoesNotLackInfo() async {
        let model = await model(advertising: [.delegationInfo])
        await model.refreshDelegationInfoSupport()
        #expect(!model.hostLacksDelegationInfo)
    }

    @Test("不知道主機宣告了什麼(連不上):不提示")
    func unknownCapabilityDoesNotPrompt() async {
        let model = await model(advertising: nil)
        await model.refreshDelegationInfoSupport()
        #expect(!model.hostLacksDelegationInfo)
    }
}
