import Foundation

extension HostServiceProtocol.PermissionContent {
    /// 核准卡在固定的「允許一次」「拒絕」之外另外列的選項(spec #1401、purrdr.host#346)。
    ///
    /// - hook 來源(Claude 的建議、Antigravity 與 Codex 沒有選項):選項全部列出,「允許一次」「拒絕」本來就不在選項裡。
    /// - 畫面來源:主機把畫面上的每個選項都送來,並標好語意。`allow_once` 由主機選**第一個不會被記住的 allow**、
    ///   `deny` 選**第一個不會被記住的 deny**(見 `PermissionOptionSemantic`),這兩個已經是固定的按鈕,不重複列;
    ///   其餘(被記住的允許、其他)才列。app 只看語意與旗標,不比對選項文字。
    public func extraOptions(source: HostServiceProtocol.AgentRequestSource?) -> [HostServiceProtocol.PermissionOption] {
        let fixed = [fixedOption(.allow, source: source)?.index, fixedOption(.deny, source: source)?.index]
        return options.filter { !fixed.contains($0.index) }
    }

    /// 固定的「允許一次」(`allow`)、「拒絕」(`deny`)代表的畫面選項;它的說明要跟著固定按鈕顯示。其他來源沒有。
    public func fixedOption(
        _ semantic: HostServiceProtocol.PermissionOptionSemantic, source: HostServiceProtocol.AgentRequestSource?
    ) -> HostServiceProtocol.PermissionOption? {
        guard source == .screen else { return nil }
        return options.first { $0.semantic == semantic && $0.persistent != true }
    }

    /// 固定的「允許一次」「拒絕」(含拒絕並說明)要不要出現。其他對話來源只收主機給的選項
    /// (固定的回答會被主機拒絕),而且語意是 `other` 的選項(例如結束這一輪)不能畫成拒絕。
    public func showsFixedDecisions(source: HostServiceProtocol.AgentRequestSource?) -> Bool { source != .agentSource }

    /// 能附上理由的拒絕選項。
    public var denyOptionTakingText: HostServiceProtocol.PermissionOption? {
        options.first { $0.semantic == .deny && $0.acceptsText == true }
    }

    /// 能不能拒絕並附上理由;其他對話來源只能透過能附文字的拒絕選項。
    public func takesDenyReason(source: HostServiceProtocol.AgentRequestSource?) -> Bool {
        source != .agentSource || denyOptionTakingText != nil
    }
}
