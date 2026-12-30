import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 連線管理(#759):三種連線方式的 adapter、連線方式分派,以及網路變化與回前景的連線韌性(行為規格 §7.4、§7.5)。
/// 主機清單不在這裡(`HostRoster`),成員與畫面 model 由 `HostsModel` 組合。
@MainActor
final class HostConnectionManager {
    let ssh: SSHHostAdapter
    let https: HTTPSHostAdapter
    let demo: DemoHostAdapter
    private let demoChannel: any HostChannel
    private let environment: HostAdapterEnvironment
    private let agentList: MergedAgentListModel
    private let pushService: PushService?
    private let diagnostics: DiagnosticLog
    /// 診斷事件(#688):網路切換、回前景的重撥決策;組合根設定,沒設定就不記。
    var diagnosticEvents: DiagnosticEvents = .discarding
    private var networkPath: String?
    private var backgroundSince: Date?

    init(
        environment: HostAdapterEnvironment, demoChannel: any HostChannel, demoFiles: any HostFileFetching = UnsupportedHostFileFetcher(),
        demoConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore(), agentList: MergedAgentListModel,
        pushService: PushService?, diagnostics: DiagnosticLog, demoHostService: (any HostServiceTransport)? = nil, demoCreator: (any SourceCreating)? = nil
    ) {
        self.environment = environment
        ssh = SSHHostAdapter(environment: environment)
        https = HTTPSHostAdapter(environment: environment)
        demo = DemoHostAdapter(channel: demoChannel, files: demoFiles, consent: demoConsent, hostServiceTransport: demoHostService, creator: demoCreator,
            dialEvents: environment.dialEvents)
        self.demoChannel = demoChannel
        self.agentList = agentList
        self.pushService = pushService
        self.diagnostics = diagnostics
    }

    /// 連線方式 → adapter:全 app 唯一依連線方式分派的地方。
    func adapter(for configuration: HostConfiguration) -> any HostAdapter {
        switch configuration.connection {
        // 中繼模式也是經主機服務協定(`HTTPSHostConnection`),只有傳輸不同(#979)。
        case .https, .relay: https
        case .tailscaleSSH, .openSSH: ssh
        }
    }

    /// 這台主機目前的連線建立多久了(毫秒,診斷用);還沒有連線是 `nil`。
    func aliveMilliseconds(of id: UUID) -> Int? {
        ssh.aliveMilliseconds(of: id) ?? https.aliveMilliseconds(of: id)
    }

    /// 關閉這台主機的連線(各 adapter 各自處理自己的)。
    @discardableResult
    func drop(_ id: UUID) -> [Task<Void, Never>?] {
        [ssh.drop(id), https.drop(id)]
    }

    /// 關掉所有真實主機的連線(進入 Demo 模式)。
    func disconnectRealHosts() {
        let disconnectors = ssh.disconnectors() + https.disconnectors()
        Task { for disconnect in disconnectors { await disconnect() } }
    }

    /// 網路路徑改變(狀態 + 可用介面類型組成的字串):丟棄所有主機的連線，下一個指令在新路由上撥號;
    /// 每台主機的列表立刻重連。第一次回報只記錄。被丟棄連線上的 Pane 終端機以「連線中斷」結束(不自動重連)。
    /// - Returns: 丟棄連線並重連的 task(沒有要重設時是 `nil`);呼叫端不必等它，測試用來對齊。
    @discardableResult
    func networkPathChanged(_ signature: String) -> Task<Void, Never>? {
        defer { networkPath = signature }
        // 沒有網路時列表立刻顯示離線，不等連線逾時(#221)。
        agentList.isNetworkAvailable = signature.hasPrefix("satisfied")
        guard let previous = networkPath, previous != signature else { return nil }
        // 網路恢復(#691):重送離線時沒撤銷成功的推播配對。
        if signature.hasPrefix("satisfied"), !previous.hasPrefix("satisfied"), let pushService {
            Task {
                await pushService.reconcile()
            }
        }
        let demoChannel = demoChannel
        let disconnectors = ssh.disconnectors() + https.disconnectors() + [{ await demoChannel.disconnect() }]
        let channelCount = ssh.liveChannels.count
        // 診斷(#133):實機斷線時分辨是不是網路切換丟掉了連線。
        diagnostics.error("Network path changed (\(previous) → \(signature)): dropping \(channelCount) host connection(s)")
        diagnosticEvents.record(.networkChanged(droppedConnections: channelCount, detail: "\(previous) → \(signature)"))
        let agentList = agentList
        return Task {
            for disconnect in disconnectors { await disconnect() }
            agentList.retryNow()
        }
    }

    func sceneDidEnterBackground(at date: Date) {
        backgroundSince = date
    }

    /// 回到前景(#550):背景超過保留時間(`BackgroundRetention`)就當連線已被 iOS 關掉,直接丟棄重撥——
    /// 不跑喚醒探測(等探測逾時比重撥慢);列表沿用最後的快照,立刻對每台主機預先撥號,不等第一個畫面請求。
    /// 沒超過就沿用現有連線。
    func sceneDidBecomeActive(at date: Date) async {
        guard let since = backgroundSince else { return }
        backgroundSince = nil
        let backgroundSeconds = date.timeIntervalSince(since)
        let decision = ForegroundReconnectPolicy.decision(backgroundSeconds: backgroundSeconds)
        // 診斷(#133、#550):實機量測回前景的重連走哪條路。
        diagnostics.error(ForegroundReconnectPolicy.logLine(backgroundSeconds: backgroundSeconds, decision: decision))
        diagnosticEvents.record(.foregroundDecision(backgroundSeconds: Int(backgroundSeconds), redial: decision == .redial))
        guard decision == .redial else {
            // 沿用現有連線,但有主機一直卡在「連線中」就強制拆掉重建,不重用卡住的連線。
            let rebuilt = agentList.rebuildStuckConnections(now: date)
            if rebuilt > 0 {
                diagnosticEvents.record(.relay(host: nil, code: "redial_forced", stage: nil, reason: "stuck", wire: nil, value: rebuilt, fields: [:]))
            }
            return
        }
        let disconnectors = ssh.disconnectors() + https.disconnectors()
        let prewarmers = ssh.prewarmers() + https.prewarmers()
        for disconnect in disconnectors { await disconnect() }
        agentList.reconnectAfterForeground()
        await withTaskGroup(of: Void.self) { group in
            for prewarm in prewarmers { group.addTask { await prewarm() } }
        }
    }
}
