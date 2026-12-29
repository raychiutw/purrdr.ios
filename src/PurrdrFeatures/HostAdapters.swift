import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

// 主機能力 adapter(#563、spec #555):SSH、HTTPS、Demo 各一個,一次交出型別化的能力組,
// 每項沒有的能力都帶原因。主機清單與成員只依能力組工作,不再依連線方式分支、不再以 `as?` 判斷能力。
// 連線方式的差異(含 `as?` 轉型)只留在這個檔案的 adapter 內。

/// 包住主機服務連線的替身(UI 測試):交出底下真正的主機服務連線,讓只認 `HTTPSHostConnection` 的能力
/// (方案用量、Agent 偵測、Agent 請求、註記、模型目錄…)在已存主機上也接得上;替身決定不交出時是 `nil`。
protocol HostServiceConnectionWrapping {
    var wrappedHostServiceConnection: HTTPSHostConnection? { get }
}

/// 連線本身或它包住的主機服務連線(adapter 用)。
func underlyingHostServiceConnection(_ connection: any HostConnection) -> HTTPSHostConnection? {
    (connection as? HTTPSHostConnection) ?? (connection as? any HostServiceConnectionWrapping)?.wrappedHostServiceConnection
}

/// 一項能力:有就交出實作,沒有就說明原因(畫面或診斷依原因決定怎麼說)。
enum HostCapability<Value> {
    case available(Value)
    case unavailable(HostCapabilityGap)

    var value: Value? {
        if case .available(let value) = self { value } else { nil }
    }

    var gap: HostCapabilityGap? {
        if case .unavailable(let gap) = self { gap } else { nil }
    }
}

/// 一項能力「沒有」的原因。
enum HostCapabilityGap: Equatable, Sendable {
    /// Demo 主機與示範主機:沒有真的後端。
    case demoHost
    /// 這種連線方式做不到(例如 HTTPS 主機沒有主機通道)。
    case notOfferedByConnectionMethod
    /// 這條連線(例如 UI 測試的替身連線)沒有實作這項。
    case connectionLacksSupport
}

/// 由推播服務建出這台主機的推播外掛安裝。
typealias HostPushInstallerMaker = @MainActor (PushService) -> any PushPluginInstalling
/// 由推播服務建出這台主機的測試通知送出管道。
typealias HostPushTestSenderMaker = @MainActor (PushService) -> any PushTestNotificationSending

/// 一台主機交給成員的能力組。
struct HostCapabilities {
    /// 上層功能(herdr client、對話紀錄、Pane 終端機)用的連線。
    var connection: any HostConnection
    /// 只有 SSH 才有的功能(登入 Shell、主機服務安裝)用的通道;沒有時是 `UnsupportedHostChannel`。
    var channel: any HostChannel
    var files: any HostFileFetching
    var uploads: any HostUploading
    var git: any GitChangesReading
    /// 新增聊天的資料夾建議:SSH 經通道列資料夾,HTTPS 經主機服務(0.12.0 起,#731);都沒有時只收完整路徑(#287)。
    var folders: any NewChatFolderBrowsing
    /// 檔案頁的資料夾清單:SSH、HTTPS 與 Demo 都經主機服務的 `directory.list`(#783)。
    var folderListing: HostCapability<any HostFolderListing>
    /// 檔案頁上傳到資料夾:SSH、HTTPS 與 Demo 都經主機服務的 `folder.upload.*`(#783)。
    var folderUploader: any FolderUploading
    /// Claude status line 的 session 狀態;讀不到時 context 退回對話紀錄算法。
    var sessionStatus: any ClaudeSessionStatusReading
    var sendWhenDone: HostCapability<any SendWhenDoneHosting>
    /// Claude 的 slash 清單來源(#733):三種連線方式都讀主機服務的 `slash.list`(0.17.0 起,更舊的退回內建清單;#783 起 SSH 與 Demo 也是)。
    var slashDiscovery: HostCapability<any SlashDiscovering>
    /// 對話來源的新增能力;`nil` 用主機服務連線自己的(目前一律回報沒有)。
    var creator: (any SourceCreating)? = nil
    var pushInstaller: HostCapability<HostPushInstallerMaker>
    var pushTestSender: HostCapability<HostPushTestSenderMaker>
    /// 主機設定的入口(You should know,#730):SSH 與 Demo 主機有;HTTPS 主機不顯示。
    var machineSettings: HostCapability<Void>
    /// 經主機服務讀方案用量(0.12.0 起)用的連線(HTTPS 主機與 SSH 主機的橋接)。
    var hostServiceConnection: HostCapability<HTTPSHostConnection>
    /// 連線建立後要背景清除的舊版 app 遺留(主題參考檔 #1347、Codex 啟動器 #1484…):唯一來源,空陣列就是沒有;
    /// 新增一種清除只改 `HostLeftoverClearers.standard`。
    var leftoverClearers: [any HostLeftoverClearing]
    /// You Should Know 註記(#783):SSH 與 HTTPS 都經主機服務(`you_should_know.*`)。
    var youShouldKnow: HostCapability<any YouShouldKnowHosting>
    /// 主機上有哪些 Agent(#783):經主機服務(`agents.installed`)。
    var agentDetector: HostCapability<any HostAgentDetecting>
    /// Claude Code 的模型目錄快取(#783):經主機服務(`model_catalog.read`);沒有時解析器直接退到公開目錄。
    var modelCatalog: HostCapability<any HostModelCatalogReading>
    /// 這台主機寫入主機的同意紀錄(Demo 與真主機分開)。
    var consent: any HostWriteConsentStore
    /// Agent 請求(核准卡、提問卡)用的連線;沒給時用 `hostServiceConnection`。UI 測試的唯讀替身在這裡換成會回報唯讀的版本。
    var agentRequestHost: (any AgentRequestHosting)?
}

