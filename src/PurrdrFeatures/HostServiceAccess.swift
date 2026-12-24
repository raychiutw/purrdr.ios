import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import Security
import Synchronization
import PurrdrNotificationContent

/// 沒有互斥的閘門:單元測試與沒有憑證模組的組合用(撥號一律放行)。
package struct OpenDialGate: DialGating {
    package init() {}
    public func permit(_ ref: ConnectionRef) async throws {}
}

/// 一組連線方式的裝置權杖來源(#1383):傳輸層取權杖的**唯一**入口。
/// `token()` 先過撥號閘門(退役舊權杖持有租約時等到釋放)再讀權杖庫;`peek()` 不過閘門,給只想看一眼權杖的替身(UI 測試的唯讀判斷)用。
public struct DeviceTokenSource: Sendable {
    package let ref: ConnectionRef
    private let gate: any DialGating
    private let tokens: any DeviceTokenStore

    package init(ref: ConnectionRef, gate: any DialGating, tokens: any DeviceTokenStore) {
        self.ref = ref
        self.gate = gate
        self.tokens = tokens
    }

    /// 撤銷用的臨時連線:token 已知、不過閘門(撤銷連線不被自己造成的租約擋住)。
    package static func fixed(_ token: String, ref: ConnectionRef) -> DeviceTokenSource {
        let store = InMemoryDeviceTokenStore()
        try? store.setDeviceToken(token, for: ref.slot.host, connection: ref.slot.connection)
        return DeviceTokenSource(ref: ref, gate: OpenDialGate(), tokens: store)
    }

    public func token() async throws -> String? {
        try await permit()
        return try peek()
    }

    /// 只問閘門(SSH 橋接的權杖由 `SSHHostServiceDeviceToken` 自己讀寫,先過閘門再交給它)。
    package func permit() async throws { try await gate.permit(ref) }

    public func peek() throws -> String? { try tokens.deviceToken(for: ref.slot.host, connection: ref.slot.connection) }
}

/// HTTPS 主機(主機服務，ADR-0010)要用的東西：裝置權杖、連線配對與主機連線的建立方式。
public struct HostServiceAccess {
    public let tokens: any DeviceTokenStore
    public let pairing: HostServicePairing
    /// 顯示在主機裝置列表的名稱。
    public let deviceName: String
    /// 依位址與權杖來源建立主機連線(權杖在撥號時才讀)。
    public let makeConnection: @MainActor (HostServiceAddress, DeviceTokenSource) -> any HostConnection
    /// 依主機 id、中繼設定與權杖來源建立中繼模式的主機連線(#979);`nil`(UI 測試、舊測試)時中繼主機一律以 `unsupported` 失敗,不連網路。
    public let makeRelayConnection: (@MainActor (RelayAddress, DeviceTokenSource) -> any HostConnection)?
    /// 取代 SSH 主機經橋接連主機服務的連線(測試替身用);`nil` 用真的 SSH 橋接。
    public let makeBridgeConnection: (@MainActor (SSHBridgeTarget, any HostChannel) -> any HostConnection)?
    /// 唯一的撥號閘門(#1383):三種傳輸取憑證前都先問它。由 composition root 的憑證模組給;預設放行(沒有模組的組合與測試)。
    package let gate: any DialGating
    /// 純中繼配對的連線端(#1045);沒有中繼執行設定(UI 測試)時 `nil`。
    public let relayPairingClient: RelayPairingClient?
    /// 中繼模式的執行設定;沒有時中繼主機不能連線。
    public let relayRuntime: RelayRuntime?
    /// UI 測試的假中繼(#1098):中繼配對走 `RelayUITestingFakes`,不連網路;正式 app 恆為 `false`。
    package let usesRelayFakes: Bool
    /// 這台裝置在各中繼主機上的 app 金鑰(配對時存、刪除主機時清);沒有中繼執行設定時放記憶體。
    public let relayAppKeys: any RelayAppKeyStore
    /// app 版本:握手(`hello.app_version`)帶給主機服務,SSH 橋接與 HTTPS 一樣;沒帶的連線只收到舊版認得的錯誤碼(#783)。
    public let appVersion: String?
    /// 開始等新裝置核准時通知(每次等待一次);只有 UI 測試替身用它決定何時核准,正式 app 是空的。
    package var approvalWaitStarted: @Sendable () -> Void = {}

