import Foundation

/// Header 中繼資料：模型、context token、effort(行為規格 §4.1、F5.7)。
public struct TranscriptMetadata: Sendable, Equatable, Codable {
    public var model: String?
    public var contextTokens: Int?
    public var effort: String?
    /// 對話紀錄尾端最後一筆的權限模式原文(`permission-mode` 紀錄或使用者訊息的 `permissionMode`,#383);
    /// 只收認得的值。畫面以 `AgentPermissionMode(transcriptValue:)` 換成模式。
    public var permissionMode: String?
    /// Codex 的核准政策原文(`turn_context` 的 `approval_policy`,例:`on-request`、`never`),只顯示不切換(#383)。
    public var approvalPolicy: String?

    public init(
        model: String? = nil, contextTokens: Int? = nil, effort: String? = nil,
        permissionMode: String? = nil, approvalPolicy: String? = nil
    ) {
        self.model = model
        self.contextTokens = contextTokens
        self.effort = effort
        self.permissionMode = permissionMode
        self.approvalPolicy = approvalPolicy
    }
}
