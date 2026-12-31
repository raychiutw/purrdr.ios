import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 頂列用量環按鈕(#513、#617):和「⋯」放在同一個 `ToolbarItemGroup`,系統把它們合成一顆玻璃膠囊 [用量環｜⋯]。
/// 不自加寬度(交給系統排版);永遠顯示:一進聊天是系統載入動畫(#644),讀到資料換成百分比環,沒有資料是空環。
/// 點了開面板(iPad popover、iPhone sheet),從按鈕展開,載入中也可以點。
struct UsageRingButton: View {
    let data: UsageRingData

    private var state: UsageRingState { data.state }

    var body: some View {
        Button(action: data.tap) {
            UsageRingView(state: state)
        }
        .accessibilityLabel(Text(verbatim: state.summary?.accessibilityText ?? String(localized: "Usage")))
        .accessibilityValue(Text(state == .loading ? "Loading" : ""))
        .accessibilityHint(Text("Shows usage and details."))
        .accessibilityIdentifier("conversation.usage")
        .conversationPanelPopover(isPresented: data.showsPopover, model: data.model, usageSection: data.usageSection, display: data.display)
    }
}

/// 用量環按鈕需要的資料(#1500):聊天頂列與 Pane 終端機頂列共用同一份,只傳資料與點擊動作,不傳畫面。
struct UsageRingData {
    let state: UsageRingState
    /// regular 寬度才用的 popover 開關(compact 的 sheet 掛在聊天畫面上)。
    let showsPopover: Binding<Bool>
    let tap: () -> Void
    let model: ConversationModel
    let usageSection: UsageSectionModel?
    let display: PlanUsageModel.Display
}

/// 用量環:一個小圓環,填滿比例是顯示的數字,顏色依等級(一般、70% 起橙、85% 起紅);數字另在 VoiceOver 與面板。
/// 空環只畫軌道;載入中是系統 `ProgressView`(環形,不自畫動畫,「減少動態效果」由系統處理),
/// 三種狀態都在同一個固定大小的框裡,切換不造成頂列版面位移。
struct UsageRingView: View {
    let state: UsageRingState
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            if state == .loading {
                Circle().stroke(.palette(.separator), lineWidth: lineWidth)
                    .skeleton(identifier: "conversation.usage.loading")
            } else {
                Circle().stroke(.palette(.usageTrackInk), lineWidth: lineWidth)
                if let summary = state.summary {
                    Circle()
                        .trim(from: 0, to: summary.fraction)
                        .stroke(summary.level.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .frame(width: diameter, height: diameter)
        // 骨架本身不接觸控;載入中整個環仍要能點開面板。
        .contentShape(Circle())
        .accessibilityHidden(true)
    }
}

/// 用量內容(#513、#743、#873):「這個聊天」的 Context 與「方案用量 · 主機名」都是用量圓環卡(`UsageRingCard`,方案用量一個週期一張)、更新時間。
/// 輸出系統 `Section`(標題、列、註腳都是系統的,#627),放進面板的 `List`。
/// 不含 NavigationStack、關閉與重新整理(由面板的 toolbar 放),面板(`ConversationPanelView`)用。
struct UsageContentView: View {
    let model: ConversationModel
    let section: UsageSectionModel?
    let display: PlanUsageModel.Display

    @Environment(\.openAllUsage) private var openAllUsage
    @Environment(\.openAgentSettings) private var openAgentSettings
    @Environment(\.usageHost) private var usageHost
    @Environment(\.dismiss) private var dismiss

    private var hostName: String { section?.hostName ?? "" }

    var body: some View {
        Section {
            contextCard
        } header: {
            Text("This Chat").sheetGlassText()
        }
        Section {
            planContent
        } header: {
            Group {
                if section == nil { Text("Plan Usage") } else { Text("Plan Usage · \(hostName)") }
            }
            .sheetGlassText()
        } footer: {
            Group {
                if let captured = section?.lastCapturedAt {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Updated \(captured, format: .relative(presentation: .named))")
                            .accessibilityIdentifier("usage.sheet.updated")
                        if section?.isShowingLastKnownData == true {
                            Text("Couldn’t refresh just now. Showing the last result.")
                                .accessibilityIdentifier("usage.sheet.stale")
                        }
                    }
                }
            }
            .sheetGlassText()
        }
        allHostsEntry
    }

    @ViewBuilder
    private var allHostsEntry: some View {
        if let openAllUsage {
            Section {
                Button {
                    dismiss()
                    openAllUsage()
                } label: {
                    Text("Usage on All Hosts")
                }
                .listAction()
                .accessibilityIdentifier("usage.sheet.allHosts")
            }
        }
    }

    // MARK: Context

    @ViewBuilder
    private var contextCard: some View {
        let progress = model.displayProgress
        if let used = progress.contextPercent {
            // Context 與方案用量同一種圓環卡(#873)。
            UsageRingCard(context: ContextRingCardContent(usedPercent: used, tokens: model.contextTokenCounts, display: display))
                .accessibilityIdentifier("usage.sheet.context")
        } else if let usage = model.contextUsage, !usage.hasLimit {
            // 查不到上限:只顯示 token 數,不猜百分比(ADR-0023)。
            note(
                Text("\(usage.tokens.formatted(.number.notation(.compactName))) tokens used"), identifier: "usage.sheet.context.tokens")
        } else if model.contextNeedsHostServiceUpdate {
            note(
                Text("Update the host service on this host to see context for this chat."),
                identifier: "usage.sheet.context.update")
        } else {
            note(Text("This chat hasn’t reported context yet."), identifier: "usage.sheet.context.empty")
        }
    }

    // MARK: 方案用量

    @ViewBuilder
    private var planContent: some View {
        if let section {
            if section.isUnsupported {
                note(
                    Text(verbatim: HostServiceUpdateHint.planUsage(minimum: HostServiceRequirement.minimumVersion.description)),
                    identifier: "usage.sheet.unsupported")
            } else {
                ForEach(section.entries) { entry in
                    entryContent(entry, section: section)
                }
            }
        } else {
            note(Text("Plan usage isn’t available for this agent."), identifier: "usage.sheet.noSource")
        }
    }

    @ViewBuilder
    private func entryContent(_ entry: UsageSectionModel.Entry, section: UsageSectionModel) -> some View {
        switch entry.state {
        case .rows:
            // 方案用量一律是圓環卡(#743),與主機頁用量區同一個元件;週期順序固定。
            ForEach(entry.rows) { row in
                UsageRingCard(
                    content: UsageRingCardContent(
                        agentName: entry.agent.planUsageName, agentKey: entry.agent.planUsageKey, row: row, display: display)
                )
                .accessibilityIdentifier("usage.sheet.\(row.period.accessibilityKey)")
            }
        case .loading:
            note(Text("Loading plan usage…"), identifier: "usage.sheet.loading")
        case .noData:
            note(Text("\(entry.agent.planUsageShortName) hasn’t reported plan usage yet."), identifier: "usage.sheet.noData")
        case .unknownAccount:
            note(
                Text("No plan usage for this chat. The host may not be able to tell which account it uses."),
                identifier: "usage.sheet.unknownAccount")
        case .needsEnable:
            VStack(alignment: .leading, spacing: 8) {
                note(
                    Text("To see \(entry.agent.planUsageShortName)’s plan usage, turn on usage reading for \(hostName)."),
                    identifier: "usage.sheet.needsEnable")
                if let openAgentSettings, case .host(let id)? = usageHost {
                    Button {
                        dismiss()
                        openAgentSettings(id)
                    } label: {
                        Text("Turn On Usage Reading").fontWeight(.semibold)
                    }
                    .listAction()
                    .accessibilityIdentifier("usage.sheet.openAgents")
                }
            }
        case .failed(let failure):
            note(Text(verbatim: failure.text), identifier: "usage.sheet.failed")
        }
    }

    private func note(_ text: Text, identifier: String) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(.palette(.inkSecondary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(identifier)
    }
}