    /// `package`:App module 看不到會帶閘門的建構式,只能經 `.system`／`.uiTesting` 取沒有閘門的基底、再由 `ConnectionCredentials.assemble` 成對換上(#1383)。
    package init(
        tokens: any DeviceTokenStore = InMemoryDeviceTokenStore(), pairing: HostServicePairing = HostServicePairing(),
        deviceName: String = "iPhone",
        makeConnection: @escaping @MainActor (HostServiceAddress, DeviceTokenSource) -> any HostConnection = { address, source in
            HTTPSHostConnection(address: address, deviceToken: { try await source.token() })
        },
        makeBridgeConnection: (@MainActor (SSHBridgeTarget, any HostChannel) -> any HostConnection)? = nil,
        makeRelayConnection: (@MainActor (RelayAddress, DeviceTokenSource) -> any HostConnection)? = nil,
        relayPairingClient: RelayPairingClient? = nil, relayRuntime: RelayRuntime? = nil,
        appVersion: String? = nil, usesRelayFakes: Bool = false, relayAppKeys: (any RelayAppKeyStore)? = nil,
        gate: any DialGating
    ) {
        self.gate = gate
        self.relayAppKeys = relayAppKeys ?? relayRuntime?.appKeys ?? InMemoryRelayAppKeyStore()
        self.usesRelayFakes = usesRelayFakes
        self.relayRuntime = relayRuntime
        self.relayPairingClient = relayPairingClient
        self.makeRelayConnection = makeRelayConnection
        self.appVersion = appVersion
        self.tokens = tokens
        self.pairing = pairing
        self.deviceName = deviceName
        self.makeConnection = makeConnection
        self.makeBridgeConnection = makeBridgeConnection
    }

    /// 換上憑證模組的撥號閘門(composition root 先用沒有閘門的存取建好憑證模組——撤銷連線本來就不過閘門——再換上它)。
    @MainActor
    package func gated(by credentials: ConnectionCredentials) -> HostServiceAccess {
        var gated = HostServiceAccess(
            tokens: tokens, pairing: pairing, deviceName: deviceName, makeConnection: makeConnection, makeBridgeConnection: makeBridgeConnection,
            makeRelayConnection: makeRelayConnection, relayPairingClient: relayPairingClient, relayRuntime: relayRuntime,
            appVersion: appVersion, usesRelayFakes: usesRelayFakes, relayAppKeys: relayAppKeys, gate: credentials.gate)
        gated.approvalWaitStarted = approvalWaitStarted
        return gated
    }

    /// 這一組連線方式的權杖來源(過這個存取的撥號閘門)。
    package func tokenSource(for ref: ConnectionRef) -> DeviceTokenSource { DeviceTokenSource(ref: ref, gate: gate, tokens: tokens) }

    /// 不等待地請主機服務撤銷這個權杖(失敗也不影響：主機離線時可在主機上撤銷)。
    /// 回傳的 Task 結果是有沒有撤銷成功(呼叫端要標記殘留時才看)。
    @discardableResult
    func revokeWithoutWaiting(_ deviceToken: String, at address: HostServiceAddress, traffic: TrafficRecording? = nil) -> Task<Bool, Never> {
        let pairing = pairing
        return Task {
            do { try await pairing.revoke(address: address, deviceToken: deviceToken, traffic: traffic); return true } catch { return false }
        }
    }

    /// 已存的 HTTPS 主機的連線。
    @MainActor
    func connection(for slot: ConnectionSlot, address: HostServiceAddress) -> any HostConnection {
        makeConnection(address, tokenSource(for: ConnectionRef(slot: slot, method: .https)))
    }

    /// 已存的中繼主機的連線:同一份主機服務協定與裝置權杖,傳輸換成中繼(#979)。
    @MainActor
    func connection(for slot: ConnectionSlot, relay: RelayAddress) -> any HostConnection {
        guard let makeRelayConnection else { return FailingHostConnection(error: HostServiceError.unsupported("relay")) }
        return makeRelayConnection(relay, tokenSource(for: ConnectionRef(slot: slot, method: .relay)))
    }
}

/// 中繼模式在正式 app 的執行設定(#979、purrdr.host#ADR-0032):這台裝置的 app 金鑰存放與中繼連線器。不經後台、不需要會員。
/// 沒建立時(UI 測試、舊組合)中繼主機以 `unsupported` 失敗,不連網路。
public struct RelayRuntime: Sendable {
    public var appKeys: any RelayAppKeyStore
    public var connecting: any RelayWireConnecting
    /// 主機標註中繼需要更新(舊版主機服務才會帶,purrdr.ios#1312);組合根據此提示並在有權杖時自動更新。
    public var onUpdateRequired: (@Sendable () -> Void)?
    /// 中繼模式的診斷出口(#1211):連線、握手、接回各階段;`nil` 時不記。
    public var diagnostics: DiagnosticEvents?

    public init(
        appKeys: any RelayAppKeyStore, connecting: any RelayWireConnecting = URLSessionRelayWireConnecting(),
        onUpdateRequired: (@Sendable () -> Void)? = nil, diagnostics: DiagnosticEvents? = nil
    ) {
        self.onUpdateRequired = onUpdateRequired
        self.diagnostics = diagnostics
        self.appKeys = appKeys
        self.connecting = connecting
    }

    /// 給 `HostServiceAccess(makeRelayConnection:)`:`HTTPSHostConnection` 加上中繼傳輸(同一份主機服務協定)。
    /// 第一個參數是主機 id:app 金鑰依主機存放,連線時才讀。
    /// 呼叫時給的 `gate`(#1383):取憑證前先問它,退役持有租約時等到釋放;撤銷連線自己不給,不被擋。
    public func connectionFactory(
        appVersion: String?, deviceName: String? = nil
    ) -> @MainActor (RelayAddress, DeviceTokenSource) -> any HostConnection {
        let runtime = self
        return { address, source in
            let hostID = source.ref.slot.host
            // 診斷以房間 id 當主機識別(只換成匿名序號,不寫進記錄)。
            let context = runtime.diagnostics.map { RelayConnectionLog.context($0, host: address.keyHash) }
            let credentials = StoredRelayCredentials(
                hostID: hostID, address: address, appKeys: runtime.appKeys, source: source)
            return HTTPSHostConnection(
                transport: RelayHostServiceTransport(
                    hostPublicKey: address.hostPublicKeyData, credentials: credentials, connecting: runtime.connecting, diagnostics: context),
                deviceToken: { try source.peek() }, appVersion: appVersion, deviceName: deviceName, relayDiagnostics: context)
        }
    }

