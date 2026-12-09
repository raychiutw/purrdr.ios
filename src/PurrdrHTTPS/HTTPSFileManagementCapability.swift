import Foundation
import PurrdrCore

/// 主機檔案管理的能力(#1134):SSH 主機經橋接的主機服務與 HTTPS、中繼主機共用這一份,看 `welcome.features`。
extension HTTPSHostConnection: FileManagementCapabilityReading {
    public func fileManagementCapability() async throws -> FileManagementCapability {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        return HostServiceFeature.fileManagement.isAdvertised(in: welcome.features)
            ? .available : .needsNewerHostService(installedVersion: welcome.hostServiceVersion)
    }
}
