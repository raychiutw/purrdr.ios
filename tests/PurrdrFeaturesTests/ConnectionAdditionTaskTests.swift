import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI
import Testing

@testable import PurrdrFeatures

/// 新增流程向打斷仲裁登記任務(#1447、#1433):開始時登記,完成、失敗、取消時結束;sheet 關掉不影響。
@MainActor
@Suite("連線方式新增流程:打斷任務")
struct ConnectionAdditionTaskTests {
    let host = HostConfiguration(name: "公司桌機", hostService: HostServiceAddress("office.tail1234.ts.net")!)
    let other = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)
    let suite = ConnectionAdditionsTests()

    static let request = AppInterruptionID.deviceApproval(
        DeviceApprovalPromptKey(host: .host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000C1")!), requestID: "ipad"))

    static func content(_ summary: String) -> InterruptionContent {
        InterruptionContent(kind: .expiringAnswer, summary: summary, view: { AnyView(EmptyView()) }, dismissed: {})
    }

    @Test("開始新增就有任務,每台主機一個;還沒開始沒有任務")
    func beginningRegistersOneTaskPerHost() throws {
        let additions = suite.makeAdditions()
        #expect(additions.interruptionTasks.isEmpty)

        _ = try #require(additions.begin(.relay, on: host))
        _ = try #require(additions.begin(.relay, on: host))
        #expect(additions.interruptionTasks.count == 1)

        _ = try #require(additions.begin(.relay, on: other))
        #expect(additions.interruptionTasks.count == 2)
    }

    @Test("取消:任務結束")
    func cancelEndsTheTask() throws {
        let additions = suite.makeAdditions()
        let addition = try #require(additions.begin(.relay, on: host))

        addition.cancel()

        #expect(additions.interruptionTasks.isEmpty)
    }

    @Test("失敗:任務結束(流程留著讓使用者看原因)")
    func failureEndsTheTask() async throws {
        let additions = suite.makeAdditions(keepsOpen: false, statuses: [.denied])
        let addition = try #require(additions.begin(.relay, on: host))

        try suite.scanQR(addition)
        await RelayPairingModelTests.waitUntil { addition.phase != .connecting }

        #expect(addition.phase == .failed(.relay(.denied)))
        #expect(additions.interruptionTasks.isEmpty)
    }

    @Test("完成:任務結束")
    func completionEndsTheTask() async throws {
        let additions = suite.makeAdditions(
            keepsOpen: false,
            statuses: [.pending(verificationCode: "482913", expiresAt: "2099-01-01T00:00:00Z"),
                       .approved(deviceToken: "relay-token", appKey: RelaySetupModelTests.appKey)])
        let addition = try #require(additions.begin(.relay, on: host))

        try suite.scanQR(addition)
        await RelayPairingModelTests.waitUntil { addition.phase == .completed }

        #expect(additions.interruptionTasks.isEmpty)
    }

    @Test("刪除主機:任務結束")
    func removingTheHostEndsTheTask() throws {
        let additions = suite.makeAdditions()
        _ = try #require(additions.begin(.relay, on: host))

        additions.hostRemoved(host.id)

        #expect(additions.interruptionTasks.isEmpty)
    }

    @Test("視窗對帳:新增期間別台裝置的請求只進等待、出現卡片;結束後才呈現")
    func centerHoldsRequestsWhileAdding() throws {
        let additions = suite.makeAdditions()
        let center = InterruptionCenter()
        let addition = try #require(additions.begin(.relay, on: host))
        center.reconcileAdditionTasks(additions.interruptionTasks)

        center.submit(Self.request, content: Self.content("示範 iPad"))

        #expect(center.presented == nil)
        #expect(center.waitingCard?.summary == "示範 iPad")
        #expect(center.host == nil)

        addition.cancel()
        center.reconcileAdditionTasks(additions.interruptionTasks)

        #expect(center.presented == Self.request)
    }

    @Test("視窗對帳不動頁面 sheet 的任務:sheet 任務還在就繼續擋")
    func reconcilingLeavesSheetTasksAlone() throws {
        let additions = suite.makeAdditions()
        let center = InterruptionCenter()
        let addition = try #require(additions.begin(.relay, on: host))
        center.reconcileAdditionTasks(additions.interruptionTasks)
        center.beginTask(InterruptionTask("sheet"), hosting: true)

        addition.cancel()
        center.reconcileAdditionTasks(additions.interruptionTasks)
        center.submit(Self.request, content: Self.content("示範 iPad"))

        #expect(center.hasTask)
        #expect(center.presented == nil)
        #expect(center.host == InterruptionTask("sheet"))
    }
}