    /// 純中繼配對的連線端(#1045):用 QR 的配對用 app 金鑰連線,不需要憑證來源。
    public func pairingClient() -> RelayPairingClient {
        RelayPairingClient(connecting: connecting)
    }
}

/// 連線時才取憑證:中繼服務網址取自這台主機配對時記下的設定,app 金鑰讀 Keychain(讀取可能失敗)。
/// 舊設定沒有網址、或這支手機沒有這台主機的 app 金鑰,都是 `RelayEndpointError.notConfigured`(要重新設定中繼)。
struct StoredRelayCredentials: RelayCredentialProviding {
    let hostID: UUID
    let address: RelayAddress
    let appKeys: any RelayAppKeyStore
    let source: DeviceTokenSource

    func credential() async throws -> RelayCredential {
        // 唯一的撥號閘門(#1383):撥號(聊天、設定頁、備援、預撥、重連)取憑證前先問閘門;退役舊權杖期間會等到釋放。
        // 要不要互斥、鍵是什麼由 adapter 宣告,這裡不知道。(裝置權杖的 `deviceToken` 不再過一次閘門:同一次撥號只問一次。)
        try await source.permit()
        guard let url = address.webSocketURL, let appKey = try appKeys.appKey(for: hostID), !appKey.isEmpty else {
            throw RelayEndpointError.notConfigured
        }
        return RelayCredential(url: url, room: address.keyHash, appKey: appKey)
    }
}

/// 裝置權杖存 Keychain:每台主機每組連線方式一個 generic password 項目(#1268),與主機設定、SSH 祕密分開。
/// 舊式識別(`ConnectionID.legacy`,每台主機的第一組)的 account 仍是主機 id,所以 0.59 以前存的項目不必搬、舊版 app 照讀;
/// 其他組的 account 是 `<主機 id>:<連線識別>`。
/// 可存取等級「解鎖時、僅此裝置」,不經 iCloud 同步(GLOSSARY「裝置權杖」)。
public struct KeychainDeviceTokenStore: DeviceTokenStore {
    private let keychain: any KeychainAPI
    private let service: String

    public init(keychain: any KeychainAPI = SystemKeychain(), service: String = AppIdentity.current.keychainService("device-token")) {
        self.keychain = keychain
        self.service = service
    }

