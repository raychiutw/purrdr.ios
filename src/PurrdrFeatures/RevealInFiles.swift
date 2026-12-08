import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 聊天檔案卡片「在檔案中顯示」的規則(#1142、spec #1131 故事 29):純函式,不碰主機。
///
/// 顯示條件:主機檔案管理可用(`FileManagementGate` 是 `.available`:主機服務有宣告、這台主機的開關開著、連得上)、
/// 而且檔案所在的資料夾在某個允許的根目錄之內。回傳的是要推進檔案 tab 的資料夾路徑鏈(返回一頁一頁退回,ADR-0029):
/// 檔案 tab 的第一層是預設根目錄(家目錄),所以預設根目錄本身不推;其他根目錄從它自己開始往下一層一層。
package enum RevealInFilesRule {
    /// 在檔案中顯示這個路徑要推入的資料夾路徑鏈(從淺到深,最後一個是檔案所在的資料夾);不該顯示時是 `nil`。
    /// 檔案就在預設根目錄的最上層時是空陣列(留在檔案 tab 第一層)。
    package static func folderRoutes(forFile path: String, roots: [HostFilesRoot]?, gate: FileManagementGate.State) -> [String]? {
        guard gate == .available, let roots, HostPathSyntax.isAbsolute(path), let folder = HostPathSyntax.parent(of: path) else { return nil }
        // 最深的符合者優先(根目錄之間可能互相包含)。
        let containing = roots.filter { contains(root: $0.path, path: folder) }
        guard let root = containing.max(by: { $0.path.count < $1.path.count }) else { return nil }
        var chain = [folder]
        var current = folder
        while !samePath(current, root.path), let parent = HostPathSyntax.parent(of: current), contains(root: root.path, path: parent) {
            chain.append(parent)
            current = parent
        }
        chain.reverse()
        // 預設根目錄是檔案 tab 的第一層,不重複推。
        if root.isDefault, let first = chain.first, samePath(first, root.path) { chain.removeFirst() }
        return chain
    }

    /// `path` 是 `root` 本身或在它底下(以整段路徑比對,`/a/bc` 不算在 `/a/b` 底下)。Windows 磁碟機路徑不分大小寫。
    package static func contains(root: String, path: String) -> Bool {
        let rootParts = normalizedParts(root)
        let pathParts = normalizedParts(path)
        return pathParts.count >= rootParts.count && Array(pathParts.prefix(rootParts.count)) == rootParts
    }

    private static func samePath(_ lhs: String, _ rhs: String) -> Bool { normalizedParts(lhs) == normalizedParts(rhs) }

    private static func normalizedParts(_ path: String) -> [String] {
        let parts = HostPathSyntax.components(path).map(String.init)
        return HostPathSyntax.isWindowsDrivePath(path) ? parts.map { $0.lowercased() } : parts
    }
}

/// 一台主機的「在檔案中顯示」資料來源:閘門狀態加上允許的根目錄(只讀一次,失敗下次再試)。
@MainActor
@Observable
package final class RevealInFilesSource {
    package private(set) var roots: [HostFilesRoot]?

    private let gate: FileManagementGate
    private let reader: (any HostFileManaging)?
    @ObservationIgnored private var isPreparing = false

    package init(gate: FileManagementGate, reader: (any HostFileManaging)?) {
        self.gate = gate
        self.reader = reader
    }

    /// 在聊天裡還沒人檢查過閘門時先判斷一次,可用才讀允許的根目錄;讀不到就維持不顯示。
    package func prepare() async {
        guard !isPreparing, roots == nil, reader != nil else { return }
        isPreparing = true
        defer { isPreparing = false }
        if gate.state == .checking { await gate.refresh() }
        guard gate.state == .available, let reader else { return }
        roots = try? await reader.filesRoots().roots
    }

    /// 這個檔案要推入的資料夾路徑鏈;不該顯示「在檔案中顯示」時是 `nil`。
    package func folderRoutes(forFile path: String) -> [String]? {
        RevealInFilesRule.folderRoutes(forFile: path, roots: roots, gate: gate.state)
    }
}

/// 要檔案 tab 開到哪裡(`TopNavigationModel.pendingFilesReveal`):哪台主機、從淺到深的資料夾路徑鏈。
package struct FilesRevealRequest: Equatable {
    package var host: HostSelection
    package var routes: [String]
    /// 連點同一個檔案也算新的請求。
    package var serial: Int
}

/// 檔案卡片取得「在檔案中顯示」資料來源與動作的環境;沒設定(Subagent、Pane 視窗等)時卡片不顯示這一項。
struct RevealInFilesContext {
    var source: @MainActor (HostSelection) -> RevealInFilesSource
    var reveal: @MainActor (HostSelection, [String]) -> Void
}

extension EnvironmentValues {
    @Entry var revealInFiles: RevealInFilesContext?
}
