import Foundation
@testable import PurrdrFeatures
import Testing

/// 設定 tab 的導覽與刪除確認(#235、#851;HIG 盤點 2.1、2.2)。
@MainActor
@Suite("設定 tab 的導覽與刪除確認")
struct SettingsFlowTests {
    static let studioID = UUID(uuidString: "6F1C2B3A-0000-4000-8000-000000000001")!

    @Test("點主機清單的一列:推入那台主機的詳細頁,瀏覽中的主機是它")
    func openingHostPushesDetail() {
        let flow = SettingsFlow()

        flow.openHost(.host(Self.studioID))

        #expect(flow.path == [.host(.host(Self.studioID))])
        #expect(flow.browsingHost == .host(Self.studioID))
    }

    @Test("推入 Agent 頁時瀏覽中的主機仍是那台主機")
    func browsingHostInsideAgentPage() {
        let flow = SettingsFlow()
        flow.path = [.host(.host(Self.studioID)), .agents(.host(Self.studioID)), .agent(.host(Self.studioID), .codex)]
        #expect(flow.browsingHost == .host(Self.studioID))
    }

    @Test("沒有推入主機頁時沒有瀏覽中的主機")
    func noBrowsingHostAtRoot() {
        let flow = SettingsFlow()
        #expect(flow.browsingHost == nil)
        flow.path = [.addHost]
        #expect(flow.browsingHost == nil)
    }

    @Test("從通知開主機編輯頁(#293):換掉原本推入的畫面，留那台主機的詳細頁與它的連線設定")
    func openingEditorFromNotificationReplacesPath() {
        let flow = SettingsFlow()
        flow.path = [.addHost]

        flow.openEditor(of: Self.studioID)

        #expect(flow.path == [.host(.host(Self.studioID)), .connectionSettings(Self.studioID)])
    }

    @Test("新增主機引導最後一頁點「Pair This Host First」:換成那台主機的配對引導")
    func pairingFromGuideReplacesPath() {
        let flow = SettingsFlow()
        flow.path = [.addHost]

        flow.openPairing(of: Self.studioID)

        #expect(flow.path == [.host(.host(Self.studioID)), .pairGuide(Self.studioID)])
    }

    @Test("刪除先跳確認：要求刪除不會刪，確認後才刪那台並收起確認")
    func deletionWaitsForConfirmation() async throws {
        let flow = SettingsFlow()
        var deleted: [UUID] = []

        flow.requestDeletion(of: Self.studioID, name: "Studio Mac")

        #expect(deleted.isEmpty)
        let request = try #require(flow.pendingDeletion)
        #expect(request == HostDeletionRequest(id: Self.studioID, name: "Studio Mac"))

        try await flow.confirmDeletion(of: request) { deleted.append($0) }

        #expect(deleted == [Self.studioID])
        #expect(flow.pendingDeletion == nil)
    }

    @Test("按下確認時系統先收起對話框(清掉等確認的刪除):仍刪掉按下時那台")
    func confirmingAfterDialogDismissedStillDeletes() async throws {
        let flow = SettingsFlow()
        var deleted: [UUID] = []
        flow.requestDeletion(of: Self.studioID, name: "Studio Mac")
        let request = try #require(flow.pendingDeletion)

        flow.cancelDeletion()
        try await flow.confirmDeletion(of: request) { deleted.append($0) }

        #expect(deleted == [Self.studioID])
        #expect(flow.pendingDeletion == nil)
    }

    @Test("取消刪除：收起確認，不留等確認的刪除")
    func cancelKeepsHost() {
        let flow = SettingsFlow()
        flow.requestDeletion(of: Self.studioID, name: "Studio Mac")

        flow.cancelDeletion()

        #expect(flow.pendingDeletion == nil)
    }
}
