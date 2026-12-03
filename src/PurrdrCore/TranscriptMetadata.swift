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

    /// 模型顯示名：去掉 `[…]` 尾碼與 `provider/` 前綴;`claude-opus-4-1-…` → 「Opus 4.1」;
    /// 舊式 `claude-3-5-sonnet` → 「Sonnet 3.5」;非 Claude id 只去掉 `provider/` 前綴(行為規格 F5.7、R-I18:
    /// Pi／OMP 的模型帶 provider 前綴)。
    public static func displayName(ofModel model: String) -> String {
        let unprefixed = model.lastIndex(of: "/").map { String(model[model.index(after: $0)...]) } ?? model
        var id = unprefixed
        if let bracket = id.firstIndex(of: "[") { id = String(id[..<bracket]) }
        let tokens = id.split(separator: "-").map(String.init)
        guard id.hasPrefix("claude-"), tokens.count >= 2 else { return unprefixed }
        let isVersion = { (token: String) in token.count <= 2 && token.allSatisfy(\.isNumber) }
        let family: String
        let version: [String]
        if isVersion(tokens[1]) {
            version = Array(tokens.dropFirst().prefix(while: isVersion))
            guard let name = tokens.dropFirst(1 + version.count).first else { return model }
            family = name
        } else {
            family = tokens[1]
            version = Array(tokens.dropFirst(2).prefix(while: isVersion))
        }
        guard family.allSatisfy(\.isLetter) else { return model }
        let title = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? title : "\(title) \(version.joined(separator: "."))"
    }
}