/// 替身連線自己決定怎麼交出 Agent 請求連線(UI 測試:唯讀權杖仍看得到請求、但不能答)。
protocol AgentRequestHostProviding {
    var agentRequestHost: (any AgentRequestHosting)? { get }
}

/// 取不到主機服務連線(UI 測試的替身連線)時沒有 session 狀態,context 用對話紀錄算法(#388)。
struct UnavailableSessionStatus: ClaudeSessionStatusReading {
    func sessionStatuses(sessionIDs: [String]) async throws -> [String: ClaudeSessionStatus] { [:] }
}

/// 流量計量的接線,全 app 只有這一處:連線或通道建好後接上這台主機的記錄器。
@MainActor
struct HostTrafficWiring {
    var meter: @MainActor () -> TrafficMeter?

    func recorder(for hostID: UUID) -> TrafficRecording? { meter()?.recorder(for: hostID.uuidString) }

    func wire(_ channel: any HostChannel, hostID: UUID) {
        guard let recorder = recorder(for: hostID) else { return }
        (channel as? SSHHostChannel)?.attachTraffic(recorder)
    }

    func wire(_ connection: any HostConnection, hostID: UUID) {
        guard let recorder = recorder(for: hostID) else { return }
        (connection as? HTTPSHostConnection)?.attachTraffic(recorder)
    }
}

/// 三個 adapter 共用的依賴。
@MainActor
struct HostAdapterEnvironment {
    var makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    var credentials: HostCredentials
    var hostService: HostServiceAccess
    var pushService: PushService?
    var traffic: HostTrafficWiring
    var diagnostics: DiagnosticLog
    /// 偵測到作業系統時存回主機設定。
    var recordOperatingSystem: @MainActor (HostOperatingSystem, UUID) async -> Void
    /// 這台主機要用的同意紀錄。
    var consent: any HostWriteConsentStore
    /// 連線建立後要清除的舊版 app 遺留(由 composition root 明確注入,沒有預設;正式是 `HostLeftoverClearers.production`)。
    var leftoverClearers: LeftoverClearersFactory
    /// 新增聊天／續接的步驟與 SSH 關鍵請求的耗時(#635);建立連線時讀。
    var operationTimings: @MainActor () -> OperationTimingSink? = { nil }
    /// 第一次連上 HTTPS 主機時看到它的身分指紋:存回主機設定(purrdr.ios#903)。
    var recordHostIdentity: @MainActor (HostKeyFingerprint, ConnectionSlot) -> Void = { _, _ in }
    /// 共用層診斷(#1211、#1219):三種傳輸的連線都接上它(host 只換成匿名序號)。
    var eventContext: @MainActor (_ host: String, _ transport: RelayTransportKind) -> RelayDiagnosticsContext? = { _, _ in nil }
    /// 撥號事件的接收端(spec #1494、#1495):三種傳輸的連線都接上它,備援靠它判斷「這組能不能連上」。
    var dialEvents: @MainActor (_ slot: ConnectionSlot) -> (@Sendable (DialEvent) -> Void)? = { _ in nil }
}

/// 一種連線方式固定的性質:主機清單與成員問 adapter,不自己依連線方式分支。
/// SSH 橋接那一組建構主機服務連線要用的值(K4、#1379 J3):這一組的識別、種類與 SSH 設定,**沒有整台主機的設定**,
/// 所以那條建構路徑在編譯期就拿不到備援開關、其他組的身分或待確認狀態。
public struct SSHBridgeTarget: Sendable {
    public let slot: ConnectionSlot
    public let method: HostConfiguration.ConnectionMethod
    public let settings: HostConfiguration.SSHSettings

    public init(slot: ConnectionSlot, method: HostConfiguration.ConnectionMethod, settings: HostConfiguration.SSHSettings) {
        self.slot = slot
        self.method = method
        self.settings = settings
    }

    /// 目前使用那一組(SSH 才有);不是 SSH 組是 `nil`。
    public init?(_ configuration: HostConfiguration) {
        guard let settings = configuration.ssh else { return nil }
        self.init(
            slot: ConnectionSlot(host: configuration.id, connection: configuration.currentConnectionID),
            method: configuration.connectionMethod, settings: settings)
    }
}