    public func deviceToken(for host: UUID, connection: ConnectionID) throws -> String? {
        var query = itemQuery(host, connection)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        let (status, result) = keychain.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func setDeviceToken(_ token: String?, for host: UUID, connection: ConnectionID) throws {
        guard let token else {
            let status = keychain.delete(itemQuery(host, connection))
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = Data(token.utf8)
        var attributes = itemQuery(host, connection)
        attributes[kSecValueData as String] = data
        // 可存取等級只能在新增項目時設定。
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attributes[kSecAttrLabel as String] = "Purrdr device token"
        let status = keychain.add(attributes)
        if status == errSecDuplicateItem {
            let updated = keychain.update(itemQuery(host, connection), [kSecValueData as String: data])
            guard updated == errSecSuccess else { throw KeychainError(status: updated) }
            return
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func itemQuery(_ host: UUID, _ connection: ConnectionID) -> [String: Any] {
        let account = connection == .legacy(for: host) ? host.uuidString : "\(host.uuidString):\(connection.rawValue.uuidString)"
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

/// HTTPS 主機沒有主機通道：只有 SSH 才有的功能(登入 Shell、檔案、推播外掛、主題…)一律以 `unsupported` 失敗，不連網路。
struct UnsupportedHostChannel: HostChannel {
    func execute(_ command: String) async throws -> any ExecSession {
        throw HostServiceError.unsupported("ssh")
    }

    func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        throw HostServiceError.unsupported("ssh")
    }
}

extension HostServiceAccess {
    /// 正式 app:權杖存 Keychain,連線經 `URLSession`(系統 TLS)。
    /// - Parameter diagnostics: 連線診斷(#689):Console category `https`;沒有就不記。
    /// - Parameter relay: 中繼模式的執行設定(app 金鑰存放與連線器);`nil` 時中繼主機以 `unsupported` 失敗。
    public static func system(
        deviceName: String, appVersion: String?, diagnostics: DiagnosticEvents? = nil, relay: RelayRuntime? = nil
    ) -> HostServiceAccess {
        // 有 TLS 指紋的位址(主機服務自己的 TLS 監聽,ADR-0036)以 SecTrust 比對指紋;沒有指紋照舊系統 CA。
        let transport = URLSessionHostServiceTransport(pinnedSessions: SystemTLSPinnedSessions.shared, presentationProbe: SystemTLSPresentationProbe())
        return HostServiceAccess(tokens: KeychainDeviceTokenStore(), pairing: HostServicePairing(http: transport), deviceName: deviceName, makeConnection: { address, source in
            HTTPSHostConnection(
                address: address, deviceToken: { try await source.token() }, transport: transport, appVersion: appVersion,
                deviceName: deviceName,
                diagnostics: diagnostics.map { HTTPSConnectionLog.events($0, host: address.hostName) })
        }, makeRelayConnection: relay?.connectionFactory(appVersion: appVersion, deviceName: deviceName),
            relayPairingClient: relay?.pairingClient(), relayRuntime: relay, appVersion: appVersion,
            // 沒有閘門的基底:composition root 隨後以 `ConnectionCredentials.assemble` 換上憑證模組的閘門。
            gate: OpenDialGate())
    }

    /// UI 測試：不連網路、權杖只在記憶體。配對碼 `K7QM-2XPA` 換得權杖、`R3AD-0NLY` 換得唯讀權杖、`OLD0-CODE` 過期、其他不對;
    /// HTTPS 主機與 SSH 主機經橋接的連線都是包住 `base`(Demo 主機的主機服務)的替身,畫面看到 Demo 的 Agent。
    /// - Parameters:
    ///   - hostServiceVersion: 連線回報的主機服務版本(UI 測試旗標 `-demoOutdatedHostService` 給舊版，#198)。
    ///     預設與 `FixedHostServiceReleases.uiTesting` 的最新版相同(不提示更新)。
    ///   - pairedHosts: 啟動時已配對好的主機。
    public static func uiTesting(
        base: any HostConnection = FailingHostConnection(error: HostServiceError.unsupported("ui-testing")),
        hostServiceVersion: String = FixedHostServiceReleases.uiTestingLatestVersion, pairedHosts: [UUID] = [],
        pairedConnections: [(UUID, ConnectionID)] = [], unreachableBridgeHosts: Set<UUID> = [],
        directory: (any DirectoryBrowsing)? = nil, relayFakes: Bool = false
    ) -> HostServiceAccess {
        let tokens = InMemoryDeviceTokenStore(tokens: Dictionary(pairedHosts.map { ($0, UITestingHostServiceConnection.token) }, uniquingKeysWith: { first, _ in first }))
        for (host, connection) in pairedConnections { try? tokens.setDeviceToken(UITestingHostServiceConnection.token, for: host, connection: connection) }
        let http = UITestingHostServiceHTTP()
        let pairing = HostServicePairing(http: http).fixingDeviceNonce(UITestingHostServiceHTTP.deviceNonce)
        // 拆成獨立的具名變數:放在三元運算式裡,Xcode 27 的 iOS 編譯器會當掉(failed to produce diagnostic);
        // 編譯器修好後可還原成三元寫法。
        var relayFake: (@MainActor (RelayAddress, DeviceTokenSource) -> any HostConnection)?
        if relayFakes {
            relayFake = { _, source in
                UITestingHostServiceConnection(
                    base: base, deviceToken: { try source.peek() }, directory: directory,
                    hostService: UITestingHostServiceState(installedVersion: hostServiceVersion))
            }
        }
        var access = HostServiceAccess(
            tokens: tokens, pairing: pairing, deviceName: "iPhone",
            makeConnection: { _, source in
                UITestingHostServiceConnection(
                    base: base, deviceToken: { try source.peek() }, directory: directory,
                    hostService: UITestingHostServiceState(installedVersion: hostServiceVersion))
            },
            // SSH 主機經橋接的主機服務也是同一個替身(#783:推播外掛安裝、資料夾、slash 都只走主機服務)。
            makeBridgeConnection: { target, _ in
                // `-demoFailover`:第一組(SSH 橋接)一律連不上,演出自動備援。
                // 要經真的撥號層失敗,連線層才會送出 `dialFailed`(備援的訊號來源);直接丟錯的替身不撥號,備援永遠收不到訊號。
                if unreachableBridgeHosts.contains(target.slot.host) {
                    return HTTPSHostConnection(transport: UITestingUnreachableTransport(), deviceToken: { UITestingHostServiceConnection.token })
                }
                var connection = UITestingHostServiceConnection(
                    base: base, deviceToken: { UITestingHostServiceConnection.token },
                    directory: directory,
                    hostService: UITestingHostServiceState(installedVersion: hostServiceVersion))
                connection.rejectsOutdatedStatus = true
                return connection
            },
            // 中繼主機(`-uiTestingRelayMode`,#1098)的連線也是同一個替身,畫面看到 Demo 的 Agent。
            makeRelayConnection: relayFake,
            usesRelayFakes: relayFakes, gate: OpenDialGate())
        access.approvalWaitStarted = { http.approvalWaitStarted() }
        return access
    }
}

/// UI 測試的配對與撤銷：照協定回應，不連網路。配對一律先待核准;主機另外給的 `hostSentCode` 是假的,畫面不該出現它。
private final class UITestingHostServiceHTTP: HostServiceHTTPSending, @unchecked Sendable {
    /// 待核准情境的配對碼(#904):查詢兩次後才被核准;其他配對碼第一次查詢就核准。
    static let pendingApprovalPairingCode = "PEND-0001"
    static let hostSentCode = "482913"
    /// 兩邊用固定亂數:app 算出的驗證碼才能寫進測試。
    static let deviceNonce = PairingNonce(bytes: Data(repeating: 0x11, count: 32))!
    static let hostNonce = PairingNonce(bytes: Data(repeating: 0x22, count: 32))!
    private let lock = NSLock()
    private var statusPolls = 0
    private var slowPairings = 0
    private var isSlow = false
    private var pollsUntilApproved = 1
    /// 這組配對碼第一次配對永遠不核准(取消鈕才一定按得到),再配對一次才核准:由事件決定,不靠時間。
    static let slowApprovalPairingCode = "PEND-0002"
    static let ownCertificateHost = "203.0.113.5"

    private static func pending(hostNonce: String?) -> HostServiceProtocol.PairApproval {
        .init(status: .pending, verificationCode: hostSentCode, expiresAt: "2099-01-01T00:00:00Z", hostNonce: hostNonce)
    }

    private static func ok(_ value: some Encodable) throws -> HostServiceHTTPResponse {
        HostServiceHTTPResponse(status: 200, body: try JSONEncoder().encode(value))
    }

    func presentedTLS(of url: URL) async -> TLSPresentation {
        guard url.host() == Self.ownCertificateHost, let key = TLSKeyFingerprint(digest: Data(repeating: 0x5A, count: 32)) else { return .trusted }
        return .untrusted(key)
    }

    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: body)
    }

    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await get(url, bearerToken: bearerToken)
    }

    func approvalWaitStarted() {
        lock.withLock {
            statusPolls = 0
        }
    }
    }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        guard url.path() == "/v1/pair/status" else { throw HostServiceError.unexpectedResponse }
        let isApproved = lock.withLock {
            statusPolls += 1
            return !isSlow && statusPolls >= pollsUntilApproved
        }
        return try Self.ok(isApproved ? .init(status: .approved) : Self.pending(hostNonce: nil))
    }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        if url.path() == "/v1/revoke" { return HostServiceHTTPResponse(status: 204, body: Data()) }
        if url.path() == "/v1/pair/reveal" { return try Self.ok(Self.pending(hostNonce: nil)) }
        let code = body.flatMap { try? JSONDecoder().decode(HostServiceProtocol.PairRequest.self, from: $0) }?.pairingCode.uppercased()
        switch code {
        case "K7QM-2XPA", Self.pendingApprovalPairingCode, Self.slowApprovalPairingCode, UITestingHostServiceConnection.readOnlyPairingCode:
            let readOnly = code == UITestingHostServiceConnection.readOnlyPairingCode
            lock.withLock {
                statusPolls = 0
                pollsUntilApproved = code == Self.pendingApprovalPairingCode || code == Self.slowApprovalPairingCode ? 2 : 1
                if code == Self.slowApprovalPairingCode { slowPairings += 1 }
                isSlow = code == Self.slowApprovalPairingCode && slowPairings == 1
            }
            return try Self.ok(HostServiceProtocol.PairResponse(
                deviceId: "ui-testing", deviceToken: readOnly ? UITestingHostServiceConnection.readOnlyToken : UITestingHostServiceConnection.token,
                readOnly: readOnly, approval: Self.pending(hostNonce: Self.hostNonce.hex)))
        case "OLD0-CODE":
            return try Self.error(.pairingCodeExpired)
        default:
            return try Self.error(.pairingCodeInvalid)
        }
    }

    private static func error(_ code: HostServiceProtocol.ErrorCode) throws -> HostServiceHTTPResponse {
        let message = HostServiceProtocol.ServerMessage.errorMessage(.init(code: code, message: code.rawValue))
        return HostServiceHTTPResponse(status: 401, body: try JSONEncoder().encode(message))
    }
}

