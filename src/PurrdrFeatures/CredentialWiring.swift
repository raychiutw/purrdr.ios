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

/// 三個畫面 model(連線流程、編輯器、新增引導)與 `HostsModel` 共用的連線依賴(#1383、ADR-0036):憑證模組、已換上它撥號閘門的
/// 主機服務存取、SSH 的憑證與通道工廠。**只有 `ConnectionCredentials.assemble` 建得出來**(`init` 是 package,App module 看不到),
/// 所以 App 只能成對拿到「模組＋已接閘門的存取」;`HostScreens` 從 `HostsModel` 取它轉交畫面 model。
public struct HostConnectionDependencies {
    public let credentialLifecycle: ConnectionCredentials
    public let hostService: HostServiceAccess
    public let sshCredentials: HostCredentials
    public let makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    /// 連線流程的等待(HTTPS 連線測試的期限、核准輪詢間隔)。正式一律是真實計時;測試換成不靠牆鐘的版本,機器被卡住時期限才不會誤觸發。
    package let flowSleep: Sleep
    /// 連線建立後的舊物清除清單工廠:composition root 明確給(正式 `HostLeftoverClearers.production`),測試在建構時給替身。
    package let leftoverClearers: LeftoverClearersFactory

    package init(
        credentialLifecycle: ConnectionCredentials, hostService: HostServiceAccess, sshCredentials: HostCredentials,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel,
        leftoverClearers: @escaping LeftoverClearersFactory,
        flowSleep: @escaping Sleep = Sleeping.task
    ) {
        self.flowSleep = flowSleep
        self.leftoverClearers = leftoverClearers
        self.credentialLifecycle = credentialLifecycle
        self.hostService = hostService
        self.sshCredentials = sshCredentials
        self.makeChannel = makeChannel
    }
}