/// HTTPS 或中繼那一組建構主機服務連線要用的值(L2、#1379):這一組的識別、設定與自己的身分比對對象,
/// **沒有整台主機的設定**(與 `SSHBridgeTarget` 對稱),所以建構路徑在編譯期就拿不到備援開關、其他組的身分或待確認狀態。
struct HostServiceTarget: Sendable {
    let slot: ConnectionSlot
    let connection: HostConfiguration.Connection
    /// 這一組自己要驗的身分(位址未確認時不算數);只有 HTTPS 組有。
    let pinToVerify: HostKeyFingerprint?

    /// 目前使用那一組。
    init(_ configuration: HostConfiguration) {
        slot = ConnectionSlot(host: configuration.id, connection: configuration.currentConnectionID)
        connection = configuration.connection
        pinToVerify = configuration.currentPinToVerify
    }
}

struct HostAdapterTraits: Equatable, Sendable {
    /// 經主機服務(裝置權杖、主機服務版本與更新、配對、唯讀裝置)。
    var usesHostService: Bool
    /// 推播(開關、種類、版本門檻、測試通知)經主機服務:SSH 主機也是(經橋接的主機服務連線,ADR-0018、#783、#932)。
    /// 與 `usesHostService` 分開:SSH 主機沒有裝置權杖配對與主機服務更新提示那一套。
    var pushViaHostService: Bool

    static let ssh = HostAdapterTraits(usesHostService: false, pushViaHostService: true)
    static let hostService = HostAdapterTraits(usesHostService: true, pushViaHostService: true)
}

/// 一種連線方式的 adapter。
@MainActor
protocol HostAdapter: AnyObject {
    var traits: HostAdapterTraits { get }
    /// 主機清單列的副標題(位址)。
    func addressDescription(of configuration: HostConfiguration) -> String
    /// 這台主機的能力組;同一台主機的連線在 adapter 內重用。
    func capabilities(for configuration: HostConfiguration) -> HostCapabilities
    /// 目前持有的主機通道(喚醒探測與網路切換用)。
    var liveChannels: [UUID: any HostChannel] { get }
    /// 丟掉這台主機的連線(設定改了或刪除);背景關閉,回傳的 task 結束時連線已關。
    @discardableResult
    func drop(_ id: UUID) -> Task<Void, Never>?
    /// 所有連線的關閉動作(網路路徑改變時丟棄用)。
    func disconnectors() -> [@Sendable () async -> Void]
    /// 預先撥號(#550):回前景丟掉連線後立刻建立新連線,後面的畫面請求沿用它。失敗不處理(請求自己會重試)。
    func prewarmers() -> [@Sendable () async -> Void]
}

extension HostAdapter {
    func prewarmers() -> [@Sendable () async -> Void] { [] }
}

// MARK: - 以通道為基礎的能力組(SSH 與 Demo 共用)

/// 經主機服務(SSH 橋接)提供的取檔、上傳、git(#757);SSH 能力組有它就只走它(#752 決議:不退回 SSH 腳本)。
struct HostServiceBackedCapabilities {
    var files: any HostFileFetching
    var uploads: any HostUploading
    var git: any GitChangesReading
    var leftoverClearers: [any HostLeftoverClearing]
}

/// 經主機服務清除舊版 app 遺留的標準清單(SSH 橋接、HTTPS 與 Demo 共用)。
package typealias LeftoverClearersFactory = @MainActor (any HostConnection) -> [any HostLeftoverClearing]

package enum HostLeftoverClearers {
    /// 正式組合:這條連線底下有主機服務連線就清標準的那幾種,沒有就不清。
    package static let production: LeftoverClearersFactory = { connection in
        underlyingHostServiceConnection(connection).map(standard) ?? []
    }

    static func standard(connection: HTTPSHostConnection) -> [any HostLeftoverClearing] {
        [HostServiceThemeReference(connection: connection), HostServiceCodexLauncherCleaner(connection: connection)]
    }
}

/// 取不到主機服務連線(UI 測試的替身連線、還沒設定的主機)時沒有註記:讀寫都回報不支援。
/// 這條連線沒有資料夾清單(還沒確認的主機、UI 測試沒給):檔案頁顯示「不支援」。
struct UnavailableFolderListing: HostFolderListing {
    func list(_ path: String?) async throws -> FolderListing { throw HostServiceError.unsupported("directory.list") }
}

/// 這條連線不能上傳到資料夾(還沒確認的主機、UI 測試沒給):回報不支援。
struct UnavailableFolderUploader: FolderUploading {
    func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
        throw HostServiceError.unsupported("folder.upload")
    }
}

/// 這條連線不能上傳圖片與檔案(還沒確認的主機):回報不支援。
struct UnavailableHostUploader: HostUploading {
    func upload(_ data: Data, named name: HostUploadName) async throws -> String { throw HostServiceError.unsupported("file.upload") }
}

struct UnavailableYouShouldKnow: YouShouldKnowHosting {
    func read(ifChangedFrom known: String?) async throws -> YouShouldKnowRead { throw HostServiceError.unsupported("you_should_know") }
    func supports(_ action: YouShouldKnowAction) -> Bool { false }
    func perform(_ action: YouShouldKnowAction, on note: YouShouldKnowNote, expectedVersion: String) async throws -> String {
        throw HostServiceError.unsupported("you_should_know")
    }
    func restore() async throws { throw HostServiceError.unsupported("you_should_know") }
}

