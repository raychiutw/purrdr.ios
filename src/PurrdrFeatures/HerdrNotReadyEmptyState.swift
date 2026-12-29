import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 聊天列表沒有任何聊天、因為主機上沒有能用的工具(#1580、#1716):說明下一步,一鍵到設定它的頁面;一個都沒裝時請使用者選。
struct HerdrNotReadyEmptyState: View {
    let waiting: MergedAgentListModel.HostNotReady
    let window: TopNavigationModel?

    @Environment(\.hostTools) private var hostTools
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let known = hostTools?.ades(waiting.host)?.nextStep
        let next = known ?? .none
        ContentUnavailableView {
            Label(HostNotReadyText(known, reason: waiting.reason).title, systemImage: "wrench.and.screwdriver")
        } description: {
            if known == nil {
                Text("Checking…")
            } else if case .choose = next {
                Text("Pick the tool you want to use on this host. You can add the other one later.")
            } else {
                Text("Open the host to finish setting it up.")
            }
        } actions: {
            if let window, known != nil, case .host(let id) = waiting.host {
                if case .choose(let tools) = next {
                    // 地位相同:不把任何一個做成主要按鈕。
                    ForEach(tools) { tool in
                        Button("Set Up \(tool.name)") { window.openToolSetup(tool, of: id) }
                            .barSecondaryButton()
                            .accessibilityIdentifier("agentList.setUp.\(tool.id)")
                    }
                } else {
                    Button("Finish Setup") {
                        if case .setUp(let tool) = next { window.openToolSetup(tool, of: id) } else { window.openHerdrSetup(of: id) }
                    }
                    .primaryInlineButton()
                    .accessibilityIdentifier("agentList.finishSetup")
                }
            }
        }
        .emptyStateLabels()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentList.herdrNotReady")
        .scrollableEmptyState()
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await hostTools?.watch(waiting.host) }
        }
    }
}
