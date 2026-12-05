import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// SSH 主機(經橋接用主機服務,ADR-0018)也要讀到主機服務版本、提示有新版(#886、B7)。
/// 更新走 app 內的更新與安裝流程(#778、#779),不叫使用者在主機上貼指令。
@MainActor
@Suite("SSH 主機:主機服務版本與更新提示")
struct SSHHostServiceVersionTests {
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"),
        herdr: HerdrInstallation(session: "work"), operatingSystem: .macOS, hostKeyPin: HostsModelTests.pin)

    static func model(installed: String, latest: String?, dismissals: any HostServiceUpdateStore = InMemoryHostServiceUpdateStore())
        -> HostsModel
    {
        let store = MemoryHostStore()
        store.hosts = [studio]
        let bridge = InMemoryHostService(hostServiceVersion: installed).connection()
        let model = HostsModel(
            store: store, demoChannel: FakeHost(), hostService: BridgesByAddress(["studio-mac": bridge]).access(),
            hostServiceUpdates: HostServiceUpdates(releases: FixedHostServiceReleases(latest), store: dismissals),
            makeChannel: ChannelFactory(FakeHost()).make)
        model.load()
        return model
    }

    @Test("讀到 SSH 主機的主機服務版本,主機列顯示它")
    func rowShowsVersion() async throws {
        let model = Self.model(installed: "0.9.0", latest: "0.10.0")
        #expect(model.rows.first?.hostServiceVersion == nil)

        await model.checkHostServiceVersions()

        #expect(model.rows.first?.hostServiceVersion == "0.9.0")
    }

    @Test("SSH 主機比最新 Release 舊就標示有新版,但不給「到主機貼指令」的更新指令")
    func offersUpdateWithoutPasteCommands() async throws {
        let model = Self.model(installed: "0.9.0", latest: "0.10.0")

        await model.checkHostServiceVersions()

        let row = try #require(model.rows.first)
        #expect(row.hostServiceUpdate == "0.10.0")
        #expect(row.hostServiceUpdateCommands == nil)
    }

    @Test("已是最新或取不到最新版:不標示有新版")
    func noUpdateWhenCurrentOrUnknown() async throws {
        for latest in ["0.9.0", nil] {
            let model = Self.model(installed: "0.9.0", latest: latest)
            await model.checkHostServiceVersions()
            #expect(model.rows.first?.hostServiceUpdate == nil)
            #expect(model.rows.first?.hostServiceVersion == "0.9.0")
        }
    }

    @Test("主機頁開啟時(refreshOverviewFacts)也讀到 SSH 主機的版本")
    func overviewFactsReadVersion() async throws {
        let model = Self.model(installed: "0.9.0", latest: "0.10.0")
        await model.refreshOverviewFacts(for: .host(Self.studio.id))
        #expect(model.rows.first?.hostServiceVersion == "0.9.0")
    }

    @Test("錯誤說明不指向不存在的畫面:不提 HTTPS、不叫人「到主機清單看指令」")
    func errorTextPointsToExistingScreens() {
        let text = HostErrorText.message(for: HostServiceError.hostServiceUpdateRequired(.paneRead, installedVersion: "0.3.0"))
        #expect(!text.contains("Hosts shows"))
        #expect(!text.contains("HTTPS"))
    }
}
