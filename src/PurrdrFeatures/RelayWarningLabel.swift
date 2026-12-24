import PurrdrDesign
import SwiftUI

/// 中繼區塊的警示列(權杖到期、需要更新、用量偏高;橙色警示,不是錯誤):文字用主要色,警告色只上在圖示(DESIGN.md「橙色警示」)。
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
