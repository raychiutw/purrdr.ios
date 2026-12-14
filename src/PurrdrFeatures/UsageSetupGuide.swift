import Foundation
import PurrdrAgentFeatures

/// 用量頁空狀態的下一步(#1267、ADR-0023 補遺):用量頁只顯示結果,讀取用量的開關只在主機 > Agent 展開內
/// (目前只有 Antigravity 有開關;Claude Code 與 Codex 經主機服務自動讀取,沒有開關)。
/// 所以只為「有可開的開關」的主機列入口;沒有任何主機有開關時說明自動讀取並導向新增主機,不給點進去沒東西的死路。純值,可單測。
enum UsageSetupGuide {
    /// 空狀態上方的一句說明。
    enum Message: Equatable {
        /// 有主機可以開啟用量讀取:請從下面挑一台。
        case turnOn
        /// 沒有可開的開關:Claude Code 與 Codex 自動讀取,有主機連上後就會顯示。
        case automatic
    }

    enum Step: Equatable {
        case addHost
        case hostAgents(UUID, name: String)

        /// 點了去哪:那台主機的詳細頁(Agent 就地展開,#1354;從用量頁進去是第 2 層)或新增主機引導。
        var route: SettingsRoute {
            switch self {
            case .addHost: .addHost
            case .hostAgents(let id, _): .host(.host(id))
            }
        }
    }

    struct Guide: Equatable {
        var message: Message
        var steps: [Step]
    }

    /// `canTurnOn`:這台主機有啟用的 Agent、它有用量讀取開關、而且還沒開。範例主機不列。
    static func guide(hosts: [(selection: HostSelection, name: String, canTurnOn: Bool)]) -> Guide {
        let steps = hosts.compactMap { host -> Step? in
            guard host.canTurnOn, case .host(let id) = host.selection else { return nil }
            return .hostAgents(id, name: host.name)
        }
        return steps.isEmpty ? Guide(message: .automatic, steps: [.addHost]) : Guide(message: .turnOn, steps: steps)
    }
}
