import Foundation
import PurrdrAgentFeatures

/// 用量頁空狀態的下一步(#1267、ADR-0023 補遺):用量頁只顯示結果,讀取用量的開關只在主機 > Agent 展開內,
/// 所以沒有任何用量時,頁內導向「哪台主機的 Agent 頁」(沒有主機就先新增主機)。純值,可單測。
enum UsageSetupGuide {
    enum Step: Equatable {
        case addHost
        case hostAgents(UUID, name: String)

        /// 點了去哪:那台主機的 Agent 頁(從用量頁進去是第 3 層)或新增主機引導。
        var route: SettingsRoute {
            switch self {
            case .addHost: .addHost
            case .hostAgents(let id, _): .agents(.host(id))
            }
        }
    }

    /// 每台已存主機一個入口(依清單順序);範例主機不列。沒有已存主機時只有「新增主機」。
    static func steps(hosts: [(selection: HostSelection, name: String)]) -> [Step] {
        let saved = hosts.compactMap { host -> Step? in
            guard case .host(let id) = host.selection else { return nil }
            return .hostAgents(id, name: host.name)
        }
        return saved.isEmpty ? [.addHost] : saved
    }
}
