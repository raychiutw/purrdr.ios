import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// HTTPS 主機的 slash 清單(#733、主機服務 0.17.0 的 `slash.list`):經假主機服務 WebSocket 驗證。
@Suite("HTTPS 主機的 slash 清單")
struct HTTPSSlashListTests {
    private static func start(
        _ replies: [String: [String]] = [:], version: String = "0.29.1", features: [String]? = nil
    ) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: version)
        settings.usageReplies = replies
        settings.features = features
        return try await FakeHostService.start(settings)
    }

    private static func discovery(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("清單:內建指令之外列出使用者與 plugin 的項目,plugin 依名稱分組")
    func listsUserAndPluginCommands() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: "/work", transcriptPath: nil)

        #expect(catalog.isComplete)
        #expect(catalog.sections.map(\.source) == [.builtIn, .user, .plugin("mattpocock-skills")])
        let user = try #require(catalog.sections.first { $0.source == .user })
        #expect(user.commands == [
            SlashCommand(name: "db:migrate", summary: "Run the migrations"),
            SlashCommand(name: "deploy", argumentHint: "<environment>", summary: "Deploy the app"),
        ])
        let plugin = try #require(catalog.sections.last)
        #expect(plugin.commands.map(\.name) == ["mattpocock-skills:tdd"])
        #expect(service.messages(ofType: "slash.list").count == 1)
    }

    @Test("內建指令的優先序高於同名的使用者項目")
    func builtInWinsOverUser() async throws {
        let builtIn = try #require(ClaudeBuiltinCommands.all.first).name
        let reply = #"{"type":"slash.list.result","commands":[{"name":"\#(builtIn)","summary":"mine","source":"user"}],"disabled_plugins":[],"truncated":false}"#
        let service = try await Self.start(["slash.list": [reply]])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil)

        #expect(catalog.sections.map(\.source) == [.builtIn])
        #expect(try catalog.sections.element(at: 0).commands.filter { $0.name == builtIn }.count == 1)
    }

    @Test("不認得的 source:略過該項目,不歸到使用者層;user 照常列出")
    func unknownSourceIsSkippedNotFiledAsUser() async throws {
        let reply = #"{"type":"slash.list.result","commands":[{"name":"mine","summary":"m","source":"user"},{"name":"future","summary":"f","source":"workspace"}],"disabled_plugins":[],"truncated":false}"#
        let service = try await Self.start(["slash.list": [reply]])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil)

        let user = try #require(catalog.sections.first { $0.source == .user })
        #expect(user.commands.map(\.name) == ["mine"])
        #expect(!catalog.sections.flatMap(\.commands).contains { $0.name == "future" })
    }

    @Test("主機回報清單被截斷:標示為不完整")
    func truncatedIsIncomplete() async throws {
        let reply = #"{"type":"slash.list.result","commands":[],"disabled_plugins":["x"],"truncated":true}"#
        let service = try await Self.start(["slash.list": [reply]])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil)

        #expect(!catalog.isComplete)
        #expect(catalog.sections.map(\.source) == [.builtIn])
    }

    @Test("舊版主機服務(0.29.1 以前):不送出,退回只有內建指令且標示不完整")
    func oldHostServiceFallsBackToBuiltIn() async throws {
        let service = try await Self.start(version: "0.29.0")
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil)

        #expect(catalog == SlashCatalog(sections: [SlashSection(source: .builtIn, commands: ClaudeBuiltinCommands.all)], isComplete: false))
        #expect(service.messages(ofType: "slash.list").isEmpty)
    }

    @Test("主機回錯誤:退回只有內建指令且標示不完整")
    func errorFallsBackToBuiltIn() async throws {
        let service = try await Self.start(["slash.list": [#"{"type":"error","code":"internal","message":"x"}"#]])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil)

        #expect(!catalog.isComplete)
        #expect(catalog.sections.map(\.source) == [.builtIn])
    }

    private static let contextReply = #"{"type":"slash.list.result","commands":[{"name":"ship","argument_hint":"<branch>","summary":"Ship the project","source":"project"},{"name":"deploy","summary":"Deploy the app","source":"user"},{"name":"mattpocock-skills:tdd","summary":"Test-driven development.","source":"plugin","plugin":"mattpocock-skills"},{"name":"update-config","summary":"Configure the Claude Code harness.","source":"session"}],"disabled_plugins":[],"truncated":false}"#

    @Test("有 slash_list_context:請求帶 pane_id,清單含專案層與 session 層,分組照主機的優先序")
    func sendsPaneIDWhenHostSupportsContext() async throws {
        let service = try await Self.start(["slash.list": [Self.contextReply]], features: ["slash_list_context"])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: "/work", transcriptPath: nil, paneID: "w1:p1")

        #expect(service.messages(ofType: "slash.list").first?["pane_id"] as? String == "w1:p1")
        #expect(catalog.sections.map(\.source) == [.builtIn, .project, .user, .plugin("mattpocock-skills"), .session])
        #expect(try catalog.sections.element(at: 1).commands == [SlashCommand(name: "ship", argumentHint: "<branch>", summary: "Ship the project")])
        #expect(try catalog.sections.element(at: 4).commands.map(\.name) == ["update-config"])
    }

    @Test("沒有 slash_list_context:不帶 pane_id")
    func omitsPaneIDWithoutContextFeature() async throws {
        let service = try await Self.start(features: ["agent_requests"])
        defer { Task { await service.stop() } }

        _ = await Self.discovery(service).catalog(cwd: "/work", transcriptPath: nil, paneID: "w1:p1")

        let requests = service.messages(ofType: "slash.list")
        #expect(requests.count == 1)
        #expect(requests.first?["pane_id"] == nil)
    }

    @Test("沒有 pane id:即使主機支援也不帶")
    func omitsPaneIDWhenNoPane() async throws {
        let service = try await Self.start(features: ["slash_list_context"])
        defer { Task { await service.stop() } }

        _ = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil, paneID: nil)

        #expect(service.messages(ofType: "slash.list").first?["pane_id"] == nil)
    }

    @Test("同名時留主機排在前面的來源(專案層勝過使用者層),說明空白時用被擋掉的補上")
    func sameNameKeepsHostPriority() async throws {
        let reply = #"{"type":"slash.list.result","commands":[{"name":"deploy","summary":"","source":"project"},{"name":"deploy","summary":"Deploy the app","source":"user"}],"disabled_plugins":[],"truncated":false}"#
        let service = try await Self.start(["slash.list": [reply]], features: ["slash_list_context"])
        defer { Task { await service.stop() } }

        let catalog = await Self.discovery(service).catalog(cwd: nil, transcriptPath: nil, paneID: "w1:p1")

        #expect(catalog.sections.map(\.source) == [.builtIn, .project])
        #expect(try catalog.sections.element(at: 1).commands == [SlashCommand(name: "deploy", summary: "Deploy the app")])
    }
}

