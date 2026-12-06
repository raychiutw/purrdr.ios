import SwiftUI

/// 「回到最新」圓形玻璃按鈕(聊天 #476 與終端機 #922 共用):系統 `.glass` 圓形按鈕,
/// 「減少透明度」由系統處理,不自加尺寸與玻璃(spec #612、#627)。位置由呼叫端放在內容底部正中、輸入區上方。
struct JumpToLatestButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Jump to Latest", systemImage: "arrow.down")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .padding(.bottom, 8)
        .accessibilityIdentifier(identifier)
    }
}
