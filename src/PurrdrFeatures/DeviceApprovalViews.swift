import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 16) {
            if !dynamicTypeSize.isAccessibilitySize {
                ProgressView()
                    .controlSize(.large)
            }
            Text("Waiting for approval")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let code {
                Text(verbatim: Self.grouped(code))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .textSelection(.enabled)
                    .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                    .accessibilityIdentifier("deviceApproval.waiting.code")
            }
            VStack(spacing: 8) {
                switch approver {
                case .approvedDevice:
                    Text("Open Purrdr on a device you already use with this host.")
                case .approvedDeviceOrHostTerminal:
                    Text("Open Purrdr on a device you already use with this host, or go to the terminal where purrdr pair is running.")
                }
                if code != nil {
                    Text("When it asks, type the number above.")
                }
            }
            .multilineTextAlignment(.center)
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

/// 在最上層等新裝置核准請求:有就送出打斷,由打斷出口開出核准畫面。主機沒有、唯讀裝置、舊主機服務都不出現。
struct DeviceApprovalInterruptions: ViewModifier {
    let sources: [DeviceApprovalSource]
    /// 點了核准通知的信號;變動時讓被點那台主機「稍後」過的請求重新出現(#1016)。
    let reopen: DeviceApprovalReopen
    let center: InterruptionCenter
    @Environment(\.scenePhase) private var scenePhase

    private enum Item: Equatable {
        case request(DeviceApprovalPromptKey, DeviceApprovalRequest, hostName: String)
        case ended(HostSelection, DeviceApprovalsModel.EndedNotice)
    }

    private var items: [Item] {
        sources.flatMap { source in
            source.model.actionable.map { Item.request(DeviceApprovalPromptKey(host: source.host, requestID: $0.id), $0, hostName: source.name) }
        } + sources.compactMap { source in source.model.endedNotice.map { Item.ended(source.host, $0) } }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: reopen) { if let host = reopen.host { center.recallDeviceApprovals(host: host) } }
            .onChange(of: items, initial: true) { center.reconcile(items.compactMap(interruption), owned: \.isDeviceApproval) }
            .background {
                ForEach(sources) { source in
                    Color.clear
                        .task(id: scenePhase == .active) {
                            guard scenePhase == .active else { return }
                            await source.model.run()
                        }
                }
            }
    }

    private func interruption(_ item: Item) -> (AppInterruptionID, InterruptionContent)? {
        let center = center
        switch item {
        case .request(let key, let request, _):
            guard let source = sources.first(where: { $0.host == key.host }) else { return nil }
            let id = AppInterruptionID.deviceApproval(key)
            return (id, InterruptionContent(
                kind: .expiringAnswer,
                summary: String(localized: "“\(request.deviceName)” wants to use \(source.name)."),
                view: {
                    AnyView(DeviceApprovalSheet(hostName: source.name, request: request, model: source.model,
                                                onLater: {
                                                    source.model.dismissUnconfirmed(request.id)
                                                    center.postpone(id)
                                                }))
                },
                dismissed: {
                    source.model.dismissUnconfirmed(key.requestID)
                    center.postpone(id)
                }))
        case .ended(let host, let notice):
            guard let source = sources.first(where: { $0.host == host }) else { return nil }
            let id = AppInterruptionID.deviceApprovalEnded(host)
            let finish: @MainActor () -> Void = {
                source.model.dismissEndedNotice()
                center.resolve(id)
            }
            return (id, InterruptionContent(
                kind: .notice,
                summary: Self.message(for: notice),
                view: { AnyView(DeviceApprovalEndedSheet(message: Self.message(for: notice), onDismiss: finish)) },
                dismissed: finish))
        }
    }

    static func message(for notice: DeviceApprovalsModel.EndedNotice) -> String {
        switch notice {
        case .tooManyWrongCodes(let name):
            String(localized: "Too many wrong numbers, so “\(name)” wasn’t added. It can try again with a new pairing code.")
        case .alreadyEnded:
            String(localized: "This request has already ended. Check whether the other device is connected.")
        }
    }
}

extension View {
    func deviceApprovalInterruptions(_ sources: [DeviceApprovalSource], reopen: DeviceApprovalReopen, center: InterruptionCenter) -> some View {
        modifier(DeviceApprovalInterruptions(sources: sources, reopen: reopen, center: center))
    }
}

/// 請求被結束(例如驗證碼輸入錯太多次)時的說明(#904):頁內說明,按「OK」收起。
struct DeviceApprovalEndedSheet: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Group {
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
                .listRow()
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
                Group {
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
                    if let notice = model.isUnconfirmed(request.id) ? Self.unconfirmedNotice : notice {
                        Section {
                            ErrorLabel(notice.text, area: "DeviceApprovalSheet", error: notice.descriptor)
                                .accessibilityIdentifier("deviceApproval.notice")
                        }
                    }
                    Section {
                        Button("Allow") { Task { await approve() } }
                            .listAction()
                            .disabled(!DeviceApprovalFeature.isValidCode(code) || isSending || model.availability != .canAnswer)
                            .accessibilityIdentifier("deviceApproval.allow")
                        Button("Don’t Allow", role: .destructive) { Task { await deny() } }
                            .destructiveListAction()
                            .disabled(isSending || model.availability != .canAnswer)
                            .accessibilityIdentifier("deviceApproval.deny")
                    }
                }
                .listRow()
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

    private static var unconfirmedNotice: DisplayedError {
        DisplayedError(
            String(localized: "Couldn’t tell whether your answer got through. Check the other device."),
            category: "DeviceApproval", code: "unconfirmed")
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
        case .unconfirmed:
            code = ""  // 不沿用舊輸入
            notice = Self.unconfirmedNotice  // 主機最新清單解除不明狀態後,說明仍留到使用者重新輸入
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
