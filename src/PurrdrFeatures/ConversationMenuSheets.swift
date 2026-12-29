import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 「⋯」選單點開的 sheet(#515):權限模式、待辦、背景子 Agent。用量用 `ConversationUsageSheet`,模型與推理強度用 `ModelSheet`(同輸入框的模型膠囊)。
///
/// 每個 sheet 的**內容**是可單獨嵌入的 view(`…ContentView`,不含 NavigationStack、關閉鈕與 toolbar);
/// sheet(`ConversationMenuSheet`)只是容器,聊天面板(#617)放同一批內容。
enum ConversationMenuSheetKind: String, Identifiable {
    case permissionMode, todos, backgroundAgents
    var id: String { rawValue }
}

/// 權限模式內容:勾選列(Claude)或只顯示的核准政策(Codex)。切換成功呼叫 `onSwitched`(sheet 據此自動關閉)。
struct PermissionModeContentView: View {
    let model: ConversationModel
    var onSwitched: (() -> Void)?

    var body: some View {
        List { PermissionModeSections(model: model, onSwitched: onSwitched).listRow() }
            .appSheetList()
    }
}

/// 權限模式的 List 內容(不含 List 本身):sheet 與聊天面板(#617)共用。
struct PermissionModeSections: View {
    let model: ConversationModel
    var onSwitched: (() -> Void)?

    var body: some View {
        if model.supportsPermissionMode {
            PermissionModeSection(model: model, onSwitched: onSwitched)
        } else if let policy = model.approvalPolicy {
            ApprovalPolicySection(policy: policy)
        }
    }
}

/// 待辦內容。
struct TodosContentView: View {
    let progress: AgentProgress

    var body: some View {
        List { TodoRows(progress: progress).listRow() }
            .appSheetList()
            .accessibilityIdentifier("status.todos")
    }
}

/// 待辦列(不含 List 本身):sheet 與聊天面板(#617)共用。
struct TodoRows: View {
    let progress: AgentProgress

    var body: some View {
        ForEach(Array(progress.todos.enumerated()), id: \.offset) { _, todo in
            TodoRow(todo: todo)
        }
    }
}

/// 背景子 Agent 內容;點列推入 Subagent 畫面(容器要有 NavigationStack 與 `DelegationRoute` 的目的地)。
/// 只停一個(#1722)的進度、結果與確認都在這裡:清單空了結果仍看得到。
struct BackgroundAgentsContentView: View {
    let model: ConversationModel

    var body: some View {
        List {
            if let stop = model.subagentStop {
                Section { SubagentStopStatusRow(model: model, stop: stop) }.listRow()
            }
            if let pane = model.statusSummary.sheet.backgroundAgents {
                Section {
                    BackgroundAgentRows(model: model, pane: pane)
                } footer: {
                    if pane.rows.contains(where: { $0.stopID != nil }), let lock = model.subagentStopLock {
                        Text(verbatim: lock.reason).accessibilityIdentifier("subagent.stop.locked")
                    }
                }
                .listRow()
            }
        }
        .appSheetList()
        .accessibilityIdentifier("status.backgroundAgents")
        .subagentStopConfirmation(model: model)
        .onDisappear { model.cancelSubagentStop() }
        .onChange(of: model.subagentStop?.outcome) { _, outcome in
            guard outcome != nil, let stop = model.subagentStop else { return }
            AccessibilityNotification.Announcement(stop.title(agent: model.agentName)).post()
        }
    }
}

/// 背景子 Agent 列(不含 List 本身):sheet 與聊天面板(#617)共用。
struct BackgroundAgentRows: View {
    let model: ConversationModel
    let pane: ReportedAgentsPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // 每秒只重畫經過時間那一行(`AgentsBarRow` 自己的 TimelineView),不再整頁重建(#498)。
        ForEach(pane.rows) { row in
            if row.stopID == nil {
                content(row)
            } else {
                // AX 字級時停止鈕換到下方，不擠壓任務文字。
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    content(row)
                    stopButton(row)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ row: ReportedAgentsPane.Row) -> some View {
        if let card = model.subagentCard(forTask: row.task), model.canOpen(card) {
            NavigationLink(value: DelegationRoute.subagent(card)) {
                AgentsBarRow(row: row, readAt: model.agentsPaneReadAt)
            }
        } else {
            AgentsBarRow(row: row, readAt: model.agentsPaneReadAt)
        }
    }

    private func stopButton(_ row: ReportedAgentsPane.Row) -> some View {
        Button(role: .destructive) {
            model.requestSubagentStop(row)
        } label: {
            Text("Stop")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        // 停用時改次要色:寫在內層,蓋過 `destructiveListAction()` 的紅。
        .foregroundStyle(.palette(model.canStopSubagent ? .destructive : .inkSecondary))
        .destructiveListAction()
        .disabled(!model.canStopSubagent)
        .accessibilityLabel(Text("Stop \(row.task)"))
        .accessibilityIdentifier("subagent.stop.\(row.id)")
    }
}

/// 只停一個的進度與結果:符號加文字(不只靠顏色),結果可收掉;沒有重試,不自動再送。
struct SubagentStopStatusRow: View {
    let model: ConversationModel
    let stop: SubagentStop

    var body: some View {
        HStack(spacing: 8) {
            Label {
                Text(verbatim: stop.title(agent: model.agentName)).foregroundStyle(.palette(.ink))
            } icon: {
                if let outcome = stop.outcome {
                    Image(systemName: outcome == .stopped ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(outcome == .stopped ? StopPhase.stopped.tone.style : StopPhase.stillWorking.tone.style)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("subagent.stop.result")
            if stop.outcome != nil {
                Button {
                    model.dismissSubagentStop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityLabel(Text("Close"))
                .accessibilityIdentifier("subagent.stop.dismiss")
            }
        }
    }
}

extension View {
    /// 停某一個之前確認,寫出是哪一個(#1722)。掛在清單上:確認期間那一列不見了,對話框仍在、按了只說明沒停。
    func subagentStopConfirmation(model: ConversationModel) -> some View {
        let request = model.subagentStopRequest
        let isPresented = Binding(
            get: { model.subagentStopRequest != nil }, set: { if !$0 { model.cancelSubagentStop() } })
        let title = String(localized: "Stop “\(request?.task ?? "")”?")
        // confirmationDialog:anchor 由各列的停止鈕觸發,對話框掛在清單上
        return self.confirmationDialog(Text(verbatim: title), isPresented: isPresented, titleVisibility: .visible) {
            Button("Stop Subagent", role: .destructive) {
                model.acceptSubagentStop()
            }
            .accessibilityIdentifier("subagent.stop.confirm")
        } message: {
            Text("Only this subagent is stopped. The chat and other subagents keep running.")
        }
    }
}

extension SubagentStop {
    /// 進度與結果的文字(也是 VoiceOver 公告)。
    func title(agent: String) -> String {
        let task = request.task
        return switch outcome {
        case nil: String(localized: "Stopping “\(task)”…")
        case .stopped?: String(localized: "Stopped “\(task)”")
        case .alreadyEnded?: String(localized: "“\(task)” is no longer in the list. Nothing was stopped.")
        case .targetChanged?: String(localized: "The list changed. Nothing was stopped.")
        case .unsupported?: String(localized: "This agent can’t stop just one subagent. Nothing was stopped.")
        case .unconfirmed?: String(localized: "Couldn’t confirm “\(task)” stopped. Check the list or your host.")
        case .needsAnswer?: String(localized: "\(agent) needs you. Nothing was stopped.")
        case .unreadable?: String(localized: "The screen on your host couldn’t be read. Nothing was stopped.")
        case .conversationChanged?: String(localized: "The conversation changed. Nothing was stopped.")
        case .hostServiceOutdated?: String(localized: "Update the host service on your host to stop just one subagent. Nothing was stopped.")
        case .readOnly?: String(localized: "This device is read-only. Nothing was stopped.")
        case .refused?: String(localized: "It can’t be stopped from here right now. Nothing was stopped.")
        case .failed?: String(localized: "Couldn’t send Stop. Check the connection and try again.")
        }
    }
}

extension SubagentStopLock {
    var reason: String {
        switch self {
        case .stoppingAll: String(localized: "Wait until Stop finishes before stopping one subagent.")
        case .readOnly: String(localized: "This device is read-only, so it can’t stop subagents.")
        case .offline: String(localized: "Reconnect to stop a subagent.")
        case .needsAnswer: String(localized: "Answer the agent’s question before stopping a subagent.")
        }
    }
}

/// 一個選單項目的 sheet 容器:NavigationStack、標題、左上 X 關閉。
struct ConversationMenuSheet: View {
    let kind: ConversationMenuSheetKind
    let model: ConversationModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { SheetCloseToolbar() }
                .navigationDestination(for: DelegationRoute.self) { route in
                    DelegationDestination(route: route, conversation: model)
                }
        }
        .appSheet(detents: kind == .permissionMode ? [.medium, .large] : [.large])
        .accessibilityIdentifier("menu.sheet.\(kind.rawValue)")
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .permissionMode:
            PermissionModeContentView(model: model) { dismiss() }
        case .todos:
            let progress = model.statusSummary.sheet.progress
            TodosContentView(progress: progress)
        case .backgroundAgents:
            BackgroundAgentsContentView(model: model)
        }
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .permissionMode: "Permission Mode"
        case .todos: "Todos"
        case .backgroundAgents: "Background Agents"
        }
    }
}

extension ConversationModel {
    /// 「⋯」選單的輸入(#515):把聊天狀態換成純值,項目與副標的規則在 `ConversationMoreMenuPlan`。
    func moreMenuInput(
        usageSummary: UsageSummary?
    ) -> ConversationMoreMenuPlan.Input {
        var input = ConversationMoreMenuPlan.Input()
        input.usageSummary = usageSummary
        input.hasUsage = features.usage
        input.hasGitChanges = features.gitChanges
        if supportsPermissionMode {
            input.hasPermissionMode = true
            input.permissionModeSubtitle = (switchingPermissionMode ?? permissionMode ?? .normal).displayName
        } else if features.modelAndPermission, let policy = approvalPolicy {
            input.hasPermissionMode = true
            input.permissionModeSubtitle = ApprovalPolicySection.displayName(of: policy)
        }
        if showsModelCapsule {
            input.hasModel = true
            input.modelSubtitle = modelSummary
        }
        let sheet = statusSummary.sheet
        input.todoDone = sheet.progress.todoDone
        input.todoTotal = sheet.progress.todoTotal
        if let pane = sheet.backgroundAgents, !pane.rows.isEmpty {
            input.hasBackgroundAgents = true
            input.runningBackgroundAgents = pane.rows.filter { $0.state == .running }.count
        }
        input.isReadOnlyDevice = isReadOnly
        input.gitSubtitle = gitSubtitle
        input.gitIsEnabled = gitMenu.isEnabled && canOpenChanges
        return input
    }

    /// Git 變更的副標:可用時是「分支 · N 個檔案」,不可用時是原因。
    private var gitSubtitle: String {
        switch gitMenu {
        case .checking:
            canOpenChanges ? String(localized: "This agent’s working folder") : String(localized: "Folder unknown")
        case .available(let branch, let count):
            if let branch { String(localized: "\(branch) · \(count) files") } else { String(localized: "\(count) files") }
        case .unavailable(let reason):
            switch reason {
            case .unsupported: String(localized: "Not available on this host")
            case .notGitRepository: String(localized: "Not a Git folder")
            case .gitNotInstalled: String(localized: "Git isn’t installed on the host")
            case .agentMoved: String(localized: "The agent moved to another folder")
            case .hostServiceUpdateRequired: String(localized: "Update the host service")
            }
        }
    }
}
