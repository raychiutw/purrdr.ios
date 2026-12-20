import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新增聊天續接過去的 session(#309,spec #298):資料夾的清單第一列是「新的聊天」,其餘是 session,勾號只有一個。
@MainActor
@Suite("新增聊天:續接 session")
struct NewChatResumeTests {
    static let sessions = [
        HostServiceProtocol.HistorySession(
            id: "48b84c34-58a1-465f-94b2-370ed0699957", modified: "2026-11-20T15:02:11Z", summary: "Add a daily watering reminder to README.md"),
        HostServiceProtocol.HistorySession(id: "0b9e6f1c-2d4a-4c8e-9f00-5a1b2c3d4e5f", modified: "2026-11-19T09:40:03Z"),
    ]

    /// 回 session 清單、建立 workspace(w4)、啟動 agent(就緒)與送出訊息的主機服務。
    static func hostService(hostServiceVersion: String = "0.19.0") -> InMemoryHostService {
        let savedSessions = sessions
        return InMemoryHostService(hostServiceVersion: hostServiceVersion) { message in
            switch message {
            case .sessionsList(let request): [.sessionsListResult(.init(requestId: request.requestId, sessions: savedSessions))]
            case .workspaceCreate(let request): [.workspaceCreateResult(.init(requestId: request.requestId, workspaceId: "w4", rootPaneId: "w4:p1"))]
            case .agentStart(let request): [.agentStartResult(.init(requestId: request.requestId, launchPending: false))]
            case .agentPrompt(let request): [.agentPromptResult(.init(requestId: request.requestId, delivery: "submitted"))]
            default: InMemoryHostService.rejectsUnhandled(message)
            }
        }
    }

    static func model(_ service: InMemoryHostService) -> NewChatModel {
        let folders = AbsolutePathNewChatFolders()
        return NewChatModel(launcher: NewChatLauncher(client: HerdrClient(connection: service.connection()), folders: folders), folders: folders)
    }

    @Test("選了資料夾後讀清單:新到舊、預設選「新的聊天」,sessions.list 帶資料夾與 agent 種類")
    func listsSessions() async throws {
        let service = Self.hostService()
        let model = Self.model(service)
        model.folder = " /Users/demo/ledger "

        await model.refreshSessions()

        guard case .loaded(let sessions) = model.sessions else { Issue.record("sessions: \(model.sessions)"); return }
        #expect(sessions.map(\.id) == ["48b84c34-58a1-465f-94b2-370ed0699957", "0b9e6f1c-2d4a-4c8e-9f00-5a1b2c3d4e5f"])
        #expect(sessions[0].summary == "Add a daily watering reminder to README.md")
        #expect(sessions[1].summary == nil)
        #expect(sessions[0].modified != nil)
        #expect(model.choice == .new)
        guard case .sessionsList(let request)? = service.requests(of: "sessions.list").first else { Issue.record("沒有送出 sessions.list"); return }
        #expect(request.cwd == "/Users/demo/ledger")
        #expect(request.agentKind == .claude)
    }

    @Test("換 agent 或資料夾:選擇回到「新的聊天」;Gemini 這類不能續接的 agent 不讀清單")
    func resetsChoiceAndSkipsUnsupportedAgents() async {
        let service = Self.hostService()
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        await model.refreshSessions()
        model.choice = .resume("48b84c34-58a1-465f-94b2-370ed0699957")

        model.agent = .gemini
        #expect(model.choice == .new)
        await model.refreshSessions()

        #expect(model.sessions == .idle)
        #expect(service.requests(of: "sessions.list").count == 1, "只有換 agent 之前的那次")
    }

    @Test("沒有主機服務最貼近的是版本太舊(HTTPS 握手一定帶版本;#752 決議不退回 SSH):不送 sessions.list,提示更新")
    func missingHostServiceDoesNotFallBack() async {
        let service = Self.hostService(hostServiceVersion: InMemoryHostService.outdatedHostServiceVersion)
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        #expect(model.sessions == .updateRequired(HostServiceUpdates.commands(installed: InMemoryHostService.outdatedHostServiceVersion)))
        #expect(service.requests.isEmpty)
    }

    @Test("主機服務版本太舊:附依已安裝版本的更新指令,不送 sessions.list")
    func outdatedHostService() async {
        let service = Self.hostService(hostServiceVersion: "0.6.0")
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        #expect(model.sessions == .updateRequired(HostServiceUpdates.commands(installed: "0.6.0")))
        #expect(service.requests.isEmpty)
    }

    @Test("一時連不上主機:說明並可重試,不當成「需要主機服務」也不記住;重試成功就讀清單")
    func unreachableHostCanRetry() async {
        let service = Self.hostService()
        service.setOpenFailure(HostServiceError.unreachable)
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        guard case .failed = model.sessions else { Issue.record("sessions: \(model.sessions)"); return }

        service.setOpenFailure(nil)
        await model.refreshSessions()

        guard case .loaded(let sessions) = model.sessions else { Issue.record("sessions: \(model.sessions)"); return }
        #expect(sessions.count == 2)
    }

    @Test("續接的 session 對話紀錄已不在主機上(transcript_absent):說明這份記錄找不到,不是通用錯誤")
    func absentTranscriptHasOwnMessage() async {
        let service = Self.hostService()
        service.fail("agent.start", code: .transcriptAbsent)
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        model.choice = .resume("48b84c34-58a1-465f-94b2-370ed0699957")

        let workspace = await model.start()

        #expect(workspace == nil)
        #expect(model.error?.contains("no longer on the host") == true, "error: \(model.error ?? "nil")")
    }

    @Test("續接時第一則訊息可以留空;全新的聊天仍要訊息")
    func resumeAllowsEmptyMessage() async {
        let model = Self.model(Self.hostService())
        model.folder = "/Users/demo/ledger"
        #expect(!model.canStart)

        model.choice = .resume("48b84c34-58a1-465f-94b2-370ed0699957")
        #expect(model.canStart)
        #expect(model.isResuming)

        model.choice = .new
        #expect(!model.canStart)
    }

    @Test("續接開始:agent.start 帶 resume_session、訊息留空就不送 agent.prompt")
    func startsResumedChat() async {
        let service = Self.hostService()
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        model.choice = .resume("48b84c34-58a1-465f-94b2-370ed0699957")

        let workspace = await model.start()

        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(service.requests.map(\.operation) == ["workspace.create", "agent.start"], "只有 workspace.create 與 agent.start")
        guard case .agentStart(let start)? = service.requests.last else { Issue.record("最後一個請求不是 agent.start"); return }
        #expect(start.resumeSession == "48b84c34-58a1-465f-94b2-370ed0699957")
        #expect(model.unsentMessage == nil)
    }

    @Test("全新的聊天開始:agent.start 不帶 resume_session")
    func newChatDoesNotResume() async {
        let service = Self.hostService()
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        model.message = "Fix it"

        _ = await model.start()

        guard case .agentStart(let start)? = service.requests(of: "agent.start").first else { Issue.record("沒有送出 agent.start"); return }
        #expect(start.resumeSession == nil)
    }
}
