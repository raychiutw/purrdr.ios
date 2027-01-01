import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 輸入卡片上方置中的工作中膠囊(原型 purrdr-screens 定案版:「● 工作中 0:42 [停止]」;實機回報 2026-11-20):
/// 主色圓點、「Working…／Writing…」與經過時間、停止鈕(長按開強制結束選單);停止中與停止的結果也在這顆膠囊裡。
///
/// 停止鈕在輸入框內(`ComposerStopButton`),這顆膠囊不放停止鈕。結果有前導符號與文字(不只靠顏色),
/// 顏色只上在符號(`StopPhase.tone`);出現時有觸覺回饋與 VoiceOver 公告;「已停止」由 model 2 秒後收起。
/// 這顆膠囊就是輸入框上方「工作中」那一樣(`ComposerTopAccessory`),也是畫面上唯一的工作中指示。
struct StopBar: View {
    let model: ConversationModel
    /// 鍵盤讓位時只留一行(#196、`ComposerKeyboardLayout`)。
    var isCompact = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        content
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 2)
            .floatingGlass(in: Capsule())
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("stopBar")
            .forceQuitConfirmation(model: model)
            .backgroundStopConfirmation(model: model)
            .sensoryFeedback(trigger: model.stopPhase) { _, phase in phase?.feedback }
            .onChange(of: model.stopPhase) { _, phase in
                guard let phase, phase != .stopping else { return }
                AccessibilityNotification.Announcement(phase.title(agent: model.agentName)).post()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stopPhase {
        case nil where model.isStoppingSubagent:
            stoppingRow(String(localized: "Stopping one background agent…"))
        case nil:
            StopBarWorkingRow(
                isWriting: model.livePreview != nil, since: model.workingSince,
                subagentCount: model.statusSummary.working?.runningBackgroundAgents ?? 0,
                showSubagents: { model.showsBackgroundAgentsSheet = true }
            )
        case .stopping?: stoppingRow(String(localized: "Stopping…"))
        case let phase?: result(phase)
        }
    }

    // MARK: - 停止中

    /// 停止中不能按,所以是一列狀態、不是停用的按鈕(停用外觀在深色玻璃上幾乎看不見);樣子同 `StopBarWorkingRow`。
    private func stoppingRow(_ title: String) -> some View {
        HStack(spacing: 6) {
            ProgressView()
            Text(verbatim: title)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.palette(.ink))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier("stopBar.stopping")
    }

    // MARK: - 結果

    private func result(_ phase: StopPhase) -> some View {
        // AX 字級時動作鈕換到文字下方，不截斷。
        let layout = dynamicTypeSize.isAccessibilitySize && !isCompact
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            resultText(phase)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                action(phase)
                if phase != .stopped {
                    closeButton
                }
            }
        }
        .padding(.leading, 8)
    }

    private func resultText(_ phase: StopPhase) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: phase.title(agent: model.agentName))
                    .foregroundStyle(.palette(.ink))
                if !isCompact,
                   let detail = model.isStoppingSubagent
                    ? String(localized: "Stopping one background agent…") : phase.detail(
                        herdrPane: model.features.herdrPane, host: model.hostDisplayName, connectionLost: model.stopLostConnection) {
                    Text(verbatim: detail)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
        } icon: {
            Image(systemName: phase.symbol)
                .foregroundStyle(phase.tone.style)
        }
        .font(.footnote)
        .lineLimit(isCompact ? 1 : nil)
        .fixedSize(horizontal: false, vertical: !isCompact)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stopBar.result")
    }

    @ViewBuilder
    private func action(_ phase: StopPhase) -> some View {
        switch phase {
        case .stillWorking where model.features.forceQuit:
            Button(role: .destructive) {
                model.confirmsForceQuit = true
            } label: {
                Text("Force Quit…")
            }
            .stopBarButton(isDestructive: true)
            .disabled(!model.canForceQuit)
            .accessibilityIdentifier("stopBar.forceQuitResult")
        case .failed:
            Button {
                Task { await model.stop() }
            } label: {
                Text("Try Again")
            }
            .stopBarButton()
            .disabled(model.isStoppingSubagent)
            .accessibilityIdentifier("stopBar.retry")
        case .unconfirmed:
            Button {
                Task { await model.reload() }
            } label: {
                Text("Reload")
            }
            .stopBarButton()
            .accessibilityIdentifier("stopBar.reload")
        case .forceQuitFailed:
            Button {
                model.confirmsForceQuit = true
            } label: {
                Text("Try Again")
            }
            .stopBarButton()
            .disabled(!model.canForceQuit)
            .accessibilityIdentifier("stopBar.forceQuitRetry")
        case .stoppedWithRemaining(let agents, _) where agents > 0:
            Button {
                model.requestBackgroundStop()
            } label: {
                Text("Stop All Subagents…")
            }
            .stopBarButton()
            .disabled(model.isStoppingSubagent)
            .accessibilityIdentifier("stopBar.stopBackground")
        case .backgroundStillRunning:
            Button {
                Task { await model.retryBackgroundStop() }
            } label: {
                Text("Try Again")
            }
            .stopBarButton()
            .disabled(model.isStoppingSubagent)
            .accessibilityIdentifier("stopBar.retry")
        case .unreadable, .refused:
            Button {
                Task { await model.stop() }
            } label: {
                Text("Try Again")
            }
            .stopBarButton()
            .disabled(model.isStoppingSubagent)
            .accessibilityIdentifier("stopBar.retry")
        case .stopping, .stopped, .requested, .stillWorking, .needsAnswer, .stoppedWithRemaining, .nothingRunning:
            EmptyView()
        }
    }

    private var closeButton: some View {
        Button {
            model.dismissStopResult()
        } label: {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.palette(.inkSecondary))
        .accessibilityLabel(Text("Close"))
        .accessibilityIdentifier("stopBar.dismiss")
    }
}

