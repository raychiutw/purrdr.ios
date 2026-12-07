import Foundation
import PurrdrCore
import Testing

@testable import PurrdrDemo

/// Demo 會出貨並顯示給使用者看,示範裝置名稱不能是真實人名(#1073)。
@Suite("Demo 示範裝置名稱")
struct DemoDeviceApprovalNameTests {
    @Test("新裝置核准情境的裝置名稱是中性的「示範 iPad」")
    func neutralDeviceName() {
        #expect(DemoDeviceApproval.request.deviceName == "示範 iPad")
    }
}