/// 從主機服務連線導出的能力(HTTPS 主機與 SSH 主機經橋接的主機服務共用,#783):
/// 資料夾、slash、session 狀態、推播外掛與測試通知都只走主機服務訊息,不跑 SSH 腳本;
/// 連線(UI 測試的替身)沒實作時說明原因、不退回舊路徑。
struct ServiceDerivedCapabilities {
    var folders: any NewChatFolderBrowsing
    var folderListing: HostCapability<any HostFolderListing>
    var folderUploader: any FolderUploading
    var sessionStatus: any ClaudeSessionStatusReading
    var slashDiscovery: HostCapability<any SlashDiscovering>
    var pushInstaller: HostCapability<HostPushInstallerMaker>
    var pushTestSender: HostCapability<HostPushTestSenderMaker>

    @MainActor
    init(connection: any HostConnection, hostName: String) {
        let https = connection as? HTTPSHostConnection
        // 資料夾瀏覽走主機服務(0.12.0 起,#731);沒有時只收完整路徑。
        folders = (connection as? any DirectoryBrowsing).map { HostServiceNewChatFolders(browser: $0) } ?? AbsolutePathNewChatFolders()
        folderListing = (connection as? any DirectoryBrowsing).map { .available(HostServiceFolderListing(browser: $0)) }
            ?? .unavailable(.connectionLacksSupport)
        folderUploader = (connection as? any FolderUploading) ?? UnavailableFolderUploader()
        // 方案用量與 context(含 Antigravity)同一個 `usage.session_context`(#793)。
        sessionStatus = (connection as? any ClaudeSessionStatusReading) ?? UnavailableSessionStatus()
        slashDiscovery = AgentHostCapabilities.resolve(.claude, over: .https).slashDiscovery
            ? ((connection as? any SlashDiscovering).map { .available($0) } ?? .unavailable(.connectionLacksSupport))
            : .unavailable(.notOfferedByConnectionMethod)
        pushInstaller = (connection as? any PushPluginInstallerProviding)?.pushPluginInstallers().map { make in
            .available { $0.installer(make) }
        } ?? .unavailable(.connectionLacksSupport)
        pushTestSender = https.map { https in
            .available { HostServicePushTestSender(service: $0, connection: https, hostName: hostName) }
        } ?? .unavailable(.connectionLacksSupport)
    }
}

enum ChannelCapabilities {
    /// SSH 與 Demo 主機的能力組:上層功能一律經主機服務(SSH 主機經橋接);沒有主機服務的組合(還沒確認的主機、
    /// 沒有傳輸的 Demo 測試組合)每項都說明沒有,不在通道上跑 SSH 腳本(#783)。
    /// - Parameters:
    ///   - files: 沒有主機服務時的主機取檔(Demo 的記憶體檔案);`nil` 時不提供。
    ///   - hostName: 有值才提供測試通知(Demo 主機沒有真的外掛)。
    ///   - connection: 上層功能用的連線(SSH 主機是綁著通道生命週期的主機服務連線;還沒確認的主機是 `FailingHostConnection`)。
    @MainActor
    static func make(
        channel: any HostChannel, connection: any HostConnection, files: (any HostFileFetching)? = nil,
        hostName: String?, consent: any HostWriteConsentStore, hostService: HostServiceBackedCapabilities? = nil,
        hostServiceConnection: HTTPSHostConnection? = nil, serviceDerived: ServiceDerivedCapabilities? = nil
    ) -> HostCapabilities {
        let derived = serviceDerived
        return HostCapabilities(
            connection: connection, channel: channel,
            files: hostService?.files ?? files ?? UnsupportedHostFileFetcher(),
            uploads: hostService?.uploads ?? UnavailableHostUploader(),
            git: hostService?.git ?? UnsupportedGitChanges(),
            folders: derived?.folders ?? AbsolutePathNewChatFolders(),
            folderListing: derived?.folderListing
                ?? hostServiceConnection.map { .available(HostServiceFolderListing(browser: $0)) } ?? .unavailable(.connectionLacksSupport),
            folderUploader: derived?.folderUploader ?? (hostServiceConnection.map { $0 as any FolderUploading } ?? UnavailableFolderUploader()),
            sessionStatus: derived?.sessionStatus
                ?? hostServiceConnection.map { $0 as any ClaudeSessionStatusReading } ?? UnavailableSessionStatus(),
            // Send When Done 要主機服務的 Agent 觀察者(#305)。
            sendWhenDone: .unavailable(.notOfferedByConnectionMethod),
            slashDiscovery: derived?.slashDiscovery ?? .unavailable(.connectionLacksSupport),
            pushInstaller: derived?.pushInstaller ?? .unavailable(.connectionLacksSupport),
            // 測試通知只經主機服務(`push.test`,#783);Demo 主機沒有真的外掛,還沒確認的主機沒有連線。
            pushTestSender: derived?.pushTestSender ?? .unavailable(hostName == nil ? .demoHost : .connectionLacksSupport),
            machineSettings: .available(()),
            hostServiceConnection: hostServiceConnection.map { .available($0) } ?? .unavailable(.notOfferedByConnectionMethod),
            leftoverClearers: hostService?.leftoverClearers ?? [],
            youShouldKnow: hostServiceConnection.map { .available(HostServiceYouShouldKnow(connection: $0)) }
                ?? .unavailable(.connectionLacksSupport),
            agentDetector: hostServiceConnection.map { .available($0) } ?? .unavailable(.connectionLacksSupport),
            modelCatalog: hostServiceConnection.map { .available(HostServiceModelCatalogReader(connection: $0)) }
                ?? .unavailable(.connectionLacksSupport),
            consent: consent)
    }
}

