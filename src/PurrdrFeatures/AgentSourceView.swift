import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 主機頁上一個對話來源的狀態與處理步驟(#1603)。內容只看狀態;名稱與指令裡的識別碼都由主機給,不依來源分支。
/// 指令以 purrdr.host 的 `purrdr <來源> connect` 與該來源自己的配對指令為準。
struct AgentSourceGuide: Equatable {
    /// 列尾的狀態文字。
    var value: String
    var headline: String
    var steps: [AddHostGuideInstruction]
    /// 有事要做:列可以點進去,列尾加提示。
    var needsAction: Bool

    init(_ source: AgentSourceStatus) {
        let name = source.name
        switch source.state {
        case .available:
            value = String(localized: "Connected")
            headline = String(localized: "\(name) is connected.")
            steps = []
        case .notRunning:
            value = String(localized: "Not Running")
            headline = String(localized: "\(name) isn’t running on this host.")
            steps = [AddHostGuideInstruction(text: String(localized: "On that host, open \(name)."))]
        case .reconnectRequired:
            value = String(localized: "Needs Reconnecting")
            headline = String(localized: "\(name) needs to be connected again.")
            steps = Self.reconnectSteps(source)
        case .unsupportedVersion:
            value = String(localized: "Update Needed")
            headline = String(localized: "This version of \(name) doesn’t work with Purrdr yet.")
            steps = [
                AddHostGuideInstruction(text: String(localized: "On that host, open \(name) and update it to the newest version.")),
                AddHostGuideInstruction(text: Self.pasteInNewWindow, command: "purrdr update --yes"),
            ]
        case .unknown:
            value = String(localized: "Unknown")
            headline = String(localized: "Purrdr can’t tell how \(name) is doing.")
            steps = []
        }
        needsAction = !steps.isEmpty
    }

    private static var pasteInNewWindow: String {
        String(localized: "On that host, open Terminal or PowerShell, paste this line, then press Enter.")
    }

    private static func reconnectSteps(_ source: AgentSourceStatus) -> [AddHostGuideInstruction] {
        // 識別碼會進到使用者貼進終端機的指令:只接受單純的指令名稱。
        let id = source.id
        guard let first = id.first, first.isASCII, first.isLowercase,
              id.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-" || $0 == "_") })
        else {
            return [AddHostGuideInstruction(text: String(localized: "On that host, open \(source.name) and connect it to Purrdr again."))]
        }
        return [
            AddHostGuideInstruction(text: pasteInNewWindow, command: "\(id) pair --mobile --address 127.0.0.1"),
            AddHostGuideInstruction(text: String(localized: "Copy the link that appears.")),
            AddHostGuideInstruction(
                text: String(localized: "In the same window, paste this line, then press Enter."), command: "purrdr \(id) connect"),
            AddHostGuideInstruction(
                text: String(localized: "Paste the link you copied, then press Enter. The link stays hidden while you paste.")),
        ]
    }
}

/// 主機頁的來源列:有事要做時點得進處理步驟。
struct AgentSourceRow: View {
    let host: HostSelection
    let source: AgentSourceStatus

    var body: some View {
        let guide = AgentSourceGuide(source)
        Group {
            if guide.needsAction {
                NavigationLink(value: SettingsRoute.agentSource(host, source.id)) { row(guide) }
            } else {
                row(guide).accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("hosts.source.\(source.id)")
    }

    private func row(_ guide: AgentSourceGuide) -> some View {
        HostRowLabel(verbatim: source.name, detail: Text(verbatim: guide.value), attention: guide.needsAction)
    }
}

/// 一個來源的處理步驟頁;狀態跟著主機更新,好了就換成「已連接」。
struct AgentSourcePage: View {
    let source: AgentSourceStatus

    var body: some View {
        let guide = AgentSourceGuide(source)
        ScrollView {
            VStack(spacing: GuideMetrics.cardSpacing) {
                Group {
                    if source.state == .available {
                        Label { Text(verbatim: guide.headline) } icon: { Image(systemName: "checkmark.circle") }
                            .keepsIconColor()
                    } else {
                        Text(verbatim: guide.headline)
                            .font(.headline)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("agentSource.headline")
                .guideCard()
                InstructionSteps(steps: guide.steps)
                if guide.needsAction {
                    Text("This page updates by itself.")
                        .font(.footnote) // help:exempt 進度說明,不是功能說明
                        .foregroundStyle(.palette(.inkSecondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 560)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("agentSource.page")
        .navigationTitle(source.name)
        .hidesCollapsedTitle()
    }
}
