import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 設定「即時動態」頁(#987):狀態一句話,加「重新顯示」;系統設定沒開時一步一句說明去哪裡打開。
struct LiveActivitySettingsPage: View {
    let model: LiveActivityModel

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Group {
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
                        Text("2. Turn on “Live Activities”.")
                        Button("Open Settings", systemImage: "gearshape") { openSystemSettings() }
                            .listAction()
                            .accessibilityIdentifier("settings.liveActivity.openSettings")
                    }
                    .accessibilityIdentifier("settings.liveActivity.steps")
                }
            }
            .listRowBackground(AppSurface.groupedRow)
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

    private var statusRow: some View {
        LabeledContent("Status") { statusText }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.liveActivity.status")
    }

    @ViewBuilder
    private var statusText: some View {
        switch model.status {
        case .showing: Text("Showing")
        case .closed: Text("Closed")
        case .systemDisabled: Text("Turned Off")
        case .noContent: Text("No agents to show")
        case .signedOut: Text("Sign in to use this")
        case .failed: Text("Couldn’t show. Try again.")
        }
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        #endif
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
