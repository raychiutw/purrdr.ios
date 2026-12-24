import PurrdrDesign
import SwiftUI

/// 第一次開啟的歡迎頁(#34;HIG Onboarding、檢核 20.14):一頁、可以直接關掉，說明要準備什麼，
/// 並讓人先用範例主機體驗。不教系統操作、不放授權條款;設定頁可以再打開。
///
/// 只有一個 prominent 按鈕(「Add Host」,換成主機 sheet);下面一個文字連結「Start Demo Mode」開 Demo 模式(#741,
/// Demo 的入口只有這裡與帳號與設定的開關);「Rate Purrdr」開 App Store 撰寫評論頁(#37 故事 46)。
public struct WelcomeView: View {
    let startDemo: () -> Void
    let addHost: () -> Void
    let rate: () -> Void
    let done: () -> Void

    public init(
        startDemo: @escaping () -> Void, addHost: @escaping () -> Void, rate: @escaping () -> Void, done: @escaping () -> Void
    ) {
        self.startDemo = startDemo
        self.addHost = addHost
        self.rate = rate
        self.done = done
    }

    public var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        Text("Read, answer, and steer the coding agents that herdr runs on your host, and open a terminal into it, from your iPhone or iPad.")
                            .font(.body)
                            .accessibilityIdentifier("welcome.summary")
                    }

                    Section {
                        requirement(
                            "A Host Running Your Agents", systemImage: "desktopcomputer", id: "host",
                            detail: "A Mac, Linux, or Windows host with your agents running in herdr.")
                        requirement(
                            "SSH Access", systemImage: "lock.shield", id: "ssh",
                            detail: "Tailscale needs no password or key. Otherwise, Purrdr makes a key on this iPhone or iPad for you to add to the host.")
                        requirement(
                            "Notifications Are Optional", systemImage: "bell.badge", id: "notifications",
                            detail: "After you sign in, a small helper on your host tells you when an agent needs you. Chat and the terminal work without it.")
                    } header: {
                        Text("What You Need")
                            .foregroundStyle(.palette(.inkSecondary))
                    }

                    Section {
                        Button("Add Host", action: addHost)
                            .primaryInlineButton()
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("welcome.addHost")
                        Button("Start Demo Mode", action: startDemo)
                            .buttonStyle(.borderless)  // listAction:exempt 文字連結,不是動作列
                        .foregroundStyle(.palette(.accentText))
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("welcome.demo")
                    }

                    Section {
                        Button("Rate Purrdr", systemImage: "star", action: rate)
                            .listAction()
                            .accessibilityIdentifier("welcome.rate")
                    }
                }
                .listRow()
            }
            .appSheetList()
            .accessibilityIdentifier("sheet.welcome")
            .navigationTitle("Welcome")
            .hidesCollapsedTitle()
            .toolbar { SheetCloseToolbar(action: done) }
        }
    }

    private func requirement(
        _ title: LocalizedStringKey, systemImage: String, id: String, detail: LocalizedStringKey
    ) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        } icon: {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcome.requirement.\(id)")
    }
}
