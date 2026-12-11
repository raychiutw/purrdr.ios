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
    var pushInstaller: HostCapability<HostPushInstallerMaker>
    var pushTestSender: HostCapability<HostPushTestSenderMaker>
    /// 主機設定的入口(主機主題、You should know、Codex 啟動器,#730):SSH 與 Demo 主機有;HTTPS 主機不顯示。
    var machineSettings: HostCapability<Void>
    /// 經主機服務讀方案用量(0.12.0 起)用的連線(HTTPS 主機與 SSH 主機的橋接)。
    var hostServiceConnection: HostCapability<HTTPSHostConnection>
    /// 主機主題(#757):SSH、HTTPS 與 Demo 都經主機服務(`herdr_theme`)。
    var hostTheme: HostCapability<any HostThemeProviding>
    /// You Should Know 註記(#783):SSH 與 HTTPS 都經主機服務(`you_should_know.*`)。
    var youShouldKnow: HostCapability<any YouShouldKnowHosting>
    /// 主機上有哪些 Agent(#783):經主機服務(`agents.installed`)。
    var agentDetector: HostCapability<any HostAgentDetecting>
    /// Claude Code 的模型目錄快取(#783):經主機服務(`model_catalog.read`);沒有時解析器直接退到公開目錄。
    var modelCatalog: HostCapability<any HostModelCatalogReading>
    /// 這台主機寫入主機的同意紀錄(Demo 與真主機分開)。
    var consent: any HostWriteConsentStore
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
    /// 新增聊天／續接的步驟與 SSH 關鍵請求的耗時(#635);建立連線時讀。
    var operationTimings: @MainActor () -> OperationTimingSink? = { nil }
    /// 第一次連上 HTTPS 主機時看到它的身分指紋:存回主機設定(purrdr.ios#903)。
    var recordHostIdentity: @MainActor (HostKeyFingerprint, UUID) -> Void = { _, _ in }
    /// 刪除中繼主機後,後台配對撤銷的結果(#1216):寫診斷事件用;參數是主機 id 與固定代碼。
    var relayRemovalReport: @MainActor (UUID, RelayRemovalOutcome) -> Void = { _, _ in }
    /// 刪除主機時請主機撤銷這支裝置的權杖失敗:讓設定的主機清單提示一次(只給主機 id)。
    var removalRevocationFailed: @MainActor (UUID) -> Void = { _ in }
    /// 共用層診斷(#1211、#1219):三種傳輸的連線都接上它(host 只換成匿名序號)。
    var eventContext: @MainActor (_ host: String, _ transport: RelayTransportKind) -> RelayDiagnosticsContext? = { _, _ in nil }
}

/// 刪除主機時,adapter 收尾要用的資料(祕密與權杖在刪掉前先讀出來)。
struct HostRemoval {
    var configuration: HostConfiguration
    var secret: HostSecret?
    var deviceToken: String?
    /// 這支裝置曾用密碼加入公鑰(同意紀錄還在):要還原。
    var restoresDeviceKey: Bool
}