/// UI 測試的 HTTPS 主機連線：轉給 Demo 主機;唯讀權杖時像主機服務一樣回報唯讀並拒絕寫入類操作。
private struct UITestingHostServiceConnection: ForwardingHostConnection {
    static let token = "ui-testing-token"
    static let readOnlyPairingCode = "R3AD-0NLY"
    static let readOnlyToken = "ui-testing-read-only-token"

    let base: any HostConnection
    let deviceToken: @Sendable () throws -> String?
    /// 檔案頁與資料夾瀏覽的資料夾內容(Demo 的主機服務);沒給時這條連線不能列資料夾。
    let directory: (any DirectoryBrowsing)?
    let hostService: UITestingHostServiceState
    /// 主機端的 Send When Done 佇列(#305):在記憶體裡。
    let sendWhenDoneState = UITestingSendWhenDoneHost()
    /// SSH 橋接的替身:主機服務太舊時讀狀態與真橋接一樣丟「太舊」(主機頁出現安裝或更新入口,A1)。
    var rejectsOutdatedStatus = false

    func hostServiceVersion() async throws -> String? { hostService.installedVersion }

    func homeDirectory() async throws -> String? { try await directory?.homeDirectory() }

    func isReadOnlyDevice() async throws -> Bool {
        try deviceToken() == Self.readOnlyToken
    }

