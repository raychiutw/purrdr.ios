import PurrdrCore

/// 一張核准卡收起放行選項的原因。
public enum ApprovalWithholdingReason: Sendable, CaseIterable {
    /// 畫面上顯示的文字有看不見的字元:看到的可能不是實際會執行的(#1704)。
    case invisibleCharacters
    /// 主機讀不到要核准什麼,或無法確定讀到了每一行(#1702)。
    case unreadContent
    /// 主機說內容被截短、有一部分在終端機畫面外(#1703),或是這版 app 不認得的值:看到的不是全部。
    case incompleteContent
    /// 主機服務太舊(明確沒宣告 `approval_completeness`),畫面請求什麼都沒給:更新後手機才看得到。
    case hostOutdated
}

/// 「能不能允許」的唯一規則:卡片依它決定畫哪些按鈕,`AgentRequestsModel.answer` 送出前也依它擋。
/// 有任何原因就收起「允許一次」與所有不是拒絕的選項;拒絕、拒絕並說明照常。
/// 新的原因:加一個 case、在 `init` 判斷、在 `ApprovalText.notice(for:)` 寫說明,呼叫端不用改。
public struct ApprovalRestriction: Sendable {
    public private(set) var reasons: [ApprovalWithholdingReason] = []
    private let permission: HostServiceProtocol.PermissionContent
    private let source: HostServiceProtocol.AgentRequestSource?

    /// `advertisesCompleteness`:主機有沒有宣告 `approval_completeness`,`nil` 是不知道。畫面與 model 一律經 `AgentRequestsModel.restriction`。
    public init(
        _ permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?, advertisesCompleteness: Bool?
    ) {
        self.permission = permission
        self.source = source
        if ApprovalText.shownText(of: permission, source: source).contains(where: InvisibleCharacters.isPresent) {
            reasons.append(.invisibleCharacters)
        }
        switch permission.completeness {
        case .missing: reasons.append(.unreadContent)
        // 其他對話來源的全文就在卡片上(「顯示完整內容」),只是預覽放不下時看得到全部。
        case .truncated where ApprovalText.fullText(of: permission, source: source) != nil: break
        case .truncated, .offscreen, .unrecognized: reasons.append(.incompleteContent)
        // 沒有這個欄位的舊主機:畫面來源的請求沒有任何東西可顯示,等於主機沒說要做什麼。
        case nil where source == .screen && ApprovalText.preview(of: permission).isEmpty && ApprovalText.screenDetails(of: permission).isEmpty:
            reasons.append(advertisesCompleteness == false ? .hostOutdated : .unreadContent)
        case nil: break
        // 主機說完整,卻沒有任何可顯示的:什麼都沒給就不能允許(#1702)。
        case .complete where !Self.showsContent(permission, source: source): reasons.append(.unreadContent)
        case .complete: break
        }
    }

    /// 卡片上有沒有「要做什麼」可看。工具名稱只有在主機明說工具沒有參數(`preview.state` 是 `none`)時才算全部內容
    /// (共用案例 `claude-tool-without-arguments`);畫面請求的工具名稱只是畫面標題(「Screen」「Bash command」),不算。
    private static func showsContent(
        _ permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?
    ) -> Bool {
        if !ApprovalText.preview(of: permission).isEmpty || !ApprovalText.screenDetails(of: permission).isEmpty { return true }
        if ApprovalText.fullText(of: permission, source: source) != nil { return true }
        return source != .screen && permission.preview?.state == HostServiceProtocol.StructuredReadingState.none
            && !permission.toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var withholdsApproval: Bool { !reasons.isEmpty }

    /// 固定的「允許一次」要不要出現(「拒絕」只看 `showsFixedDecisions`)。
    public var showsAllowOnce: Bool { !withholdsApproval && permission.showsFixedDecisions(source: source) }

    /// 固定按鈕之外另列的選項。
    public var listedOptions: [HostServiceProtocol.PermissionOption] {
        permission.extraOptions(source: source).filter { permits(.option($0.index)) }
    }

    /// 這個回答能不能送出。
    public func permits(_ choice: PermissionChoice) -> Bool {
        guard withholdsApproval else { return true }
        return switch choice {
        case .deny, .denyWithReason: true
        case .allowOnce: false
        case .option(let index), .optionWithText(let index, _):
            permission.options.contains { $0.index == index && $0.semantic == .deny }
        }
    }
}

extension ApprovalText {
    /// 核准卡上會顯示的每一段主機或 Agent 給的文字。
    static func shownText(of permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?) -> [String] {
        [permission.toolName, preview(of: permission), fullText(of: permission, source: source), workingFolder(of: permission)]
            .compactMap(\.self)
            + screenDetails(of: permission).map(\.text)
            + permission.options.flatMap { [optionTitle($0), $0.description ?? ""] }
    }

    /// 收起放行選項時卡片上的提醒。
    public static func notice(for reason: ApprovalWithholdingReason) -> String {
        switch reason {
        case .hostOutdated:
            String(localized: "Update the host service to see what you’d be allowing on your phone. For now, check it on the host before answering.")
        case .invisibleCharacters: String(localized: "This request has hidden characters, so what you see may not be what runs.")
        case .unreadContent: String(localized: "Purrdr can’t see what you’d be allowing. Check it on the host before answering.")
        case .incompleteContent: String(localized: "This may not be the whole request. Check it on the host before answering.")
        }
    }

    /// 提問卡的題目、標頭與選項裡有沒有看不見的字元(只提醒,不擋回答)。
    public static func hasInvisibleCharacters(_ content: HostServiceProtocol.QuestionContent) -> Bool {
        content.questions
            .flatMap { question in
                [question.question, question.header ?? ""]
                    + question.options.flatMap { [$0.label, $0.description ?? "", $0.preview ?? ""] }
            }
            .contains(where: InvisibleCharacters.isPresent)
    }
}
