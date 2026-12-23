import PurrdrAgentFeatures
import SwiftUI

/// 聊天列表沒有任何聊天、因為主機的 herdr 還沒準備好(#1580):說明下一步,一鍵到那台主機的 herdr 頁。
struct HerdrNotReadyEmptyState: View {
    let waiting: MergedAgentListModel.HostNotReady
    let window: TopNavigationModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ContentUnavailableView {
            Label(waiting.reason.connectedTitle, systemImage: "wrench.and.screwdriver")
        } description: {
            // 輔助字級不放說明:內容高過畫面時系統的大標題與空狀態會互相重排、停不下來(繁中最大字級實測,#1580)。
            if !dynamicTypeSize.isAccessibilitySize { Text("Open the host to finish setting it up.") }
        } actions: {
            if let window, case .host(let id) = waiting.host {
                Button("Finish Setup") { window.openHerdrSetup(of: id) }
                    .primaryInlineButton()
                    .accessibilityIdentifier("agentList.finishSetup")
            }
        }
        .emptyStateLabels()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentList.herdrNotReady")
    }
}
