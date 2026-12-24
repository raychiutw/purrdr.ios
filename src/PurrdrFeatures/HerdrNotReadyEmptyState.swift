import PurrdrAgentFeatures
import SwiftUI

/// 聊天列表沒有任何聊天、因為主機的 herdr 還沒準備好(#1580):說明下一步,一鍵到那台主機的 herdr 頁。
struct HerdrNotReadyEmptyState: View {
    let waiting: MergedAgentListModel.HostNotReady
    let window: TopNavigationModel?

    var body: some View {
        ContentUnavailableView {
            Label(waiting.reason.connectedTitle, systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Open the host to finish setting it up.")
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
        .scrollableEmptyState()
    }
}
