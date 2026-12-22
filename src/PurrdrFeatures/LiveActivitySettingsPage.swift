import PurrdrAgentFeatures
import SwiftUI

/// 設定「即時動態」頁(#987):狀態一句話,加「重新顯示」;系統設定沒開時一步一句說明去哪裡打開。
struct LiveActivitySettingsPage: View {
    let model: LiveActivityModel
    /// 開系統設定走設定 model 的平台服務(#987)。
    let settings: SettingsModel

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Group {
                if let selection = model.selection {
                    chosenSection(selection)
                }
                Section {
                    statusRow
                    Button("Show Again", systemImage: "arrow.clockwise") {
                        Task { await model.redisplay() }
                    }
                    .listAction()
                    .disabled(!model.status.canShowAgain)
                    .accessibilityHint("Shows the Live Activity on the Lock Screen again.")
                    .accessibilityIdentifier("settings.liveActivity.showAgain")
                }
                if model.status == .systemDisabled {
                    Section {
                        Text("1. Tap “Open Settings”.")
                            .accessibilityIdentifier("settings.liveActivity.steps")
                        Text("2. Turn on “Live Activities”.")
                        Button("Open Settings", systemImage: "gearshape") { settings.openSystemSettings() }
                            .listAction()
                            .accessibilityIdentifier("settings.liveActivity.openSettings")
                    }
                }
            }
            .listRowSurface()
        }
        .appGroupedList()
        .navigationTitle("Live Activity")
        .hidesCollapsedTitle()
        // 使用者可能剛從系統設定回來,或剛把鎖定畫面的滑掉。
        .task { model.refreshStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshStatus() }
        }
    }

    /// 使用者選的聊天(最多 3 筆,ADR-0032):列出、可移除、上限提示。
    @ViewBuilder
    private func chosenSection(_ selection: LiveActivitySelection) -> some View {
        Section {
            if selection.choices.isEmpty {
                Text("No chats chosen yet. In the Chats tab, press and hold a chat, then tap “Show in Live Activity”.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("settings.liveActivity.empty")
            }
            ForEach(Array(selection.choices.enumerated()), id: \.element) { index, choice in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: choice.title)
                            .accessibilityIdentifier("settings.liveActivity.choice.\(index)")
                        if !selection.isHostEligible(choice.host) {
                            Text("Turn on notifications for this host to show it.")
                                .font(.footnote) // help:exempt 這一筆目前不會顯示的原因
                                .foregroundStyle(.palette(.inkSecondary))
                                .accessibilityIdentifier("settings.liveActivity.needsNotifications.\(index)")
                        }
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { selection.remove(choice) }
                        .destructiveListAction()
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("settings.liveActivity.remove.\(index)")
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove") { selection.remove(choice) }
                        .tint(WhiteTextFill.badge.color)
                }
            }
        } header: {
            Text("Chats in Live Activity")
        } footer: { // help:exempt 驗收要求的上限提示(#1228);自動挑選時的一句狀態
            VStack(alignment: .leading, spacing: 4) {
                Text("Up to 3 chats. \(selection.activeChoices.count) of 3 chosen.")
                    .accessibilityIdentifier("settings.liveActivity.limit")
                if selection.usesAutomaticPicking {
                    Text("Purrdr is picking chats for you right now. Your choices will be used after the next update.")
                        .accessibilityIdentifier("settings.liveActivity.automatic")
                }
            }
        }
    }

    private var statusRow: some View {
        LabeledContent("Status") { statusText }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.liveActivity.status")
    }

    @ViewBuilder
    private var statusText: some View {
        switch model.status {
        case .showing: Text("Showing")
        case .closed: Text("Closed by you")
        case .systemDisabled: Text("Off in Settings")
        case .noContent: Text("No agents to show")
        case .signedOut: Text("Sign in to use this")
        case .failed: Text("Couldn’t show. Try again.")
        }
    }
}

extension LiveActivityStatus {
    /// 「重新顯示」可不可以按:系統沒允許或沒登入時停用;沒有內容仍可按(狀態會說明目前沒有要顯示的)。
    package var canShowAgain: Bool {
        switch self {
        case .systemDisabled, .signedOut: false
        case .showing, .closed, .noContent, .failed: true
        }
    }
}

/// 聊天列表最上面的一次性說明(#1228、ADR-0032):即時動態改成只顯示自己選的聊天。選過一筆或按「知道了」後不再出現。
struct LiveActivityHintSection: View {
    let selection: LiveActivitySelection

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Live Activity Has Changed", systemImage: "rectangle.badge.plus")
                    .font(.headline)
                Text("It now shows only the chats you choose, up to 3. Press and hold a chat, then tap “Show in Live Activity”.")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                Button("Got It") { selection.acknowledgeHint() }
                    .secondaryInlineButton()
                    .accessibilityIdentifier("liveActivity.hint.dismiss")
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("liveActivity.hint")
        }
    }
}
