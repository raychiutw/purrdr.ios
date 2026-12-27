import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import SwiftUI
import Testing

@Suite("根層提示經打斷仲裁")
@MainActor
struct RootPromptInterruptionsTests {
    static let pendingAddition = PendingHostMerge(keptID: UUID(), keptName: "Studio", addedID: UUID(), addedName: "Studio HTTPS")
    static let leftBehind = DeviceKeyLeftBehind(hostName: "Build Box", command: "remove-key")

    final class Recorder {
        var calls: [String] = []
    }

    static func actions(_ recorder: Recorder) -> RootPromptActions {
        RootPromptActions(
            startDemo: { recorder.calls.append("demo") },
            addHost: { recorder.calls.append("addHost") },
            rate: { recorder.calls.append("rate") },
            closeWelcome: { recorder.calls.append("closeWelcome") },
            confirmAddAsConnectionMethod: { recorder.calls.append("confirmAddAsConnectionMethod") },
            declineAddAsConnectionMethod: { recorder.calls.append("declineAddAsConnectionMethod") },
            copyLeftBehindCommand: { recorder.calls.append("copy:\($0)") },
            dismissLeftBehind: { recorder.calls.append("dismissLeftBehind") },
            dismissPushedChatGone: { recorder.calls.append("dismissPushedChatGone") })
    }

    static func show(
        _ center: InterruptionCenter, welcome: Bool = false, addAsConnectionMethod: PendingHostMerge? = nil, leftBehind: DeviceKeyLeftBehind? = nil,
        recorder: Recorder = Recorder()
    ) {
        let state = RootPromptState(welcome: welcome, addAsConnectionMethod: addAsConnectionMethod, addAsConnectionMethodError: nil, leftBehind: leftBehind)
        center.reconcile(RootPrompts.interruptions(state, actions: actions(recorder), center: center), owned: \.isRootPrompt)
    }

    static func button(_ identifier: String, of id: AppInterruptionID, in center: InterruptionCenter) -> InterruptionAlert.Action? {
        center.content(for: id)?.alert?.actions.first { $0.identifier == identifier }
    }

    @Test("加為連線方式與公鑰留在主機上同時發生:先問要做決定的,按下就換下一個(不吞掉)")
    func addAsConnectionMethodThenLeftBehindInOrder() throws {
        let center = InterruptionCenter()
        let recorder = Recorder()
        Self.show(center, addAsConnectionMethod: Self.pendingAddition, leftBehind: Self.leftBehind, recorder: recorder)
        #expect(center.presented == .addAsConnectionMethod)
        #expect(center.waiting.map(\.id) == [.deviceKeyLeftBehind])

        try #require(Self.button("hosts.merge.decline", of: .addAsConnectionMethod, in: center)).perform()
        #expect(recorder.calls == ["declineAddAsConnectionMethod"])
        #expect(center.presented == .deviceKeyLeftBehind, "按下的當下就換下一個,不等主人的狀態回來")

        try #require(Self.button("hosts.deviceKeyLeftBehind.copy", of: .deviceKeyLeftBehind, in: center)).perform()
        #expect(recorder.calls == ["declineAddAsConnectionMethod", "copy:remove-key", "dismissLeftBehind"])
        #expect(center.presented == nil)
    }

    @Test("確認加為連線方式:按下立刻收起;失敗後提問回來")
    func confirmResolvesAndFailureComesBack() throws {
        let center = InterruptionCenter()
        let recorder = Recorder()
        Self.show(center, addAsConnectionMethod: Self.pendingAddition, recorder: recorder)
        try #require(Self.button("hosts.merge.confirm", of: .addAsConnectionMethod, in: center)).perform()
        #expect(recorder.calls == ["confirmAddAsConnectionMethod"])
        #expect(center.presented == nil)

        Self.show(center, recorder: recorder)
        Self.show(center, addAsConnectionMethod: Self.pendingAddition, recorder: recorder)
        #expect(center.presented == .addAsConnectionMethod)
    }

    @Test("加為連線方式不能被系統收起當成決定:收起回報不清掉提問")
    func systemDismissIsNotADecision() {
        let center = InterruptionCenter()
        let recorder = Recorder()
        Self.show(center, addAsConnectionMethod: Self.pendingAddition, recorder: recorder)
        center.dismissedByUser(.addAsConnectionMethod, from: nil)
        #expect(recorder.calls.isEmpty)
        #expect(center.presented == .addAsConnectionMethod)
    }

    @Test("核准請求在等時打開歡迎頁:歡迎頁排在核准請求之後,核准處理完才出現")
    func welcomeWaitsBehindApproval() {
        let center = InterruptionCenter()
        let approval = AppInterruptionID.deviceApproval(DeviceApprovalPromptKey(host: .demo, requestID: "a"))
        center.submit(approval, content: InterruptionContent(kind: .expiringAnswer, summary: "", view: { AnyView(EmptyView()) }, dismissed: {}))
        Self.show(center, welcome: true)
        #expect(center.presented == approval)
        #expect(center.waiting.map(\.id) == [.welcome])
        center.resolve(approval)
        #expect(center.presented == .welcome)
    }

    @Test("歡迎頁下滑收起:交給主人關掉歡迎頁")
    func welcomeSwipeClosesIt() {
        let center = InterruptionCenter()
        let recorder = Recorder()
        Self.show(center, welcome: true, recorder: recorder)
        center.dismissedByUser(.welcome, from: nil)
        #expect(recorder.calls == ["closeWelcome"])
        #expect(center.presented == nil)
    }

    @Test("對帳只動根層提示:核准請求不被撤回")
    func reconcileLeavesOthersAlone() {
        let center = InterruptionCenter()
        let approval = AppInterruptionID.deviceApproval(DeviceApprovalPromptKey(host: .demo, requestID: "a"))
        center.submit(approval, content: InterruptionContent(kind: .expiringAnswer, summary: "", view: { AnyView(EmptyView()) }, dismissed: {}))
        Self.show(center)
        #expect(center.presented == approval)
    }

    @Test("主機服務更新詢問:送出後由出口呈現,離開設定 tab 時撤回")
    func hostServiceUpgradeIsWithdrawnOnLeave() {
        let center = InterruptionCenter()
        let id = UUID()
        center.submit(.hostServiceUpgrade(id), content: InterruptionContent(kind: .decision, summary: "", view: { AnyView(EmptyView()) }, dismissed: {}))
        #expect(center.presented == .hostServiceUpgrade(id))
        center.withdraw(where: \.isHostServiceUpgrade)
        #expect(center.presented == nil)
    }
}
