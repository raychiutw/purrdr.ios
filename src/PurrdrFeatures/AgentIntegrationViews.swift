import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// Agent 設定的畫面零件(#828、#1487):聊天上方的 inline 卡片(動線 C)與新增聊天的卡片(動線 B)。
/// 沒有同意畫面:顯示「正在設定…」或失敗原因加「再試一次」(= 再送一次啟用)。
/// 文字給不熟悉技術的人看:一步一句,指令可直接拷貝,技術細節不放前面。

/// 卡片顯示的是哪一步。
struct AgentIntegrationCard: View {
    let agentName: String
    let status: AgentIntegrationStatus
    let canInstall: Bool
    let install: () -> Void
    var idPrefix = "conversation.integration"
    /// 卡片出現的情境:聊天讀不到對話(預設),或提問只能到終端機回答(#949)。
    var context: Context = .chatUnreadable
    /// 讀不到狀態(`.unknown`)時的原因與「再試一次」(#949);沒給就不顯示重試。
    var readFailure: AgentIntegrationModel.ReadFailure?
    var retryStatus: (() -> Void)?
    /// 讀不到狀態時給使用者在主機上自己執行的指令(#989)。
    var manualCommand: String?

    typealias Context = AgentIntegrationCopy.Context

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch status {
            case .installing:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Setting up \(agentName)…")
                }
                .accessibilityIdentifier("\(idPrefix).installing")
            case .installed:
                Label("Almost Done", systemImage: "checkmark.circle")
                    .font(.headline)
                Text(AgentIntegrationCopy.restart(context, agentName: agentName))
                    .accessibilityIdentifier("\(idPrefix).restart")
            case .failed(let failure):
                ErrorLabel(
                    String(localized: "Couldn’t Set Up \(agentName)"), area: "AgentIntegration",
                    error: ErrorDescriptor(category: "AgentIntegration", code: String(describing: failure.reason)))
                    .font(.headline)
                Text(failure.message)
                    .accessibilityIdentifier("\(idPrefix).failure")
                if canInstall && failure.canRetry {
                    Button("Try Again", action: install)
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).retry")
                }
                if failure.canRetry {
                    AgentIntegrationManualCommand(command: failure.manualCommand, idPrefix: idPrefix)
                }
            case .unknown where context == .terminalAnswer || retryStatus != nil:
                // 讀不到狀態:說明原因並給「再試一次」,不是什麼都不顯示(#949)。
                Label("Can’t Check \(agentName) Yet", systemImage: "wrench.and.screwdriver")
                    .font(.headline)
                Text((readFailure ?? .unreachable).message)
                    .accessibilityIdentifier("\(idPrefix).readFailure")
                if let retryStatus, readFailure != .readOnly {
                    Button("Try Again", action: retryStatus)
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).retryStatus")
                }
                if let manualCommand {
                    AgentIntegrationManualCommand(command: manualCommand, idPrefix: idPrefix)
                }
            case .needsInstall, .unknown, .fine:
                if canInstall {
                    // 「正在設定…」只給真的在進行中的 `.installing`;還沒送出啟用(或送了仍沒好)時給「再試一次」,不空轉。
                    Text("\(agentName) isn’t set up yet.")
                        .accessibilityIdentifier("\(idPrefix).notSetUp")
                    Button("Try Again", action: install)
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).retry")
                } else {
                    Text(AgentIntegrationCopy.readOnly(context))
                        .accessibilityIdentifier("\(idPrefix).readOnly")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(idPrefix)
    }
}

/// 失敗時可直接拷貝到主機的指令(一步一句)。
struct AgentIntegrationManualCommand: View {
    let command: String
    let idPrefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Or paste this on the host:")
                .font(.footnote) // help:exempt (c) 主機上的步驟
                .foregroundStyle(.secondaryText)
            Text(verbatim: command)
                .font(.purrdr(.command))
                .textSelection(.enabled)
                .padding(10)
                .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("\(idPrefix).command")
            Button("Copy", systemImage: "document.on.document") { Clipboard.copy(command) }
                .secondaryInlineButton(size: .compact)
                .accessibilityLabel(Text("Copy \(command)"))
                .accessibilityIdentifier("\(idPrefix).copy")
        }
    }
}

extension AgentIntegrationCopy {
    static func name(of agent: AgentID) -> String {
        AgentCatalog.profile(for: agent).presentation.displayName ?? agent.canonicalName
    }
}

/// 提問(或核准)只能到終端機回答時,卡片說明下方的整合入口(#949):沒設定好就顯示「正在設定…」或失敗原因加「再試一次」,讀不到狀態給「再試一次」。
/// 重用聊天的 `AgentIntegrationCard`(狀態與失敗說明共用 `AgentIntegrationModel`)。Claude Code 的 hook 也是啟用的一項,不再另有入口。
struct TerminalAnswerIntegrationOffer: View {
    let model: ConversationModel
    var body: some View {
        Group {
            if let status = model.integrationOfferStatus {
                AgentIntegrationCard(
                    agentName: model.agentName, status: status,
                    canInstall: model.agentIntegration?.canInstall ?? false,
                    install: { Task { await model.installIntegration() } },
                    idPrefix: "prompt.integration", context: .terminalAnswer,
                    readFailure: model.integrationReadFailure,
                    retryStatus: { Task { await model.retryIntegrationStatus() } })
            }
        }
        .task { await model.prepareQuestionIntegration() }
    }
}
