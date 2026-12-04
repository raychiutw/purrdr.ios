import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 在設定 tab 瀏覽主機不改選取中主機與目前主機(#851、ADR-0025)。
@MainActor
@Suite("設定瀏覽主機")
struct SettingsBrowsingTests {
    static let studio = HostsModelTests.studio

    static func linuxBox() -> HostConfiguration {
        var box = studio.editingSSH {
            $0.endpoint = SSHEndpoint(host: "100.64.0.9", port: 2222, username: "ops")
            $0.herdr = HerdrInstallation()
        }
        box.id = UUID()
        box.name = "Linux box"
        return box
    }

    static func model(hosts: [HostConfiguration]) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = hosts
        let model = HostsModel(store: store, demoChannel: FakeHost(), makeChannel: ChannelFactory(FakeHost()).make)
        model.load()
        return model
    }

    @Test("看另一台主機的總覽:拿到那台的名稱與狀態,選取中主機與目前主機不變")
    func browsingAnotherHostKeepsSelection() throws {
        let box = Self.linuxBox()
        let model = Self.model(hosts: [Self.studio, box])
        let selectedBefore = model.selection
        let currentBefore = model.agentList.currentHost
        let other = selectedBefore == .host(Self.studio.id) ? box : Self.studio

        let overview = try #require(model.overview(for: .host(other.id)))

        #expect(overview.host == .host(other.id))
        #expect(overview.name == other.name)
        #expect(model.selection == selectedBefore)
        #expect(model.agentList.currentHost == currentBefore)
    }

    @Test("選取中主機的總覽與依主機取得的一致")
    func selectedOverviewMatches() {
        let model = Self.model(hosts: [Self.studio])
        #expect(model.overview == model.overview(for: model.selection))
    }

    @Test("不存在的主機沒有總覽")
    func unknownHostHasNoOverview() {
        let model = Self.model(hosts: [Self.studio])
        #expect(model.overview(for: .host(UUID())) == nil)
    }

    @Test("設定根頁的主機清單依名稱排序,每台一列")
    func settingsHostSelectionsSortedByName() {
        let box = Self.linuxBox()
        let model = Self.model(hosts: [Self.studio, box])
        #expect(model.settingsHostSelections == [.host(box.id), .host(Self.studio.id)])
    }

    @Test("沒有主機時清單是空的")
    func noHosts() {
        let model = Self.model(hosts: [])
        #expect(model.settingsHostSelections.isEmpty)
    }

    @Test("儲存瀏覽中的主機(不選取):選取中主機不變")
    func savingWithoutSelectingKeepsSelection() {
        let box = Self.linuxBox()
        let model = Self.model(hosts: [Self.studio, box])
        model.select(.host(Self.studio.id))

        model.didSave(box, selectingHost: false)

        #expect(model.selection == .host(Self.studio.id))
    }

    @Test("儲存預設仍選取那台主機")
    func savingSelectsByDefault() {
        let box = Self.linuxBox()
        let model = Self.model(hosts: [Self.studio, box])
        model.select(.host(Self.studio.id))

        model.didSave(box)

        #expect(model.selection == .host(box.id))
    }

    @Test("深層連結只開設定清單上看得到的主機:已存主機可以、不存在的不行、Demo 模式中真實主機不行")
    func canOpenInSettingsFollowsVisibleList() {
        let model = Self.model(hosts: [Self.studio])
        #expect(model.canOpenInSettings(Self.studio.id))
        #expect(!model.canOpenInSettings(UUID()))

        model.enterDemoMode()

        #expect(!model.canOpenInSettings(Self.studio.id))
    }
}
