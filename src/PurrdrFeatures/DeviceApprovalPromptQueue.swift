import PurrdrAgentFeatures

/// 一筆新裝置核准提示的身分:哪台主機的哪個請求(#904)。
package struct DeviceApprovalPromptKey: Hashable, Identifiable, Sendable {
    package let host: HostSelection
    package let requestID: String
    package var id: Self { self }

    package init(host: HostSelection, requestID: String) {
        self.host = host
        self.requestID = requestID
    }
}

/// 核准提示的排隊:按「稍後」的請求這次不再自動跳出(請求仍在等,下次開 app 會再出現)。
/// 只記被關掉的那一筆自己的身分,核准完成後接著出現的下一筆不受影響。
package struct DeviceApprovalPromptQueue: Sendable {
    private var postponed: Set<DeviceApprovalPromptKey> = []

    package init() {}

    package mutating func postpone(_ key: DeviceApprovalPromptKey) {
        postponed.insert(key)
    }

    /// 點了那台主機的核准通知:那台主機按過「稍後」的請求重新出現,其他主機不受影響。
    package mutating func reopen(host: HostSelection) {
        postponed = postponed.filter { $0.host != host }
    }

    /// 依序排好的請求裡,第一個沒被稍後的。
    package func next(in keys: [DeviceApprovalPromptKey]) -> DeviceApprovalPromptKey? {
        keys.first { !postponed.contains($0) }
    }
}
