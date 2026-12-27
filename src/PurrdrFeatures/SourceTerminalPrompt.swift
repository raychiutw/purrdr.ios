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
                if let prompt = model.terminalPrompt { banner(prompt) }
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

    private func banner(_ prompt: ConversationModel.TerminalPrompt) -> some View {
        HStack(spacing: 12) {
            Label {
                Text(text(for: prompt))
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
                Button("Answer") { isAnswering = true }
                    .primaryInlineButton(size: .compact)
                    .accessibilityIdentifier("terminal.answer")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func text(for prompt: ConversationModel.TerminalPrompt) -> String {
        switch prompt {
        case .card: String(localized: "This agent is waiting for you.")
        case .answerInTerminal: String(localized: "This agent is waiting for you. Answer it here in this terminal.")
        case .answerOnHost: String(localized: "This agent is waiting for you. Answer it on your host.")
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
