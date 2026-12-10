import Foundation
import PurrdrAgentFeatures
import PurrdrCore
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
        flow.path = [.host(.host(Self.studioID)), .agents(.host(Self.studioID))]
        #expect(flow.browsingHost == .host(Self.studioID))
    }

    @Test("沒有推入主機頁時沒有瀏覽中的主機")
    func noBrowsingHostAtRoot() {
        let flow = SettingsFlow()
        #expect(flow.browsingHost == nil)
        flow.path = [.addHost]
        #expect(flow.browsingHost == nil)
    }

    @Test("從主機服務通知(#293、#1146):換掉原本推入的畫面，留那台主機的詳細頁與它的主機服務子頁")
    func openingHostServiceFromNotificationReplacesPath() {
        let flow = SettingsFlow()
        flow.path = [.addHost]

        flow.openHostService(of: Self.studioID)

        #expect(flow.path == [.host(.host(Self.studioID)), .hostService(Self.studioID)])
        flow.finishCurrentPage()
        #expect(flow.path == [.host(.host(Self.studioID))], "返回回到主機詳細頁,不是設定根頁")
    }

    @Test("從用量頁或聊天用量面板開某台主機的 Agent 頁(#1267):[主機詳細頁, Agent],返回回主機頁,深度 3")
    func openingAgentsReplacesPathWithHostThenAgents() {
        let flow = SettingsFlow()
        flow.path = [.allUsage]

        flow.openAgents(of: Self.studioID)

        #expect(flow.path == [.host(.host(Self.studioID)), .agents(.host(Self.studioID))])
        #expect(flow.path.count + 1 <= 3)
        flow.finishCurrentPage()
        #expect(flow.path == [.host(.host(Self.studioID))])
    }

    @Test("新增主機引導最後一頁點「Pair This Host First」:路徑換成那台主機的詳細頁,配對引導是 sheet")
    func pairingFromGuideReplacesPath() {
        let flow = SettingsFlow()
        flow.path = [.addHost]

        flow.openPairing(of: Self.studioID)

        #expect(flow.path == [.host(.host(Self.studioID))])
        #expect(flow.pairingHost == Self.studioID)
    }

    @Test("連線設定儲存後退回上一層:回到那台主機的詳細頁,不是設定根頁(F1)")
    func finishingConnectionSettingsReturnsToHost() {
        let flow = SettingsFlow()
        flow.path = [.host(.host(Self.studioID)), .hostService(Self.studioID)]

        flow.finishCurrentPage()

        #expect(flow.path == [.host(.host(Self.studioID))])
    }

    @Test("配對是 sheet:從通知子頁開、結束後路徑不動,回通知子頁(F1、#1266)")
    func pairingSheetLeavesPathAlone() {
        let flow = SettingsFlow()
        let host = HostSelection.host(Self.studioID)
        flow.path = [.host(host), .notifications(host)]

        flow.openPairing(of: Self.studioID)
        #expect(flow.pairingHost == Self.studioID)
        #expect(flow.path == [.host(host), .notifications(host)])

        flow.pairingHost = nil  // 配對完成或使用者關閉 sheet
        #expect(flow.path == [.host(host), .notifications(host)])
    }

    @Test("沒有上一層時退回只是回根頁,不會崩")
    func finishingAtRootIsHarmless() {
        let flow = SettingsFlow()
        flow.finishCurrentPage()
        #expect(flow.path.isEmpty)
    }

    @Test("主機被移除後:該主機的子頁連同它之後的畫面一起退回,留下之前的頁(F9)")
    func missingHostPagesArePruned() {
        let flow = SettingsFlow()
        let host = HostSelection.host(Self.studioID)
        let other = UUID(uuidString: "6F1C2B3A-0000-4000-8000-000000000009")!
        flow.path = [.host(.host(other)), .host(host), .agents(host), .hostService(Self.studioID)]

        flow.pruneMissingHosts(existing: [other])

        #expect(flow.path == [.host(.host(other))])
    }

    @Test("範例主機與沒有主機的頁不受影響")
    func pruneKeepsDemoAndHostlessPages() {
        let flow = SettingsFlow()
        flow.path = [.host(.demo), .agents(.demo), .allUsage]

        flow.pruneMissingHosts(existing: [])

        #expect(flow.path == [.host(.demo), .agents(.demo), .allUsage])
    }

    @Test("取不到 model 的目的頁:共用說明頁,不再有空白頁(F9)")
    func destinationsShareUnavailableState() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains("SettingsPageUnavailable"))
        #expect(tab.contains("pruneMissingHosts"))
    }

    @Test("SettingsRoute 不留沒有生產讀取的 parent 與 title(F6)")
    func routeHasNoUnusedParentOrTitle() throws {
        let route = try SourceScan.file("SettingsRoute.swift")
        #expect(!route.contains("var parent:"))
        #expect(!route.contains("var title:"))
        #expect(!route.contains("SettingsRouteTitle"))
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

    // MARK: - 帳號(#852)

    @Test("已登入點帳號卡:換成只有帳號頁的路徑")
    func openingAccountReplacesPath() {
        let flow = SettingsFlow()
        flow.path = [.addHost]

        flow.openAccount(signedOut: false)

        #expect(flow.path == [.account])
        #expect(!flow.isSignInPresented)
    }

    @Test("沒登入點帳號卡:開登入 sheet,路徑不動(帳號頁只有已登入版)")
    func signedOutAccountOpensSheet() {
        let flow = SettingsFlow()
        flow.path = [.liveActivity]

        flow.openAccount(signedOut: true)

        #expect(flow.isSignInPresented)
        #expect(flow.path == [.liveActivity])
    }

    @Test("需要登入(主機頁的通知、主機同步):開 sheet、不推第 4 層;登入完成關 sheet 後仍在原頁")
    func signInIsSheetAndReturnsToOrigin() {
        let flow = SettingsFlow()
        let origin: [SettingsRoute] = [.host(.host(Self.studioID)), .notifications(.host(Self.studioID))]
        flow.path = origin

        flow.requestSignIn()
        #expect(flow.isSignInPresented)
        #expect(flow.path == origin)

        flow.isSignInPresented = false  // sheet 完成或使用者關閉
        #expect(flow.path == origin)
    }

    @Test("從設定根頁需要登入:同樣是 sheet,路徑維持根頁")
    func signInFromRootKeepsRoot() {
        let flow = SettingsFlow()

        flow.requestSignIn()

        #expect(flow.isSignInPresented)
        #expect(flow.path.isEmpty)
    }

    @Test("purrdr://plus:已登入是 [帳號, Plus],返回依序是帳號、設定根頁(ADR-0030)")
    func openPlusWhenSignedInStacksAccountThenPlus() {
        let flow = SettingsFlow()
        flow.path = [.liveActivity]

        flow.openPlus(signedOut: false)

        #expect(flow.path == [.account, .plus])
        flow.path.removeLast()
        #expect(flow.path == [.account])
        flow.path.removeLast()
        #expect(flow.path.isEmpty)
    }

    @Test("purrdr://plus 沒登入:沒有帳號頁,只有 Plus 頁")
    func openPlusWhenSignedOutIsPlusOnly() {
        let flow = SettingsFlow()

        flow.openPlus(signedOut: true)

        #expect(flow.path == [.plus])
        #expect(!flow.isSignInPresented)
    }

    @Test("登出:帳號頁從路徑拿掉,其他頁留著")
    func signedOutRemovesAccountPage() {
        let flow = SettingsFlow()
        flow.path = [.account, .plus]

        flow.accountSignedOut()

        #expect(flow.path == [.plus])
    }

    @Test("在帳號頁開通 Purrdr Plus 後:收起 Purrdr Plus 頁回帳號頁;不在 Purrdr Plus 頁時不動")
    func plusActivatedPopsPlusPage() {
        let flow = SettingsFlow()
        flow.path = [.account, .plus]
        flow.plusActivated()
        #expect(flow.path == [.account])

        flow.path = [.account, .pushDevices]
        flow.plusActivated()
        #expect(flow.path == [.account, .pushDevices])
    }

    @Test("登入 sheet 開著時開通 Plus:不收底下的 Plus 頁")
    func plusActivatedIgnoredWhileSignInSheetOpen() {
        let flow = SettingsFlow()
        flow.path = [.account, .plus]
        flow.requestSignIn()

        flow.plusActivated()

        #expect(flow.path == [.account, .plus])
    }

    @Test("分享是 sheet:開啟只記下主機、路徑不動;關閉後仍在原頁(#1266)")
    func shareIsSheetNotPushed() {
        let flow = SettingsFlow()
        flow.path = [.host(.host(Self.studioID))]

        flow.openShare(of: Self.studioID)

        #expect(flow.sharingHost == Self.studioID)
        #expect(flow.path == [.host(.host(Self.studioID))])
        flow.sharingHost = nil
        #expect(flow.path == [.host(.host(Self.studioID))])
    }

    @Test("外部導覽(深層連結、推播、離開設定 tab)先收起登入 Shell 與分享、配對的 sheet(#1266)")
    func closeModalsClosesEverythingPresented() {
        let flow = SettingsFlow()
        flow.openLoginShell(.host(Self.studioID))
        flow.openShare(of: Self.studioID)
        flow.openPairing(of: Self.studioID)

        flow.closeModals()

        #expect(flow.loginShell == nil)
        #expect(flow.sharingHost == nil)
        #expect(flow.pairingHost == nil)
    }

    @Test("外部連結換路徑時一併收起 sheet;引導進行中先問,同意後才收")
    func externalImportClosesPresentedSheets() {
        let flow = SettingsFlow()
        flow.openShare(of: Self.studioID)
        flow.openLoginShell(.host(Self.studioID))

        flow.openExternalImport([.importFailed])

        #expect(flow.path == [.importFailed])
        #expect(flow.sharingHost == nil)
        #expect(flow.loginShell == nil)
    }

    @Test("主機被移除:那台主機的分享與配對 sheet 一併關閉,別台不受影響")
    func pruningClosesSheetsOfMissingHosts() {
        let flow = SettingsFlow()
        flow.openShare(of: Self.studioID)
        flow.openPairing(of: Self.studioID)

        flow.pruneMissingHosts(existing: [UUID()])

        #expect(flow.sharingHost == nil)
        #expect(flow.pairingHost == nil)

        flow.openShare(of: Self.studioID)
        flow.pruneMissingHosts(existing: [Self.studioID])
        #expect(flow.sharingHost == Self.studioID)
    }

    @Test("帳號頁在路徑上才算:用來決定離開帳號頁時重設沒登入流程")
    func showsAccountReflectsPath() {
        let flow = SettingsFlow()
        #expect(!flow.isOnAccount)
        flow.path = [.host(.host(Self.studioID)), .account]
        #expect(flow.isOnAccount)
        flow.path = [.host(.host(Self.studioID))]
        #expect(!flow.isOnAccount)
    }

    /// 舊行為(冷啟動 hasPlus 由 false 變 true 就收)會讓前兩條紅:沒做過購買卻收回。
    private func settle(_ tracker: inout PlusActivationTracker, path: [SettingsRoute], from: Bool, to: Bool) -> [SettingsRoute] {
        let flow = SettingsFlow()
        flow.path = path
        if tracker.hasPlusChanged(from: from, to: to) { flow.plusActivated() }
        return flow.path
    }

    @Test("冷啟動深層連結:沒做過購買,hasPlus 讀回 false 變 true,不收回剛開的 Plus 頁")
    func coldStartRestoreKeepsPlusPage() {
        var tracker = PlusActivationTracker()
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account, .plus])
    }

    @Test("沒做過購買時 isWorking 一直是 false:讀回訂閱仍不收回")
    func idleWorkChangeDoesNotArm() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: false, hasPlus: false)
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account, .plus])
    }

    @Test("購買流程後:isWorking 看過,hasPlus 轉真,收回 Plus 頁")
    func purchaseThenActivationPops() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: false)
        tracker.workChanged(isWorking: true, hasPlus: false)
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account])
    }

    @Test("恢復購買與購買相同:isWorking 看過後 hasPlus 轉真就收回")
    func restoreThenActivationPops() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: false)
        tracker.workChanged(isWorking: false, hasPlus: true)
        #expect(tracker.workSeen)
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account])
    }

    @Test("做完事 hasPlus 仍 false(購買失敗、取消、恢復不到):重設,之後讀回訂閱不收回")
    func failedWorkResetsSeen() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: false)
        tracker.workChanged(isWorking: false, hasPlus: false)
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account, .plus])
    }

    @Test("path 不在 Plus 頁時不動(即使做過購買)")
    func notOnPlusPageStays() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: false)
        #expect(settle(&tracker, path: [.account, .pushDevices], from: false, to: true) == [.account, .pushDevices])
    }

    @Test("hasPlus 沒變、或由 true 變 false:不收回,且重設")
    func unchangedOrLostDoesNotPop() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: true)
        #expect(settle(&tracker, path: [.account, .plus], from: true, to: true) == [.account, .plus])
        tracker.workChanged(isWorking: true, hasPlus: true)
        #expect(settle(&tracker, path: [.account, .plus], from: true, to: false) == [.account, .plus])
        #expect(tracker.workSeen == false)
    }

    @Test("收回後重設:下一次 false 變 true(例如之後又讀回)不再收")
    func resetsAfterActivation() {
        var tracker = PlusActivationTracker()
        tracker.workChanged(isWorking: true, hasPlus: false)
        _ = settle(&tracker, path: [.account, .plus], from: false, to: true)
        #expect(settle(&tracker, path: [.account, .plus], from: false, to: true) == [.account, .plus])
    }
}
