import PurrdrCore
import SwiftUI

/// 「寫入主機設定」同意畫面的內容(#1262、ADR-0020 2026-12-10 補遺):要在使用者主機上改檔案的功能,
/// 同意一律用同一個 sheet(`WriteHostConsentSheet`),列出會改什麼。純值,不碰主機,`swift test` 可驗證。
/// 規則:要使用者同意 → alert 或這個 sheet;點按鈕觸發的破壞性確認(關閉、刪除、登出)→ confirmationDialog(DESIGN「確認元件」)。
struct WriteHostConsent: Equatable {
    struct File: Equatable {
        enum Change: Equatable {
            /// 新增的檔案。
            case new
            /// 在既有檔案加一項,其餘原樣保留。
            case addsItem
            /// 只加入 Purrdr 自己的項目(可能不只一項,檔案不存在時會新建),其餘設定不動。
            case addsOwnItems
        }

        /// 檔案路徑(逐字顯示);沒有確定路徑時是白話描述(已在地化)。
        var name: String
        var isPath: Bool
        var change: Change
    }

    var title: String
    var summary: String
    var files: [File]
    var confirmTitle: String
    /// 同意前一定要讓使用者看到的後果(沒有就是 nil)。
    var caution: String?

    // MARK: 六個入口

    /// Agent 整合:列出 `AgentIntegrationCatalog.touchedFiles`(照主機端實測)。
    static func agentIntegration(_ agent: AgentID) -> WriteHostConsent {
        let name = AgentCatalog.profile(for: agent).presentation.displayName ?? agent.canonicalName
        return WriteHostConsent(
            title: String(localized: "Set Up \(name)"),
            summary: String(localized: "Purrdr will set up \(name) on this host so its chats show up here."),
            files: AgentIntegrationCatalog.touchedFiles(for: agent).map {
                File(name: $0.path, isPath: true, change: $0.isNew ? .new : .addsItem)
            },
            confirmTitle: String(localized: "Agree and Set Up"),
            caution: nil)
    }

    static var claudeHook: WriteHostConsent {
        WriteHostConsent(
            title: String(localized: "Turn On Phone Replies for Claude Code"),
            summary: String(localized: "This lets Claude Code on this host send its questions and approvals to your phone."),
            files: [File(name: "~/.claude/settings.json", isPath: true, change: .addsOwnItems)],
            confirmTitle: String(localized: "Turn On"),
            caution: nil)
    }

    static var antigravityApproval: WriteHostConsent {
        WriteHostConsent(
            title: String(localized: "Turn On Phone Approval"),
            summary: String(localized: "Once on, every command Antigravity wants to run asks your phone first, even ones it would run on its own."),
            files: [File(name: "~/.gemini/config/hooks.json", isPath: true, change: .addsOwnItems)],
            confirmTitle: String(localized: "Turn On"),
            caution: String(localized: "While it waits for you, the host shows no question. If Antigravity’s own safety check still wants a command confirmed, it asks again on the host after you allow it."))
    }

    static var codexPaneTitle: WriteHostConsent {
        WriteHostConsent(
            title: String(localized: "Turn On Codex Title Setting"),
            summary: String(localized: "Codex chats will show up correctly in Purrdr, with phone approval."),
            files: [
                File(name: String(localized: "Codex’s settings file"), isPath: false, change: .addsOwnItems),
                File(name: String(localized: "A small Purrdr note, so this can be undone later"), isPath: false, change: .new),
            ],
            confirmTitle: String(localized: "Turn On"),
            caution: nil)
    }

    /// Antigravity 方案用量讀取(#1265):用量讀取的開關只在 Agent 展開內,同意一樣用統一 sheet。
    static var antigravityUsage: WriteHostConsent {
        WriteHostConsent(
            title: String(localized: "Turn On Antigravity Usage Reading"),
            summary: String(localized: "Purrdr will let Antigravity on this host save its plan usage, so you can see it here. Turning this off puts it back."),
            files: [File(name: String(localized: "Antigravity’s status line setting"), isPath: false, change: .addsOwnItems)],
            confirmTitle: String(localized: "Turn On"),
            caution: nil)
    }

    static var codexLauncher: WriteHostConsent {
        WriteHostConsent(
            title: String(localized: "Install Codex Launcher"),
            summary: String(localized: "Purrdr will add a small Codex launcher on this host so each Codex chat shows up correctly."),
            files: [File(name: String(localized: "A small Codex launcher"), isPath: false, change: .addsOwnItems)],
            confirmTitle: String(localized: "Install"),
            caution: nil)
    }
}

extension WriteHostConsent.File.Change {
    /// 檔案清單每列下方的白話說明。
    var explanation: LocalizedStringKey {
        switch self {
        case .new: "A new file"
        case .addsItem: "One line is added. Everything else stays."
        case .addsOwnItems: "Purrdr only adds its own items. Your other settings stay the same."
        }
    }
}

/// 統一的「寫入主機設定」同意畫面:摘要、會改的檔案、(後果)、同意與取消;`later` 只有 Agent 整合有(每台主機同意一次、可「之後再說」)。
/// 同意按鈕要**同步**呼叫 model 的 `accept…()`(#1002),不包進 Task。
struct WriteHostConsentSheet: View {
    let consent: WriteHostConsent
    /// 辨識碼前綴,例 `agentIntegration.consent`(同意 `.agree`、之後再說 `.later`、取消 `.cancel`)。
    let idPrefix: String
    let agree: () -> Void
    let cancel: () -> Void
    var later: (() -> Void)?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: consent.summary)
                        .accessibilityIdentifier("\(idPrefix).summary")
                    if let caution = consent.caution {
                        Text(verbatim: caution)
                            .accessibilityIdentifier("\(idPrefix).caution")
                    }
                }
                Section("What changes on the host") {
                    ForEach(consent.files, id: \.name) { file in
                        VStack(alignment: .leading, spacing: 2) {
                            if file.isPath {
                                Text(verbatim: file.name).font(.purrdr(.command))
                            } else {
                                Text(verbatim: file.name)
                            }
                            Text(file.change.explanation)
                                .font(.footnote) // help:exempt 同意內容:會在主機上改動的檔案
                                .foregroundStyle(.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("\(idPrefix).files")
                }
            }
            .appGroupedList()
            // 同意鈕固定在底部:檔案很多或字級很大時也不用捲才找得到
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button(action: agree) { Text(verbatim: consent.confirmTitle).frame(maxWidth: .infinity) }
                        .primaryInlineButton()
                        .accessibilityIdentifier("\(idPrefix).agree")
                    if let later {
                        Button("Not Now", action: later)
                            .secondaryInlineButton()
                            .accessibilityIdentifier("\(idPrefix).later")
                    }
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle(Text(verbatim: consent.title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                        .accessibilityIdentifier("\(idPrefix).cancel")
                }
            }
        }
        .appSheet(detents: [.medium, .large])
    }
}

extension View {
    /// 等使用者同意時顯示統一的同意 sheet(`isPresented` 由 model 的確認狀態決定;關閉時呼叫 `cancel`)。
    func writeHostConsent(
        _ consent: WriteHostConsent, isPresented: Bool, idPrefix: String,
        agree: @escaping () -> Void, cancel: @escaping () -> Void, later: (() -> Void)? = nil
    ) -> some View {
        sheet(isPresented: Binding(get: { isPresented }, set: { if !$0 { cancel() } })) {
            WriteHostConsentSheet(consent: consent, idPrefix: idPrefix, agree: agree, cancel: cancel, later: later)
                .interruptionTask()
        }
    }
}
