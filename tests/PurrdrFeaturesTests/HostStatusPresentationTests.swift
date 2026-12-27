import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing
@testable import PurrdrFeatures

/// 主機頁狀態區塊只有燈號與名稱,補救動作在連線方式頁與「ADE」列(#1492)。
@Suite("主機頁狀態區塊與補救動作(#1492)")
@MainActor
struct HostStatusPresentationTests {
    static func overview(_ status: HostOverview.Status) -> HostOverview {
        HostHomeLayoutTests.overview(status: status, connection: .https)
    }

    @Test("每種狀態只有燈號與名稱", arguments: [
        (HostOverview.Status.demo, HostStatusPresentation.Indicator.accent, "Demo Host"),
        (.connecting, .progress, "Connecting…"),
        (.online, .accent, "Online"),
        (.readOnly, .accent, "Online · View Only"),
        (.offline(message: "x", lastConnected: Date()), .problem, "Can’t Reach This Host"),
        (.needsPairing, .problem, "Not Paired on This Device"),
        (.needsReconfirmation, .problem, "Check This Host Again"),
        (.herdrTooOld(version: "0.9.3"), .todo, "herdr 0.9.3 Is Too Old"),
        (.herdrNotReady(.notInstalled), .todo, "Connected · herdr Not Installed"),
        (.herdrNotReady(.notRunning), .todo, "Connected · herdr Isn’t Running"),
        (.herdrNotReady(.undetermined), .todo, "Connected · herdr Isn’t Ready"),
    ])
    func table(status: HostOverview.Status, indicator: HostStatusPresentation.Indicator, title: String) {
        let presentation = HostStatusPresentation(Self.overview(status))
        #expect(presentation.indicator == indicator)
        #expect(presentation.title == title)
    }