// MARK: - SSH(Tailscale SSH 與一般 OpenSSH)

@MainActor
final class SSHHostAdapter: HostAdapter {
    private let environment: HostAdapterEnvironment
    private var channels: [UUID: any HostChannel] = [:]
    /// 列表、事件與主機狀態用的主機服務連線(經 SSH 橋接),每台主機一條,隨通道一起丟掉。
    private var hostServiceConnections: [UUID: any HostConnection] = [:]
    private var openedAt: [UUID: ContinuousClock.Instant] = [:]

    init(environment: HostAdapterEnvironment) { self.environment = environment }

    /// 這台主機目前的主機服務連線建立多久了(毫秒);沒有連線是 `nil`。
    func aliveMilliseconds(of id: UUID) -> Int? {
        openedAt[id].map { Int(($0.duration(to: .now)) / .milliseconds(1)) }
    }

    var liveChannels: [UUID: any HostChannel] { channels }
    var traits: HostAdapterTraits { .ssh }

    func addressDescription(of configuration: HostConfiguration) -> String {
        configuration.ssh.map { "\($0.endpoint.username)@\($0.endpoint.host):\($0.endpoint.port)" } ?? ""
    }

    func capabilities(for configuration: HostConfiguration) -> HostCapabilities {
        guard let settings = configuration.ssh else { return Self.blocked(configuration, consent: environment.consent) }
        let channel = channel(for: configuration, settings: settings)
        let service = hostServiceConnection(for: configuration, channel: channel)
        let https = underlyingHostServiceConnection(service)
        // 上層功能一律走主機服務;通道只留 keepalive 與關閉(登入 Shell、安裝另走通道本身)。
        let connection = ChannelBoundHostConnection(
            hostService: service,
            lifecycle: .init(
                beginQuickDisconnectDetection: { await channel.beginQuickDisconnectDetection() },
                endQuickDisconnectDetection: { await channel.endQuickDisconnectDetection() },
                disconnect: { await channel.disconnect() },
                allowTailscaleCheckRetry: { await channel.allowTailscaleCheckRetry() }))
        var capabilities = ChannelCapabilities.make(
            channel: channel, connection: connection, hostName: configuration.name,
            consent: environment.consent,
            hostService: HostServiceBackedCapabilities(
                files: (service as? any HostFileFetching) ?? UnsupportedHostFileFetcher(),
                uploads: (service as? any HostUploading) ?? UnavailableHostUploader(),
                git: (service as? any GitChangesReading) ?? UnsupportedGitChanges(),
                leftoverClearers: environment.leftoverClearers(service)),
            hostServiceConnection: https, serviceDerived: ServiceDerivedCapabilities(connection: service, hostName: configuration.name))
        // 做完再送:SSH 主機經橋接用的就是主機服務連線,與 HTTPS 主機功能一致(ADR-0018、B3)。
        capabilities.agentRequestHost = (service as? any AgentRequestHostProviding)?.agentRequestHost
        capabilities.sendWhenDone = (service as? any SendWhenDoneHosting).map { .available($0) } ?? .unavailable(.connectionLacksSupport)
        return capabilities
    }

    /// 主機頁「主機服務」區用的連線:同一條經 SSH 橋接的主機服務連線(沒裝、太舊、被撤銷時讀狀態會丟錯,畫面據此提供安裝入口)。
    func hostStatusConnection(for configuration: HostConfiguration) -> (any HostConnection)? {
        guard let settings = configuration.ssh else { return nil }
        return hostServiceConnection(for: configuration, channel: channel(for: configuration, settings: settings))
    }

    /// 這台 SSH 主機的主機服務安裝器(檢查、代裝、還原都走這條通道);其他連線方式沒有。
    func hostServiceInstaller(for configuration: HostConfiguration) -> HostServiceInstaller? {
        guard let settings = configuration.ssh else { return nil }
        let channel = channel(for: configuration, settings: settings)
        return HostServiceInstaller(execute: { try await channel.execute($0) })
    }

    /// 經 SSH 橋接連主機服務;權杖由 `ssh-pair` 換取、存 Keychain(ADR-0018)。
    /// 只收這一組的值(`SSHBridgeTarget`,K4/J3):建構路徑看不到整台主機的設定,所以不可能讀到備援開關或別組的狀態。
    private func hostServiceConnection(for configuration: HostConfiguration, channel: any HostChannel) -> any HostConnection {
        guard let target = SSHBridgeTarget(configuration) else { return FailingHostConnection(error: HostServiceError.unsupported("ssh")) }
        return hostServiceConnection(for: target, channel: channel)
    }

