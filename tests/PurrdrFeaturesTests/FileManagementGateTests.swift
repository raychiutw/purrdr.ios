import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案 tab 的閘門(#1134、spec #1131 故事 4、26、27):看主機服務有沒有宣告主機檔案管理,不看有沒有 SSH;
/// SSH 橋接、HTTPS、中繼三種連線一致。開關本身在 #1136,這裡只留狀態接點(`isSwitchedOn`)。
@MainActor
@Suite("檔案 tab 閘門")
struct FileManagementGateTests {
    private static let advertising = ["file_management"]

    private static func gate(
        features: [String], readOnly: Bool = false, isSwitchedOn: @escaping @MainActor () -> Bool = { true }
    ) -> FileManagementGate {
        FileManagementGate(reader: InMemoryHostService(readOnly: readOnly, features: features).connection(), isSwitchedOn: isSwitchedOn)
    }

    @Test("讀取前是檢查中")
    func startsChecking() {
        #expect(Self.gate(features: Self.advertising).state == .checking)
    }

    @Test("主機服務宣告了:可用")
    func available() async {
        let gate = Self.gate(features: Self.advertising)
        await gate.refresh()
        #expect(gate.state == .available)
    }

    @Test("沒有旗標:需要更新主機服務,帶已安裝版本(更新指令依它決定);舊的資料夾與上傳能力不算")
    func needsNewerHostService() async {
        let gate = Self.gate(features: ["folder_upload", "directory_list_files", "login_shell"])
        await gate.refresh()
        #expect(gate.state == .needsNewerHostService(installedVersion: InMemoryHostService.currentHostServiceVersion))
    }

    @Test("唯讀裝置照樣可用(瀏覽與下載;寫入類停用由後續票處理)")
    func readOnlyStillAvailable() async {
        let gate = Self.gate(features: Self.advertising, readOnly: true)
        await gate.refresh()
        #expect(gate.state == .available)
    }

    @Test("連不上主機:離線,不是舊主機")
    func offline() async {
        let gate = FileManagementGate(reader: Self.downConnection())
        await gate.refresh()
        #expect(gate.state == .offline)
    }

    @Test("開關沒開:說明如何開啟;旗標優先(舊主機先要更新),離線更優先")
    func switchedOff() async {
        let off = Self.gate(features: Self.advertising, isSwitchedOn: { false })
        await off.refresh()
        #expect(off.state == .switchedOff)

        let oldAndOff = Self.gate(features: [], isSwitchedOn: { false })
        await oldAndOff.refresh()
        #expect(oldAndOff.state == .needsNewerHostService(installedVersion: InMemoryHostService.currentHostServiceVersion))

        let offlineAndOff = FileManagementGate(reader: Self.downConnection(), isSwitchedOn: { false })
        await offlineAndOff.refresh()
        #expect(offlineAndOff.state == .offline)
    }

    @Test("開關之後打開:重新判斷就可用,不必重新連線")
    func switchTurnedOnLater() async {
        let on = SwitchBox()
        let gate = Self.gate(features: Self.advertising, isSwitchedOn: { on.isOn })
        await gate.refresh()
        #expect(gate.state == .switchedOff)
        on.isOn = true
        await gate.refresh()
        #expect(gate.state == .available)
    }

    @Test("沒有主機服務連線(還沒確認的主機):需要更新主機服務,不知道版本")
    func noReader() async {
        let gate = FileManagementGate(reader: nil)
        await gate.refresh()
        #expect(gate.state == .needsNewerHostService(installedVersion: nil))
    }

    @Test("離線之後重新連上:下一次判斷回到可用,不留舊結果")
    func recoversFromOffline() async {
        let service = FlakyReader()
        let gate = FileManagementGate(reader: service)
        await gate.refresh()
        #expect(gate.state == .offline)
        service.result = .success(.available)
        await gate.refresh()
        #expect(gate.state == .available)
    }

    /// 握手就連不上的主機(`unreachable()` 只讓請求失敗,握手照常成功,不是離線)。
    static func downConnection() -> any FileManagementCapabilityReading {
        let service = InMemoryHostService()
        service.setOpenFailure(HostServiceError.unreachable)
        return service.connection()
    }

    final class SwitchBox: @unchecked Sendable {
        var isOn = false
    }

    final class FlakyReader: FileManagementCapabilityReading, @unchecked Sendable {
        var result: Result<FileManagementCapability, any Error> = .failure(HostServiceError.connectionLost)
        func fileManagementCapability() async throws -> FileManagementCapability { try result.get() }
    }
}