    @Test("備援中:線上的名稱是「Online · Failed Over」,主機頁與清單列同一份;手動指定與其他狀態不變")
    func failedOverTitle() {
        var overview = Self.overview(.online)
        overview.failoverNote = .init(kind: .failedOver, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        #expect(HostStatusPresentation(overview).title == "Online · Failed Over")
        #expect(HostStatusPresentation(overview).indicator == .accent)
        overview.failoverNote = .init(kind: .manual, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        #expect(HostStatusPresentation(overview).title == "Online")
        overview.failoverNote = nil
        #expect(HostStatusPresentation(overview).title == "Online")
        // 備援中但還沒連上、離線:不寫「線上」
        for status in [HostOverview.Status.connecting, .offline(message: "x", lastConnected: nil), .needsPairing] {
            var o = Self.overview(status)
            o.failoverNote = .init(kind: .failedOver, currentName: "a", preferredName: "b", notices: [])
            let expected = HostStatusPresentation(Self.overview(status))
            #expect(HostStatusPresentation(o).title == expected.title)
            #expect(HostStatusPresentation(o).indicator == expected.indicator)
        }
    }

    @Test("唯讀且備援中:「Online · Failed Over · View Only」(使用者決定);唯讀加手動指定、沒備援都維持唯讀")
    func failedOverReadOnlyTitle() {
        var overview = Self.overview(.readOnly)
        overview.failoverNote = .init(kind: .failedOver, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        #expect(HostStatusPresentation(overview).title == "Online · Failed Over · View Only")
        #expect(HostStatusPresentation(overview).indicator == .accent)
        overview.failoverNote = .init(kind: .manual, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        #expect(HostStatusPresentation(overview).title == "Online · View Only")
        overview.failoverNote = nil
        #expect(HostStatusPresentation(overview).title == "Online · View Only")
    }

    @Test("連線方式頁:需要配對與需要重新確認有各自的處理入口,其他狀態沒有")
    func attentionActions() {
        #expect(ConnectionAttention(Self.overview(.needsPairing)).action == .enterPairingCode)
        #expect(ConnectionAttention(Self.overview(.needsReconfirmation)).action == .checkHost)
        for status in [HostOverview.Status.online, .connecting, .readOnly, .herdrTooOld(version: "0.9.3")] {
            #expect(ConnectionAttention(Self.overview(status)).isEmpty, "\(status) 不該有處理入口")
        }
    }

    @Test("離線:有診斷才顯示「找出原因」")
    func attentionDiagnosis() {
        var offline = Self.overview(.offline(message: "x", lastConnected: nil))
        #expect(ConnectionAttention(offline).showsDiagnosis == false)
        offline.offlineDiagnosis = ConnectionDiagnosis(method: .https, host: nil, error: HostServiceError.unreachable)
        #expect(ConnectionAttention(offline).showsDiagnosis)
    }

    @Test("備援說明與「切回」只在備援中帶出")
    func attentionFailover() {
        var overview = Self.overview(.online)
        overview.failoverNote = .init(kind: .failedOver, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        let attention = ConnectionAttention(overview)
        #expect(attention.failover?.canSwitchBack == true)
        #expect(!attention.isEmpty)
        overview.failoverNote = .init(kind: .manual, currentName: "Relay Mode", preferredName: "SSH", notices: [])
        #expect(ConnectionAttention(overview).failover?.canSwitchBack == false)
    }

    @Test("主機頁「連線方式」列的提示標記:需要配對、重新確認、離線才有")
    func connectionRowMarker() {
        #expect(Self.overview(.needsPairing).connectionNeedsAttention)
        #expect(Self.overview(.needsReconfirmation).connectionNeedsAttention)
        #expect(Self.overview(.offline(message: "x", lastConnected: nil)).connectionNeedsAttention)
        for status in [HostOverview.Status.online, .connecting, .readOnly, .demo, .herdrTooOld(version: "0.9.3")] {
            #expect(!Self.overview(status).connectionNeedsAttention)
        }
    }

    @Test("herdr 太舊:ADE 列照樣顯示(位置不變)且標示要更新;其他狀態不標示")
    func adeRowWhenHerdrTooOld() {
        let old = HostHomeLayoutTests.overview(status: .herdrTooOld(version: "0.9.3"), connection: .tailscaleSSH)
        #expect(old.herdrNeedsUpdate)
        #expect(old.adeValue != nil)
        #expect(HostHomeLayout.settingsRows(for: old, content: .all).first == .ade)
        #expect(!HostHomeLayoutTests.overview().herdrNeedsUpdate)
    }
}

@Suite("更新 herdr 頁(#1492)")
@MainActor
struct HerdrUpdateModelTests {
    typealias Result = HostConnectionFlow.HerdrUpdateResult

    static func model(returning result: Result) -> HerdrUpdateModel {
        HerdrUpdateModel(version: "0.9.3", showsHostCommand: false, run: { result })
    }

    @Test("HTTPS 主機:不能由 Purrdr 更新,只給主機上的指令")
    func httpsShowsCommandOnly() {
        let model = HerdrUpdateModel(version: "0.9.3", showsHostCommand: true, run: nil)
        #expect(model.showsHostCommand)
        #expect(!model.canUpdate)
    }

    @Test("流程結果對應頁面狀態", arguments: [
        (Result.updated, HerdrUpdateModel.State.updated),
        (.notNeeded, .updated),
        (.restartRequired, .restartRequired),
    ])
    func resultsMapToState(result: Result, expected: HerdrUpdateModel.State) async {
        let model = Self.model(returning: result)
        #expect(model.canUpdate)
        await model.update()
        #expect(model.state == expected)
    }

    @Test("更新失敗:狀態帶可顯示的錯誤,可以再試一次")
    func failureKeepsError() async {
        let error = DisplayedError("Couldn’t update herdr.", category: "HerdrUpdate", code: "test")
        let model = Self.model(returning: .failed(error))
        await model.update()
        #expect(model.state == .failed(error))
        #expect(model.canUpdate)
    }
}