    private func hostServiceConnection(for target: SSHBridgeTarget, channel: any HostChannel) -> any HostConnection {
        let hostID = target.slot.host
        if let connection = hostServiceConnections[hostID] {
            return connection
        }
        if let makeBridgeConnection = environment.hostService.makeBridgeConnection {
            let replaced = makeBridgeConnection(target, channel)
            replaced.attachDialEvents(environment.dialEvents(target.slot))
            hostServiceConnections[hostID] = replaced
            openedAt[hostID] = .now
            return replaced
        }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let token = SSHHostServiceDeviceToken(
            host: hostID, connection: target.slot.connection, store: environment.hostService.tokens,
            pairing: SSHHostServicePairing(execute: execute), deviceName: environment.hostService.deviceName)
        // 撥號閘門(#1383):取權杖(含 ssh-pair 換權杖)之前先問,退役舊權杖持有租約時等到釋放。
        let source = environment.hostService.tokenSource(
            for: ConnectionRef(slot: target.slot, method: target.method))
        let connection = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: {
                try await source.permit()
                return try await token.token()
            },
            appVersion: environment.hostService.appVersion, deviceName: environment.hostService.deviceName)
        connection.attachDiagnostics(environment.eventContext(hostID.uuidString, .ssh))
        connection.attachDialEvents(environment.dialEvents(target.slot))
        // SSH 橋接這組不驗主機服務身分(#1379、J3):它自己有 SSH host key 釘選,而且驗不驗不隨備援開關改變。
        environment.traffic.wire(connection, hostID: hostID)
        connection.attachTimings(environment.operationTimings())
        hostServiceConnections[hostID] = connection
        openedAt[hostID] = .now
        return connection
    }

    /// 還沒重新確認的主機(#572):不開任何連線。
    static func blocked(_ configuration: HostConfiguration, consent: any HostWriteConsentStore) -> HostCapabilities {
        ChannelCapabilities.make(
            channel: UnsupportedHostChannel(), connection: FailingHostConnection(error: HostServiceError.unsupported("ssh")),
            hostName: configuration.name, consent: consent)
    }

    private func channel(for host: HostConfiguration, settings: HostConfiguration.SSHSettings) -> any HostChannel {
        if let channel = channels[host.id] { return channel }
        // Windows 主機的指令換成 PowerShell 方言(#26);作業系統未知(主機同步帶來的新主機)時先偵測，
        // 不對可能是 Windows 的主機送 POSIX 指令。
        let base = environment.makeChannel(settings.endpoint, settings.hostKeyPin, environment.credentials.provider(for: host))
        environment.traffic.wire(base, hostID: host.id)
        let id = host.id
        let record = environment.recordOperatingSystem
        let channel = host.operatingSystem?.channel(base) ?? OperatingSystemDetectingChannel(base) { operatingSystem in
            await record(operatingSystem, id)
        }
        channels[host.id] = channel
        return channel
    }

    @discardableResult
    func drop(_ id: UUID) -> Task<Void, Never>? {
        guard let channel = channels.removeValue(forKey: id) else { return nil }
        let hostService = hostServiceConnections.removeValue(forKey: id)
        openedAt[id] = nil
        return Task {
            if let https = hostService as? HTTPSHostConnection { await https.retire() } else { await hostService?.disconnect() }
            await channel.disconnect()
        }
    }

    func disconnectors() -> [@Sendable () async -> Void] {
        let channelDisconnectors: [@Sendable () async -> Void] = channels.values.map { channel in { await channel.disconnect() } }
        let serviceDisconnectors: [@Sendable () async -> Void] = hostServiceConnections.values.map { connection in
            { await connection.disconnect() }
        }
        return channelDisconnectors + serviceDisconnectors
    }

    func prewarmers() -> [@Sendable () async -> Void] {
        channels.values.map { channel in { await WakeProbe(channel: channel).dial() } }
    }
}

// MARK: - HTTPS(主機服務)

@MainActor
final class HTTPSHostAdapter: HostAdapter {
    private let environment: HostAdapterEnvironment
    private var connections: [UUID: any HostConnection] = [:]
    private var openedAt: [UUID: ContinuousClock.Instant] = [:]

    init(environment: HostAdapterEnvironment) { self.environment = environment }

    /// 這台主機目前的連線建立多久了(毫秒);沒有連線是 `nil`。切換連線方式時記進診斷(`old_alive_ms`)。
    func aliveMilliseconds(of id: UUID) -> Int? {
        openedAt[id].map { Int(($0.duration(to: .now)) / .milliseconds(1)) }
    }

    /// HTTPS 主機沒有主機通道。
    var liveChannels: [UUID: any HostChannel] { [:] }
    var traits: HostAdapterTraits { .hostService }

    func addressDescription(of configuration: HostConfiguration) -> String {
        // 中繼主機沒有位址可顯示(位址是中繼服務的,不是使用者的主機)。
        configuration.hostService?.description ?? ""
    }

