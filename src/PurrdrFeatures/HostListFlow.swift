import Foundation
import Observation
import PurrdrCore

/// 主機 tab 內 push 的畫面。
enum HostRoute: Hashable {
    /// 新增主機引導(#341)。
    case add
    /// 連線設定(第 2 階):連線方式、位址、登入、配對碼、測試連線,主機指紋與 herdr 路徑收在其中的「進階」。
    case connectionSettings(UUID)
    case share(UUID)
    case hostServiceUpdate(UUID)
    /// 主機服務沒裝、太舊或連不上時:檢查、同意、代裝或更新(#778,ADR-0018)。
    case hostServiceInstall(UUID)
    /// 匯入的連結不是 Purrdr 主機，或是新版 app 做的。
    case importFailed
    /// 新增主機引導的捷徑(#344):匯入連結直接到測試連線／配對,同步來還沒配對的主機直接到配對。
    case importGuide(URL)
    case pairGuide(UUID)
    /// 工具區的登入 Shell(第 2 階)。
    case loginShell
    /// 所有主機用量頁(#794)。
    case allUsage

    /// 這個路由推進去的頁面種類(階數規則見 `HostPageKind.depth`)。
    var page: HostPageKind {
        switch self {
        case .add, .importGuide, .pairGuide: .addGuide
        case .connectionSettings: .connectionSettings
        case .share: .share
        case .hostServiceUpdate, .hostServiceInstall: .hostServiceUpdate
        case .loginShell: .loginShell
        case .allUsage: .allUsage
        case .importFailed: .importFailed
        }
    }

    var hostID: UUID? {
        if case .connectionSettings(let id) = self { return id }
        return nil
    }
}

extension HostRoute: HidesTabBarOnPush {
    /// 只有登入 Shell 隱藏;其餘子頁保留 tab bar。
    var hidesTabBar: Bool { self == .loginShell }
}

/// 主機清單的導覽與刪除確認(#235)。
@MainActor
@Observable
final class HostListFlow {
    var path: [HostRoute] = []

    /// 點列尾 ⓘ:開那台主機的編輯器。
    func showDetails(of id: UUID) {
        path.append(.connectionSettings(id))
    }

    /// 從外部(主機服務通知)開那台主機的編輯器：換掉原本推入的畫面。
    func openEditor(of id: UUID) {
        path = [.connectionSettings(id)]
    }

    /// 引導最後一頁的「Pair This Host First」:換成那台主機的配對引導。
    func openPairing(of id: UUID) {
        path = [.pairGuide(id)]
    }

    /// 等確認的刪除;有值時顯示確認對話框。
    var pendingDeletion: HostDeletionRequest?

    /// 滑動或選單的「刪除」:先問，不直接刪。
    func requestDeletion(of id: UUID, name: String) {
        pendingDeletion = HostDeletionRequest(id: id, name: name)
    }

    func cancelDeletion() {
        pendingDeletion = nil
    }

    /// 使用者確認後刪掉對話框顯示的那台。帶著 `request`:按下時系統先收起對話框，`pendingDeletion` 已被清掉。
    func confirmDeletion(of request: HostDeletionRequest, _ delete: (UUID) async throws -> Void) async throws {
        pendingDeletion = nil
        try await delete(request.id)
    }
}

/// 等使用者確認的刪除主機。
struct HostDeletionRequest: Equatable {
    var id: UUID
    var name: String
}
