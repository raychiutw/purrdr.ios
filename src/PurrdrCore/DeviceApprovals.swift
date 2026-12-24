import Foundation

/// 一筆等核准的新裝置(`device_approvals.subscribe` 的結果與推送)。不含驗證碼:驗證碼只顯示在新裝置上,核准的人輸入。
public struct DeviceApprovalRequest: Sendable, Equatable, Identifiable {
    public var id: String
    /// 新裝置自己宣稱的名稱(只能當提示,不可信)。
    public var deviceName: String
    /// 核准後這支裝置是否唯讀(由配對碼決定)。
    public var isReadOnly: Bool
    public var requestedAt: String
    public var expiresAt: String

    public init(id: String, deviceName: String, isReadOnly: Bool, requestedAt: String, expiresAt: String) {
        self.id = id
        self.deviceName = deviceName
        self.isReadOnly = isReadOnly
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
    }

    package init(_ request: HostServiceProtocol.DeviceApprovalRequest) {
        self.init(
            id: request.approvalId, deviceName: request.deviceName, isReadOnly: request.readOnly,
            requestedAt: request.requestedAt, expiresAt: request.expiresAt)
    }
}

/// 主機推來的新裝置核准變化。
public enum DeviceApprovalUpdate: Sendable, Equatable {
    /// 訂閱當下還在等的請求。
    case snapshot([DeviceApprovalRequest])
    case opened(DeviceApprovalRequest)
    /// 一筆結束(別支裝置核准或拒絕、作廢)。
    case closed(id: String, outcome: HostServiceProtocol.DeviceApprovalStatus)
}

/// 核准或拒絕時主機的回覆。
public enum DeviceApprovalError: Error, Equatable, Sendable {
    /// 這筆已結束(別處先處理、作廢,或驗證碼猜錯太多次被作廢)。
    case closed
    /// 驗證碼不對:請求仍在等,可再輸入。
    case codeMismatch
}

/// 能收新裝置核准請求並回答的主機服務連線。
public protocol DeviceApprovalHosting: Sendable {
    /// 主機有沒有宣告這項能力(`HostConnection.hostAdvertises` 同一個入口);不知道是 `nil`。
    func hostAdvertises(_ feature: HostServiceFeature) async -> Bool?
    func isReadOnlyDevice() async throws -> Bool
    func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error>
    /// 目前在等的請求(只讀一次;答覆結果不明時向主機要最新狀態)。
    func pendingDeviceApprovals() async throws -> [DeviceApprovalRequest]
    /// 核准必須帶新裝置畫面上的 6 位數驗證碼;拒絕不用。
    func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus
}

extension DeviceApprovalHosting {
    public func pendingDeviceApprovals() async throws -> [DeviceApprovalRequest] {
        for try await update in try await subscribeToDeviceApprovals() {
            if case .snapshot(let pending) = update { return pending }
        }
        throw HostServiceError.unexpectedResponse
    }
}

public enum DeviceApprovalFeature {
    /// `welcome.features` 裡的名稱。
    public static let name = "device_approval"
    /// 驗證碼是 6 位數字。
    public static func isValidCode(_ text: String) -> Bool {
        text.count == 6 && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