/// 依 Agent 分開列(#1509、purrdr.host#385):Codex 的 skill 帶 `$` 前綴。
@Suite("HTTPS 主機的 slash 清單:依 Agent 分開列")
struct HTTPSSlashListPerAgentTests {
    private static let codexReply = #"{"type":"slash.list.result","commands":[{"name":"imagegen","summary":"Generate images.","source":"user","prefix":"$"},{"name":"release-notes","summary":"Draft notes.","source":"project","prefix":"$"}],"disabled_plugins":[],"truncated":false,"agent":"codex"}"#

    private static func start(_ replies: [String], features: [String]) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.29.1")
        settings.usageReplies = ["slash.list": replies]
        settings.features = features
        return try await FakeHostService.start(settings)
    }

    @Test("有 slash_list_agents:請求帶 per_agent,項目保留 $ 前綴")
    func sendsPerAgentAndKeepsPrefix() async throws {
        let service = try await Self.start([Self.codexReply], features: ["slash_list_context", "slash_list_agents"])
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })

        let list = try #require(await connection.agentSkills(paneID: "w1:p1"))
        let skills = list.catalog

        #expect(service.messages(ofType: "slash.list").first?["per_agent"] as? Bool == true)
        #expect(list.agent == "codex")
        #expect(skills.isComplete)
        #expect(skills.sections.map(\.source) == [.project, .user])
        #expect(try skills.sections.element(at: 1).commands == [SlashCommand(name: "imagegen", summary: "Generate images.", prefix: "$")])
    }

    @Test("主機沒宣告 slash_list_agents:不送出、回 nil(維持內建清單)")
    func notAdvertisedSendsNothing() async throws {
        let service = try await Self.start([Self.codexReply], features: ["slash_list_context"])
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })

        #expect(try await connection.agentSkills(paneID: "w1:p1") == nil)
        #expect(service.messages(ofType: "slash.list").isEmpty)
    }

    @Test("請求失敗:丟錯(與「回來了」分開,呼叫端標示不完整並重試)")
    func failureIsIncomplete() async throws {
        let service = try await Self.start([#"{"type":"error","code":"internal","message":"x"}"#], features: ["slash_list_agents"])
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })

        await #expect(throws: (any Error).self) { _ = try await connection.agentSkills(paneID: "w1:p1") }
    }
}
