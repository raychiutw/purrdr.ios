import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新聊天:恢復 Antigravity 的對話(任何連線方式)與略過權限的確認(#795)。
@MainActor
@Suite("新增聊天:Antigravity 與權限確認")
struct NewChatAntigravityAndPermissionTests {
    static func model(_ service: InMemoryHostService) -> NewChatModel {
        NewChatResumeTests.model(service)
    }

    @Test("Antigravity 列不出過去的對話:退回「接續最近一次」,不送 sessions.list")
    func antigravityFallsBackToContinueLatest() async {
        let service = NewChatResumeTests.hostService(hostServiceVersion: "0.19.0")
        let model = Self.model(service)
        model.agent = .agy
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        #expect(model.canContinueLast)
        #expect(model.sessions == .loaded([]))
        #expect(service.requests.isEmpty)
    }

    @Test("Antigravity 在不收啟動參數的主機服務(0.18.2):附更新指令,不提供接續")
    func antigravityNeedsNewerHostService() async {
        let service = NewChatResumeTests.hostService(hostServiceVersion: "0.18.2")
        let model = Self.model(service)
        model.agent = .agy
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        #expect(!model.canContinueLast)
        guard case .updateRequired = model.sessions else { Issue.record("sessions: \(model.sessions)"); return }
    }

    @Test("沒有主機服務最貼近的是版本太舊(舊的 SSH 路徑):不退回舊路,同樣附更新指令")
    func antigravityWithoutHostServiceShowsUpdate() async {
        let model = Self.model(NewChatResumeTests.hostService(hostServiceVersion: InMemoryHostService.outdatedHostServiceVersion))
        model.agent = .agy
        model.folder = "/Users/demo/ledger"

        await model.refreshSessions()

        #expect(!model.canContinueLast)
        guard case .updateRequired = model.sessions else { Issue.record("sessions: \(model.sessions)"); return }
    }

    @Test("Claude 沒有「接續最近一次」:清單照舊")
    func claudeHasNoContinueLatest() async {
        let model = Self.model(NewChatResumeTests.hostService(hostServiceVersion: "0.19.0"))
        model.folder = "/Users/demo/ledger"

        #expect(!model.canContinueLast)
        #expect(model.supportsPermissionMode)
        model.agent = .agy
        #expect(!model.supportsPermissionMode)
    }

    @Test("略過權限與自動模式:沒確認就不開始;確認文字分開;換 Agent 回到預設")
    func permissionNeedsConfirmation() async {
        let model = Self.model(NewChatResumeTests.hostService())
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
        let service = NewChatResumeTests.hostService(hostServiceVersion: "0.19.0")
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

    @Test("Antigravity 選「接續最近一次」:訊息可留空,agent.start 的 args 帶 -c")
    func continueLatestStartsWithFlag() async {
        let service = NewChatResumeTests.hostService(hostServiceVersion: "0.19.0")
        let model = Self.model(service)
        model.agent = .agy
        model.folder = "/Users/demo/ledger"
        model.choice = .continueLast

        let workspace = await model.start()

        #expect(workspace != nil)
        guard case .agentStart(let start)? = service.requests(of: "agent.start").first else { Issue.record("沒有送出 agent.start"); return }
        #expect(start.args == ["-c"])
    }
}