extension View {
    /// 強制結束前的確認(#220):會送 Ctrl-C,destructive 確認，系統提供取消。
    /// 掛在停止列上,錨定在觸發的停止鈕(#625)。
    func forceQuitConfirmation(model: ConversationModel) -> some View {
        @Bindable var model = model
        // confirmationDialog:anchor 由停止鈕的選單或結果列的按鈕觸發,對話框錨定在停止列
        return self.confirmationDialog(Text("Force Quit \(model.agentName)?"), isPresented: $model.confirmsForceQuit, titleVisibility: .visible) {
            Button("Force Quit", role: .destructive) {
                Task { await model.forceQuit() }
            }
            .accessibilityIdentifier("stopBar.forceQuit.confirm")
        } message: {
            Text("This sends Control-C. Tool calls in progress may be interrupted.")
        }
    }
}

extension View {
    /// 只剩背景子代理在跑時,停之前先問(#1577)。背景指令主機停不掉,有的話一併說明。
    func backgroundStopConfirmation(model: ConversationModel) -> some View {
        let request = model.backgroundStopRequest
        let isPresented = Binding(
            get: { model.backgroundStopRequest != nil }, set: { if !$0 { model.cancelBackgroundStop() } })
        let title = request?.agents == 1
            ? String(localized: "Stop 1 background agent?")
            : String(localized: "Stop \(request?.agents ?? 0) background agents?")
        // confirmationDialog:anchor 由停止鈕觸發,對話框錨定在停止列
        return self.confirmationDialog(Text(verbatim: title), isPresented: isPresented, titleVisibility: .visible) {
            Button("Stop", role: .destructive) {
                model.acceptBackgroundStop()
            }
            .accessibilityIdentifier("stopBar.stopBackground.confirm")
        } message: {
            if let shells = request?.shells, shells > 0 {
                Text(verbatim: StopPhase.shellsKeepRunning(shells, host: model.hostDisplayName))
            }
        }
    }

    /// 停止列的按鈕:系統 `.bordered` 膠囊(spec #612、#627)。中性的用主要文字色(送出維持輸入列唯一的主色主要動作),
    /// destructive 沿用系統角色的紅色;按壓回饋與停用外觀都由系統給。
    fileprivate func stopBarButton(isDestructive: Bool = false) -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(isDestructive ? Color.palette(.destructive) : .palette(.ink))
    }
}

extension StopPhase {
    /// 結果的主要文字(也是 VoiceOver 公告)。
    func title(agent: String) -> String {
        switch self {
        case .stopping: String(localized: "Stopping…")
        case .stopped: String(localized: "Stopped")
        case .stillWorking: String(localized: "\(agent) is still working")
        case .failed: String(localized: "Couldn’t send Stop")
        case .unconfirmed: String(localized: "Couldn’t confirm it stopped")
        case .needsAnswer: String(localized: "\(agent) needs you")
        case .forceQuitFailed: String(localized: "Couldn’t send Force Quit")
        case .stoppedWithRemaining(let agents, _):
            agents > 0 ? String(localized: "Stopped, but background agents are still running")
                : String(localized: "Stopped, but background commands are still running")
        case .nothingRunning: String(localized: "Nothing to stop")
        case .backgroundStillRunning: String(localized: "Background agents didn’t stop")
        case .unreadable, .refused: String(localized: "Nothing was stopped")
        case .requested: String(localized: "Stop requested")
        }
    }

