import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 主機檔案管理的能力判斷(#1134、spec #1131):看 `welcome.features`,不看連線方式、不提高全域最低版本。
/// 旗標字串暫定(待 purrdr.host 協定確認),只寫在 `HostServiceFeature.capabilityName` 一處;這裡以字面值釘住暫定名稱。
@Suite("主機檔案管理:能力判斷")
struct HostFileManagementCapabilityTests {
    @Test("暫定的旗標名稱集中在 HostServiceFeature")
    func provisionalName() {
        #expect(HostServiceFeature.fileManagement.capabilityName == "file_management")
        #expect(HostServiceFeature.fileManagement.isAdvertised(in: ["file_management"]))
        #expect(!HostServiceFeature.fileManagement.isAdvertised(in: ["folder_upload", "directory_list_files"]))
        #expect(!HostServiceFeature.fileManagement.isAdvertised(in: nil))
    }

    @Test("主機宣告旗標:可用,不問連線方式")
    func advertised() async throws {
        let service = InMemoryHostService(features: ["file_management"])
        #expect(try await service.connection().fileManagementCapability() == .available)
    }

    @Test("主機沒宣告旗標:需要更新主機服務,帶已安裝版本;即使有舊的資料夾與上傳能力")
    func notAdvertised() async throws {
        let service = InMemoryHostService(features: ["folder_upload", "directory_list_files"])
        let capability = try await service.connection().fileManagementCapability()
        #expect(capability == .needsNewerHostService(installedVersion: InMemoryHostService.currentHostServiceVersion))
    }

    @Test("連不上主機:丟錯,不當成舊主機")
    func unreachable() async {
        let service = InMemoryHostService()
        service.setOpenFailure(HostServiceError.unreachable)
        let connection = service.connection()
        await #expect(throws: (any Error).self) { _ = try await connection.fileManagementCapability() }
    }
}
