import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 模型膠囊(#350、#382):輸入列展開時下方一列、附加鈕右邊。顯示目前的模型與 effort 加 `▾`(不被截斷，版面給理想寬度),
/// 高度與底色同附加鈕(DESIGN.md「選單膠囊」);點一下開 sheet,sheet 裡用勾選列選(同「選擇控制」),切換由主機執行(#1407)。
/// 狀態(#384):切換中(膠囊內轉圈)、停用(Agent 等你回覆、工作中、唯讀、離線、Codex、主機服務太舊:仍可點開,sheet 只顯示目前模型與原因)、
/// 失敗(對話維持原模型,sheet 依主機回報的原因白話說明並有「再試一次」)。
struct ModelCapsule: View {
    let model: ConversationModel

    static let height: Double = 34

    @State private var isPresented = false

    /// 模型名稱加 effort(「Opus 5.5 · 中」);還沒讀到時是「Model」。
    private var title: String { model.modelSummary ?? String(localized: "Model") }

    private var isDimmed: Bool { model.modelChoiceLock != nil }

    var body: some View {
        Button {
            isPresented = true
            model.clearControlSwitchFailure()
        } label: {
            HStack(spacing: 4) {
                if model.isSwitchingModel {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityIdentifier("composer.model.switching")
                }
                Text(verbatim: title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isDimmed ? Color.palette(.inkSecondary) : Color.palette(.ink))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.height)
        }
        .composerSecondaryButtonStyle()
        .buttonBorderShape(.capsule)
        .frame(minHeight: 44)
        .disabled(model.isSwitchingModel)
        .accessibilityLabel(Text("Model"))
        .accessibilityValue(Text(verbatim: model.modelSummary ?? ""))
        .accessibilityHint(Text("Opens the list of models."))
        .accessibilityIdentifier("composer.model")
        .sheet(isPresented: $isPresented) {
            ModelSheet(model: model)
                .interruptionTask()
        }
    }
}

/// 模型選擇 sheet(#384,原型 Model):模型列(名稱、一行描述、勾選)、「推理強度」列與子頁。
/// medium detent(可拉到 large),關閉在左上 xmark。Agent 忙、不能切換或主機服務太舊時只顯示目前模型與原因。
struct ModelSheet: View {
    let model: ConversationModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ModelContentView(model: model)
                .navigationTitle("Choose Model")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { SheetCloseToolbar(identifier: "model.close") }
                .modelEffortDestination(model)
        }
        .appSheet(detents: [.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// 「推理強度」子頁的路由(列是系統 `NavigationLink`,spec #612、#627)。
struct ModelEffortRoute: Hashable {}

extension View {
    /// 「推理強度」子頁的導覽目的地:模型 sheet 與聊天面板的模型頁共用。
    func modelEffortDestination(_ model: ConversationModel) -> some View {
        navigationDestination(for: ModelEffortRoute.self) { _ in
            EffortPage(model: model)
        }
    }
}

/// 模型清單內容(#515):可單獨嵌入——不含 NavigationStack 與關閉鈕(sheet 與聊天面板共用)。
struct ModelContentView: View {
    let model: ConversationModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                if model.canChooseModel || model.isSwitchingModel {
                    Section {
                        Picker(String(localized: "Model"), selection: selection) {
                            if let current = model.unlistedModel {
                                ModelRow(entry: current)
                                    .tag(current.id)
                            }
                            ForEach(model.modelChoices) { entry in
                                ModelRow(entry: entry)
                                    .tag(entry.id)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .disabled(model.isSwitchingModel)
                        .accessibilityIdentifier("model.picker")
                    }
                    effortSection
                    ultracodeSection
                    failureSection
                } else {
                    currentOnly
                    effortSection
                    ultracodeSection
                    failureSection
                }
                NextTurnSection(model: model, controls: [.model, .effort])
            }
            .listRow()
        }
        .appSheetList()
    }

    @ViewBuilder
    private var effortSection: some View {
        if let row = model.effortRow {
            effortLink(isEnabled: row.isEnabled)
        }
    }

    private func effortLink(isEnabled: Bool) -> some View {
        Section {
            NavigationLink(value: ModelEffortRoute()) {
                LabeledContent("Effort") {
                    HStack {
                        if let badge = model.controls.effortLevel.flatMap({ model.effortOption($0)?.badge }) {
                            CatalogBadgeView(badge: badge)
                        }
                        Text(verbatim: model.effortDisplayName ?? "")
                    }
                }
            }
            .disabled(!isEnabled)
            .accessibilityIdentifier("model.effort")
        }
    }

    /// 只顯示目前模型與原因(停用、Codex、主機服務太舊)。
    @ViewBuilder
    private var currentOnly: some View {
        Section {
            HStack {
                Text(verbatim: model.modelSummary ?? String(localized: "Model"))
                Spacer()
                Image(systemName: "checkmark")
                    .foregroundStyle(.palette(.ink))
                    .accessibilityHidden(true)
            }
            .accessibilityIdentifier("model.current")
        } footer: {
            Group {
                switch model.modelFootnote {
                case .locked(let lock):
                    Text(lock.explanation(for: .model))
                        .accessibilityIdentifier("model.lock")
                case .agentLacksModelChoice:
                    Text("This agent doesn’t support changing the model from Purrdr. Change it in its terminal.")
                        .accessibilityIdentifier("model.lock")
                case .noOtherModels:
                    Text("There are no other models to choose from here.")
                        .accessibilityIdentifier("model.lock")
                case nil:
                    EmptyView()
                }
            }
            .sheetGlassText()
        }
    }

    /// Ultracode 開關(purrdr.ios#1448):主機說這個聊天沒有(`unsupported`、舊主機、沒宣告)就整段不出現;
    /// 讀不出目前狀態時顯示但停用並說明;其他停用原因同模型(唯讀、離線、等你回覆、工作中、主機太舊)。
    @ViewBuilder
    private var ultracodeSection: some View {
        if model.controls.ultracode != nil {
            let lock = model.controls.ultracodeLock
            Section {
                Toggle("Ultracode", isOn: ultracodeBinding)
                    .disabled(lock != nil || model.isSwitchingUltracode)
                    .accessibilityIdentifier("model.ultracode")
            } footer: {
                Group {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Puts in extra effort on this chat only. Your usual settings stay the same.")
                        if let lock {
                            Text(lock.explanation(for: .ultracode))
                                .accessibilityIdentifier("model.ultracode.lock")
                        }
                    }
                }
                .sheetGlassText()
            }
        }
    }

    private var ultracodeBinding: Binding<Bool> {
        Binding(
            get: { model.ultracodeIsOn ?? false },
            set: { isOn in
                Task { await model.setUltracode(isOn) }
            }
        )
    }

    /// 主機回報的切換失敗:白話原因與「再試一次」。
    @ViewBuilder
    private var failureSection: some View {
        if let failure = model.controlSwitchFailure, failure.control != .permissionMode {
            Section {
                ErrorLabel(failure.text, area: "ModelCapsule", error: failure.errorDescriptor)
                    .font(.footnote) // help:exempt 錯誤訊息,非說明
                    .accessibilityIdentifier("model.failure")
                if failure.canRetry {
                    Button("Try Again") {
                        Task { await model.retryControlSwitch() }
                    }
                    .listAction()
                    .disabled(model.isSwitchingModel || model.isSwitchingEffort)
                    .accessibilityIdentifier("model.retry")
                }
            }
        }
    }

    private var selection: Binding<String> {
        Binding(
            get: {
                model.switchingModelID ?? model.currentModelEntry?.id
                    ?? model.unlistedModel?.id ?? ""
            },
            set: { id in
                guard let entry = model.modelChoices.first(where: { $0.id == id }) else { return }
                Task {
                    await model.chooseModel(entry)
                    // 下一輪才生效的留在畫面上說明。
                    if model.controlSwitchFailure == nil, model.nextTurnTarget(of: .model) == nil { dismiss() }
                }
            }
        )
    }
}

/// 推理強度子頁:層級勾選列(中為推薦、最高有用量提醒)。點層級請主機切換(只用在這個 session),依主機回報的結果顯示。
private struct EffortPage: View {
    let model: ConversationModel

    var body: some View {
        List {
            Group {
                if !model.effortChoices.isEmpty {
                    Section {
                        Picker(String(localized: "Effort"), selection: selection) {
                            ForEach(model.effortChoices, id: \.self) { level in
                                HStack(spacing: 8) {
                                    Text(verbatim: ConversationModel.effortName(of: level) ?? level)
                                    if let badge = model.effortOption(level)?.badge {
                                        CatalogBadgeView(badge: badge)
                                    }
                                }
                                .tag(level.lowercased())
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .disabled(model.isSwitchingEffort)
                        .accessibilityIdentifier("effort.picker")
                    } footer: {
                        Group {
                            explanation
                        }
                        .sheetGlassText()
                    }
                    NextTurnSection(model: model, controls: [.effort])
                    if let failure = model.controlSwitchFailure, failure.control == .effort {
                        Section {
                            ErrorLabel(failure.text, area: "ModelCapsule", error: failure.errorDescriptor)
                                .font(.footnote) // help:exempt 錯誤訊息,非說明
                                .accessibilityIdentifier("effort.failure")
                            if failure.canRetry {
                                Button("Try Again") {
                                    Task { await model.retryControlSwitch() }
                                }
                                .listAction()
                                .disabled(model.isSwitchingEffort)
                                .accessibilityIdentifier("effort.retry")
                            }
                        }
                    }
                } else {
                    Section {
                        Text("The host didn’t report effort levels for this model.")
                            .foregroundStyle(.palette(.inkSecondary))
                            .accessibilityIdentifier("effort.noOptions")
                    }
                }
            }
            .listRow()
        }
        .appSheetList()
        .navigationTitle("Effort")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Higher effort answers more thoroughly, but takes longer and uses your plan usage faster. Changes only apply to this chat.")
            if model.controls.effortOptionsAreDefault {
                Text("These are the usual levels. The host couldn’t confirm which ones this model supports.")
                    .accessibilityIdentifier("effort.defaultOptions")
            }
        }
    }

    private var selection: Binding<String> {
        Binding(
            get: { model.currentEffortChoice ?? "" },
            set: { level in Task { await model.chooseEffort(named: level) } }
        )
    }
}

/// 主機回「下一輪開始生效」的切換:目前值照舊顯示,另外說明(#1712)。
struct NextTurnSection: View {
    let model: ConversationModel
    let controls: [AgentControlKind]

    var body: some View {
        let targets = controls.compactMap { model.nextTurnTarget(of: $0) }
        if !targets.isEmpty {
            Section {
                ForEach(targets, id: \.self) { target in
                    Text("\(target) starts with the next turn.")
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("controls.nextTurn")
                }
            }
        }
    }
}

/// 模型列:名稱、一行描述(目錄的描述,繁中依模型 id 對照內建表;對不到目錄用面板自己的描述)與目錄的模型徽章。
private struct ModelRow: View {
    let entry: ModelCatalogEntry

    private var detail: String? { ModelCatalogText.description(for: entry) }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                if let detail {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            if let badge = entry.badge {
                Spacer(minLength: 8)
                CatalogBadgeView(badge: badge)
            }
        }
    }
}

/// 目錄的徽章(#385):一般徽章是次要文字色的小膠囊;警示(使用量倍率)是主要色文字配橙色三角形,不用橙色文字。
private struct CatalogBadgeView: View {
    let badge: ModelBadge

    var body: some View {
        Group {
            if badge.variant == .warning {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.palette(.statusNeedsYou))
                        .accessibilityHidden(true)
                    Text(verbatim: ModelCatalogText.badge(badge.message))
                        .foregroundStyle(.palette(.ink))
                }
            } else {
                Text(verbatim: ModelCatalogText.badge(badge.message))
                    .foregroundStyle(Color.palette(.inkSecondary))
            }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .box(Capsule())
    }
}

/// 目錄文字的在地化(#385):已知模型的描述依**模型 id** 取 String Catalog 的字串(英文與繁中都在 Features,不比對目錄文字);
/// 不認得的模型顯示目錄附的英文描述。徽章文字只翻已知的兩句,其他原文顯示。
enum ModelCatalogText {
    static func description(for entry: ModelCatalogEntry) -> String? {
        switch entry.id {
        case "claude-opus-5-6", "claude-opus-5-5": String(localized: "For complex work and everyday tasks")
        case "claude-sonnet-5-6", "claude-sonnet-5-5": String(localized: "Most efficient for simpler tasks")
        case "claude-fable-5-2": String(localized: "For your toughest challenges")
        case "claude-haiku-5-5": String(localized: "Fastest for quick answers")
        default: entry.description
        }
    }

    static func badge(_ message: String) -> String {
        switch message {
        case "Recommended": String(localized: "Recommended")
        case "3.5× or more usage": String(localized: "3.5× or more usage")
        case "Requires usage credits": String(localized: "Requires usage credits")
        default: message
        }
    }
}

