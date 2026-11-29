import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 用量區的環境(#389):面板與主機 tab 取得用量區 model 與「啟用用量顯示」導向的同意流程。
/// 由 `TopNavigationView` 依 `HostsModel` 設定;沒設定(預覽)時不顯示用量區。
struct UsageSectionContext {
    var display: UsageDisplaySetting
    var section: @MainActor (HostSelection, [AgentID], Bool) -> UsageSectionModel
    var planUsage: @MainActor (HostSelection, AgentID) -> PlanUsageModel
}

extension EnvironmentValues {
    @Entry var usageSections: UsageSectionContext?
    /// 對話所在的主機(面板的用量區用)。
    @Entry var usageHost: HostSelection?
}

extension UsageSectionContext {
    init(hosts: HostsModel) {
        self.init(
            display: hosts.usageDisplay,
            section: { hosts.member(for: $0).usageSection(agents: $1, detectsInstallation: $2) },
            planUsage: { hosts.screens.planUsage(host: $0, agent: $1) })
    }
}

extension AgentID {
    /// 用量條上的短名稱(Claude · 5 小時)。
    package var planUsageShortName: String {
        AgentHostCapabilities.planUsageAgents.contains(self) ? planUsageCopy.shortName : planUsageName
    }

    /// 聊天 Agent 種類(herdr 回報的 `kind`)對應的用量 Agent;沒有方案用量的種類不顯示用量區。
    static func planUsageAgent(agentKind: String?) -> AgentID? {
        let agent = agentKind.map(AgentID.init(herdrName:))
        return agent.flatMap { AgentHostCapabilities.planUsageAgents.contains($0) ? $0 : nil }
    }
}

/// 用量區(#389,原型 Host／PanelStates):每個用量週期一條進度條——「Claude · 5 小時」「38% 已用 · 14:00 重設」。
/// 面板放單一 Agent、標題寫明範圍(「用量 · Claude · 主機名」);主機 tab 放 Claude 與 Codex。
/// 尚未啟用、主機服務太舊、沒有資料與失敗都是區塊內的說明,區塊不無聲消失。
struct UsageSectionView: View {
    let model: UsageSectionModel
    let host: HostSelection
    /// 面板:標題帶 Agent 與主機名;主機 tab:標題只有「用量」。
    let scopedTitle: Bool
    /// 主機首頁(#742):區塊最後多一列「Claude Code 用量」,推進用量與用量擷取的頁面(用量擷取唯一的入口)。
    var showsCapturePage = false
    @Environment(\.usageSections) private var context
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            if model.isUnsupported {
                Text("Plan usage needs host service \(HostServiceFeature.planUsage.minimumVersion.description) or later. Update the host service on the host.")
                    .foregroundStyle(.secondaryText)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("usage.unsupported")
            } else {
                ForEach(visibleEntries) { entry in
                    entryContent(entry)
                }
                if showsCapturePage, let context, model.agents.contains(.claude) {
                    NavigationLink {
                        PlanUsageScreen(model: context.planUsage(host, .claude))
                    } label: {
                        Text("Claude Code Usage")
                    }
                    .accessibilityIdentifier("usage.capture.claudeCode")
                }
            }
        } header: {
            // 查詢的生命週期掛在標題上:區塊在畫面上才查,離開或進背景就停(Section 本身沒有單一的出現與消失)。
            header
                .foregroundStyle(.secondaryText)
                .task(id: scenePhase == .active) {
                    if scenePhase == .active { model.appeared() } else { model.disappeared() }
                }
                .onDisappear { model.disappeared() }
        }
    }

    /// 主機連不上又沒讀過資料時(讀取失敗),「啟用用量顯示」沒有意義(也進不了同意流程),且各 Agent 的錯誤文字相同:
    /// 只留一則錯誤說明,不同時顯示「啟用」與錯誤。
    private var visibleEntries: [UsageSectionModel.Entry] {
        let entries = model.entries
        guard entries.contains(where: { if case .failed = $0.state { true } else { false } }) else { return entries }
        var seenFailureTexts = Set<String>()
        return entries.filter { entry in
            switch entry.state {
            case .needsEnable: false
            case .failed(let failure): seenFailureTexts.insert(failure.text).inserted
            default: true
            }
        }
    }

    private var header: Text {
        // 主機離線:保留最後讀到的資料,標題寫明是最後的資料與時間(#392)。
        if model.isShowingLastKnownData, let captured = model.lastCapturedAt {
            return Text("Plan Usage (Last Data · \(captured, format: .dateTime.hour().minute()))")
        }
        guard scopedTitle else { return Text("Plan Usage") }
        if !model.isUnsupported, let agent = model.entries.first?.agent, model.entries.count == 1 {
            return Text("Plan Usage · \(agent.planUsageShortName) · \(model.hostName)")
        }
        return Text("Plan Usage · \(model.hostName)")
    }

    @ViewBuilder
    private func entryContent(_ entry: UsageSectionModel.Entry) -> some View {
        switch entry.state {
        case .rows:
            ForEach(entry.rows) { row in
                UsageBarRow(agent: entry.agent, row: row, display: model.displaySetting.display, staleMinutes: entry.staleMinutes)
            }
        case .loading:
            // 第一次讀、還沒有資料:同形狀的用量列骨架(#496),資料到時原地換成內容。
            UsageBarRow(agent: entry.agent, row: .skeletonPlaceholder, display: model.displaySetting.display, staleMinutes: nil)
                // 同一個 Section 好幾個 Agent 都在載入時只讓第一個念「載入中」。
                .skeleton(identifier: "usage.loading.\(entry.agent.planUsageKey)", announces: entry.id == visibleEntries.first { $0.state == .loading }?.id)
        case .noData:
            Text("\(entry.agent.planUsageShortName) hasn’t reported plan usage yet.")
                .foregroundStyle(.secondaryText)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("usage.noData.\(entry.agent.planUsageKey)")
        case .needsEnable:
            VStack(alignment: .leading, spacing: 8) {
                Text("To see \(entry.agent.planUsageShortName)’s plan usage, turn on usage display for \(model.hostName).")
                    .foregroundStyle(.secondaryText)
                if let context {
                    NavigationLink {
                        PlanUsageScreen(model: context.planUsage(host, entry.agent))
                    } label: {
                        Text("Enable Usage Display")
                            .fontWeight(.semibold)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("usage.enable.\(entry.agent.planUsageKey)")
                }
            }
            .padding(.vertical, 4)
        case .failed(let failure):
            ErrorLabel(failure.text, area: "UsageSection", error: failure.descriptor)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("usage.failed.\(entry.agent.planUsageKey)")
        }
    }
}

