import PurrdrCore

/// 一張核准卡收起放行選項的原因。
public enum ApprovalWithholdingReason: Sendable, CaseIterable {
    /// 畫面上顯示的文字有看不見的字元:看到的可能不是實際會執行的(#1704)。
    case invisibleCharacters
}

/// 「能不能允許」的唯一規則:卡片依它決定畫哪些按鈕,`AgentRequestsModel.answer` 送出前也依它擋。
/// 有任何原因就收起「允許一次」與所有不是拒絕的選項;拒絕、拒絕並說明照常。
/// 新的原因:加一個 case、在 `init` 判斷、在 `ApprovalText.notice(for:)` 寫說明,呼叫端不用改。
public struct ApprovalRestriction: Sendable {
    public private(set) var reasons: [ApprovalWithholdingReason] = []
    private let permission: HostServiceProtocol.PermissionContent
    private let source: HostServiceProtocol.AgentRequestSource?

    public init(_ permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?) {
        self.permission = permission
        self.source = source
        if ApprovalText.shownText(of: permission, source: source).contains(where: InvisibleCharacters.isPresent) {
            reasons.append(.invisibleCharacters)
        }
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
            + permission.options.flatMap { [optionTitle($0), $0.description ?? ""] }
    }

    /// 收起放行選項時卡片上的提醒。
    public static func notice(for reason: ApprovalWithholdingReason) -> String {
        switch reason {
        case .invisibleCharacters: String(localized: "This request has hidden characters, so what you see may not be what runs.")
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
