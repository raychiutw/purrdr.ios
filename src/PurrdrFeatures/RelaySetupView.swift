import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 中繼模式引導(#1330、purrdr.host#329、purrdr.host#ADR-0032):選中繼服務 → 顯示設定碼與主機指令 → 掃主機的配對 QR → 終端機核准。
/// 文字一步一句、不寫技術名詞;狀態與文案都在 `RelaySetupModel`、`RelayPairingModel`。
struct RelaySetupView: View {
    @Bindable var model: RelaySetupModel
    /// 核准並存好之後:交給一般流程連線。
    let onSaved: (HostConfiguration) -> Void
    /// 既有主機改用中繼(#1331):按「我已設定好主機」改由呼叫端處理(讀主機的中繼資訊),沒給就是進到掃 QR。
    var confirmHostSet: (() -> Void)?
    var addition: ConnectionAddition?
    var onCancel: (() -> Void)?
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch model.step {
            case .chooseService: chooseService
            case .install: install
            case .showCode: showCode
            case .scanning:
                RelayPairingView(
                    model: model.pairing, onSaved: onSaved, onBack: { model.backFromScanning() }, cancelsOnDisappear: addition == nil)
            }
        }
        .toolbar {
            if let addition {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        addition.cancel()
                        onCancel?()
                    }
                        .accessibilityIdentifier("connectionAddition.cancel")
                }
            }
        }
        // 離開引導:設定碼(含主機中繼金鑰)立刻丟掉,配對中斷。
        .onDisappear { if addition == nil { model.finish() } }
    }

    // MARK: - 選中繼服務

    private var chooseService: some View {
        List {
            Group {
                Section {
                    Text("Relay Mode connects through a relay you run in your own Cloudflare account. No Tailscale needed.")
                        .accessibilityIdentifier("relaySetup.intro")
                    if model.services.isEmpty {
                        Text("Paste a Cloudflare token below to set up your relay first.")
                            .foregroundStyle(.palette(.inkSecondary))
                            .accessibilityIdentifier("relaySetup.noServices")
                    }
                    if model.problem == .invalidServiceURL {
                        ErrorLabel(
                            String(localized: "This relay’s address doesn’t look right. Remove it and set it up again."), area: "RelaySetup",
                            error: ErrorDescriptor(category: "relay_setup", code: "invalidServiceURL"))
                            .accessibilityIdentifier("relaySetup.invalidService")
                    }
                }
                RelayBindingSection(model: model.binding, onUse: { model.select(accountID: $0.accountID) })
                Section {
                    Button("My Host Is Already Set Up") { model.scanExistingHost() }
                        .listAction()
                        .accessibilityIdentifier("relaySetup.alreadySetUp")
                } footer: {
                    Text("Scan the QR code your host shows. You don’t need a Cloudflare token for this.")
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("relaySetup.chooseService")
    }

    // MARK: - 安裝

    private var install: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Install Purrdr on your host")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Already installed? Tap the button below to skip.")
                    .foregroundStyle(.palette(.inkSecondary))
                HostInstallStepsView(system: $model.system, connection: .relay)
                if dynamicTypeSize.isAccessibilitySize { installBar }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("relaySetup.install")
        .safeAreaInset(edge: .bottom) {
            if !dynamicTypeSize.isAccessibilitySize { installBar }
        }
        .navigationTitle("Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    // MARK: - 設定碼

    private var showCode: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set up your host")
                    .font(.title2.weight(.semibold))
                step("1", Text("On your host, open a terminal and run:"))
                codeBox(Text(verbatim: model.hostCommand), identifier: "relaySetup.command")
                step("2", Text("When it asks, paste this setup code:"))
                if let setup = model.setupCode {
                    codeBox(Text(verbatim: setup.code), identifier: "relaySetup.code")
                    Button {
                        Self.copy(setup.code)
                        copied = true
                    } label: {
                        if copied {
                            Label("Copied", systemImage: "checkmark")
                        } else {
                            Label("Copy Setup Code", systemImage: "document.on.document")
                        }
                    }
                    .secondaryInlineButton(size: .compact)
                    .accessibilityIdentifier("relaySetup.copy")
                    Text("The code is only for this host. Don’t share it.")
                        .font(.footnote) // help:exempt 提醒,非說明
                        .foregroundStyle(.palette(.inkSecondary))
                }
                if confirmHostSet == nil {
                    step("3", Text("Your host shows a QR code. Scan it next."))
                    TextField("Host name", text: $model.hostName, prompt: Text("Studio Mac"))
                        .textFieldStyle(.roundedBorder)
                        .inputFieldTint()
                        .accessibilityIdentifier("relaySetup.hostName")
                } else {
                    step("3", Text("Purrdr then switches this host to Relay Mode for you. You don’t need to scan anything."))
                }
                if dynamicTypeSize.isAccessibilitySize { codeBar }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        // 識別碼要套在捲動區上、在 safeAreaInset 之前,否則會蓋掉底部兩顆按鈕自己的識別碼。
        .accessibilityIdentifier("relaySetup.showCode")
        .safeAreaInset(edge: .bottom) {
            if !dynamicTypeSize.isAccessibilitySize { codeBar }
        }
        .navigationTitle("Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var installBar: some View {
        bottomBar("I’ve Installed It", identifier: "relaySetup.installed", backIdentifier: "relaySetup.installBack") {
            model.finishInstall()
        }
    }

    private var codeBar: some View {
        bottomBar("I’ve Set Up My Host", identifier: "relaySetup.next", backIdentifier: "relaySetup.back") {
            if let confirmHostSet { confirmHostSet() } else { model.beginScanning() }
        }
    }

    /// 安裝與設定碼兩步共用的底部列:一顆主要按鈕,加回到選中繼服務。
    /// 一般字級固定在底部;最大幾級字放在內容最後跟著捲,固定會蓋掉大半畫面。
    private func bottomBar(
        _ title: LocalizedStringKey, identifier: String, backIdentifier: String, action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            Button(title, action: action)
                .primaryInlineButton()
                .accessibilityIdentifier(identifier)
            Button("Choose Another Relay") { model.backToServices() }
                .barSecondaryButton()
                .accessibilityIdentifier(backIdentifier)
        }
        .bottomActionBar()
    }

    private func step(_ number: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: number)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.palette(.accentText))
            text
        }
    }

    private func codeBox(_ text: Text, identifier: String) -> some View {
        text
            .font(.purrdr(.command))
            .textSelection(.enabled)
            .commandBox()
            .accessibilityIdentifier(identifier)
    }

    /// 設定碼含主機中繼金鑰:要能貼到 Mac 終端機,所以走通用剪貼簿,兩分鐘後自動清掉。
    private static func copy(_ code: String) {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [["public.utf8-plain-text": code]], options: [.expirationDate: Date().addingTimeInterval(120)])
        #else
        Clipboard.copy(code)
        #endif
    }
}
