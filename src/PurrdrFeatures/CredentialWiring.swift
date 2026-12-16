import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH

/// 撤銷管道要用的依賴(#1383):各連線方式開臨時連線、請主機撤銷權杖所需的東西,**不含任何 `HostsModel` 的回呼**,
/// 所以憑證模組可以先於 `HostsModel` 在 composition root 建好。
@MainActor
public struct RevocationEnvironment {
    var makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    var credentials: HostCredentials
    /// 沒有撥號閘門的那份存取:撤銷連線不該被自己造成的租約擋住。
    var hostService: HostServiceAccess
    var pushService: PushService?
    var traffic: HostTrafficWiring
    var diagnostics: DiagnosticLog

    public init(
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel,
        credentials: HostCredentials, hostService: HostServiceAccess, pushService: PushService?, trafficMeter: @escaping @MainActor () -> TrafficMeter?,
        diagnostics: DiagnosticLog
    ) {
        self.makeChannel = makeChannel
        self.credentials = credentials
        self.hostService = hostService
        self.pushService = pushService
        traffic = HostTrafficWiring(meter: trafficMeter)
        self.diagnostics = diagnostics
    }
}

/// composition root 的組裝結果:唯一一個憑證模組,與換上它的撥號閘門的主機服務存取。
public struct CredentialWiring {
    public let credentials: ConnectionCredentials
    public let hostService: HostServiceAccess
}
