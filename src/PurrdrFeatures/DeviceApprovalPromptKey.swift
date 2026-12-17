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
