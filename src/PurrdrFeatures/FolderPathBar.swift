import PurrdrDesign
import SwiftUI

/// 資料夾畫面共用的路徑列(檔案頁、新增聊天的資料夾瀏覽、移動與複製的目的地):左邊固定一顆「上一層」,旁邊是可點的路徑;
/// 讀取時右端出現系統的小型進度指示,清單與標題都留在原處。
struct FolderPathBar: View {
    let crumbs: [FolderBreadcrumb]
    /// UI 測試的識別字開頭(`files`、`folderPicker`、`files.destination`)。
    let identifierPrefix: String
    var isLoading = false
    /// 回上一層;沒有上一層時是 `nil`(按鈕停用,位置不變)。
    let goUp: (() -> Void)?
    let go: (FolderBreadcrumb) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 8) {
            upButton
            FolderBreadcrumbBar(crumbs: crumbs, identifierPrefix: "\(identifierPrefix).crumb.", go: go)
            // 位置一直留著,出現與消失都不推動路徑。
            ZStack { if isLoading { DelayedProgressView() } }
                .frame(width: 24)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var upButton: some View {
        let button = Button("Up One Level", systemImage: "arrow.turn.left.up") { goUp?() } // listAction:exempt 路徑列的按鈕,樣式由共用按鈕修飾給
            .secondaryInlineButton(size: .compact)
            .disabled(goUp == nil)
            .accessibilityIdentifier("\(identifierPrefix).up")
        // 最大字級時只留圖示,路徑才放得下(VoiceOver 仍念「上一層」)。
        if typeSize.isAccessibilitySize {
            button.labelStyle(.iconOnly)
        } else {
            button.labelStyle(.titleAndIcon).fixedSize()
        }
    }
}

/// 第一次讀資料夾、還沒有任何內容時的一列:置中的系統進度指示。
struct FolderLoadingRow: View {
    let identifier: String

    var body: some View {
        DelayedProgressView()
            .frame(maxWidth: .infinity, minHeight: 88)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Loading folders…"))
            .accessibilityIdentifier(identifier)
            .clearRow()
            .listRowSeparator(.hidden)
    }
}

/// 系統進度指示,等超過約 0.3 秒才出現:一下子就讀完的不閃一下轉圈。
struct DelayedProgressView: View {
    @State private var isShown = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .opacity(isShown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { isShown = true }
            }
    }
}
