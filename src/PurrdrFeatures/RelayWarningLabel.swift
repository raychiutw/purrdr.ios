import PurrdrDesign
import SwiftUI

/// 橙色警示列,不是錯誤(中繼區塊的權杖到期、需要更新、用量偏高;請求卡的看不見字元提醒):文字用主要色,警告色只上在圖示(DESIGN.md「橙色警示」)。
struct RelayWarningLabel<Title: View>: View {
    let systemImage: String
    let title: Title

    init(systemImage: String = "exclamationmark.triangle.fill", @ViewBuilder title: () -> Title) {
        self.systemImage = systemImage
        self.title = title()
    }

    var body: some View {
        Label {
            title
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.palette(.statusNeedsYou))
        }
    }
}
