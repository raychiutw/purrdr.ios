import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 設定 tab 一般設定各頁用的 App 設定內容(#503、#853):各頁在 `GeneralSettingsPages.swift`。
struct GeneralSettings {
    let model: SettingsModel
    /// 再看一次歡迎頁(#34;HIG Onboarding:跳過後在設定找得到)。
    let openWelcome: () -> Void
    /// App 鎖(#284);`nil` 時不顯示。
    let appLock: AppLock?
    /// Demo 模式開關(#741);`nil` 時不顯示。
    var demo: DemoModeActions?
    /// 即時動態(#987);`nil` 時不顯示。
    var liveActivity: LiveActivityModel?
    /// 離線內容(#1724);`nil` 時不顯示。
    var offlineContent: OfflineContentModel?
}

/// 「診斷記錄」:閃退(一律記)與「操作記錄」開關控制的聊天捲動卡頓、顯示給使用者的錯誤,只存在這支手機,使用者可分享給開發者、整份清除。
struct HitchLogSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section {
            Toggle("Operation Log", isOn: $model.recordsHitches)
                .accessibilityIdentifier("settings.hitchLog")
            Button("Share Diagnostic Log", systemImage: "square.and.arrow.up") {
                Task {
                    guard let url = await model.exportHitchLog() else { return }
                    #if os(iOS)
                    SystemSharePresenter.present(url)
                    #endif
                }
            }
            .listAction()
            .accessibilityIdentifier("settings.hitchLog.share")
        } header: {
            Text("Diagnostic Log")
                .foregroundStyle(.palette(.inkSecondary))
        } footer: { // help:exempt 狀態:按了分享卻沒有記錄時的結果,非說明
            // 只在按了分享卻沒有記錄時說一句(不是功能說明)。
            if model.hitchLogIsEmpty {
                Text("Nothing recorded yet.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("settings.hitchLog.empty")
            }
        }
        Section {
            Button("Clear Records", systemImage: "trash", role: .destructive) {
                Task { await model.clearHitchLog() }
            }
            .destructiveListAction()
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier("settings.hitchLog.clear")
        }
    }
}

#if os(iOS)
/// 系統分享選單(分享檔案)。直接由目前最上層的 view controller 呈現,不當成 SwiftUI sheet 的內容:
/// 包在 `.sheet` 裡的 `UIActivityViewController` 會讓下層的設定頁一起被收掉(0.51.1 實機回報)。
@MainActor
enum SystemSharePresenter {
    static func present(_ url: URL) {
        guard let top = topViewController() else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
#endif

/// 平台服務的系統實作。
@MainActor
public final class SystemPlatformServices: PlatformServices {
    public init() {}

    public func open(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }

    public func copy(_ text: String) {
        Clipboard.copy(text)
    }
}