    /// 這台主機重用的連線(版本檢查、主機狀態頁、方案用量與能力組共用同一條);不是 HTTPS 或中繼主機時是 `nil`。
    func connection(for configuration: HostConfiguration) -> (any HostConnection)? {
        if let connection = connections[configuration.id] { return connection }
        guard let connection = makeConnection(HostServiceTarget(configuration)) else { return nil }
        connections[configuration.id] = connection
        openedAt[configuration.id] = .now
        return connection
    }

    /// 只看這一組自己的值(`HostServiceTarget`),不碰整台主機的設定。
    private func makeConnection(_ target: HostServiceTarget) -> (any HostConnection)? {
        let connection: any HostConnection
        switch target.connection {
        case .https(let address): connection = environment.hostService.connection(for: target.slot, address: address)
        case .relay(let relay): connection = environment.hostService.connection(for: target.slot, relay: relay)
        case .tailscaleSSH, .openSSH: return nil
        }
        let record = environment.recordHostIdentity
        let slot = target.slot
        // 已記下的身分每次握手都驗;還沒記下的(舊版存的主機)在第一次看到時記下。
        // 診斷:relay 的連線已在建立時帶 context(中繼傳輸也要用同一個);HTTPS 在這裡接上。
        if case .https = target.connection {
            (connection as? HTTPSHostConnection)?.attachDiagnostics(environment.eventContext(slot.host.uuidString, .https))
        }
        connection.attachDialEvents(environment.dialEvents(slot))
        (connection as? HTTPSHostConnection)?.identityPinning.configure(
            pin: target.pinToVerify,
            onRemember: { fingerprint in Task { @MainActor in record(fingerprint, slot) } })
        environment.traffic.wire(connection, hostID: slot.host)
        // 關鍵請求的耗時(#689):出口建立連線時讀,與 SSH 連線相同。
        (connection as? HTTPSHostConnection)?.attachTimings(environment.operationTimings())
        return connection
    }

    func capabilities(for configuration: HostConfiguration) -> HostCapabilities {
        guard let connection = connection(for: configuration) else { return SSHHostAdapter.blocked(configuration, consent: environment.consent) }
        let channel = UnsupportedHostChannel()
        let https = underlyingHostServiceConnection(connection)
        let derived = ServiceDerivedCapabilities(connection: connection, hostName: configuration.name)
        var capabilities = HostCapabilities(
            connection: connection, channel: channel,
            // 主機取檔、上傳、git 與 session 狀態走同一條主機服務連線(#227、#310、#388);UI 測試的替身連線沒有。
            files: (connection as? any HostFileFetching) ?? UnsupportedHostFileFetcher(),
            uploads: (connection as? any HostUploading) ?? UnavailableHostUploader(),
            git: (connection as? any GitChangesReading) ?? UnsupportedGitChanges(),
            // 資料夾、session 狀態、slash、推播外掛與測試通知與 SSH 橋接共用(#783);Antigravity 的 context 同一個讀法。
            folders: derived.folders,
            folderListing: derived.folderListing,
            folderUploader: derived.folderUploader,
            sessionStatus: derived.sessionStatus,
            sendWhenDone: (connection as? any SendWhenDoneHosting).map { .available($0) } ?? .unavailable(.connectionLacksSupport),
            slashDiscovery: derived.slashDiscovery,
            pushInstaller: derived.pushInstaller,
            pushTestSender: derived.pushTestSender,
            machineSettings: .unavailable(.notOfferedByConnectionMethod),
            hostServiceConnection: https.map { .available($0) } ?? .unavailable(.connectionLacksSupport),
            // 舊版 app 遺留的清除經主機服務(#1347、#1484)。
            leftoverClearers: environment.leftoverClearers(connection),
            // 註記、Agent 偵測與模型目錄經主機服務(#783)。
            youShouldKnow: https.map { .available(HostServiceYouShouldKnow(connection: $0)) } ?? .unavailable(.connectionLacksSupport),
            agentDetector: https.map { .available($0) } ?? .unavailable(.connectionLacksSupport),
            modelCatalog: https.map { .available(HostServiceModelCatalogReader(connection: $0)) } ?? .unavailable(.connectionLacksSupport),
            consent: environment.consent)
        capabilities.agentRequestHost = (connection as? any AgentRequestHostProviding)?.agentRequestHost
        return capabilities
    }

    @discardableResult
    func drop(_ id: UUID) -> Task<Void, Never>? {
        guard let connection = connections.removeValue(forKey: id) else { return nil }
        openedAt[id] = nil
        return Task {
            if let https = connection as? HTTPSHostConnection { await https.retire() } else { await connection.disconnect() }
        }
    }

    func disconnectors() -> [@Sendable () async -> Void] {
        connections.values.map { connection in { await connection.disconnect() } }
    }

    func prewarmers() -> [@Sendable () async -> Void] {
        // 讀主機服務版本會撥號並完成 hello 握手。
        connections.values.map { connection in { _ = try? await connection.hostServiceVersion() } }
    }
}

// MARK: - Demo(Demo 主機與示範主機)

