import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import SwiftUI
import Testing

/// 任務期間的打斷(#1433、#1443):只進等待、底部「有事等你」卡片、點了才打開;頁面 sheet 的任務負責在自己上面呈現。
@Suite("任務期間的打斷")
@MainActor
struct InterruptionTaskTests {
    static let studio = HostSelection.host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000B1")!)

    static func request(_ id: String) -> AppInterruptionID {
        .deviceApproval(DeviceApprovalPromptKey(host: studio, requestID: id))
    }

    static func content(_ kind: InterruptionPriority, _ summary: String) -> InterruptionContent {
        InterruptionContent(kind: kind, summary: summary, view: { AnyView(EmptyView()) }, dismissed: {})
    }

    @Test("沒有任務:直接呈現,沒有卡片")
    func noTaskPresentsWithoutCard() {
        let center = InterruptionCenter()
        center.submit(Self.request("a"), content: Self.content(.expiringAnswer, "A"))
        #expect(center.presented == Self.request("a"))
        #expect(center.waitingCard == nil)
    }

    @Test("任務期間:不呈現,卡片是最優先那一個的摘要與數量")
    func taskShowsCardWithFirstSummaryAndCount() {
        let center = InterruptionCenter()
        center.beginTask(InterruptionTask("add"), hosting: true)
        center.submit(.deviceApprovalEnded(Self.studio), content: Self.content(.notice, "Ended"))
        center.submit(Self.request("a"), content: Self.content(.expiringAnswer, "A"))
        #expect(center.presented == nil)
        #expect(center.waitingCard == InterruptionCenter.WaitingCard(id: Self.request("a"), summary: "A", count: 2))
    }

    @Test("點卡片:打開那一個,任務不受影響、卡片收起")
    func openingFromCardKeepsTask() {
        let center = InterruptionCenter()
        center.beginTask(InterruptionTask("add"), hosting: true)
        center.submit(Self.request("a"), content: Self.content(.expiringAnswer, "A"))
        center.open(Self.request("a"))
        #expect(center.presented == Self.request("a"))
        #expect(center.hasTask)
        #expect(center.waitingCard == nil)
        #expect(center.host == InterruptionTask("add"))
    }

    @Test("處理掉打開的那一個:任務還在,下一個回到卡片")
    func resolvingOpenedReturnsToCard() {
        let center = InterruptionCenter()
        center.beginTask(InterruptionTask("add"), hosting: true)
        center.submit(Self.request("a"), content: Self.content(.expiringAnswer, "A"))
        center.submit(Self.request("b"), content: Self.content(.expiringAnswer, "B"))
        center.open(Self.request("a"))
        center.resolve(Self.request("a"))
        #expect(center.presented == nil)
        #expect(center.waitingCard == InterruptionCenter.WaitingCard(id: Self.request("b"), summary: "B", count: 1))
    }

    @Test("多個任務重疊:最後一個結束才呈現")
    func overlappingTasksEndWithTheLast() {
        let center = InterruptionCenter()
        center.beginTask(InterruptionTask("sheet"), hosting: true)
        center.beginTask(InterruptionTask("flow"))
        center.submit(Self.request("a"), content: Self.content(.expiringAnswer, "A"))
        center.endTask(InterruptionTask("sheet"))
        #expect(center.presented == nil)
        #expect(center.waitingCard?.id == Self.request("a"))
        center.endTask(InterruptionTask("flow"))
        #expect(center.presented == Self.request("a"))
        #expect(center.waitingCard == nil)
    }

    @Test("在哪裡呈現:最後開始、還沒結束的頁面 sheet 任務;都沒有就是最上層")
    func hostIsTheLatestHostingTask() {
        let center = InterruptionCenter()
        #expect(center.host == nil)
        center.beginTask(InterruptionTask("outer"), hosting: true)
        center.beginTask(InterruptionTask("model"))
        center.beginTask(InterruptionTask("inner"), hosting: true)
        #expect(center.host == InterruptionTask("inner"))
        center.endTask(InterruptionTask("inner"))
        #expect(center.host == InterruptionTask("outer"))
        center.endTask(InterruptionTask("outer"))
        #expect(center.host == nil)
    }
}
