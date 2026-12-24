import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 核准卡「拒絕並說明」的接線守門(#976、#975 複審小項 2、4):
/// 舊主機提示的連結真的能開到那台主機的詳細頁、畫面真的用 model 的提示與連結、結束說明的字不被改掉。
@MainActor
@Suite("拒絕並說明的接線")
struct DenyReasonWiringTests {
    @Test("舊主機提示的連結是 purrdr://settings/host/<id>,TopNavigationModel 認得並開到那台主機的詳細頁")
    func hostSettingsLinkOpensThatHost() throws {
        let id = UUID()
        let url = try #require(TopNavigationModel.settingsURL(for: .host(id)))
        #expect(url.absoluteString == "purrdr://settings/host/\(id.uuidString)")

        let navigation = TopNavigationModel()
        #expect(navigation.open(url))
        #expect(navigation.pendingSettingsHost == id)
        #expect(navigation.tab == .settings)
    }

    @Test("Demo 主機沒有詳細頁,沒有連結")
    func demoHasNoLink() {
        #expect(TopNavigationModel.settingsURL(for: .demo) == nil)
    }

    @Test("畫面用 model 的提示與連結,主機成員把主機頁連結交給請求 model")
    func viewsAndMemberUseTheModelHooks() throws {
        let card = try SourceScan.file("AgentRequestCardViews.swift")
        #expect(card.contains("showsDenyReasonUpdateHint"), "核准卡沒有用 showsDenyReasonUpdateHint")
        #expect(card.contains("denyReasonUpdateLink"), "核准卡沒有用 denyReasonUpdateLink")
        #expect(card.contains(#""approval.denyReason.updateHint""#))
        #expect(card.contains(#""approval.denyReason.updateLink""#))
        let member = try SourceScan.file("HostMember.swift")
        #expect(member.contains("hostSettingsURL: TopNavigationModel.settingsURL(for: host)"), "主機成員沒有把主機頁連結交給 AgentRequestsModel")
        let composer = try SourceScan.file("ComposerView.swift")
        #expect(composer.contains("model.sendsAsDenyReason"), "輸入列沒有用 sendsAsDenyReason 顯示說明")
        #expect(composer.contains("model.cancelDenyReason()"), "輸入列說明沒有接取消")
    }

    @Test("核准卡結束說明:已回答的收掉沒有說明,說明沒送到等有專屬文字")
    func resolutionTexts() {
        #expect(ApprovalResolutionText.text(for: .answered) == nil)
        #expect(ApprovalResolutionText.text(for: .answeredOnTerminal) == nil)
        #expect(ApprovalResolutionText.text(for: .deniedReasonNotDelivered) == "Denied, but your note didn’t reach the agent.")
        #expect(ApprovalResolutionText.text(for: .timedOut) == "Timed out. Check the terminal to see what happened.")
        // 其他來源的聊天沒有終端機:請使用者到那個工具看。
        #expect(ApprovalResolutionText.text(for: .timedOut, at: "Nimbus") == "Timed out. Check Nimbus to see what happened.")
        #expect(ApprovalResolutionText.text(for: .unconfirmed, at: "Nimbus") == "Couldn’t confirm the answer. Check it in Nimbus.")
    }
}
