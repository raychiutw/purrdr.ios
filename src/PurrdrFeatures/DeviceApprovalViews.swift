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
    /// 誰來核准:已經在用的裝置,或(經中繼配對時)已經在用的裝置或主機終端機;第一台裝置只能由終端機核准(purrdr.host#ADR-0032)。
    enum Approver {
        case approvedDevice
        case approvedDeviceOrHostTerminal
    }

    let code: String?
    var approver: Approver = .approvedDevice

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Waiting for approval")
                .font(.headline)
            switch approver {
            case .approvedDevice:
                Text("Open Purrdr on a device you already use with this host.")
                    .multilineTextAlignment(.center)
            case .approvedDeviceOrHostTerminal:
                Text("Open Purrdr on a device you already use with this host, or go to the terminal where purrdr pair is running.")
                    .multilineTextAlignment(.center)
            }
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
    /// 點了核准通知的信號;變動時讓被點那台主機「稍後」過的請求重新出現(#1016)。
    let reopen: DeviceApprovalReopen
    @Environment(\.scenePhase) private var scenePhase
    @State private var queue = DeviceApprovalPromptQueue()
    /// 畫面上正在顯示的那一個(由它自己的內容出現時回報):收起時處理的是它,而不是此刻排第一的那筆。
    @State private var shown: Shown?

    private enum Shown {
        case request(DeviceApprovalPromptKey)
        case ended(DeviceApprovalSource)
    }

    private struct Pending: Identifiable {
        let key: DeviceApprovalPromptKey
        let source: DeviceApprovalSource
        let request: DeviceApprovalRequest
        var id: DeviceApprovalPromptKey { key }
    }

    /// 畫面最上層要顯示的:請求結束的說明優先,其次是排隊中的下一筆核准請求。
    private enum Presented: Identifiable {
        case ended(DeviceApprovalSource, DeviceApprovalsModel.EndedNotice)
        case request(Pending)

        var id: String {
            switch self {
            case .ended(let source, _): "ended/\(source.host.storedValue)"
            case .request(let pending): "request/\(pending.key.host.storedValue)/\(pending.key.requestID)"
            }
        }
    }

    /// 目前所有能處理的請求,依主機順序排好。
    private var entries: [Pending] {
        sources.flatMap { source in
            source.model.actionable.map {
                Pending(key: DeviceApprovalPromptKey(host: source.host, requestID: $0.id), source: source, request: $0)
            }
        }
    }

    private var presented: Presented? {
        if let ended = sources.lazy.compactMap({ source in source.model.endedNotice.map { (source, $0) } }).first {
            return .ended(ended.0, ended.1)
        }
        let all = entries
        guard let key = queue.next(in: all.map(\.key)) else { return nil }
        return all.first { $0.key == key }.map(Presented.request)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: reopen) { if let host = reopen.host { queue.reopen(host: host) } }
            .background {
                ForEach(sources) { source in
                    Color.clear
                        .task(id: scenePhase == .active) {
                            guard scenePhase == .active else { return }
                            await source.model.run()
                        }
                }
            }
            .sheet(item: Binding(get: { presented }, set: { if $0 == nil { dismissShown() } })) { item in
                switch item {
                case .request(let pending):
                    DeviceApprovalSheet(hostName: pending.source.name, request: pending.request, model: pending.source.model,
                                        onLater: { queue.postpone(pending.key) })
                        // 同一個 sheet 換成下一筆請求時內容不會重建、onAppear 不會再來:以請求身分重建,`shown` 才跟著換(#1117)。
                        .id(pending.key)
                        .onAppear { shown = .request(pending.key) }
                case .ended(let source, let notice):
                    DeviceApprovalEndedSheet(message: Self.message(for: notice)) { source.model.dismissEndedNotice() }
                        .onAppear { shown = .ended(source) }
                }
            }
    }

    /// 稍後或下滑收起:只記「被關掉的那一筆」自己,核准完成後接著出現的下一筆不受影響。
    private func dismissShown() {
        switch shown {
        case .request(let key): queue.postpone(key)
        case .ended(let source): source.model.dismissEndedNotice()
        case nil: break
        }
        shown = nil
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
    func deviceApprovalPrompts(_ sources: [DeviceApprovalSource], reopen: DeviceApprovalReopen = DeviceApprovalReopen(host: nil, count: 0)) -> some View {
        modifier(DeviceApprovalPrompts(sources: sources, reopen: reopen))
    }
}

/// 請求被結束(例如驗證碼輸入錯太多次)時的說明(#904):頁內說明,按「OK」收起。
struct DeviceApprovalEndedSheet: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ErrorLabel(message, area: "DeviceApprovalPrompts", error: ErrorDescriptor(category: "DeviceApproval", code: "ended"))
                        .accessibilityIdentifier("deviceApproval.ended")
                }
                Section {
                    Button("OK") { onDismiss() }
                        .listAction()
                        .accessibilityIdentifier("deviceApproval.ended.ok")
                }
            }
            .navigationTitle("Request Ended")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .hidesCollapsedTitle()
            .appSheetList()
        }
        .appSheet(detents: [.medium])
    }
}

/// 核准或拒絕一支新裝置:看著新裝置,輸入它畫面上的數字(#904)。
struct DeviceApprovalSheet: View {
    let hostName: String
    let request: DeviceApprovalRequest
    let model: DeviceApprovalsModel
    /// 按「稍後」:明確記下這一筆自己(不靠畫面收起時才回推是哪一筆,sheet 換下一筆的過程中那個回推會落空,#1117)。
    var onLater: () -> Void = {}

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
                            // 輸入錯被清空時要留著說明;使用者重新輸入才收起。
                            if !new.isEmpty { notice = nil }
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
                    Button("Later") { onLater(); dismiss() }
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
        case .approved, .denied, .closed, .inProgress:
            break  // 請求離開清單,畫面自己收起來(連點的第二次不提示,以第一次的結果為準)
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
