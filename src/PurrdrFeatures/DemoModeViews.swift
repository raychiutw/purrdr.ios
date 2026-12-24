import PurrdrDesign
import SwiftUI

/// 帳號與設定的 Demo 模式開關需要的東西(#741):狀態、開啟與結束(確認後才呼叫)。
struct DemoModeActions {
    let hosts: HostsModel
    let start: () -> Void
    let end: () -> Void
}

/// 「一般」區:第一列「Demo 模式」開關(#741)。開啟前先確認(有已存主機時多說主機會先收起來);
/// Demo 中開關保持開啟,點它跳「結束 Demo 模式?」確認,確認後才退出。
struct DemoModeSettingsSection: View {
    let demo: DemoModeActions
    @State private var confirming: Confirmation?

    private enum Confirmation { case start, end }

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { demo.hosts.isDemoMode },
                // 狀態不在這裡改:先問,確認後才開或關,開關在那之前維持原樣。
                set: { confirming = $0 ? .start : .end }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Demo Mode")
                    Text("Look around with sample hosts")
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            .accessibilityIdentifier("settings.demoMode")
            .alert(
                confirming == .start ? "Start Demo Mode?" : "End Demo Mode?",
                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })
            ) {
                if confirming == .start {
                    Button("Start Demo Mode") { demo.start() }
                        .accessibilityIdentifier("settings.demoMode.start")
                } else {
                    Button("End Demo Mode", role: .destructive) { demo.end() }
                        .accessibilityIdentifier("settings.demoMode.end")
                }
                Button(confirming == .start ? "Cancel" : "Keep Looking", role: .cancel) {}
            } message: {
                Text(DemoModeText.message(confirming == .end, hasSavedHosts: !demo.hosts.hosts.isEmpty))
            }
        } header: {
            Text("General")
                .foregroundStyle(.palette(.inkSecondary))
        }
    }
}

/// Demo 模式確認對話框的說明(帳號開關與結束膠囊共用)。
enum DemoModeText {
    static func message(_ ending: Bool, hasSavedHosts: Bool) -> LocalizedStringKey {
        switch (ending, hasSavedHosts) {
        case (false, false): "You’ll see sample hosts and conversations. Nothing connects to your hosts."
        case (false, true): "You’ll see sample hosts and conversations. Nothing connects to your hosts. Your hosts are put away until you end Demo Mode."
        case (true, true): "The sample conversations go away, and you’re back to your hosts."
        case (true, false): "The sample conversations go away, and you’re back to the start."
        }
    }
}

/// Demo 模式中,浮動 tab 膠囊正上方獨立的一顆玻璃膠囊「Demo 模式 · 結束 Demo」(`tabViewBottomAccessory`,系統控制項)。
/// 每個 tab 都在、不隨捲動消失;點了由 `RootTabs` 跳確認。
struct DemoExitAccessory: View {
    let ask: () -> Void

    private var label: some View {
        Text("Demo Mode · End Demo")
            .fontWeight(.semibold)
            .foregroundStyle(.palette(.ink))
    }

    var body: some View {
        Button(action: ask) {
            ViewThatFits(in: .horizontal) {
                label.lineLimit(1)
                label.multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // 系統底部附屬列的高度固定:字級再放大,文字會超出玻璃(實測 XXXL 單行被截成「Demo Mode ·…」並溢出上下緣),
        // 所以內容字級封頂在 xxLarge(仍比內文大一階),並補 Large Content Viewer;VoiceOver 與點擊範圍不受影響。
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // 字級封頂的補償:AX 字級長按可用 Large Content Viewer 放大看(膠囊本身沒有圖示,用結束的符號)。
        .accessibilityShowsLargeContentViewer {
            Label("End Demo Mode", systemImage: "xmark.circle")
        }
        .accessibilityLabel("End Demo Mode")
        .accessibilityHint("You’re looking at sample data. Asks before ending.")
        .accessibilityIdentifier("demo.exit")
    }
}

extension View {
    /// 把結束膠囊放進 TabView 的底部附屬列(只有 iOS 有這個系統 API;macOS 的 `swift test` 不需要它)。
    @ViewBuilder
    func demoExitAccessory(isEnabled: Bool, ask: @escaping () -> Void) -> some View {
        #if os(iOS)
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isEnabled) { DemoExitAccessory(ask: ask) }
        } else if isEnabled {
            // iOS 26.0 沒有 `isEnabled` 版本:開啟時才掛上。
            // 已知取捨:開關 Demo 時這個分支會換掉 TabView 的 view identity(各 tab 的 @State 重建)。
            // 改成永遠掛同一個 modifier、內容為空,不確定 26.0 是否會留下空膠囊,沒有 26.0 實機或模擬器可驗證,所以不改;
            // 開關 Demo 本來就會 resetChats 並換主機範圍,影響有限。
            tabViewBottomAccessory { DemoExitAccessory(ask: ask) }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
