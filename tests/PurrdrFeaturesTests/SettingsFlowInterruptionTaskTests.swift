import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import SwiftUI
import Testing

/// 設定 tab 的任務登記(#1433、#1446):登入／加入、安裝或更新主機服務、新增主機引導進行中時,打斷只進等待;流程結束才呈現。
@Suite("設定流程的任務登記")
@MainActor
struct SettingsFlowInterruptionTaskTests {
    static let studioID = UUID(uuidString: "DE300000-0000-4000-8000-0000000000C1")!
    static let request = AppInterruptionID.deviceApproval(DeviceApprovalPromptKey(host: .host(studioID), requestID: "r1"))

    static func submitRequest(to center: InterruptionCenter) {
        center.submit(request, content: InterruptionContent(kind: .expiringAnswer, summary: "Approve", view: { AnyView(EmptyView()) }, dismissed: {}))
    }

    static func attached() -> (SettingsFlow, InterruptionCenter) {
        let center = InterruptionCenter()
        let flow = SettingsFlow()
        flow.attach(center)
        return (flow, center)
    }

    @Test("登入 sheet 開著:打斷只進等待;關閉(完成、取消或失敗後關掉)才呈現")
    func signInHoldsInterruptions() {
        let (flow, center) = Self.attached()
        flow.requestSignIn()
        Self.submitRequest(to: center)
        #expect(center.presented == nil)
        #expect(center.waitingCard?.id == Self.request)

        flow.isSignInPresented = false

        #expect(center.presented == Self.request)
        #expect(!center.hasTask)
    }

    @Test("安裝或更新主機服務的 sheet 開著:打斷只進等待;做完或關閉才呈現")
    func hostServiceInstallHoldsInterruptions() {
        let (flow, center) = Self.attached()
        flow.presentHostServiceInstall(of: Self.studioID, canInstall: true)
        Self.submitRequest(to: center)
        #expect(center.presented == nil)

        flow.hostServiceInstallHost = nil

        #expect(center.presented == Self.request)
    }

    @Test("沒有安裝器時不開 sheet,也不算任務")
    func hostServiceInstallWithoutInstallerIsNoTask() {
        let (flow, center) = Self.attached()
        flow.presentHostServiceInstall(of: Self.studioID, canInstall: false)
        #expect(!center.hasTask)
    }

    @Test("新增主機引導在路徑上:打斷只進等待;完成回到根頁才呈現")
    func addHostGuideHoldsUntilFinished() {
        let (flow, center) = Self.attached()
        flow.path = [.addHost]
        Self.submitRequest(to: center)
        #expect(center.presented == nil)

        flow.path = []

        #expect(center.presented == Self.request)
    }

    @Test("匯入連結開的引導:返回上一層(取消)就結束任務")
    func importGuideEndsOnBack() {
        let (flow, center) = Self.attached()
        flow.path = [.host(.host(Self.studioID)), .importGuide(URL(string: "purrdr://host?d=x")!)]
        #expect(center.hasTask)

        flow.finishCurrentPage()

        #expect(!center.hasTask)
    }

    @Test("配對引導的 sheet 開著也是新增主機引導的任務;關閉就結束")
    func pairingGuideSheetIsATask() {
        let (flow, center) = Self.attached()
        flow.openPairing(of: Self.studioID)
        #expect(center.hasTask)

        flow.pairingHost = nil

        #expect(!center.hasTask)
    }

    @Test("登入與引導重疊:兩個都結束才呈現")
    func overlappingFlowsEndWithTheLast() {
        let (flow, center) = Self.attached()
        flow.path = [.addHost]
        flow.requestSignIn()
        Self.submitRequest(to: center)

        flow.isSignInPresented = false
        #expect(center.presented == nil)

        flow.path = []
        #expect(center.presented == Self.request)
    }

    @Test("離開設定 tab:引導留在路徑上但不再算任務,sheet 收起;回來時引導再算任務")
    func leavingSettingsTabEndsTasks() {
        let (flow, center) = Self.attached()
        flow.path = [.addHost]
        flow.requestSignIn()

        flow.tabSelectionChanged(false)

        #expect(!center.hasTask)
        #expect(flow.path == [.addHost])
        #expect(!flow.isSignInPresented)

        flow.tabSelectionChanged(true)

        #expect(center.hasTask)
    }

    @Test("接上仲裁時已在進行的流程立刻登記")
    func attachingRegistersFlowsAlreadyInProgress() {
        let center = InterruptionCenter()
        let flow = SettingsFlow()
        flow.requestSignIn()

        flow.attach(center)

        #expect(center.hasTask)
        flow.isSignInPresented = false
        #expect(!center.hasTask)
    }

    @Test("重複接上同一個仲裁不會重複登記")
    func attachingTwiceRegistersOnce() {
        let (flow, center) = Self.attached()
        flow.requestSignIn()
        flow.attach(center)

        flow.isSignInPresented = false

        #expect(!center.hasTask)
    }
}