/// 一種連線方式固定的性質:主機清單與成員問 adapter,不自己依連線方式分支。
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
    /// 刪除主機時的收尾(推播配對、公鑰、權杖撤銷):用另開的臨時連線,做完關閉。
    /// 回傳的 task 在收尾結束時給出沒能從主機還原掉的裝置公鑰(要告訴使用者手動清除);沒有收尾工作時回 `nil`。
    @discardableResult
    func cleanUpAfterRemoval(_ removal: HostRemoval) -> Task<DeviceKeyLeftBehind?, Never>?
    /// 另開一條只用來列出與撤銷已配對裝置的臨時連線(合併主機時撤銷被併入 SSH 主機的權杖,#887);沒有就是 `nil`。
    func temporaryPairedDevices(for configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> TemporaryPairedDevices?
    /// 只撤銷某一組連線方式的裝置權杖(不動推播配對、公鑰與其他組,#1269 刪除連線方式用):不等待,失敗也不影響刪除。
    /// `configuration` 是「那一組當成目前使用」的單組設定。
    /// 回傳的 Task 結果是有沒有撤銷成功;沒有結果可看(中繼、沒有可撤銷的)回 `nil`。
    func revokeDeviceToken(of configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> Task<Bool, Never>?
    /// 所有連線的關閉動作(網路路徑改變時丟棄用)。
    func disconnectors() -> [@Sendable () async -> Void]
    /// 預先撥號(#550):回前景丟掉連線後立刻建立新連線,後面的畫面請求沿用它。失敗不處理(請求自己會重試)。
    func prewarmers() -> [@Sendable () async -> Void]
}

extension HostAdapter {
    func prewarmers() -> [@Sendable () async -> Void] { [] }
    func temporaryPairedDevices(for configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> TemporaryPairedDevices? { nil }
    func revokeDeviceToken(of configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> Task<Bool, Never>? { nil }
}

// MARK: - 以通道為基礎的能力組(SSH 與 Demo 共用)

/// 經主機服務(SSH 橋接)提供的取檔、上傳、git(#757);SSH 能力組有它就只走它(#752 決議:不退回 SSH 腳本)。
struct HostServiceBackedCapabilities {
    var files: any HostFileFetching
    var uploads: any HostUploading
    var git: any GitChangesReading
    var theme: any HostThemeProviding
}

/// 取不到主機服務連線(UI 測試的替身連線)時沒有主機主題:讀寫都回報不支援。
struct UnavailableHostTheme: HostThemeProviding {
    func inspect() async throws -> HostThemeInspection { throw HostServiceError.unsupported("herdr_theme") }
    func install() async throws { throw HostServiceError.unsupported("herdr_theme") }
    func restore() async throws { throw HostServiceError.unsupported("herdr_theme") }
    func readTheme(ifChangedFrom known: HostFileVersion?) async throws -> HostFileUpdate<HostTheme> {
        throw HostServiceError.unsupported("herdr_theme")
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
            hostTheme: hostService.map { .available($0.theme) } ?? .unavailable(.connectionLacksSupport),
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
                theme: (service as? any HostThemeProviding) ?? https.map { HostServiceTheme(connection: $0) } ?? UnavailableHostTheme()),
            hostServiceConnection: https, serviceDerived: ServiceDerivedCapabilities(connection: service, hostName: configuration.name))
        // 做完再送:SSH 主機經橋接用的就是主機服務連線,與 HTTPS 主機功能一致(ADR-0018、B3)。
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
    private func hostServiceConnection(for host: HostConfiguration, channel: any HostChannel) -> any HostConnection {
        if let connection = hostServiceConnections[host.id] {
            // 剛開啟自動備援時既有的連線也補上身分驗證(下次握手起生效)。
            if host.automaticFailover { configureFailoverIdentity(connection, host: host) }
            return connection
        }
        if let makeBridgeConnection = environment.hostService.makeBridgeConnection {
            let replaced = makeBridgeConnection(host, channel)
            hostServiceConnections[host.id] = replaced
            openedAt[host.id] = .now
            return replaced
        }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let token = SSHHostServiceDeviceToken(
            host: host.id, connection: host.currentConnectionID, store: environment.hostService.tokens,
            pairing: SSHHostServicePairing(execute: execute), deviceName: environment.hostService.deviceName)
        let connection = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: { try await token.token() },
            appVersion: environment.hostService.appVersion)
        connection.attachDiagnostics(environment.eventContext(host.id.uuidString, .ssh))
        // 自動備援開著時 SSH 橋接也驗主機身分(#1271):主機服務的身分是整台主機的,記下來之後備援到別組(例如 HTTPS)才有東西比對。
        // 沒開備援時維持原狀(不驗),重裝主機服務換了身分也不會把原本能連的 SSH 擋下。
        if host.automaticFailover { configureFailoverIdentity(connection, host: host) }
        environment.traffic.wire(connection, hostID: host.id)
        connection.attachTimings(environment.operationTimings())
        hostServiceConnections[host.id] = connection
        openedAt[host.id] = .now
        return connection
    }

    private func configureFailoverIdentity(_ connection: any HostConnection, host: HostConfiguration) {
        let record = environment.recordHostIdentity
        let hostID = host.id
        (connection as? HTTPSHostConnection)?.identityPinning.configure(
            pin: host.needsReconfirmation ? nil : host.hostIdentityPin,
            onRemember: { fingerprint in Task { @MainActor in record(fingerprint, hostID) } })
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

    @discardableResult
    func cleanUpAfterRemoval(_ removal: HostRemoval) -> Task<DeviceKeyLeftBehind?, Never>? {
        guard let settings = removal.configuration.ssh else { return nil }
        let pushForgotten = forgetPush(removal.configuration, settings: settings, secret: removal.secret, deviceToken: removal.deviceToken)
        guard removal.restoresDeviceKey else { return nil }
        // 先等推播配對刪完再拿掉公鑰:金鑰先沒了,配對清除就連不上主機。
        return restoreDeviceKey(
            removal.configuration, settings: settings, secret: removal.secret, deviceToken: removal.deviceToken, after: pushForgotten)
    }

    func temporaryPairedDevices(
        for configuration: HostConfiguration, secret: HostSecret?, deviceToken: String
    ) -> TemporaryPairedDevices? {
        guard let (connection, base) = temporaryBridge(configuration, secret: secret, deviceToken: deviceToken) else { return nil }
        return TemporaryPairedDevices(devices: connection) {
            await connection.disconnect()
            await base.disconnect()
        }
    }

    /// SSH 主機沒有位址可直接呼叫撤銷:用那組的權杖經臨時橋接連線,請主機撤銷「這支裝置自己」(`device.revoke_self`)。
    /// 連不上、主機服務太舊都只留診斷紀錄,不影響刪除連線方式(主機端「已配對裝置」可能留一筆,使用者可自行撤銷)。
    func revokeDeviceToken(of configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> Task<Bool, Never>? {
        guard let (connection, base) = temporaryBridge(configuration, secret: secret, deviceToken: deviceToken) else { return nil }
        let diagnostics = environment.diagnostics
        return Task {
            var succeeded = true
            do { _ = try await HostServiceDeviceRevokeSelf(connection: connection).revoke() } catch {
                succeeded = false
                diagnostics.error("Couldn’t revoke the device token of a removed SSH connection: \(error)")
            }
            await connection.disconnect()
            await base.disconnect()
            return succeeded
        }
    }

    private func temporaryBridge(
        _ configuration: HostConfiguration, secret: HostSecret?, deviceToken: String
    ) -> (HTTPSHostConnection, any HostChannel)? {
        guard let settings = configuration.ssh else { return nil }
        let base = temporaryChannel(configuration, settings: settings, secret: secret)
        let channel = configuration.operatingSystem?.channel(base) ?? OperatingSystemDetectingChannel(base) { _ in }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let connection = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: { deviceToken },
            appVersion: environment.hostService.appVersion)
        return (connection, base)
    }

    /// 臨時連線:刪除主機會關閉它原本的連線,所以另開一條不放進 `channels` 的。
    private func temporaryChannel(
        _ host: HostConfiguration, settings: HostConfiguration.SSHSettings, secret: HostSecret?
    ) -> any HostChannel {
        let provider = environment.credentials.provider(
            method: host.connectionMethod, authentication: host.authentication, hostID: nil, entered: secret)
        let channel = environment.makeChannel(settings.endpoint, settings.hostKeyPin, provider)
        environment.traffic.wire(channel, hostID: host.id)
        return channel
    }

    /// 推播配對:經主機服務(SSH 橋接)的 `push.remove` 刪掉主機上的配對(#783,不再跑 SSH 的 `herdr plugin`),
    /// 刪完關閉臨時連線,再撤銷後台配對。權杖在刪掉前讀出;沒有權杖(沒配對過主機服務)就只撤銷後台配對。
    @discardableResult
    private func forgetPush(
        _ host: HostConfiguration, settings: HostConfiguration.SSHSettings, secret: HostSecret?, deviceToken: String?
    ) -> Task<Void, Never>? {
        guard let pushService = environment.pushService, pushService.store.keyHash(forHost: host.id.uuidString) != nil else { return nil }
        guard let deviceToken else {
            return pushService.forget(hostID: host.id.uuidString, installer: nil)
        }
        let base = temporaryChannel(host, settings: settings, secret: secret)
        let channel = host.operatingSystem?.channel(base) ?? OperatingSystemDetectingChannel(base) { _ in }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let connection = HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: { deviceToken },
            appVersion: environment.hostService.appVersion)
        return pushService.forget(hostID: host.id.uuidString, installer: pushService.hostServiceInstaller(connection: connection)) {
            await connection.disconnect()
            await base.disconnect()
        }
    }

    /// 用密碼加入的公鑰(#285、#869):另開一條經主機服務(SSH 橋接)的連線,送 `authorized_key.restore`。
    /// 沒有權杖時在臨時通道上配對取得;主機服務太舊、逾時、失敗或 Windows 管理員那份還沒處理時,回傳要使用者手動清除的資料。
    private func restoreDeviceKey(
        _ host: HostConfiguration, settings: HostConfiguration.SSHSettings, secret: HostSecret?, deviceToken: String?,
        after pushForgotten: Task<Void, Never>?
    ) -> Task<DeviceKeyLeftBehind?, Never> {
        let deviceKey = environment.credentials.deviceKey
        let diagnostics = environment.diagnostics
        let base = temporaryChannel(host, settings: settings, secret: secret)
        let channel = host.operatingSystem?.channel(base) ?? OperatingSystemDetectingChannel(base) { _ in }
        let connection = restoreConnection(host, channel: channel, deviceToken: deviceToken)
        let isWindows = host.operatingSystem == .windows
        let revokesTemporaryToken = deviceToken == nil
        return Task {
            await pushForgotten?.value
            let leftBehind = await Self.restoreKey(
                connection: connection, deviceKey: deviceKey, host: host, isWindows: isWindows, diagnostics: diagnostics)
            if revokesTemporaryToken, let connection {
                await Self.revokeTemporaryToken(connection, host: host.id, diagnostics: diagnostics)
            }
            await connection?.disconnect()
            await base.disconnect()
            return leftBehind
        }
    }

    /// 送 `authorized_key.restore`;不能還原、逾時或失敗時回傳要使用者手動清除的資料。
    private static func restoreKey(
        connection: HTTPSHostConnection?, deviceKey: any DeviceKey, host: HostConfiguration, isWindows: Bool,
        diagnostics: DiagnosticLog
    ) async -> DeviceKeyLeftBehind? {
        let publicKey: SSHPublicKey
        do { publicKey = try deviceKey.publicKey() } catch {
            diagnostics.error("Couldn’t read this device’s key to remove it from host \(host.id): \(error)")
            return nil
        }
        let platforms: [AuthorizedKeyCommand.Platform]
        do {
            guard let connection else { throw HostServiceError.unexpectedResponse }
            let outcome = try await withTimeout(restoreTimeLimit) {
                try await HostServiceDeviceKeyRestore(connection: connection).restore(publicKey)
            }
            switch outcome {
            case .restoredAdministratorsPending:
                platforms = [.windowsAdministrator]
            case .administratorsPending:
                platforms = [.windows, .windowsAdministrator]
            case .restored, .notInstalledByPurrdr, .alreadyRemoved, .nothingChanged:
                return nil
            }
            diagnostics.error("Host \(host.id): \(DeviceKeyRestoreText.message(for: outcome))")
        } catch {
            diagnostics.error("Couldn’t remove this device’s key from host \(host.id): \(DeviceKeyRestoreText.message(for: error))")
            platforms = isWindows ? [.windows, .windowsAdministrator] : [.macOSAndLinux]
        }
        let command = platforms.map { AuthorizedKeyCommand.command(removing: publicKey, on: $0) }.joined(separator: "\n")
        return DeviceKeyLeftBehind(hostName: host.name, command: command)
    }

    /// 臨時配對取得的權杖用完就撤銷(#871),免得主機的已配對裝置留一筆沒人持有的配對;失敗只寫診斷紀錄。
    private static func revokeTemporaryToken(_ connection: HTTPSHostConnection, host: UUID, diagnostics: DiagnosticLog) async {
        do {
            _ = try await withTimeout(revokeTimeLimit) { try await HostServiceDeviceRevokeSelf(connection: connection).revoke() }
        } catch {
            diagnostics.error("Couldn’t revoke the temporary pairing on host \(host): \(error)")
        }
    }

    /// 還原公鑰用的連線:測試替身優先;否則用讀出的權杖,沒有權杖就在臨時通道上配對(只放記憶體,主機已從清單刪除)。
    private func restoreConnection(
        _ host: HostConfiguration, channel: any HostChannel, deviceToken: String?
    ) -> HTTPSHostConnection? {
        if let makeBridgeConnection = environment.hostService.makeBridgeConnection {
            return makeBridgeConnection(host, channel) as? HTTPSHostConnection
        }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let token: @Sendable () async throws -> String?
        if let deviceToken {
            token = { deviceToken }
        } else {
            let pairedToken = SSHHostServiceDeviceToken(
                host: host.id, store: InMemoryDeviceTokenStore(), pairing: SSHHostServicePairing(execute: execute),
                deviceName: environment.hostService.deviceName)
            token = { try await pairedToken.token() }
        }
        return HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: token, appVersion: environment.hostService.appVersion)
    }

    /// 還原公鑰(含配對與撥號)的時限。
    private static let restoreTimeLimit: Duration = .seconds(45)

    /// 撤銷臨時權杖的時限。
    private static let revokeTimeLimit: Duration = .seconds(15)

    private struct RestoreTimedOut: Error {}

    private static func withTimeout<Result: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> Result
    ) async throws -> Result {
        try await withThrowingTaskGroup(of: Result.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw RestoreTimedOut()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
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
        let connection: any HostConnection
        switch configuration.connection {
        case .https(let address): connection = environment.hostService.connection(for: configuration, address: address)
        case .relay(let relay): connection = environment.hostService.connection(for: configuration, relay: relay)
        case .tailscaleSSH, .openSSH: return nil
        }
        let record = environment.recordHostIdentity
        let hostID = configuration.id
        // 已記下的身分每次握手都驗;還沒記下的(舊版存的主機)在第一次看到時記下。
        // 診斷:relay 的連線已在建立時帶 context(中繼傳輸也要用同一個);HTTPS 在這裡接上。
        if case .https = configuration.connection {
            (connection as? HTTPSHostConnection)?.attachDiagnostics(environment.eventContext(configuration.id.uuidString, .https))
        }
        (connection as? HTTPSHostConnection)?.identityPinning.configure(
            pin: configuration.needsReconfirmation ? nil : configuration.hostIdentityPin,
            onRemember: { fingerprint in Task { @MainActor in record(fingerprint, hostID) } })
        environment.traffic.wire(connection, hostID: configuration.id)
        // 關鍵請求的耗時(#689):出口建立連線時讀,與 SSH 連線相同。
        (connection as? HTTPSHostConnection)?.attachTimings(environment.operationTimings())
        connections[configuration.id] = connection
        openedAt[configuration.id] = .now
        return connection
    }

    func capabilities(for configuration: HostConfiguration) -> HostCapabilities {
        guard let connection = connection(for: configuration) else { return SSHHostAdapter.blocked(configuration, consent: environment.consent) }
        let channel = UnsupportedHostChannel()
        let https = underlyingHostServiceConnection(connection)
        let derived = ServiceDerivedCapabilities(connection: connection, hostName: configuration.name)
        return HostCapabilities(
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
            // 主機主題經主機服務(#757);HTTPS 沒有通道,其餘主機設定仍不提供。
            hostTheme: https.map { .available(HostServiceTheme(connection: $0)) } ?? .unavailable(.connectionLacksSupport),
            // 註記、Agent 偵測與模型目錄經主機服務(#783)。
            youShouldKnow: https.map { .available(HostServiceYouShouldKnow(connection: $0)) } ?? .unavailable(.connectionLacksSupport),
            agentDetector: https.map { .available($0) } ?? .unavailable(.connectionLacksSupport),
            modelCatalog: https.map { .available(HostServiceModelCatalogReader(connection: $0)) } ?? .unavailable(.connectionLacksSupport),
            consent: environment.consent)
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

    /// 先刪推播配對再撤銷權杖(主機離線時權杖留在主機上,可在主機上撤銷);臨時連線用讀出的權杖。
    @discardableResult
    func cleanUpAfterRemoval(_ removal: HostRemoval) -> Task<DeviceKeyLeftBehind?, Never>? {
        if case .relay(let relay) = removal.configuration.connection { return cleanUpRelay(removal, relay: relay) }
        guard case .https(let address) = removal.configuration.connection, let deviceToken = removal.deviceToken else { return nil }
        let host = removal.configuration
        let pairing = environment.hostService.pairing
        let recorder = environment.traffic.recorder(for: host.id)
        let failed = environment.removalRevocationFailed
        let hostID = host.id
        guard let pushService = environment.pushService, pushService.store.keyHash(forHost: host.id.uuidString) != nil,
            let connection = environment.hostService.makeConnection(address, { deviceToken }) as? HTTPSHostConnection
        else {
            let task = environment.hostService.revokeWithoutWaiting(deviceToken, at: address, traffic: recorder)
            Task { @MainActor in if await task.value == false { failed(hostID) } }
            return nil
        }
        connection.attachTraffic(recorder)
        pushService.forget(hostID: host.id.uuidString, installer: pushService.hostServiceInstaller(connection: connection)) {
            await connection.disconnect()
            do { try await pairing.revoke(address: address, deviceToken: deviceToken, traffic: recorder) } catch {
                await MainActor.run { failed(hostID) }
            }
        }
        return nil
    }
}

extension HTTPSHostAdapter {
    /// 刪除中繼主機(#1216):不等待地依序做——主機上的推播配對(`push.remove`)、這支裝置的權杖(`device.revoke_self`),
    /// 這兩步要經中繼連線,所以放在後台中繼配對撤銷之前;最後撤銷後台配對。任何一步失敗都不擋刪除。
    /// 沒有後台工作階段(沒登入後台的組合)沒有憑證可撤銷:略過並記診斷。
    /// 刪除某一組連線方式(#1269):HTTPS 請主機撤銷權杖;中繼撤銷後台配對與這支裝置的權杖(不碰主機上的推播配對:它屬於整台主機)。
    func revokeDeviceToken(of configuration: HostConfiguration, secret: HostSecret?, deviceToken: String) -> Task<Bool, Never>? {
        switch configuration.connection {
        case .https(let address):
            return environment.hostService.revokeWithoutWaiting(
                deviceToken, at: address, traffic: environment.traffic.recorder(for: configuration.id))
        case .relay(let relay):
            cleanUpRelay(
                HostRemoval(configuration: configuration, secret: nil, deviceToken: deviceToken, restoresDeviceKey: false),
                relay: relay, removesPush: false)
            return nil
        case .tailscaleSSH, .openSSH: return nil
        }
    }

    @discardableResult
    private func cleanUpRelay(_ removal: HostRemoval, relay: RelayAddress, removesPush: Bool = true) -> Task<DeviceKeyLeftBehind?, Never>? {
        let host = removal.configuration
        let access = environment.hostService
        let report = environment.relayRemovalReport
        let hostID = host.id
        guard let runtime = access.relayRuntime else {
            report(hostID, .skippedSignedOut)
            return nil
        }
        let cleanup = RelayRemovalCleanup(
            revoke: { try await runtime.session.revoke(keyHash: $0) }, pending: access.pendingRelayRevocations,
            report: { outcome in Task { @MainActor in report(hostID, outcome) } })
        let recorder = environment.traffic.recorder(for: hostID)
        var hostSteps: (@Sendable () async -> Void)?
        if let deviceToken = removal.deviceToken,
            let connection = access.makeRelayConnection?(relay, { deviceToken }) as? HTTPSHostConnection
        {
            connection.attachTraffic(recorder)
            let pushService = environment.pushService
            let pushRemoval = (removesPush ? pushService : nil).flatMap { service in
                service.store.keyHash(forHost: hostID.uuidString) != nil
                    ? service.forget(hostID: hostID.uuidString, installer: service.hostServiceInstaller(connection: connection)) : nil
            }
            hostSteps = {
                await pushRemoval?.value
                _ = try? await HostServiceDeviceRevokeSelf(connection: connection).revoke()
                await connection.disconnect()
            }
        }
        Task { await cleanup.run(keyHash: relay.keyHash, hostSteps: hostSteps) }
        return nil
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

    init(
        channel: any HostChannel, files: any HostFileFetching, consent: any HostWriteConsentStore,
        hostServiceTransport: (any HostServiceTransport)? = nil
    ) {
        demoChannel = channel
        demoFiles = files
        self.consent = consent
        self.hostServiceTransport = hostServiceTransport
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
        hostServiceConnection = connection
        return viaHostService(channel: demoChannel, connection: connection)
    }

    /// 示範主機(Studio Mac、Build Box):各自的通道;有主機服務傳輸時一樣經協定。
    func companionCapabilities(channel: any HostChannel, hostService: (any HostServiceTransport)? = nil) -> HostCapabilities {
        guard let hostService else {
            return ChannelCapabilities.make(
                channel: channel, connection: Self.noTransport, hostName: nil, consent: consent
            ).markingDemo()
        }
        return viaHostService(channel: channel, connection: HTTPSHostConnection(transport: hostService, deviceToken: { "demo-device-token" }))
    }

    /// 列表、事件、聊天、Pane 終端機、取檔、上傳、git、主題、session 狀態、slash 清單與推播外掛都經主機服務協定
    /// (#775、#783);通道只留登入 Shell。新增聊天的資料夾也經主機服務的 `directory.list` 瀏覽。
    private func viaHostService(channel: any HostChannel, connection: HTTPSHostConnection) -> HostCapabilities {
        let backed = HostServiceBackedCapabilities(
            files: connection, uploads: connection, git: connection, theme: HostServiceTheme(connection: connection))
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
