import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 新增聊天的主機能力(spec #1555):整台主機的舊 session(`sessions.list` 不帶 cwd,purrdr.host#412)、
/// 啟動選項 `agent.launch_options` 與 `agent.start` 的 `model`／`effort`(purrdr.host#413)。
@Suite("HTTPS 主機:啟動選項與整台主機的 session")
struct HTTPSLaunchOptionsTests {
    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func start(features: [String], replies: [String: [String]] = [:]) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
        settings.features = features
        settings.usageReplies = replies
        return try await FakeHostService.start(settings)
    }

    private static let listAll = #"{"type":"sessions.list.result","sessions":[{"id":"s1","modified":"2026-11-20T15:02:11Z","summary":"Add a reminder","agent_kind":"claude","cwd":"/Users/demo/garden"},{"id":"s2","modified":"2026-11-19T09:00:00Z","agent_kind":"codex","cwd":"/Users/demo/notes"}],"running_unknown":true}"#

    private static let options = #"{"type":"agent.launch_options.result","kind":"claude","support":"supported","models":[{"value":"opus","display":"Opus 5.5","default_effort":"medium","effort_options":[{"value":"low","display":"Low"},{"value":"medium","display":"Medium","badge":"Recommended"}]},{"value":"haiku","display":"Haiku 4.5","effort_options":[]}],"default_model":"opus","resume":{"model":true,"effort":false},"effort_may_be_ignored":true}"#

    @Test("整台主機的 session:不帶 cwd 送出,結果帶 Agent 種類與資料夾,running_unknown 照實回報")
    func listsAllSessions() async throws {
        let service = try await Self.start(features: ["sessions_list_all"], replies: ["sessions.list": [Self.listAll]])
        defer { Task { await service.stop() } }

        let listing = try await Self.connection(service).listAllSessions()

        let sent = service.messages(ofType: "sessions.list")
        #expect(sent.count == 1)
        #expect(sent.first?["cwd"] == nil)
        #expect(listing.sessions.map(\.id) == ["s1", "s2"])
        #expect(listing.sessions.map(\.agentKind) == ["claude", "codex"])
        #expect(listing.sessions.map(\.cwd) == ["/Users/demo/garden", "/Users/demo/notes"])
        #expect(try listing.sessions.element(at: 0).summary == "Add a reminder")
        #expect(listing.runningUnknown)
    }

    @Test("主機沒宣告 sessions_list_all:不送出,丟需要更新主機服務")
    func listAllNeedsAdvertisement() async throws {
        let service = try await Self.start(features: [])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.sessionsListAll, installedVersion: "0.29.1")) {
            _ = try await Self.connection(service).listAllSessions()
        }
        #expect(service.messages(ofType: "sessions.list").isEmpty)
    }

    @Test("啟動選項:模型清單、各模型的推理強度與預設、續接支援都轉成型別化的值")
    func readsLaunchOptions() async throws {
        let service = try await Self.start(features: ["agent_launch_options"], replies: ["agent.launch_options": [Self.options]])
        defer { Task { await service.stop() } }

        let options = try await Self.connection(service).launchOptions(kind: "claude")

        #expect(service.messages(ofType: "agent.launch_options").first?["kind"] as? String == "claude")
        #expect(options.isSupported)
        #expect(options.models.map(\.value) == ["opus", "haiku"])
        #expect(try options.models.element(at: 0).efforts.map(\.value) == ["low", "medium"])
        #expect(try options.models.element(at: 0).efforts.element(at: 1).badge == "Recommended")
        #expect(try options.models.element(at: 0).defaultEffort == "medium")
        #expect(try options.models.element(at: 1).efforts.isEmpty)
        #expect(options.defaultModel == "opus")
        #expect(options.resumeAllowsModel)
        #expect(!options.resumeAllowsEffort)
        #expect(options.effortMayBeIgnored)
    }

    @Test("support 不是 supported(含未來的新值):當不支援,清單空")
    func unknownSupportIsUnsupported() async throws {
        let reply = #"{"type":"agent.launch_options.result","kind":"agy","support":"someday","models":[{"value":"x","display":"X","effort_options":[]}],"resume":{"model":false,"effort":false},"effort_may_be_ignored":false}"#
        let service = try await Self.start(features: ["agent_launch_options"], replies: ["agent.launch_options": [reply]])
        defer { Task { await service.stop() } }

        let options = try await Self.connection(service).launchOptions(kind: "agy")

        #expect(!options.isSupported)
        #expect(options.models.isEmpty)
    }

    @Test("主機沒宣告 agent_launch_options:不送出,丟需要更新主機服務")
    func launchOptionsNeedAdvertisement() async throws {
        let service = try await Self.start(features: [])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentLaunchOptions, installedVersion: "0.29.1")) {
            _ = try await Self.connection(service).launchOptions(kind: "claude")
        }
    }

    @Test("agent.start 帶 model 與 effort;沒選就不帶欄位")
    func startAgentCarriesModelAndEffort() async throws {
        let service = try await Self.start(features: ["agent_launch_options"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.startAgent(AgentStartRequest(
            name: "ledger", kind: "codex", paneID: "w4:p1", arguments: [], timeout: .seconds(5), model: "gpt-6", effort: "medium"))
        let first = try #require(service.messages(ofType: "agent.start").last)
        #expect(first["model"] as? String == "gpt-6")
        #expect(first["effort"] as? String == "medium")

        _ = try await connection.startAgent(AgentStartRequest(name: "ledger", kind: "codex", paneID: "w4:p1", arguments: [], timeout: .seconds(5)))
        let second = try #require(service.messages(ofType: "agent.start").last)
        #expect(second["model"] == nil)
        #expect(second["effort"] == nil)
    }

    @Test("主機回 value_not_offered、launch_options_unsupported:對應成各自的錯誤")
    func launchErrorsMap() async throws {
        let request = AgentStartRequest(name: "a", kind: "claude", paneID: "w1:p1", arguments: [], timeout: .seconds(5), model: "x")
        for (code, expected) in [("value_not_offered", HostServiceError.launchValueNotOffered), ("launch_options_unsupported", .launchOptionsUnsupported)] {
            var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
            settings.features = ["agent_launch_options"]
            settings.agentStartErrorCode = code
            let service = try await FakeHostService.start(settings)
            defer { Task { await service.stop() } }
            await #expect(throws: expected) { _ = try await Self.connection(service).startAgent(request) }
        }
    }
}
