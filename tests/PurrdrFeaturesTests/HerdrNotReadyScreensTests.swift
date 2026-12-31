#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// herdr 還沒準備好時各畫面讀到的狀態(#1580):主機清單、主機頁、連線方式頁、聊天列表。
@MainActor
@Suite("herdr 還沒準備好:畫面狀態")
struct HerdrNotReadyScreensTests {
    nonisolated static let reasons: [HerdrUnreadiness] = [.notInstalled, .notRunning, .undetermined]

    static func overview(_ status: HostOverview.Status, readOnly: Bool = false) -> HostOverview {
        HostOverview(
            host: .host(UUID()), name: "Studio", icon: .macMini, status: status, isReadOnlyDevice: readOnly, connection: .https,
            showsHostService: true, showsLoginShell: true, hasHostSettings: true, isSaved: true)
    }

    static func title(of reason: HerdrUnreadiness) -> String {
        switch reason {
        case .notInstalled: "Connected · herdr Not Installed"
        case .notRunning: "Connected · herdr Isn’t Running"
        case .undetermined: "Connected · herdr Isn’t Ready"
        }
    }

    @Test("狀態說「已連上」,不是連不上;連線方式不加提示、也沒有「找出原因」", arguments: reasons)
    func presentedAsConnected(_ reason: HerdrUnreadiness) {
        let overview = Self.overview(.herdrNotReady(reason))

        #expect(HostStatusPresentation(overview).title == Self.title(of: reason))
        #expect(!overview.connectionNeedsAttention)
        #expect(ConnectionAttention(overview).isEmpty)
        #expect(overview.connectionBadge != nil)
    }

    @Test("「ADE」列照樣顯示,寫出缺什麼;其他連得上才有的列照舊", arguments: reasons)
    func adeRowStays(_ reason: HerdrUnreadiness) {
        let overview = Self.overview(.herdrNotReady(reason))
        let content = HostHomeContent(notificationsEntry: true, hostServiceModel: true, agentSettingsModel: true)

        #expect(overview.adeValue != nil)
        #expect(overview.needsHerdrSetup)
        #expect(!overview.herdrNeedsUpdate)
        let rows = HostHomeLayout.settingsRows(for: overview, content: content)
        #expect(rows.contains(.ade))
        #expect(rows.contains(.notifications))
        #expect(rows.contains(.fileManagement))
        #expect(!HostHomeLayout.showsAgents(overview), "啟用 Agent 要有 herdr")
    }

    @Test("四種連線方式都走同一個狀態", arguments: [
        HostConfiguration.ConnectionMethod.tailscaleSSH, .openSSH, .https, .relay,
    ])
    func everyConnectionMethod(_ method: HostConfiguration.ConnectionMethod) {
        var overview = Self.overview(.herdrNotReady(.notRunning))
        overview.connection = method

        #expect(!overview.connectionNeedsAttention)
        #expect(overview.connectionBadge != nil)
    }

    @Test("SSH 找不到 herdr:填了路徑的提示路徑可能不對,沒填的只說還沒裝", arguments: [true, false])
    func missingHerdrText(_ custom: Bool) {
        let report = HostProbeReport(operatingSystem: .linux, herdrVersion: nil, usesCustomHerdrPath: custom)

        #expect(report.missingHerdrText.contains("herdr Path") == custom)
    }

    static func source(_ connection: any HostConnection, host: HostSelection = .demo, name: String = "Studio") -> MergedAgentListModel.Source {
        let client = HerdrClient(connection: connection)
        return MergedAgentListModel.Source(
            host: host, name: name, icon: .macMini,
            list: AgentListModel(updates: HostUpdates(client: client, sleep: RecordingSleeper().sleep), host: host),
            actions: WorkspaceActionsModel(client: client, preferences: InMemoryChatPreferencesStore()))
    }

    @Test("聊天列表沒有任何聊天時說明下一步,不是「沒有 Agent」也不是讀不到")
    func chatListExplains() async {
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: HostServiceError.herdrUnavailable(.notInstalled))
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(connection)], selected: .demo)

        await model.load()

        let waiting = MergedAgentListModel.HostNotReady(host: .demo, name: "Studio", reason: .notInstalled)
        #expect(model.content(in: .chats) == .herdrNotReady(waiting))
        #expect(model.hostsNotReady == [waiting])
        #expect(model.failures.isEmpty)
    }

    @Test("別台主機有聊天時照常顯示列表,另外列出還沒準備好的那台")
    func listKeepsOtherHosts() async {
        let ready = FakeHostConnection()
        await ready.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: [Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle)]))
        let waiting = FakeHostConnection()
        await waiting.stub(.snapshot, failure: HostServiceError.herdrUnavailable(.notRunning))
        let lab = HostSelection.host(UUID())
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(ready), Self.source(waiting, host: lab, name: "Lab")], selected: .demo)

        await model.load()

        #expect(model.content(in: .chats) == .list)
        #expect(model.hostsNotReady.map(\.name) == ["Lab"])
    }
}
#endif