    /// 寫入類操作(schema 的 `x-write`)在唯讀權杖下與主機服務一樣被拒絕。
    fileprivate func requireWritable() async throws {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
    }

    func sendKeys(paneID: String, keys: [String], expecting: SendExpectation) async throws {
        try await requireWritable()
        try await base.sendKeys(paneID: paneID, keys: keys, expecting: expecting)
    }

    func sendText(paneID: String, text: String, expecting: SendExpectation) async throws {
        try await requireWritable()
        try await base.sendText(paneID: paneID, text: text, expecting: expecting)
    }

    func sendPrompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        try await requireWritable()
        return try await base.sendPrompt(target: target, text: text, wait: wait, expecting: expecting)
    }

    func renameWorkspace(_ workspaceID: String, to label: String) async throws {
        try await requireWritable()
        try await base.renameWorkspace(workspaceID, to: label)
    }

    func renameTab(_ tabID: String, to label: String) async throws {
        try await requireWritable()
        try await base.renameTab(tabID, to: label)
    }

    func closeTab(_ tabID: String) async throws {
        try await requireWritable()
        try await base.closeTab(tabID)
    }

    func closeWorkspace(_ workspaceID: String) async throws {
        try await requireWritable()
        try await base.closeWorkspace(workspaceID)
    }

    func createWorktree(from workspaceID: String, branch: String) async throws -> CreatedWorkspace {
        try await requireWritable()
        return try await base.createWorktree(from: workspaceID, branch: branch)
    }

    func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace {
        try await requireWritable()
        return try await base.createWorkspace(cwd: cwd, label: label)
    }

    func createTab(in workspaceID: String, label: String?) async throws -> CreatedTab {
        try await requireWritable()
        return try await base.createTab(in: workspaceID, label: label)
    }

    func startAgent(_ request: AgentStartRequest) async throws -> Bool {
        try await requireWritable()
        return try await base.startAgent(request)
    }
}

extension UITestingHostServiceConnection: HostRelayStatusReading {
    func relayStatus() async throws -> HostRelayStatus {
        HostRelayStatus(
            connectedApps: 1, usage: RelayUsage(date: RelayUsage.utcDateString(for: Date()), messagesReceived: 1_200, messagesSent: 800))
    }
}

/// UI 測試的資料夾上傳:與主機服務一樣,唯讀權杖被拒;其餘交給底層連線(Demo 的主機服務)。
extension UITestingHostServiceConnection: FolderUploading {
    func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
        try await requireWritable()
        guard let uploader = base as? any FolderUploading else { throw HostServiceError.unsupported("folder.upload") }
        return try await uploader.uploadToFolder(upload, payload: payload)
    }
}

extension UITestingHostServiceConnection: DirectoryBrowsing {
    func listDirectory(path: String) async throws -> HostServiceProtocol.DirectoryListResult {
        guard let directory else { throw HostServiceError.unsupported("directory.list") }
        return try await directory.listDirectory(path: path)
    }

    func listDirectory(path: String, includeFiles: Bool) async throws -> HostServiceProtocol.DirectoryListResult {
        guard let directory else { throw HostServiceError.unsupported("directory.list") }
        return try await directory.listDirectory(path: path, includeFiles: includeFiles)
    }
}

/// UI 測試的 Send When Done(#305):佇列在記憶體,不會自己送出;唯讀權杖停用。
extension UITestingHostServiceConnection: SendWhenDoneHosting {
    func sendWhenDoneAvailability() async -> SendWhenDoneAvailability {
        (try? await isReadOnlyDevice()) == true ? .readOnlyDevice : .available
    }

    func sendWhenDoneQueues() async throws -> [SendWhenDoneQueue] { await sendWhenDoneState.queues() }

    func sendWhenDoneAdd(paneID: String, text: String, expectedSession: String) async throws -> String {
        try await sendWhenDoneState.add(paneID: paneID, text: text, expectedSession: expectedSession)
    }

    func sendWhenDoneRemove(paneID: String, itemID: String) async throws {
        try await sendWhenDoneState.remove(paneID: paneID, itemID: itemID)
    }

    func sendWhenDoneReorder(paneID: String, itemIDs: [String]) async throws {
        try await sendWhenDoneState.reorder(paneID: paneID, itemIDs: itemIDs)
    }

    func sendWhenDoneChanges() async throws -> AsyncThrowingStream<SendWhenDoneChange, any Error> {
        await sendWhenDoneState.changes()
    }
}

