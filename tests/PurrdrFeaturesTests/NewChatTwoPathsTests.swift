import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新增聊天兩條路(spec #1555、#1554):第一步先選「新的聊天」或「舊的 session」;舊的 session 列整台主機最近、沒開著的;
/// 續接位置自動決定;模型與推理強度選填,清單與預設只來自主機。
@MainActor
@Suite("新增聊天:兩條路與啟動選項")
struct NewChatTwoPathsTests {
    nonisolated static let all = [
        HostServiceProtocol.HistorySession(
            id: "s-garden", modified: "2026-11-20T15:02:11Z", summary: "Add a watering reminder", agentKind: .claude, cwd: "/Users/demo/Projects/garden-journal"),
        HostServiceProtocol.HistorySession(id: "s-notes", modified: "2026-11-19T09:40:03Z", agentKind: .codex, cwd: "/Users/demo/notes"),
    ]

    nonisolated static let claudeOptions = AgentLaunchOptions(
        kind: "claude",
        models: [
            .init(
                value: "opus", display: "Opus 5.5", defaultEffort: "medium",
                efforts: [.init(value: "low", display: "Low"), .init(value: "medium", display: "Medium"), .init(value: "high", display: "High")]),
            .init(value: "haiku", display: "Haiku 4.5", efforts: []),
        ],
        defaultModel: "opus", resumeAllowsModel: true, resumeAllowsEffort: false)

    nonisolated static func wire(_ options: AgentLaunchOptions) -> HostServiceProtocol.AgentLaunchOptionsResult {
        .init(
            requestId: "", kind: options.kind, support: options.isSupported ? "supported" : "unsupported",
            models: options.models.map { model in
                .init(
                    value: model.value, display: model.display, defaultEffort: model.defaultEffort,
                    effortOptions: model.efforts.map { .init(value: $0.value, display: $0.display, badge: $0.badge) })
            },
            defaultModel: options.defaultModel, resume: .init(model: options.resumeAllowsModel, effort: options.resumeAllowsEffort),
            effortMayBeIgnored: options.effortMayBeIgnored)
    }

    static func snapshot() async throws -> HostSnapshot {
        let seed = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        return try await HerdrClient(connection: seed.connection()).snapshot()
    }

    static func service(
        features: [String] = ["sessions_list_all", "agent_launch_options"], version: String = InMemoryHostService.currentHostServiceVersion,
        options: [String: AgentLaunchOptions] = ["claude": claudeOptions], sessions: [HostServiceProtocol.HistorySession] = all,
        workspaceFolder: String? = nil
    ) async throws -> InMemoryHostService {
        var edited = try await snapshot()
        if let workspaceFolder {
            for index in edited.panes.indices where edited.panes[index].workspaceID == "w1" { edited.panes[index].cwd = workspaceFolder }
        }
        let snapshot = edited
        return InMemoryHostService(hostServiceVersion: version, features: features) { message in
            switch message {
            case .agentsList(let request): [.agentsListResult(.init(requestId: request.requestId, snapshot: snapshot))]
            case .sessionsList(let request): [.sessionsListResult(.init(requestId: request.requestId, sessions: sessions, runningUnknown: true))]
            case .agentLaunchOptions(let request):
                {
                    var reply = Self.wire(options[request.kind] ?? .unsupported(kind: request.kind))
                    reply.requestId = request.requestId
                    return [.agentLaunchOptionsResult(reply)]
                }()
            case .workspaceCreate(let request): [.workspaceCreateResult(.init(requestId: request.requestId, workspaceId: "w4", rootPaneId: "w4:p1"))]
            case .tabCreate(let request): [.tabCreateResult(.init(requestId: request.requestId, tabId: "w1:t9", rootPaneId: "w1:p9"))]
            case .agentStart(let request): [.agentStartResult(.init(requestId: request.requestId, launchPending: false))]
            case .agentPrompt(let request): [.agentPromptResult(.init(requestId: request.requestId, delivery: "submitted"))]
            default: InMemoryHostService.rejectsUnhandled(message)
            }
        }
    }

    static func model(_ service: InMemoryHostService, agents: [AgentID] = [.claude, .codex, .agy]) -> NewChatModel {
        let folders = AbsolutePathNewChatFolders()
        return NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(connection: service.connection()), folders: folders), folders: folders, agents: agents)
    }

    // MARK: 舊的 session

    @Test("預設是新的聊天;切到舊的 session 讀整台主機的清單(不帶資料夾),列出 Agent、資料夾、摘要")
    func oldSessionsListWholeHost() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        #expect(model.mode == .newChat)

        model.mode = .oldSession
        await model.loadOldSessions()

        guard case .loaded(let sessions) = model.oldSessions else { Issue.record("oldSessions: \(model.oldSessions)"); return }
        #expect(sessions.map(\.id) == ["s-garden", "s-notes"])
        #expect(sessions.map(\.agentKind) == ["claude", "codex"])
        #expect(try sessions.element(at: 0).cwd == "/Users/demo/Projects/garden-journal")
        guard case .sessionsList(let request)? = service.requests(of: "sessions.list").first else { Issue.record("沒有 sessions.list"); return }
        #expect(request.cwd == nil)
        #expect(request.agentKind == nil)
        #expect(model.mayListRunningSessions, "herdr 讀不到時清單可能含開著的")
    }

    @Test("舊的 session 只列主機啟用的 Agent:沒啟用的 Agent 的 session 不列(同新的聊天的 Agent 選單規則)")
    func oldSessionsOnlyListEnabledAgents() async throws {
        let service = try await Self.service()
        let model = Self.model(service, agents: [.claude])
        model.mode = .oldSession

        await model.loadOldSessions()

        guard case .loaded(let sessions) = model.oldSessions else { Issue.record("oldSessions: \(model.oldSessions)"); return }
        #expect(sessions.map(\.id) == ["s-garden"])
    }

    @Test("續接位置比對資料夾:結尾斜線、Windows 反斜線與大小寫都照主機路徑規則(表格)", arguments: [
        ("/Users/demo/Projects/garden-journal/", "/Users/demo/Projects/garden-journal", true),
        ("/Users/demo/Projects/garden-journal", "/Users/demo/projects/garden-journal", false),
        ("C:\\Users\\demo\\app", "c:/users/demo/app/", true),
        ("C:\\Users\\demo\\app\\", "C:\\Users\\demo\\other", false),
    ])
    func autoTargetUsesPathRules(workspaceFolder: String, sessionCwd: String, same: Bool) async throws {
        let service = try await Self.service(sessions: [
            .init(id: "s-x", modified: "2026-11-20T15:02:11Z", agentKind: .claude, cwd: sessionCwd)
        ], workspaceFolder: workspaceFolder)
        let model = Self.model(service)
        model.mode = .oldSession
        await model.loadOldSessions()
        model.selectedSessionID = "s-x"
        await model.loadWorkspaces()

        _ = await model.start()

        #expect(service.requests(of: "tab.create").isEmpty == !same)
        #expect(service.requests(of: "workspace.create").isEmpty == same)
    }

    @Test("主機沒宣告 sessions_list_all:白話提示更新主機服務(附依版本的指令),不退回逐資料夾查、不送 sessions.list")
    func oldSessionsNeedHostUpdate() async throws {
        let service = try await Self.service(features: [], version: "0.26.0")
        let model = Self.model(service)
        model.mode = .oldSession

        await model.loadOldSessions()

        #expect(model.oldSessions == .updateRequired(HostServiceUpdates.commands(installed: "0.26.0")))
        #expect(service.requests(of: "sessions.list").isEmpty)
    }

    @Test("選了 session 就能開始,第一則訊息可留空;沒選不能")
    func resumeNeedsSessionOnly() async throws {
        let model = Self.model(try await Self.service())
        model.mode = .oldSession
        await model.loadOldSessions()
        #expect(!model.canStart)

        model.selectedSessionID = "s-garden"

        #expect(model.canStart)
        #expect(model.isResuming)
    }

    @Test("續接位置自動:該資料夾有開著的 Workspace 就在裡面新增 Tab(不建新 Workspace);agent.start 帶 session 與種類")
    func resumeInOpenWorkspace() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        await model.loadWorkspaces()
        model.mode = .oldSession
        await model.loadOldSessions()
        model.selectedSessionID = "s-garden"

        let created = await model.start()

        #expect(created == CreatedWorkspace(workspaceID: "w1", rootPaneID: "w1:p9"))
        #expect(service.requests(of: "workspace.create").isEmpty)
        guard case .tabCreate(let tab)? = service.requests(of: "tab.create").first else { Issue.record("沒有 tab.create"); return }
        #expect(tab.workspaceId == "w1")
        guard case .agentStart(let start)? = service.requests(of: "agent.start").first else { Issue.record("沒有 agent.start"); return }
        #expect(start.resumeSession == "s-garden")
        #expect(start.kind == "claude")
        #expect(service.requests(of: "agent.prompt").isEmpty, "訊息留空不送")
    }

    @Test("續接位置自動:資料夾沒有開著的 Workspace 就開新的 Workspace,工作目錄是 session 的資料夾,不問 Workspace 設定")
    func resumeInNewWorkspace() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        await model.loadWorkspaces()
        model.mode = .oldSession
        await model.loadOldSessions()
        model.selectedSessionID = "s-notes"
        model.workspaceName = "ignored"

        let created = await model.start()

        #expect(created == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        guard case .workspaceCreate(let create)? = service.requests(of: "workspace.create").first else { Issue.record("沒有 workspace.create"); return }
        #expect(create.cwd == "/Users/demo/notes")
        #expect(create.label == nil)
        guard case .agentStart(let start)? = service.requests(of: "agent.start").first else { Issue.record("沒有 agent.start"); return }
        #expect(start.kind == "codex")
    }

    // MARK: 模型與推理強度

    @Test("新的聊天:讀所選 Agent 的清單;預設顯示來自主機(預設模型的顯示名稱與預設推理強度),沒選就是 nil")
    func launchOptionsForNewChat() async throws {
        let service = try await Self.service()
        let model = Self.model(service)

        await model.loadLaunchOptions()

        #expect(model.showsModelRow)
        #expect(model.modelChoices.map(\.value) == ["opus", "haiku"])
        #expect(model.defaultModelDisplay == "Opus 5.5")
        #expect(model.showsEffortRow)
        #expect(model.effortChoices.map(\.value) == ["low", "medium", "high"])
        #expect(model.defaultEffortDisplay == "Medium")
        #expect(model.selectedModel == nil && model.selectedEffort == nil)
        guard case .agentLaunchOptions(let request)? = service.requests(of: "agent.launch_options").first else { Issue.record("沒有 agent.launch_options"); return }
        #expect(request.kind == "claude")
    }

    @Test("選的模型沒有推理強度:推理強度列隱藏,之前選的推理強度清掉;換到有的模型,舊選擇不在清單就清掉")
    func effortRowFollowsModel() async throws {
        let model = Self.model(try await Self.service())
        await model.loadLaunchOptions()
        model.selectedEffort = "high"

        model.selectedModel = "haiku"
        #expect(!model.showsEffortRow)
        #expect(model.selectedEffort == nil)

        model.selectedModel = "opus"
        #expect(model.showsEffortRow)
        model.selectedEffort = "low"
        model.selectedModel = nil
        #expect(model.selectedEffort == "low", "預設模型的清單也有 low,保留")
    }

    @Test("主機取不到清單(unsupported)或沒宣告 agent_launch_options:兩列都不出現、不送 agent.launch_options、沒有手動輸入")
    func noRowsWithoutHostOptions() async throws {
        let unsupported = Self.model(try await Self.service(), agents: [.agy])
        await unsupported.loadLaunchOptions()
        #expect(!unsupported.showsModelRow && !unsupported.showsEffortRow)

        let old = try await Self.service(features: ["sessions_list_all"])
        let model = Self.model(old)
        await model.loadLaunchOptions()
        #expect(!model.showsModelRow && !model.showsEffortRow)
        #expect(old.requests(of: "agent.launch_options").isEmpty)
    }

    @Test("只有模型、沒有任何推理強度的 Agent(Antigravity):只顯示模型列")
    func antigravityShowsModelOnly() async throws {
        let agy = AgentLaunchOptions(kind: "agy", models: [.init(value: "g", display: "Gemini 3", efforts: [])], defaultModel: "g")
        let model = Self.model(try await Self.service(options: ["agy": agy]), agents: [.agy])

        await model.loadLaunchOptions()

        #expect(model.showsModelRow)
        #expect(!model.showsEffortRow)
    }

    @Test("Shell 沒有模型與推理強度:不讀清單")
    func shellHasNoLaunchOptions() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        model.selection = .shell

        await model.loadLaunchOptions()

        #expect(!model.showsModelRow && !model.showsEffortRow)
        #expect(service.requests(of: "agent.launch_options").isEmpty)
    }

    @Test("開始:選了的模型與推理強度才送(model、effort);沒選不送欄位")
    func startSendsOnlyChosenValues() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        model.message = "Hi"
        await model.loadLaunchOptions()
        _ = await model.start()
        guard case .agentStart(let plain)? = service.requests(of: "agent.start").last else { Issue.record("沒有 agent.start"); return }
        #expect(plain.model == nil && plain.effort == nil)

        model.selectedModel = "opus"
        model.selectedEffort = "high"
        _ = await model.start()
        guard case .agentStart(let chosen)? = service.requests(of: "agent.start").last else { Issue.record("沒有 agent.start"); return }
        #expect(chosen.model == "opus")
        #expect(chosen.effort == "high")
    }

    @Test("續接:主機說續接不生效的欄位(resume.effort 為 false)不顯示,也不送;生效的(model)照常")
    func resumeHonoursHostSupport() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        model.mode = .oldSession
        await model.loadOldSessions()
        model.selectedSessionID = "s-garden"
        await model.loadLaunchOptions()

        #expect(model.showsModelRow)
        #expect(!model.showsEffortRow)

        model.selectedModel = "haiku"
        _ = await model.start()
        guard case .agentStart(let start)? = service.requests(of: "agent.start").last else { Issue.record("沒有 agent.start"); return }
        #expect(start.resumeSession == "s-garden")
        #expect(start.model == "haiku")
        #expect(start.effort == nil)
    }

    @Test("換 Agent:模型與推理強度的選擇清掉,清單依新 Agent 重讀")
    func switchingAgentResetsLaunchChoices() async throws {
        let service = try await Self.service()
        let model = Self.model(service)
        await model.loadLaunchOptions()
        model.selectedModel = "opus"
        model.selectedEffort = "low"

        model.agent = .codex

        #expect(model.selectedModel == nil && model.selectedEffort == nil)
        await model.loadLaunchOptions()
        #expect(!model.showsModelRow, "codex 沒有清單")
        #expect(service.requests(of: "agent.launch_options").count == 2)
    }

    // MARK: Workspace 與資料夾合一

    @Test("資料夾瀏覽選定:就是新的 Workspace(取消先前選的既有 Workspace),選定的資料夾留給畫面顯示")
    func chosenFolderMeansNewWorkspace() async throws {
        let model = Self.model(try await Self.service())
        await model.loadWorkspaces()
        model.selectWorkspace("w2")
        #expect(model.selectedWorkspace?.id == "w2")

        model.choose("/Users/demo/other")

        #expect(model.placement == .newWorkspace)
        #expect(model.selectedWorkspace == nil)
        #expect(model.folder == "/Users/demo/other")
    }
}

/// 推理強度的名稱和聊天的推理強度頁同一份(新增聊天與其他來源的新增表單共用 `LaunchChoices`)。
@Suite("新增表單:推理強度名稱")
struct LaunchEffortNameTests {
    @Test("認得的等級用 app 的名稱,不認得的照主機給的;預設值的名稱同一套")
    func names() {
        let options = AgentLaunchOptions(
            kind: "claude",
            models: [.init(
                value: "opus", display: "Opus", defaultEffort: "low",
                efforts: [.init(value: "low", display: "host-low"), .init(value: "turbo", display: "Turbo Mode")])],
            defaultModel: "opus")
        let choices = LaunchChoices(options: options, model: nil)

        #expect(choices.effortChoices.map(\.display) == [AgentControls.effortName(of: "low"), "Turbo Mode"])
        #expect(choices.defaultEffortDisplay == AgentControls.effortName(of: "low"))
    }
}
