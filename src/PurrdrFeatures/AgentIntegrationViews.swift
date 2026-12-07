import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// Agent 整合的畫面零件(#828):聊天上方的 inline 卡片(動線 C)、設定列的狀態文字,以及每台主機一次的同意畫面。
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

    enum Context {
        case chatUnreadable
        case terminalAnswer
    }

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
                Text(
                    context == .terminalAnswer
                        ? "Close \(agentName) on the host, then open it again. Questions can be answered here after that."
                        : "Close \(agentName) on the host, then open it again. This chat shows up when it’s back."
                )
                .accessibilityIdentifier("\(idPrefix).restart")
            case .failed(let failure):
                ErrorLabel(
                    String(localized: "Couldn’t Set Up \(agentName)"), area: "AgentIntegration",
                    error: ErrorDescriptor(category: "AgentIntegration", code: String(describing: failure.reason)))
                    .font(.headline)
                Text(failure.message)
                    .accessibilityIdentifier("\(idPrefix).failure")
                if canInstall && failure.reason != .readOnly {
                    Button("Try Again", action: install)
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).retry")
                }
                AgentIntegrationManualCommand(command: failure.manualCommand, idPrefix: idPrefix)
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
                Label("Set Up \(agentName)", systemImage: "wrench.and.screwdriver")
                    .font(.headline)
                if canInstall {
                    Text(
                        context == .terminalAnswer
                            ? "To answer questions here, allow Purrdr to set up \(agentName) on the host."
                            : "Purrdr can’t show this chat yet. Allow Purrdr to set up \(agentName) on the host."
                    )
                    .accessibilityIdentifier("\(idPrefix).explanation")
                    Button("Set Up", action: install)
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).install")
                } else {
                    Text(
                        context == .terminalAnswer
                            ? "This device can only look, so set it up from a device that can make changes."
                            : "Purrdr can’t show this chat yet. This device can only look, so set it up from a device that can make changes."
                    )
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
                .font(.footnote)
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

/// 每台主機同意一次的畫面:列出會改的檔案(照主機端實測),同意前不寫主機。
struct AgentIntegrationConsentSheet: View {
    let model: AgentIntegrationModel
    let agent: AgentID

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Purrdr will set up \(Self.name(of: agent)) on this host so its chats show up here.")
                        .accessibilityIdentifier("agentIntegration.consent.summary")
                } footer: {
                    Text("You can remove it later. Other agents on this host are set up the same way without asking again.")
                }
                Section("What changes on the host") {
                    ForEach(AgentIntegrationCatalog.touchedFiles(for: agent), id: \.path) { file in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: file.path)
                                .font(.purrdr(.command))
                            Text(file.isNew ? "A new file" : "One line is added. Everything else stays.")
                                .font(.footnote)
                                .foregroundStyle(.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("agentIntegration.consent.files")
                }
                Section {
                    Button("Agree and Set Up") { Task { await model.confirmConsent() } }
                        .listAction()
                        .accessibilityIdentifier("agentIntegration.consent.agree")
                    Button("Not Now") { model.deferForLater() }
                        .listAction()
                        .accessibilityIdentifier("agentIntegration.consent.later")
                }
            }
            .appGroupedList()
            .navigationTitle("Set Up \(Self.name(of: agent))")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancelConsent() }
                        .accessibilityIdentifier("agentIntegration.consent.cancel")
                }
            }
        }
        .appSheet(detents: [.medium, .large])
    }

    static func name(of agent: AgentID) -> String {
        AgentCatalog.profile(for: agent).presentation.displayName ?? agent.canonicalName
    }
}

/// 主機設定頁 Agent 列下方的整合列(動線 A):需要安裝時說明並給按鈕,裝好後提示重開,失敗給原因與手動指令。
struct AgentIntegrationRow: View {
    let agentName: String
    let status: AgentIntegrationStatus
    let canInstall: Bool
    let install: () -> Void
    let agent: AgentID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch status {
            case .installing:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Setting up \(agentName)…")
                }
            case .installed:
                Label("Set up. Close \(agentName) on the host and open it again.", systemImage: "checkmark.circle")
                    .font(.footnote)
            case .failed(let failure):
                Text(failure.message)
                    .font(.footnote)
                if canInstall && failure.reason != .readOnly {
                    Button("Try Again", action: install)
                        .listAction()
                }
                AgentIntegrationManualCommand(command: failure.manualCommand, idPrefix: "hosts.agents.\(agent.canonicalName).integration")
            case .needsInstall, .unknown, .fine:
                Text("Needs setup to show its chats")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                if canInstall {
                    Button("Set Up \(agentName)", action: install)
                        .listAction()
                } else {
                    Text("This device can only look. Set it up from a device that can make changes.")
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .accessibilityIdentifier("hosts.agents.\(agent.canonicalName).integration")
    }
}

extension View {
    /// 等同意時顯示同意畫面(`pendingConsent` 有值)。
    func agentIntegrationConsent(_ model: AgentIntegrationModel?) -> some View {
        modifier(AgentIntegrationConsentModifier(model: model))
    }
}

private struct AgentIntegrationConsentModifier: ViewModifier {
    let model: AgentIntegrationModel?

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { model?.pendingConsent != nil },
                set: { if !$0 { model?.cancelConsent() } })
        ) {
            if let model, let agent = model.pendingConsent {
                AgentIntegrationConsentSheet(model: model, agent: agent)
            }
        }
    }
}

/// 提問(或核准)只能到終端機回答時,卡片說明下方的整合入口(#949):沒有整合就說明並給「開啟」,讀不到狀態給「再試一次」。
/// 重用聊天的 `AgentIntegrationCard`(同意與失敗說明共用 `AgentIntegrationModel`)。
struct TerminalAnswerIntegrationOffer: View {
    let model: ConversationModel
    /// 提問卡看畫面提示的形狀;核准卡的終端機分支已確定退到終端機,不看形狀。
    var requiresQuestionShape = true

    var body: some View {
        let status = requiresQuestionShape ? model.questionIntegrationStatus : model.integrationOfferStatus
        Group {
            if let status {
                AgentIntegrationCard(
                    agentName: model.agentName, status: status,
                    canInstall: model.agentIntegration?.canInstall ?? false,
                    install: { Task { await model.installIntegration() } },
                    idPrefix: "prompt.integration", context: .terminalAnswer,
                    readFailure: model.integrationReadFailure,
                    retryStatus: { Task { await model.retryIntegrationStatus() } })
                .agentIntegrationConsent(model.agentIntegration)
            }
        }
        .task { await model.prepareQuestionIntegration() }
    }
}