/// UI 測試的主機端佇列:記憶體裡的佇列,每次變動推給訂閱者(同主機服務的 `queue.changed`)。
actor UITestingSendWhenDoneHost {
    private var queueByPane: [String: SendWhenDoneQueue] = [:]
    private var observers: [AsyncThrowingStream<SendWhenDoneChange, any Error>.Continuation] = []
    private var nextItem = 0

    func queues() -> [SendWhenDoneQueue] { Array(queueByPane.values) }

    func add(paneID: String, text: String, expectedSession: String) throws -> String {
        nextItem += 1
        let item = SendWhenDoneItem(id: "ui-q\(nextItem)", text: text, expectedSession: expectedSession)
        var queue = queueByPane[paneID] ?? SendWhenDoneQueue(paneID: paneID, items: [])
        queue.items.append(item)
        publish(queue)
        return item.id
    }

    func remove(paneID: String, itemID: String) throws {
        guard var queue = queueByPane[paneID], queue.items.contains(where: { $0.id == itemID }) else {
            throw HostServiceError.queueItemUnknown
        }
        queue.items.removeAll { $0.id == itemID }
        publish(queue)
    }

    /// 與主機服務相同:識別碼必須恰好是目前佇列的所有識別碼。
    func reorder(paneID: String, itemIDs: [String]) throws {
        guard var queue = queueByPane[paneID], Set(queue.items.map(\.id)) == Set(itemIDs), queue.items.count == itemIDs.count else {
            throw HostServiceError.queueItemUnknown
        }
        queue.items = itemIDs.compactMap { id in queue.items.first { $0.id == id } }
        publish(queue)
    }

    func changes() -> AsyncThrowingStream<SendWhenDoneChange, any Error> {
        let (stream, continuation) = AsyncThrowingStream<SendWhenDoneChange, any Error>.makeStream()
        observers.append(continuation)
        return stream
    }

    private func publish(_ queue: SendWhenDoneQueue) {
        queueByPane[queue.paneID] = queue
        for observer in observers { observer.yield(SendWhenDoneChange(queue: queue)) }
    }
}

/// 只認 `HTTPSHostConnection` 的能力(方案用量、Agent 偵測、Agent 請求、註記、模型目錄…)接到 Demo 的主機服務,
/// 已存主機也看得到 Demo 的內容。還沒配對、唯讀權杖與回報的主機服務太舊時不交出(那些情境與真主機一樣不能用)。
extension UITestingHostServiceConnection: HostServiceConnectionWrapping {
    var wrappedHostServiceConnection: HTTPSHostConnection? {
        guard let token = try? deviceToken(), token != Self.readOnlyToken,
            HostServiceRequirement.isSatisfied(by: hostService.installedVersion)
        else { return nil }
        return base as? HTTPSHostConnection
    }
}

/// UI 測試的 Agent 請求(核准卡、提問卡):Demo 的結構化請求在 HTTPS 情境也出現;唯讀權杖照主機服務的規則回報唯讀、答不了。
/// 權杖在每次呼叫時才讀(配對先於存檔,但這條連線可能在權杖寫入之前就被組出來)。
extension UITestingHostServiceConnection: AgentRequestHostProviding {
    var agentRequestHost: (any AgentRequestHosting)? {
        // 請求能不能用看主機宣告的能力(`welcome.features`),不看回報的版本:`-demoOutdatedHostService` 的主機仍有核准卡。
        guard let https = base as? HTTPSHostConnection else { return nil }
        return UITestingAgentRequestHost(base: https, deviceToken: deviceToken)
    }
}

private struct UITestingAgentRequestHost: AgentRequestHosting {
    let base: HTTPSHostConnection
    let deviceToken: @Sendable () throws -> String?

    private func requireToken() throws -> String {
        guard let token = try deviceToken() else { throw HostServiceError.unreachable }
        return token
    }

    func isReadOnlyDevice() async throws -> Bool { try requireToken() == UITestingHostServiceConnection.readOnlyToken }
    func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { await base.hostAdvertises(feature) }
    func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
        _ = try requireToken()
        return try await base.subscribeToAgentRequests()
    }
    func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
        return try await base.answerPermission(agentRequestID: agentRequestID, choice: choice)
    }
    func answerQuestion(
        agentRequestID: String, action: HostServiceProtocol.QuestionAction,
        answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
    ) async throws -> HostServiceProtocol.QuestionAnswerResult {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
        return try await base.answerQuestion(agentRequestID: agentRequestID, action: action, answers: answers, note: note)
    }
}

/// UI 測試的推播外掛安裝:與真主機同一條 `push.*`(#783),由 Demo 主機的主機服務在記憶體回應。
extension UITestingHostServiceConnection: PushPluginInstallerProviding {
    func pushPluginInstallers() -> (@Sendable (PushDeviceID) -> any PushPluginInstalling)? {
        (base as? HTTPSHostConnection)?.pushPluginInstallers()
    }
}

/// UI 測試的主機服務管理(#290):有新版 `latestVersion`;立即更新後重新連線就是新版。唯讀權杖的寫入被拒。
extension UITestingHostServiceConnection: HostServiceManaging {
    func hostServiceUpdateStatus() async throws -> HostServiceUpdateStatus {
        if rejectsOutdatedStatus, !HostServiceRequirement.isSatisfied(by: hostService.installedVersion) {
            throw HostServiceBridgeError.updateRequired
        }
        return hostService.status
    }

    func updateHostService() async throws -> HostServiceUpdateStart {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
        let status = hostService.status
        guard status.updateAvailable else { return .upToDate(version: status.installedVersion) }
        return .started(from: status.installedVersion, to: UITestingHostServiceState.latestVersion)
    }

    func setHostServiceAutoUpdate(_ enabled: Bool) async throws -> Bool {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
        return hostService.setAutoUpdate(enabled)
    }

    func reconnectForHostServiceVersion() async throws -> String? {
        hostService.finishUpdate()
    }
}

