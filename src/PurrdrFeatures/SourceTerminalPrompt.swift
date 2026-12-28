import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 來源的終端機開著時,對話照樣跟著主機(看得到「在等你」),並給同一張核准卡與提問卡的入口(#1607)。
/// herdr 的 Pane 終端機不經這裡做任何事。
struct SourceTerminalPrompt: ViewModifier {
    let model: ConversationModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isAnswering = false

    private var follows: Bool { model.features.terminalSizing == .sourceOwned }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let prompt = model.terminalPrompt { SourceTerminalBanner(prompt: prompt) { isAnswering = true } }
            }
            .task(id: scenePhase == .active && follows) {
                guard scenePhase == .active, follows else { return }
                await model.run()
            }
            .modifier(AgentRequestsRunning(requests: follows ? model.agentRequests : nil))
            .sheet(isPresented: $isAnswering) { answerSheet.interruptionTask() }
            .onChange(of: model.hasNeedsYouContent) { _, has in
                if !has { isAnswering = false }
            }
    }

    private var answerSheet: some View {
        NavigationStack {
            ScrollView {
                NeedsYouRow(model: model)
                    .padding()
            }
            .navigationTitle("Waiting for You")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { isAnswering = false }
                }
            }
        }
    }
}

/// 終端機頂端「這個 Agent 正在等你」。底色會延伸到導覽列後面,所以深淺和導覽列一樣跟終端機配色走。
struct SourceTerminalBanner: View {
    let prompt: ConversationModel.TerminalPrompt
    let onAnswer: () -> Void
    @AppStorage(TerminalColorPreference.storageKey) private var colorSchemeID = TerminalColorScheme.defaultID

    var body: some View {
        HStack(spacing: 12) {
            Label {
                Text(text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AgentStatus.blocked.tone.style)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("terminal.waiting")
            Spacer(minLength: 0)
            if prompt == .card {
                Button("Answer") { onAnswer() }
                    .primaryInlineButton(size: .compact)
                    .accessibilityIdentifier("terminal.answer")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .environment(\.colorScheme, TerminalColorScheme.scheme(for: colorSchemeID).appearance)
    }

    private var text: String {
        switch prompt {
        case .card: String(localized: "This agent is waiting for you.")
        case .answerInTerminal: String(localized: "This agent is waiting for you. Answer it here in this terminal.")
        case .answerOnHost: String(localized: "This agent is waiting for you. Answer it on your host.")
        }
    }
}
