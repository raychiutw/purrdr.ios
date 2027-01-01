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
/// 主機能只停一個時整份清單以 `agent.background` 為準,否則照舊用畫面判讀的清單、只能停止全部(#1722)。
/// 只停一個的進度、結果與確認都在這裡:清單空了結果仍看得到。
struct BackgroundAgentsContentView: View {
    let model: ConversationModel

    var body: some View {
        List {
            if let stop = model.subagentStop {
                Section { SubagentStopStatusRow(model: model, stop: stop) }.listRow()
            }
            if let agents = model.stoppableAgents {
                Section {
                    if agents.isEmpty {
                        note("No background agents are running.", id: "subagent.list.empty")
                    } else {
                        StoppableAgentRows(model: model, agents: agents)
                    }
                } footer: {
                    if agents.contains(where: { $0.agentID != nil }), let lock = model.subagentStopLock {
                        Text(verbatim: lock.reason(host: model.hostDisplayName)).accessibilityIdentifier("subagent.stop.locked")
                    }
                }
                .listRow()
            } else {
                screenList
            }
        }
        .appSheetList()
        .accessibilityIdentifier("status.backgroundAgents")
        .subagentStopConfirmation(model: model)
        .task { await model.openBackgroundAgents() }
        .pullToReload { await model.openBackgroundAgents() }
        .onDisappear {
            model.cancelSubagentStop()
            model.closeBackgroundAgents()
        }
        .onChange(of: model.subagentStop?.outcome) { _, outcome in
            guard outcome != nil, let stop = model.subagentStop else { return }
            AccessibilityNotification.Announcement(stop.announcement(agent: model.agentName, host: model.hostDisplayName)).post()
        }
    }

    /// 主機不能只停一個、或清單讀不到時:畫面上看得到的清單(沒有停止鈕);什麼都沒有就說明,不留空白當成沒有。
    @ViewBuilder
    private var screenList: some View {
        if model.backgroundReading == .unreadable {
            Section { note("Couldn’t read the list of background agents. Pull down to try again.", id: "subagent.list.unreadable") }.listRow()
        }
        if let pane = model.statusSummary.sheet.backgroundAgents, !pane.rows.isEmpty {
            Section { BackgroundAgentRows(model: model, pane: pane) }.listRow()
        } else if model.backgroundReading == .loading {
            Section { RowsSkeleton(identifier: "subagent.list.loading") }.listRow()
        } else if case .loaded = model.backgroundReading {
            Section { note("This chat can’t list its background agents. Check the terminal.", id: "subagent.list.unavailable") }.listRow()
        }
    }

    private func note(_ text: LocalizedStringKey, id: String) -> some View {
        Text(text).foregroundStyle(.palette(.inkSecondary)).accessibilityIdentifier(id)
    }
}

