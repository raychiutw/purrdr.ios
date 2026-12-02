import Foundation
import PurrdrCore

/// 加入主機時檢查、代裝與還原主機服務(ADR-0018)。
public struct HostServiceInstaller: Sendable {
    public init(execute: @escaping SSHBridgeHostServiceTransport.Execute) {}

    public func check() async throws -> HostServiceCheck { .notInstalled }

    public func install(consent: HostServiceInstallConsent) async throws -> HostServiceInstallation { HostServiceInstallation() }

    public func uninstall() async throws {}
}