@MainActor
final class DemoHostAdapter {
    private let demoChannel: any HostChannel
    private let demoFiles: any HostFileFetching
    private let consent: any HostWriteConsentStore
    /// Demo 主機的主機服務傳輸(#775);`nil`(測試、舊組合)時 Demo 只走通道。
    private let hostServiceTransport: (any HostServiceTransport)?
    private var hostServiceConnection: HTTPSHostConnection?
    /// Demo 主機「新增專案、Bot、Bot 群組」的示範(#1712)。
    private let creator: (any SourceCreating)?
    /// 撥號事件的送出端(與真主機同一條):Demo 與示範主機不是已存的主機、沒有備援,事件送進去會被 `HostsModel` 忽略,
    /// 但所有連線一律接上,不留例外。
    private let dialEvents: @MainActor (ConnectionSlot) -> (@Sendable (DialEvent) -> Void)?
    /// Demo 主機自己的槽位(固定);示範主機每條連線各給一個新的。
    private static let demoSlot = ConnectionSlot(
        host: UUID(uuidString: "DE0DE0DE-0000-4000-8000-000000000001")!,
        connection: ConnectionID(UUID(uuidString: "DE0DE0DE-0000-4000-8000-000000000002")!))

    init(
        channel: any HostChannel, files: any HostFileFetching, consent: any HostWriteConsentStore,
        hostServiceTransport: (any HostServiceTransport)? = nil, creator: (any SourceCreating)? = nil,
        dialEvents: @escaping @MainActor (ConnectionSlot) -> (@Sendable (DialEvent) -> Void)? = { _ in nil }
    ) {
        self.dialEvents = dialEvents
        demoChannel = channel
        demoFiles = files
        self.consent = consent
        self.hostServiceTransport = hostServiceTransport
        self.creator = creator
    }

    var channel: any HostChannel { demoChannel }

    /// 沒有主機服務傳輸的組合(測試):Demo 沒有後端,不退回 SSH 的舊路徑。
    private static var noTransport: any HostConnection { FailingHostConnection(error: HostServiceError.unsupported("demo")) }

    /// Demo 主機:自己的取檔,沒有真的測試通知。
    func demoHostCapabilities() -> HostCapabilities {
        guard let hostServiceTransport else {
            return ChannelCapabilities.make(
                channel: demoChannel, connection: Self.noTransport, files: demoFiles, hostName: nil, consent: consent
            ).markingDemo()
        }
        let connection = hostServiceConnection ?? HTTPSHostConnection(transport: hostServiceTransport, deviceToken: { "demo-device-token" })
        if hostServiceConnection == nil { connection.attachDialEvents(dialEvents(Self.demoSlot)) }
        hostServiceConnection = connection
        var capabilities = viaHostService(channel: demoChannel, connection: connection)
        capabilities.creator = creator
        return capabilities
    }

    /// 示範主機(Studio Mac、Build Box):各自的通道;有主機服務傳輸時一樣經協定。
    func companionCapabilities(channel: any HostChannel, hostService: (any HostServiceTransport)? = nil) -> HostCapabilities {
        guard let hostService else {
            return ChannelCapabilities.make(
                channel: channel, connection: Self.noTransport, hostName: nil, consent: consent
            ).markingDemo()
        }
        let connection = HTTPSHostConnection(transport: hostService, deviceToken: { "demo-device-token" })
        let id = UUID()
        connection.attachDialEvents(dialEvents(ConnectionSlot(host: id, connection: ConnectionID(id))))
        return viaHostService(channel: channel, connection: connection)
    }

    /// 列表、事件、聊天、Pane 終端機、取檔、上傳、git、session 狀態、slash 清單與推播外掛都經主機服務協定
    /// (#775、#783);通道只留登入 Shell。新增聊天的資料夾也經主機服務的 `directory.list` 瀏覽。
    private func viaHostService(channel: any HostChannel, connection: HTTPSHostConnection) -> HostCapabilities {
        let backed = HostServiceBackedCapabilities(
            files: connection, uploads: connection, git: connection,
            leftoverClearers: HostLeftoverClearers.standard(connection: connection))
        let derived = ServiceDerivedCapabilities(connection: connection, hostName: "Demo")
        var capabilities = ChannelCapabilities.make(
            channel: channel, connection: connection, hostName: nil, consent: consent,
            hostService: backed, hostServiceConnection: connection)
        capabilities.slashDiscovery = derived.slashDiscovery
        capabilities.pushInstaller = derived.pushInstaller
        capabilities.folders = derived.folders
        return capabilities.markingDemo()
    }
}

extension HostCapabilities {
    /// Demo 的「沒有」是因為沒有真的後端,不是連線方式做不到。
    fileprivate func markingDemo() -> HostCapabilities {
        var copy = self
        copy.sendWhenDone = .unavailable(.demoHost)
        if case .unavailable = copy.hostServiceConnection { copy.hostServiceConnection = .unavailable(.demoHost) }
        // 沒有主機服務傳輸的組合(測試)沒有 slash 清單與推播外掛:不在 Demo 通道上跑 SSH 腳本(#783)。
        if case .unavailable = copy.slashDiscovery { copy.slashDiscovery = .unavailable(.demoHost) }
        if case .unavailable = copy.pushInstaller { copy.pushInstaller = .unavailable(.demoHost) }
        return copy
    }
}
