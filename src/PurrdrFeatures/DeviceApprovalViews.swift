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
                    .accessibilityIdentifier("deviceApproval.waiting.code")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("deviceApproval.waiting")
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
    @State private var queue = DeviceApprovalPromptQueue()

    private struct Pending: Identifiable {
        let key: DeviceApprovalPromptKey
        let source: DeviceApprovalSource
        let request: DeviceApprovalRequest
        var id: DeviceApprovalPromptKey { key }
    }

    /// 目前所有能處理的請求,依主機順序排好。
    private var entries: [Pending] {
        sources.flatMap { source in
            source.model.actionable.map {
                Pending(key: DeviceApprovalPromptKey(host: source.host, requestID: $0.id), source: source, request: $0)
            }
        }
    }

    private var first: Pending? {
        let all = entries
        guard let key = queue.next(in: all.map(\.key)) else { return nil }
        return all.first { $0.key == key }
    }

    private var ended: (source: DeviceApprovalSource, notice: DeviceApprovalsModel.EndedNotice)? {
        sources.lazy.compactMap { source in source.model.endedNotice.map { (source, $0) } }.first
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
            // 收起(稍後、下滑、核准完成)時,由畫面自己回報「它」是哪一筆;這裡不靠 first 猜。
            .sheet(item: Binding(get: { first }, set: { _ in })) { pending in
                DeviceApprovalSheet(hostName: pending.source.name, request: pending.request, model: pending.source.model)
                    .onDisappear { queue.postpone(pending.key) }
            }
            .alert(
                "Request Ended",
                isPresented: Binding(get: { ended != nil }, set: { if !$0 { ended?.source.model.dismissEndedNotice() } }),
                presenting: ended?.notice
            ) { _ in
                Button("OK") {}
            } message: { notice in
                Text(Self.message(for: notice))
            }
            .reportsErrorDisplay(
                ended.map { DisplayedError(Self.message(for: $0.notice), category: "DeviceApproval", code: "ended") },
                area: "DeviceApprovalPrompts")
    }

    static func message(for notice: DeviceApprovalsModel.EndedNotice) -> String {
        switch notice {
        case .tooManyWrongCodes(let name):
            String(localized: "Too many wrong numbers, so “\(name)” wasn’t added. It can try again with a new pairing code.")
        case .alreadyEnded:
            String(localized: "This request has already ended.")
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
                        .accessibilityIdentifier("deviceApproval.code")
                } header: {
                    Text("Look at the other device. Type the number it shows.")
                        .textCase(nil)
                }
                if let notice {
                    Section {
                        ErrorLabel(notice.text, area: "DeviceApprovalSheet", error: notice.descriptor)
                            .accessibilityIdentifier("deviceApproval.notice")
                    }
                }
                Section {
                    Button("Allow") { Task { await approve() } }
                        .listAction()
                        .disabled(!DeviceApprovalFeature.isValidCode(code) || isSending)
                        .accessibilityIdentifier("deviceApproval.allow")
                    Button("Don’t Allow", role: .destructive) { Task { await deny() } }
                        .destructiveListAction()
                        .disabled(isSending)
                        .accessibilityIdentifier("deviceApproval.deny")
                }
            }
            .navigationTitle("New Device")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .hidesCollapsedTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { dismiss() }
                        .accessibilityIdentifier("deviceApproval.later")
                }
            }
            .appSheetList()
            .onAppear { focused = true }
        }
        .appSheet(detents: [.medium, .large])
        .interactiveDismissDisabled(isSending)
        .accessibilityIdentifier("deviceApproval.sheet")
    }

    private func approve() async {
        isSending = true
        defer { isSending = false }
        show(await model.approve(id: request.id, code: code))
    }

    private func deny() async {
        isSending = true
        defer { isSending = false }
        show(await model.deny(id: request.id))
    }

    private func show(_ outcome: DeviceApprovalsModel.AnswerOutcome) {
        switch outcome {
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
}
