import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新聊天的權限模式與略過權限的確認(#795)。
@MainActor
@Suite("新增聊天:權限確認")
struct NewChatAntigravityAndPermissionTests {
    static func hostService(hostServiceVersion: String = "0.19.0") -> InMemoryHostService {
        InMemoryHostService(hostServiceVersion: hostServiceVersion) { message in
            switch message {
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

    @Test("只有 Claude 有權限模式")
    func onlyClaudeHasPermissionMode() async {
        let model = Self.model(Self.hostService(hostServiceVersion: "0.19.0"))
        model.folder = "/Users/demo/ledger"

        #expect(model.supportsPermissionMode)
        model.agent = .agy
        #expect(!model.supportsPermissionMode)
    }

    @Test("略過權限與自動模式:沒確認就不開始;確認文字分開;換 Agent 回到預設")
    func permissionNeedsConfirmation() async {
        let model = Self.model(Self.hostService())
        model.folder = "/Users/demo/ledger"
        model.message = "hello"

        model.permissionMode = .bypassPermissions
        let bypassText = model.permissionConfirmationMessage
        model.permissionMode = .auto
        let autoText = model.permissionConfirmationMessage

        #expect(bypassText != nil && autoText != nil && bypassText != autoText)
        #expect(await model.start() == nil)
        #expect(!model.isStarting)
        model.permissionMode = .plan
        #expect(model.permissionConfirmationMessage == nil)
        model.permissionMode = .bypassPermissions
        model.agent = .agy
        #expect(model.permissionMode == .agentDefault)
    }

    @Test("主機關閉略過權限:顯示專屬說明,不是看不懂的回應")
    func hostDisabledBypassIsExplained() {
        let text = NewChatModel.message(for: HostServiceError.bypassPermissionsDisabled)
        #expect(text == HostErrorText.message(for: HostServiceError.bypassPermissionsDisabled))
        #expect(text != HostErrorText.message(for: HostServiceError.unexpectedResponse))
    }

    @Test("確認過略過權限才開始:agent.start 帶 bypassPermissions;沒確認什麼都不送")
    func confirmedBypassStartsWithMode() async {
        let service = Self.hostService(hostServiceVersion: "0.19.0")
        let model = Self.model(service)
        model.folder = "/Users/demo/ledger"
        model.message = "hello"
        model.permissionMode = .bypassPermissions

        #expect(await model.start() == nil)
        #expect(service.requests.isEmpty)
        let workspace = await model.start(confirmedPermission: true)

        #expect(workspace != nil)
        guard case .agentStart(let start)? = service.requests(of: "agent.start").first else { Issue.record("沒有送出 agent.start"); return }
        #expect(start.permissionMode == .bypassPermissions)
    }
}