    /// 背景指令主機停不掉,只能說有幾個。
    static func shellsKeepRunning(_ count: Int, host: String?) -> String {
        if count == 1 {
            guard let host else {
                return String(localized: "1 background command is still running. Purrdr can’t stop it. Stop it on your host.")
            }
            return String(localized: "1 background command is still running. Purrdr can’t stop it. Stop it on \(host).")
        }
        guard let host else {
            return String(localized: "Background commands still running: \(count). Purrdr can’t stop them. Stop them on your host.")
        }
        return String(localized: "Background commands still running: \(count). Purrdr can’t stop them. Stop them on \(host).")
    }

    func detail(herdrPane: Bool, host: String?, connectionLost: Bool = false) -> String? {
        return switch self {
        case .stopping, .stopped: nil
        case .stillWorking: String(localized: "Stop was sent, but the agent didn’t stop.")
        case .failed: String(localized: "Check the connection and try again.")
        case .unconfirmed:
            connectionLost
                ? String(localized: "The connection dropped before the host answered. The real status shows after it reconnects.")
                : String(localized: "Stop was sent, but the agent’s status couldn’t be read.")
        case .needsAnswer: String(localized: "Nothing was interrupted. Answer its question instead.")
        case .forceQuitFailed: String(localized: "Check the connection and try again.")
        case .stoppedWithRemaining(_, let shells): shells > 0 ? Self.shellsKeepRunning(shells, host: host) : nil
        case .nothingRunning(let shells): shells > 0 ? Self.shellsKeepRunning(shells, host: host) : nil
        case .backgroundStillRunning(let agents): String(localized: "Stop was sent, but still running: \(agents).")
        case .unreadable: String(localized: "The screen on your host couldn’t be read. Try again, or check your host.")
        case .requested:
            // 沒有 herdr Pane 的對話由它的來源停止,背景工作會一起停、排隊的訊息暫停。
            herdrPane
                ? String(localized: "Waiting for the agent to stop.")
                : String(localized: "Waiting for the agent to stop. Background work may stop too, and queued messages are paused.")
        case .refused: String(localized: "It can’t be stopped from here right now. Try again, or stop it on your host.")
        }
    }

    var symbol: String {
        switch self {
        case .stopping, .stopped: "checkmark.circle.fill"
        case .stillWorking, .needsAnswer: "exclamationmark.circle.fill"
        case .failed, .forceQuitFailed: ErrorLabel.symbolName
        case .unconfirmed: "questionmark.circle.fill"
        case .stoppedWithRemaining, .nothingRunning: "info.circle.fill"
        case .requested: "hourglass"
        case .backgroundStillRunning, .unreadable, .refused: "exclamationmark.circle.fill"
        }
    }

    var feedback: SensoryFeedback? {
        switch self {
        case .stopping, .requested: nil
        case .stopped: .success
        case .stillWorking, .unconfirmed, .needsAnswer, .stoppedWithRemaining, .nothingRunning, .backgroundStillRunning,
             .unreadable, .refused: .warning
        case .failed, .forceQuitFailed: .error
        }
    }
}

/// 工作中膠囊的內容(「● Working… 0s 1 subagent」)。
///
/// 寬度只由給的寬度決定、不隨內容改變(#943):計時與背景子 Agent 數晚一點才讀到,
/// 膠囊若貼著內容收縮,進入聊天後約 0.3 秒會變寬一次;所以內容靠左,右邊留白吃掉差異。
struct StopBarWorkingRow: View {
    let isWriting: Bool
    let since: Date?
    let subagentCount: Int
    let showSubagents: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        status
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 主色圓點、「Working…」(有即時預覽時「Writing…」)與經過時間。
    private var status: some View {
        HStack(spacing: 6) {
            // 圓點是裝飾，不跟文字合成一個元素(稽核量文字對比時不把圓點算進去)。
            StatusDot(tone: AgentStatus.working.tone)
            HStack(spacing: 6) {
                Text(isWriting ? "Writing…" : "Working…")
                if let since {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(WorkingElapsed.text(seconds: Int(context.date.timeIntervalSince(since))))
                            .monospacedDigit()
                    }
                }
            }
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("conversation.working")
            // 背景子 Agent 併進這顆膠囊(#349):點了開背景子 Agent sheet 看清單。
            if subagentCount > 0 {
                Button(action: showSubagents) {
                    Text(subagentCount == 1 ? String(localized: "1 background agent") : String(localized: "\(subagentCount) background agents"))
                        .monospacedDigit()
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows the background agents"))
                .accessibilityIdentifier("stopBar.subagents")
            }
        }
        .font(.footnote)
        .foregroundStyle(.palette(.ink))
    }
}
