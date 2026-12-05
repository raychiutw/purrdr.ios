import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

extension EnvironmentValues {
    /// 套用中的主機主題(#23);`nil` = App 自己的配色。
    @Entry var hostTheme: HostTheme?
}

extension Color {
    init(_ color: ThemeColor) {
        self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
    }
}

extension ThemeAppearance {
    init(_ scheme: ColorScheme) { self = scheme == .dark ? .dark : .light }
}

extension View {
    /// 套用主機主題：tint 用主題的 accent(對比不足的外觀用 App 預設);泡泡與送出鈕的填色、終端機配色經環境值取得。
    /// 設定頁不套用(主題區永遠以預設配色繪製，任何主題都不能讓「關掉主題」變得不可讀，行為規格 F16)。
    public func hostTheme(_ theme: HostTheme?) -> some View {
        modifier(HostThemeModifier(theme: theme))
    }

    /// 套用選取中主機的主機主題，畫面存在時輪詢它(#23 × #39)。換選取中主機(或那台主機的連線重建)就換成那台的主題、重新開始輪詢。
    /// iPhone 的一疊、iPad 三欄與「在新視窗開啟」的視窗都用這個;sheet 要接在它外面才維持 App 配色。
    @ViewBuilder
    func selectedHostTheme(_ hosts: HostsModel) -> some View {
        if hosts.offersHostTheme {
            let model = hosts.hostTheme
            hostTheme(model.theme)
                .modifier(HostThemePolling(model: model))
        } else {
            hostTheme(nil)
        }
    }

    /// 承載字的填色(徽章)與它上面的字色：`prominentFill` 底、`onProminentFill` 字。
    func hostFill<S: Shape>(in shape: S) -> some View {
        foregroundStyle(.onProminentFill).background(.prominentFill, in: shape)
    }
}

private struct HostThemeModifier: ViewModifier {
    let theme: HostTheme?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .tint(theme?.app(ThemeAppearance(scheme)).tint.map(Color.init))
            .environment(\.hostTheme, theme)
    }
}

/// 前景時讀主機主題;多個視窗共用同一個讀取迴圈(`HostThemeModel.liveUpdates`)。
private struct HostThemePolling: ViewModifier {
    let model: HostThemeModel
    @Environment(\.scenePhase) private var scenePhase

    private struct Key: Equatable {
        var active: Bool
        var model: ObjectIdentifier
    }

    func body(content: Content) -> some View {
        content.task(id: Key(active: scenePhase == .active, model: ObjectIdentifier(model))) {
            guard scenePhase == .active else { return }
            await model.liveUpdates.attach()
        }
    }
}

/// 主機首頁「主機」區的外觀列(#23、#742):「使用主機的顏色」開關。開關打開時先說明會在主機上寫什麼、以哪個使用者，確認才寫入。
/// `isReadOnly`:唯讀裝置不能在主機上寫東西,開關停用並說明。
struct HostThemeRows: View {
    let model: HostThemeModel
    var isReadOnly = false

    var body: some View {
        Group {
            Toggle("Use Host Theme", isOn: Binding(
                get: { model.state == .on || model.state == .installing || model.isConfirming },
                set: { on in Task { on ? await model.requestTheme() : await model.turnOff() } }
            ))
            .disabled(model.isBusy || isReadOnly)
            .accessibilityIdentifier("settings.hostTheme")
            if model.state == .on, let theme = model.theme {
                LabeledContent("herdr Theme") { Text(verbatim: theme.name) }
                    .accessibilityIdentifier("settings.hostTheme.name")
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
            }
        }
        .alert("Use Host Theme?", isPresented: Binding(get: { model.isConfirming }, set: { _ in })) {
            Button("Cancel", role: .cancel) { model.cancelConsent() }
            Button("Use Theme") { Task { await model.confirm() } }
                .accessibilityIdentifier("hostTheme.confirm")
        } message: {
            if let user = model.confirmingUser {
                Text("Purrdr reads this host’s colors and adds a small note file, signed in as \(user). It never changes your settings. Turning this off removes the file.")
            } else {
                Text("Purrdr reads this host’s colors and adds a small note file. It never changes your settings. Turning this off removes the file.")
            }
        }
    }
}

extension HostThemeModel {
    var isConfirming: Bool {
        if case .confirming = state { return true }
        return false
    }

    var confirmingUser: String? {
        if case .confirming(let user) = state { return user }
        return nil
    }

    var isBusy: Bool { state == .checking || state == .installing || state == .turningOff }
}

/// 主機首頁「進階」裡的 You Should Know 還原列(#742):Purrdr 改過 Claude Code 的筆記檔才有。
struct YouShouldKnowRows: View {
    let model: YouShouldKnowModel
    var isReadOnly = false

    var body: some View {
        if model.isGranted {
            Button("Undo Purrdr’s Changes to Notes", systemImage: "arrow.uturn.backward") {
                Task { await model.undoChanges() }
            }
            .listAction()
            .disabled(model.isWorking || isReadOnly)
            .accessibilityIdentifier("settings.youShouldKnow.undo")
        }
    }
}
