import Foundation
import PurrdrCore

/// 需要版本門檻或特殊錯誤對應的 herdr method(method 字串只寫在這裡;`HTTPSTypedOperations` 的 `perform` 用它登記版本門檻)。
enum HerdrMethod: String {
    case agentPrompt = "agent.prompt"
    case workspaceCreate = "workspace.create"
    case workspaceRename = "workspace.rename"
    case tabRename = "tab.rename"
    case workspaceClose = "workspace.close"
    /// 主機服務 0.15.0 起(`HostServiceFeature.tabClose`)。
    case tabClose = "tab.close"
    /// 主機服務 0.15.0 起(`HostServiceFeature.tabCreate`)。
    case tabCreate = "tab.create"
    case worktreeCreate = "worktree.create"
    case agentStart = "agent.start"
    case sessionsList = "sessions.list"

    /// 這個 method 需要的主機服務功能(版本門檻);`nil` 是一開始就有的。
    var requiredFeature: HostServiceFeature? {
        switch self {
        case .workspaceCreate, .workspaceRename, .workspaceClose, .worktreeCreate, .agentStart: .workspaceOperations
        case .tabRename: .tabRename
        case .tabClose: .tabClose
        case .tabCreate: .tabCreate
        case .sessionsList: .sessionResume
        default: nil
        }
    }
}

extension HerdrMethod {
    /// agent.start 的啟動參數換成主機服務的欄位:開頭的 `--permission-mode <值>` 是 `permission_mode`,其餘照順序放 `args`(是否允許由主機服務判定,#795)。
    /// 設定檔的啟動參數(Codex 的 `--no-daemon`,#400)由主機服務自己加,先整組略過(只略過前綴那一組,使用者自己帶的同名參數不在其內)。
    static func startFields(
        kind: String, arguments original: [String], method: String
    ) throws -> (mode: HostServiceProtocol.ClaudePermissionMode?, args: [String]) {
        let launchArguments = AgentCatalog.profile(forHerdrName: kind).session.launchArguments
        var arguments = original
        if !launchArguments.isEmpty, arguments.starts(with: launchArguments) { arguments.removeFirst(launchArguments.count) }
        var mode: HostServiceProtocol.ClaudePermissionMode?
        if arguments.count >= 2, arguments[0] == "--permission-mode" {
            guard let parsed = HostServiceProtocol.ClaudePermissionMode(rawValue: arguments[1]) else { throw HostServiceError.unsupported(method) }
            mode = parsed
            arguments.removeFirst(2)
        }
        return (mode, arguments)
    }
}