/// 主機給的背景子 Agent 清單:有 `agent_id` 的列才有「停止」。
struct StoppableAgentRows: View {
    let model: ConversationModel
    let agents: [BackgroundAgentList.Agent]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ForEach(Array(BackgroundAgentList.rows(of: agents).enumerated()), id: \.element.id) { index, row in
            let agent = row.agent
            if agent.agentID == nil {
                content(agent)
            } else {
                // AX 字級時停止鈕換到下方，不擠壓任務文字。
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    content(agent)
                    stopButton(agent, index: index)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ agent: BackgroundAgentList.Agent) -> some View {
        // 只用 `agent_id` 找卡片:同名的不猜是哪一個。
        if let id = agent.agentID, let card = model.subagentCard(forAgentID: id), model.canOpen(card) {
            NavigationLink(value: DelegationRoute.subagent(card)) { label(agent) }
        } else {
            label(agent)
        }
    }

    private func label(_ agent: BackgroundAgentList.Agent) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: agent.name).foregroundStyle(.palette(.ink))
            if let kind = agent.kind {
                Text(verbatim: kind).font(.footnote).foregroundStyle(.palette(.inkSecondary))
            }
            if agent.agentID == nil {
                Text("Can’t be stopped on its own").font(.footnote).foregroundStyle(.palette(.inkSecondary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func stopButton(_ agent: BackgroundAgentList.Agent, index: Int) -> some View {
        Button(role: .destructive) {
            model.requestSubagentStop(agent)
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
        .accessibilityLabel(Text("Stop \(agent.name)"))
        .accessibilityIdentifier("subagent.stop.\(index)")
    }
}

/// 畫面判讀的背景子 Agent 列(不含 List 本身),沒有停止鈕。
struct BackgroundAgentRows: View {
    let model: ConversationModel
    let pane: ReportedAgentsPane

    var body: some View {
        // 每秒只重畫經過時間那一行(`AgentsBarRow` 自己的 TimelineView),不再整頁重建(#498)。
        ForEach(pane.rows) { row in
            if let card = model.subagentCard(forTask: row.task), model.canOpen(card) {
                NavigationLink(value: DelegationRoute.subagent(card)) {
                    AgentsBarRow(row: row, readAt: model.agentsPaneReadAt)
                }
            } else {
                AgentsBarRow(row: row, readAt: model.agentsPaneReadAt)
            }
        }
    }
}

/// 只停一個的進度與結果:符號加文字(不只靠顏色),結果可收掉;沒有重試,不自動再送。
struct SubagentStopStatusRow: View {
    let model: ConversationModel
    let stop: SubagentStop

    var body: some View {
        HStack(spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: stop.title(agent: model.agentName, host: model.hostDisplayName)).foregroundStyle(.palette(.ink))
                    ForEach(stop.notes(host: model.hostDisplayName), id: \.self) { note in
                        Text(verbatim: note).font(.footnote).foregroundStyle(.palette(.inkSecondary))
                    }
                }
            } icon: {
                if let outcome = stop.outcome {
                    let isClean = outcome == .stopped && stop.result?.leftovers.isLeftOnAgent != true
                    Image(systemName: isClean ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(isClean ? StopPhase.stopped.tone.style : StopPhase.stillWorking.tone.style)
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
        let title = String(localized: "Stop “\(request?.name ?? "")”?")
        // confirmationDialog:anchor 由各列的停止鈕觸發,對話框掛在清單上
        return self.confirmationDialog(Text(verbatim: title), isPresented: isPresented, titleVisibility: .visible) {
            Button("Stop", role: .destructive) {
                model.acceptSubagentStop()
            }
            .accessibilityIdentifier("subagent.stop.confirm")
        } message: {
            Text("Only this background agent stops. The chat and other work continue, and files it already changed stay as they are.")
        }
    }
}

extension SubagentStop {
    /// 進度與結果的文字(也是 VoiceOver 公告)。
    func title(agent: String, host: String?) -> String {
        let task = request.name
        return switch outcome {
        case nil: String(localized: "Stopping “\(task)”…")
        case .stopped?: String(localized: "Stopped “\(task)”")
        case .alreadyEnded?: String(localized: "“\(task)” has already finished. Nothing was stopped.")
        case .ambiguous?: String(localized: "Couldn’t tell which background agent is “\(task)”. Nothing was stopped.")
        case .inputNotEmpty?: String(localized: "There’s unsent text in the input box on your host. Send or clear it first. Nothing was stopped.")
        case .listUnavailable?: String(localized: "Couldn’t read the list of background agents. Nothing was stopped.")
        case .unsupported?: String(localized: "This agent can’t stop just one background agent. Nothing was stopped.")
        case .unconfirmed?: String(localized: "Couldn’t confirm whether “\(task)” stopped. Check the list or your host.")
        case .needsAnswer?: String(localized: "\(agent) needs you. Nothing was stopped.")
        case .unreadable?: String(localized: "The screen on your host couldn’t be read. Nothing was stopped.")
        case .conversationChanged?: String(localized: "The conversation changed. Nothing was stopped.")
        case .hostServiceOutdated?: String(localized: "Update the host service on your host to stop just one background agent. Nothing was stopped.")
        case .readOnly?:
            if let host {
                String(localized: "This device can only watch \(host), so it can’t stop work. Nothing was stopped.")
            } else {
                String(localized: "This device can only watch the host, so it can’t stop work. Nothing was stopped.")
            }
        case .refused?: String(localized: "It can’t be stopped from here right now. Nothing was stopped.")
        case .failed?: String(localized: "Couldn’t send Stop. Check the connection and try again.")
        }
    }

    /// 停完之後主機另外回報、使用者要知道的事。
    func notes(host: String?) -> [String] {
        var notes: [String] = []
        switch result?.leftovers.commands {
        case .count(let count)?: notes.append(StopPhase.shellsKeepRunning(count, host: host))
        case .unknown?:
            notes.append(host.map {
                String(localized: "Background commands it started may still be running. Purrdr can’t stop them. Stop them on \($0).")
            } ?? String(localized: "Background commands it started may still be running. Purrdr can’t stop them. Stop them on your host."))
        case nil: break
        }
        if result?.leftovers.isLeftOnAgent == true {
            // 指令名稱以引數帶入,不進翻譯。
            let command = "/subagents"
            notes.append(String(localized: "Your host may still be showing this background agent. In the terminal, use \(command) to switch back before you send a message."))
        }
        return notes
    }

    func announcement(agent: String, host: String?) -> String {
        ([title(agent: agent, host: host)] + notes(host: host)).joined(separator: " ")
    }
}

extension SubagentStopLock {
    func reason(host: String?) -> String {
        switch self {
        case .stoppingAll: String(localized: "Wait until Stop finishes before stopping one background agent.")
        case .readOnly:
            if let host {
                String(localized: "This device can only watch \(host), so it can’t stop work.")
            } else {
                String(localized: "This device can only watch the host, so it can’t stop work.")
            }
        case .offline: String(localized: "Reconnect to stop a background agent.")
        case .needsAnswer: String(localized: "Answer the agent’s question before stopping a background agent.")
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
        } else if offersBackgroundAgentList {
            // 沒有畫面清單的 Agent:打開才問主機,所以沒有個數。
            input.hasBackgroundAgents = true
            input.runningBackgroundAgents = nil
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
