import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 一台主機的新裝置核准來源(#904)。
public struct DeviceApprovalSource: Identifiable {
    public let host: HostSelection
    public let name: String
    public let model: DeviceApprovalsModel
    public var id: HostSelection { host }
}

/// 新裝置在等核准時顯示的畫面內容:要在另一支裝置上輸入的驗證碼(#904)。一步一句,不寫技術名詞。
struct DeviceApprovalWaitingContent: View {
    let code: String?

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Waiting for approval")
                .font(.headline)
            Text("Open Purrdr on a device you already use with this computer.")
                .multilineTextAlignment(.center)
            if let code {
                Text("When it asks, type this number:")
                    .multilineTextAlignment(.center)
                Text(verbatim: Self.grouped(code))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                    .textSelection(.enabled)
                    .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                    .accessibilityIdentifier("approval.waiting.code")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval.waiting")
    }

    /// 123456 顯示成 123 456,好讀好比對。
    static func grouped(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}

/// 在最上層等新裝置核准請求:有就開出核准畫面(#904)。主機沒有、唯讀裝置、舊主機服務都不出現。
struct DeviceApprovalPrompts: ViewModifier {
    let sources: [DeviceApprovalSource]
    @Environment(\.scenePhase) private var scenePhase
    /// 使用者按「稍後」收起的請求:這次不再自動跳出(請求仍在等,下次開 app 會再出現)。
    @State private var postponed: Set<String> = []

    private struct Pending: Identifiable {
        let source: DeviceApprovalSource
        let request: DeviceApprovalRequest
        var id: String { "\(source.id.hashValue)/\(request.id)" }
    }

    private var first: Pending? {
        sources.lazy.compactMap { source in
            source.model.actionable.first { !postponed.contains("\(source.id.hashValue)/\($0.id)") }
                .map { Pending(source: source, request: $0) }
        }.first
    }

    func body(content: Content) -> some View {
        content
            .background {
                ForEach(sources) { source in
                    Color.clear
                        .task(id: scenePhase == .active) {
                            guard scenePhase == .active else { return }
                            await source.model.run()
                        }
                }
            }
            .sheet(item: Binding(get: { first }, set: { if $0 == nil, let current = first { postponed.insert(current.id) } })) { pending in
                DeviceApprovalSheet(hostName: pending.source.name, request: pending.request, model: pending.source.model)
            }
    }
}

extension View {
    func deviceApprovalPrompts(_ sources: [DeviceApprovalSource]) -> some View {
        modifier(DeviceApprovalPrompts(sources: sources))
    }
}

/// 核准或拒絕一支新裝置:看著新裝置,輸入它畫面上的數字(#904)。
struct DeviceApprovalSheet: View {
    let hostName: String
    let request: DeviceApprovalRequest
    let model: DeviceApprovalsModel

    @State private var code = ""
    @State private var notice: DisplayedError?
    @State private var isSending = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("“\(request.deviceName)” wants to use \(hostName).")
                        .font(.headline)
                    if request.isReadOnly {
                        Text("It will only be able to look, not change anything.")
                    }
                } footer: {
                    Text("Only say yes if this is your device.")
                }
                Section {
                    TextField("6-digit number", text: $code)
                        .numericCodeEntry()
                        .font(.title2.monospacedDigit())
                        .focused($focused)
                        .inputFieldTint()
                        .onChange(of: code) { _, new in
                            let digits = String(new.filter(\.isASCII).filter(\.isNumber).prefix(6))
                            if digits != new { code = digits }
                            notice = nil
                        }
                        .accessibilityIdentifier("approval.code")
                } header: {
                    Text("Look at the other device. Type the number it shows.")
                        .textCase(nil)
                }
                if let notice {
                    Section {
                        ErrorLabel(notice.text, area: "DeviceApprovalSheet", error: notice.descriptor)
                            .accessibilityIdentifier("approval.notice")
                    }
                }
                Section {
                    Button("Allow") { Task { await answer(approve: true) } }
                        .listAction()
                        .disabled(!DeviceApprovalFeature.isValidCode(code) || isSending)
                        .accessibilityIdentifier("approval.allow")
                    Button("Don’t Allow", role: .destructive) { Task { await answer(approve: false) } }
                        .destructiveListAction()
                        .disabled(isSending)
                        .accessibilityIdentifier("approval.deny")
                }
            }
            .navigationTitle("New Device")
            .inlineNavigationTitle()
            .hidesCollapsedTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { dismiss() }
                        .accessibilityIdentifier("approval.later")
                }
            }
            .appSheetList()
            .onAppear { focused = true }
        }
        .appSheet(detents: [.medium, .large])
        .interactiveDismissDisabled(isSending)
        .accessibilityIdentifier("approval.sheet")
    }

    private func answer(approve: Bool) async {
        isSending = true
        defer { isSending = false }
        switch await model.answer(id: request.id, approve: approve, code: code) {
        case .approved, .denied, .closed:
            break  // 請求離開清單,畫面自己收起來
        case .invalidCode:
            notice = DisplayedError(String(localized: "Type the 6 digits shown on the other device."), category: "DeviceApproval", code: "invalidCode")
        case .codeMismatch:
            notice = DisplayedError(String(localized: "That number doesn’t match. Check the other device and try again."), category: "DeviceApproval", code: "codeMismatch")
            code = ""
        case .blocked:
            notice = DisplayedError(String(localized: "You can’t answer this from this device."), category: "DeviceApproval", code: "blocked")
        case .failed:
            notice = DisplayedError(String(localized: "Couldn’t send your answer. Try again."), category: "DeviceApproval", code: "failed")
        }
    }
}

private extension View {
    /// 數字鍵盤與單次密碼(iOS 才有)。
    func numericCodeEntry() -> some View {
        #if os(iOS)
        keyboardType(.numberPad).textContentType(.oneTimeCode)
        #else
        self
        #endif
    }

    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