/// 持有用量區 model(重畫時不重建)。
struct UsageSectionContainer: View {
    let host: HostSelection
    let scopedTitle: Bool
    let activeGroup: PlanUsage.Group?
    let showsCapturePage: Bool
    @State private var model: UsageSectionModel

    /// - Parameter activeGroup: 聊天目前模型所屬的用量群組(面板用;主機 tab 不傳,用來源回報的)。
    /// - Parameter detectsInstallation: 主機 tab 只列主機上偵測到的 Agent(Antigravity,#465)。
    init(
        host: HostSelection, agents: [AgentID], context: UsageSectionContext, scopedTitle: Bool, activeGroup: PlanUsage.Group? = nil,
        detectsInstallation: Bool = false, showsCapturePage: Bool = false
    ) {
        self.host = host
        self.scopedTitle = scopedTitle
        self.activeGroup = activeGroup
        self.showsCapturePage = showsCapturePage
        let model = context.section(host, agents, detectsInstallation)
        model.activeGroup = activeGroup
        _model = State(wrappedValue: model)
    }

    var body: some View {
        // 這台主機沒有啟用這個 Agent(#477):不查也不顯示整區。
        if !model.agents.isEmpty {
            UsageSectionView(model: model, host: host, scopedTitle: scopedTitle, showsCapturePage: showsCapturePage)
                .onChange(of: activeGroup) { _, group in model.activeGroup = group }
        }
    }
}

/// 進畫面才建立並持有方案用量頁的 model(同意流程所在的既有畫面)。
struct PlanUsageScreen: View {
    @State private var model: PlanUsageModel

    init(model: @autoclosure () -> PlanUsageModel) {
        _model = State(wrappedValue: model())
    }

    var body: some View {
        PlanUsageView(model: model)
    }
}