/// UI 測試主機服務的版本、自動更新開關與撤銷過的裝置(每台主機一份)。
final class UITestingHostServiceState: Sendable {
    static let latest = HostServiceVersion(1, 0, 1)  // 比 UI 測試預設安裝的版本(`FixedHostServiceReleases.uiTestingLatestVersion`,1.0.0)新，主機頁才有更新鈕
    static var latestVersion: String { latest.description }

    private let state: Mutex<(installed: String, autoUpdate: Bool)>
    private let revokedDevices = Mutex<Set<String>>([])
    /// Claude Code hook 是否已裝(#784):預設已裝。
    let hookActive = Mutex<Bool>(true)
    /// Antigravity 手機核准是否已開(#970):預設未開。

    init(installedVersion: String) {
        state = Mutex((installedVersion, true))
    }

    var revoked: Set<String> { revokedDevices.withLock { $0 } }

    func revoke(_ id: String) {
        revokedDevices.withLock { _ = $0.insert(id) }
    }

    var installedVersion: String { state.withLock { $0.installed } }

    var status: HostServiceUpdateStatus {
        state.withLock { current in
            let available = HostServiceVersion(current.installed).map { $0 < Self.latest } ?? false
            return HostServiceUpdateStatus(
                installedVersion: current.installed, latestVersion: Self.latestVersion, updateAvailable: available,
                autoUpdate: current.autoUpdate,
                lastUpdate: HostServiceLastUpdate(checkedAtText: "2026-11-20T08:00:00Z", result: "up to date"))
        }
    }

    func setAutoUpdate(_ enabled: Bool) -> Bool {
        state.withLock {
            $0.autoUpdate = enabled
            return enabled
        }
    }

    /// 立即更新後重新連線：換成新版。
    func finishUpdate() -> String {
        state.withLock {
            $0.installed = Self.latestVersion
            return $0.installed
        }
    }
}

/// UI 測試的已配對裝置(#291):這支 iPhone、唯讀的 iPad、從未連線的舊 iPhone 與正在連線的測試版;清除後從列表拿掉，唯讀權杖的撤銷被拒。
extension UITestingHostServiceConnection: PairedDevicesManaging {
    func pairedDevices() async throws -> [PairedDeviceRecord] {
        let revoked = hostService.revoked
        let thisDevice = PairedDeviceRecord(
            id: "ui-testing", name: "iPhone 17 · Purrdr", isReadOnly: try await isReadOnlyDevice(),
            pairedAt: Date(timeIntervalSince1970: 1_793_521_800), isCurrentDevice: true, connectedTransports: [.https],
            lastConnection: .at(Date(timeIntervalSince1970: 1_794_312_005)), authorizedTransport: .https)
        let otherDevice = PairedDeviceRecord(
            id: "ui-testing-ipad", name: "iPad Pro 13-inch (M4) · Purrdr", isReadOnly: true,
            pairedAt: Date(timeIntervalSince1970: 1_793_608_200), isCurrentDevice: false, connectedTransports: [],
            lastConnection: .at(Date(timeIntervalSince1970: 1_794_112_005)), authorizedTransport: .relay)
        let oldPhone = PairedDeviceRecord(
            id: "ui-testing-old", name: "iPhone", isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 1_793_608_200),
            isCurrentDevice: false, connectedTransports: [], lastConnection: .never)
        let connectedPhone = PairedDeviceRecord(
            id: "ui-testing-connected", name: "iPhone 16 Pro · Purrdr Beta", isReadOnly: false,
            pairedAt: Date(timeIntervalSince1970: 1_793_694_600), isCurrentDevice: false, connectedTransports: [.relay],
            lastConnection: .at(Date(timeIntervalSince1970: 1_794_212_005)), authorizedTransport: .ssh)
        return [thisDevice, otherDevice, oldPhone, connectedPhone].filter { !revoked.contains($0.id) }
    }

    func revokePairedDevice(_ id: String) async throws {
        if try await isReadOnlyDevice() { throw HostServiceError.readOnlyDevice }
        hostService.revoke(id)
    }
}

/// UI 測試的 Claude Code hook 管理(#784):記憶體裡的狀態;唯讀權杖的寫入被拒。
extension UITestingHostServiceConnection: ClaudeHooksManaging {
    func claudeHooksState() async throws -> ClaudeHooksState {
        ClaudeHooksState(isActive: hostService.hookActive.withLock { $0 }, claudeFound: true)
    }

    func installClaudeHooks() async throws -> ClaudeHooksState {
        try await requireWritable()
        hostService.hookActive.withLock { $0 = true }
        return ClaudeHooksState(isActive: true, claudeFound: true)
    }

    func removeClaudeHooks() async throws -> ClaudeHooksState {
        try await requireWritable()
        hostService.hookActive.withLock { $0 = false }
        return ClaudeHooksState(isActive: false, claudeFound: true)
    }
}

/// UI 測試:撥號一律連不上(`-demoFailover` 的第一組)。
private struct UITestingUnreachableTransport: HostServiceTransport {
    func open(bearerToken: String) async throws -> any WebSocketSession { throw HostServiceError.unreachable }
}
