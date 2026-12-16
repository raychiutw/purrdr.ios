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

extension ConnectionCredentials {
    /// 建立**唯一**的憑證模組(#1383、ADR-0036),並把它的撥號閘門換進主機服務存取。
    /// 這是 `ConnectionCredentials` 唯一的建立處(`CredentialLifecycleGuardTests` 守門):composition root 呼叫一次,
    /// 之後以 initializer 傳給 `HostsModel`、各畫面 model;沒有換實例、先建後設或回呼 `HostsModel` 的路徑。
    @MainActor
    public static func assemble(
        environment: RevocationEnvironment, sleep: @escaping Sleep = Sleeping.task
    ) -> CredentialWiring {
        let credentials = ConnectionCredentials(
            store: environment.hostService.tokens, adapters: .standard(environment: environment), executor: TaskRetirementExecutor(sleep: sleep))
        return CredentialWiring(credentials: credentials, hostService: environment.hostService.gated(by: credentials))
    }

    /// 沒有 composition root 的流程(只有測試與單獨建構的連線流程):依自己的依賴建一個,不換上撥號閘門。
    /// 正式 app 一律走 `assemble(environment:)` 建立的唯一實例,畫面 model 由 `HostScreens` 以 initializer 傳入。
    @MainActor
    package static func standalone(_ environment: RevocationEnvironment) -> ConnectionCredentials {
        ConnectionCredentials(store: environment.hostService.tokens, adapters: .standard(environment: environment), executor: TaskRetirementExecutor())
    }

    /// 測試用:指定 adapter 與執行器(測試在建構時給,不換實例)。
    @MainActor
    package static func assemble(
        store: any DeviceTokenStore, adapters: CredentialAdapters, executor: any RetirementExecuting, policy: RetirementPolicy = .standard
    ) -> ConnectionCredentials {
        ConnectionCredentials(store: store, adapters: adapters, executor: executor, policy: policy)
    }
}
