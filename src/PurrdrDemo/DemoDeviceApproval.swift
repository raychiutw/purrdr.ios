import Foundation
import PurrdrCore

/// Demo 主機的新裝置核准情境(#904):一支新裝置在等核准,驗證碼只顯示在它自己的畫面上,核准的人要輸入它。
enum DemoDeviceApproval {
    /// 新裝置畫面上的 6 位數(UI 測試輸入這個核准)。
    static let code = "482913"
    /// 輸入錯到第幾次,主機把請求作廢(照主機服務:猜錯 5 次)。
    static let maximumMismatches = 5

    static let request = HostServiceProtocol.DeviceApprovalRequest(
        approvalId: "demo-approval-1", deviceName: "Ray 的 iPad", readOnly: false,
        requestedAt: "2026-12-06T10:00:00Z", expiresAt: "2026-12-06T10:10:00Z")
}
