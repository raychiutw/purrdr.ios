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
        let next = hostTools?.ades(waiting.host)?.nextStep ?? .none
        ContentUnavailableView {
            Label(next.connectedTitle(waiting.reason), systemImage: "wrench.and.screwdriver")
        } description: {
            if case .choose = next {
                Text("Pick the tool you want to use on this host. You can add the other one later.")
            } else {
                Text("Open the host to finish setting it up.")
            }
        } actions: {
            if let window, case .host(let id) = waiting.host {
                switch next {
                case .choose(let tools):
                    ForEach(tools) { tool in
                        Button("Set Up \(tool.name)") { window.openToolSetup(tool, of: id) }
                            .primaryInlineButton()
                            .accessibilityIdentifier("agentList.setUp.\(tool.id)")
                    }
                case .setUp(let tool):
                    Button("Finish Setup") { window.openToolSetup(tool, of: id) }
                        .primaryInlineButton()
                        .accessibilityIdentifier("agentList.finishSetup")
                case .none:
                    Button("Finish Setup") { window.openHerdrSetup(of: id) }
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
