#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 主機的 Agent 設定在 `HostsModel` 的行為(#477):預設、存讀、新增主機的偵測、既有主機的初始化、
/// 新增聊天與用量的過濾,以及主機同步不洗掉本機設定。
@MainActor
@Suite("主機的 Agent 設定(HostsModel)")
struct HostsModelAgentSettingsTests {
    final class Recorder: HostChangeRecorder {
        var saved: [UUID] = []
        func hostSaved(_ id: UUID) { saved.append(id) }
        func hostDeleted(_ id: UUID) {}
    }

    static func host(enabled: Set<AgentID>? = nil) -> HostConfiguration {
        HostConfiguration(
            name: "Studio", connection: .tailscaleSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "demo"))),
            operatingSystem: .macOS, enabledAgents: enabled)
    }

    /// 主機服務(經 SSH 橋接)回報主機上裝了哪些 Agent(`agents.installed`,#783)。
    static func service(installed: Set<String> = [], all: [String] = ["claude", "codex", "agy", "grok", "pi", "omp"]) -> InMemoryHostService {
        InMemoryHostService { message in
            guard case .agentsInstalled(let request) = message else { return [] }
            return [.agentsInstalledResult(.init(requestId: request.requestId, agents: all.map { .init(agent: $0, installed: installed.contains($0)) }))]
        }
    }

    static func model(
        _ host: HostConfiguration, service: InMemoryHostService = InMemoryHostService.unreachable(),
        store: MemoryHostStore = MemoryHostStore()
    ) -> (HostsModel, MemoryHostStore) {
        store.hosts = [host]
        let access = HostServiceAccess(makeBridgeConnection: { _, _ in service.connection() })
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.migratesAgentSettingsOnLoad = false  // 測試自己呼叫 initializeAgentSettings,不讓載入時的背景補初始化搶先寫入
        model.load()
        return (model, store)
    }

    @Test("沒設定過的主機沿用升級前的行為;設定過以設定為準;範例主機全開")
    func enabledAgentsDefaults() {
        let legacy = Self.host()
        let (model, _) = Self.model(legacy)
        #expect(model.enabledAgents(on: .host(legacy.id)) == [.claude, .codex])
        #expect(model.enabledAgents(on: .demo) == Set(HostAgentSettings.configurable))
        let (configured, _) = Self.model(Self.host(enabled: [.agy]))
        #expect(configured.enabledAgents(on: configured.selection) == [.agy])
    }

    @Test("舊的 enabledAgents 含已移除的 Grok、Pi、OMP:讀得進來、忽略它們、選單不列")
    func removedAgentsInStoredSettingsAreIgnored() throws {
        let host = Self.host(enabled: [.claude])
        let encoded = try #require(String(data: JSONEncoder().encode(host), encoding: .utf8))
        #expect(encoded.contains(#""enabledAgents":["claude"]"#))
        let legacy = encoded.replacingOccurrences(of: #""enabledAgents":["claude"]"#, with: #""enabledAgents":["claude","grok","pi","omp"]"#)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: Data(legacy.utf8))
        #expect(decoded.enabledAgents == [.claude])

        let (model, _) = Self.model(decoded)
        #expect(model.enabledAgents(on: .host(decoded.id)) == [.claude])
        #expect(HostAgentSettings.newChatAgents(enabled: model.enabledAgents(on: .host(decoded.id))) == [.claude])
    }

    @Test("偵測到主機上有 Grok、Pi、OMP 也不會打開它們")
    func detectedRemovedAgentsAreNotEnabled() async {
        let host = Self.host()
        let (model, store) = Self.model(host, service: Self.service(installed: ["claude", "grok", "pi", "omp"]))
        await model.initializeAgentSettings(for: host.id, isNewHost: true)
        #expect(store.hosts.first?.enabledAgents == [.claude])
    }

    @Test("改設定存進主機設定,不算主機的修改(不同步)、不重建連線")
    func settingPersistsWithoutSyncing() throws {
        let host = Self.host(enabled: [.claude])
        let (model, store) = Self.model(host)
        let recorder = Recorder()
        model.changeRecorder = recorder
        model.setEnabledAgents([.claude, .agy], for: host.id)
        #expect(store.hosts.first?.enabledAgents == [.claude, .agy])
        #expect(model.enabledAgents(on: .host(host.id)) == [.claude, .agy])
        #expect(recorder.saved.isEmpty)
    }

    @Test("新增主機:偵測到的 Agent 預先打開,沒偵測到的關閉")
    func newHostPreselectsDetected() async {
        let host = Self.host()
        let (model, store) = Self.model(host, service: Self.service(installed: ["claude", "agy"]))
        await model.initializeAgentSettings(for: host.id, isNewHost: true)
        #expect(store.hosts.first?.enabledAgents == [.claude, .agy])
    }

    @Test("既有主機升級:目前顯示用量的 Claude Code 與 Codex 加上偵測到的")
    func existingHostMigrates() async {
        let host = Self.host()
        let (model, store) = Self.model(host, service: Self.service(installed: ["agy"]))
        await model.initializeAgentSettings(for: host.id, isNewHost: false)
        #expect(store.hosts.first?.enabledAgents == [.claude, .codex, .agy])
    }

    @Test("已經設定過就不再偵測、不覆蓋使用者的選擇")
    func configuredHostIsLeftAlone() async {
        let service = Self.service(installed: ["claude"])
        let host = Self.host(enabled: [])
        let (model, store) = Self.model(host, service: service)
        await model.initializeAgentSettings(for: host.id, isNewHost: false)
        #expect(store.hosts.first?.enabledAgents == [])
        #expect(service.requests.isEmpty)
    }

    @Test("偵測不到(主機離線):不寫入,維持還沒設定,下次再偵測")
    func offlineKeepsUnconfigured() async {
        let host = Self.host()
        let (model, store) = Self.model(host, service: .unreachable())
        await model.initializeAgentSettings(for: host.id, isNewHost: true)
        #expect(store.hosts.first?.enabledAgents == nil)
    }

    @Test("一個都沒裝(回報成功、全是未安裝)與連不上不同:前者寫入空設定,後者維持還沒設定")
    func noneInstalledIsNotOffline() async {
        let host = Self.host()
        let (model, store) = Self.model(host, service: Self.service(installed: []))
        await model.initializeAgentSettings(for: host.id, isNewHost: true)
        #expect(store.hosts.first?.enabledAgents == [])
    }

    @Test("HTTPS 主機也經 agents.installed 偵測,不再看列表的快照,第一次就成功")
    func httpsDetectsViaHostService() async {
        let service = Self.service(installed: ["codex"])
        let model = HostOverviewTests.httpsModel(connection: service.connection())
        let id = HostOverviewTests.buildBox.id
        await model.initializeAgentSettings(for: id, isNewHost: true)
        // 載入時另有一個補初始化的背景工作(既有主機,migrated 會多帶 Claude Code),與這次呼叫誰先寫入不一定,所以只確認偵測到的 Codex 有被採用。
        #expect(model.hosts.first?.enabledAgents?.contains(.codex) == true)
        // 只問 agents.installed,不讀列表快照。
        #expect(!service.requests.isEmpty)
        #expect(service.requests.allSatisfy { $0.operation == "agents.installed" }, "\(service.requests.map(\.operation))")
    }

    @Test("HTTPS 主機連不上:不寫入、沿用預設的 Agent")
    func httpsOfflineKeepsDefaults() async {
        let model = HostOverviewTests.httpsModel(connection: InMemoryHostService.unreachable().connection())
        let id = HostOverviewTests.buildBox.id
        await model.initializeAgentSettings(for: id, isNewHost: true)
        #expect(model.hosts.first?.enabledAgents == nil)
        #expect(model.enabledAgents(on: .host(id)) == [.claude, .codex])
    }

    @Test("主機首頁用量區的 Agent 清單只列這台主機啟用的(#477)")
    func planUsageListsOnlyEnabledAgents() {
        let host = Self.host(enabled: [.codex])
        let (model, _) = Self.model(host)
        let usage = model.screens.planUsage(host: .host(host.id))
        #expect(usage.agents == [.codex])
        #expect(usage.agent == .codex)
    }

    @Test("新增聊天只列這台主機啟用的 Agent")
    func newChatListsOnlyEnabled() {
        let host = Self.host(enabled: [.codex, .agy])
        let (model, _) = Self.model(host)
        let chat = model.member(for: .host(host.id)).newChat()
        #expect(chat.availableAgents == [.codex, .agy])
        #expect(chat.agent == .codex)
    }

    @Test("新增聊天:全部關閉就沒有可選的 Agent,不能開始")
    func newChatWithNothingEnabled() {
        let host = Self.host(enabled: [])
        let (model, _) = Self.model(host)
        let chat = model.member(for: .host(host.id)).newChat()
        #expect(chat.availableAgents.isEmpty)
        chat.folder = "/Users/demo/app"
        chat.message = "hi"
        #expect(chat.canStart == false)
    }

    @Test("用量區只列(也只查)啟用的 Agent")
    func usageSectionSkipsDisabled() {
        let host = Self.host(enabled: [.claude])
        let (model, _) = Self.model(host)
        let section = model.member(for: .host(host.id)).usageSection(agents: AgentHostCapabilities.planUsageAgents)
        #expect(section.agents == [.claude])
    }
}
#endif