/// 一個用量週期:上面是「Claude · 5 小時」與「38% 已用 · 14:00 重設」,下面是進度條。
/// 到門檻(已用 70% 起)在數字前加三角形;資料過舊時尾端改標「N 分鐘前」。
extension PlanUsageRow {
    /// 用量列骨架的佔位資料(進度條空的、文字被 `redacted` 蓋住)。
    static let skeletonPlaceholder = PlanUsageRow(period: .fiveHour, percent: 50, fraction: 0, resetsAt: nil, level: .ample)
}

struct UsageBarRow: View {
    let agent: AgentID
    let row: PlanUsageRow
    let display: PlanUsageModel.Display
    let staleMinutes: Int?

    /// 版面(0.53 TestFlight 截圖：名稱、用量、重設時間擠一行，中文折成兩三行):
    /// 第一行名稱在左、用量在右;中間進度條;第三行重設時間或資料時間(小字、次要色)。
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(agent.planUsageShortName) · \(String(localized: row.period.name))")
                    .font(.subheadline)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if row.showsWarning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(AccessibleColors.planUsage(row.level).color)
                            .accessibilityHidden(true)
                    }
                    amount.fontWeight(.semibold).monospacedDigit()
                }
                .font(.subheadline)
                .fixedSize()
            }
            UsageBar(fraction: row.fraction, level: row.level)
            if let footnote {
                footnote
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
            }
        }
        // 唯讀的進度列:列高用 List 的標準列高,不再疊 minHeight 44(設計稿 Host 的用量列是緊湊的)。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .accessibilityIdentifier("usage.row.\(agent.planUsageKey).\(row.period.accessibilityKey)")
    }

    private var amount: Text {
        display == .used ? Text("\(row.percent)% used") : Text("\(row.percent)% left")
    }

    /// 資料過舊時的擷取時間:相對時間(「12 分鐘前」「1 天前」),不寫「1,453 分鐘前」。
    private var capturedAt: Date? {
        staleMinutes.map { Date.now.addingTimeInterval(-Double($0) * 60) }
    }

    /// 第三行:資料過舊時顯示資料時間,否則顯示重設時間。
    private var footnote: Text? {
        if let capturedAt {
            return Text("Data from \(capturedAt, format: .relative(presentation: .named))")
        }
        if let resetsAt = row.resetsAt {
            return Text("Resets \(resetsAt, format: PlanUsageRingView.resetFormat(resetsAt))")
        }
        return nil
    }

    /// VoiceOver:「Claude · 5 小時, 38% 已用, 14:00 重設」;偏高時先說明,過舊時加上資料時間。
    private var accessibilityText: String {
        var parts = ["\(agent.planUsageShortName) · \(String(localized: row.period.name))"]
        parts.append(display == .used ? String(localized: "\(row.percent)% used") : String(localized: "\(row.percent)% left"))
        if row.showsWarning {
            parts.append(String(localized: "Running high"))
        }
        if let resetsAt = row.resetsAt {
            parts.append(String(localized: "Resets \(resetsAt.formatted(PlanUsageRingView.resetFormat(resetsAt)))"))
        }
        if let capturedAt {
            parts.append(String(localized: "Data from \(capturedAt.formatted(.relative(presentation: .named)))"))
        }
        return parts.joined(separator: ", ")
    }
}

/// 進度條:軌道加上依級距上色的填色(顏色只是圖形,數字與三角形另有傳達)。
struct UsageBar: View {
    let fraction: Double
    let level: PlanUsageLevel

    /// 軌道:系統 `tertiarySystemFill`(DESIGN.md「低飽和用量色」)。
    private var track: Color { AccessibleColors.usageTrack }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(AccessibleColors.planUsage(level).color)
                    .frame(width: max(fraction > 0 ? 4 : 0, proxy.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

extension PlanUsage.Period.Kind {
    var accessibilityKey: String {
        switch self {
        case .fiveHour: "fiveHour"
        case .week: "week"
        }
    }
}

/// 面板的 context 一列(原型 PanelStates):圓環加「Context 18% 已用」,已用或剩餘照全域設定。
struct ContextUsageRow: View {
    let percent: Int
    let level: AgentProgress.ContextLevel
    let display: PlanUsageModel.Display

    private var shown: Int { display == .used ? percent : 100 - percent }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(.fill.tertiary, lineWidth: 4)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                    .stroke(level.tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            if display == .used {
                Text("Context \(shown)% used")
            } else {
                Text("Context \(shown)% left")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display == .used ? Text("Context \(shown)% used") : Text("Context \(shown)% left"))
        .accessibilityIdentifier("progress.context")
    }
}
