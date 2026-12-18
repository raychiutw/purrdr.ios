import PurrdrAgentFeatures

package struct DeviceApprovalPromptKey: Hashable, Identifiable, Sendable {
    package let host: HostSelection
    package let requestID: String
    package var id: Self { self }

    package init(host: HostSelection, requestID: String) {
        self.host = host
        self.requestID = requestID
    }
}
