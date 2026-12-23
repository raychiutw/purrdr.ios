import Foundation

/// 一組連線方式的穩定識別(ADR-0034、#1268):新增連線方式時產生,不用位址當 id,改位址不換 id。
/// 裝置權杖以「主機 × 連線方式」為鍵,就是用它。
public struct ConnectionID: Sendable, Hashable, Codable {
    public let rawValue: UUID

    public init(_ rawValue: UUID) { self.rawValue = rawValue }

    /// 舊資料(只有一組連線)的識別:由主機 id 推出,每次讀都一樣,所以 0.59 以前以主機 id 存的權杖鍵不必搬。
    public static func legacy(for host: UUID) -> ConnectionID { ConnectionID(host) }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(UUID.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// 有序 connections 的一項:識別加上連線方式的設定,以及**只屬於這一組**的狀態(#1379、J1/K1/K2)。
///
/// 「設定被取代就重置這一組的身分」只有一個擁有者:`replace(with:)`。`connection` 與身分、待確認旗標的寫入口都是 private,
/// 外面只能經這個型別的操作(編輯、同步套用、加為連線方式都一樣),所以繞過重置規則在編譯期不可能。
public struct HostConnectionEntry: Sendable, Hashable, Identifiable {
    public let id: ConnectionID
    public private(set) var connection: HostConfiguration.Connection
    /// 這一組連線方式自己記下的主機身分:HTTPS 的主機服務身分指紋。只和這一組上次記下的比對,不跨組、不拿去備援或加為連線方式的比對。
    /// `nil` 是還沒記下(下次連上時記下)。SSH 的 host key 在 `SSHSettings.hostKeyPin`、中繼的公鑰在 `RelayAddress`,各自獨立。只存這支裝置,不同步。
    public private(set) var identityPin: HostKeyFingerprint?
    /// 這一組的位址被同步改成不同的值後,要使用者重新確認才連線(#572):確認前不送出密碼、私鑰與裝置權杖,也不採信舊身分。
    /// 只存這支裝置,不同步。
    public private(set) var needsReconfirmation: Bool

    public init(
        id: ConnectionID, connection: HostConfiguration.Connection, identityPin: HostKeyFingerprint? = nil, needsReconfirmation: Bool = false
    ) {
        self.id = id
        self.connection = connection
        self.identityPin = identityPin
        self.needsReconfirmation = needsReconfirmation
    }

    /// 這次寫入是不是取代了這一組(種類或端點不同):是就清掉這一組記下的身分(新的端點要重新記下)。
    /// 只改 herdr 路徑、登入方式、host key 之類的欄位不算取代。回傳有沒有取代。
    @discardableResult
    public mutating func replace(with new: HostConfiguration.Connection) -> Bool {
        let replaced = new.replaces(connection)
        if replaced { identityPin = nil }
        connection = new
        return replaced
    }

    public mutating func setIdentityPin(_ pin: HostKeyFingerprint?) { identityPin = pin }
    public mutating func setNeedsReconfirmation(_ flag: Bool) { needsReconfirmation = flag }

    /// 「這一組的身分」唯一的定義(涵蓋三種種類):HTTPS 是主機服務身分指紋(`identityPin`)、SSH 是 host key(`SSHSettings.hostKeyPin`)、
    /// 中繼是主機公鑰(`RelayAddress.hostPublicKey`)。還沒記下是 `nil`。備援引擎要不要解除這一組的身分封鎖,只看這個值有沒有變。
    public var identity: ConnectionIdentity? {
        switch connection {
        case .https: identityPin.map(ConnectionIdentity.hostService)
        case .tailscaleSSH(let settings), .openSSH(let settings, _): settings.hostKeyPin.map(ConnectionIdentity.hostKey)
        case .relay(let relay): .relayPublicKey(relay.hostPublicKey)
        }
    }

    /// 這一組身分的比對對象:位址未確認時舊身分不算數(重新確認時看到的身分才會被記下)。
    public var pinToVerify: HostKeyFingerprint? { needsReconfirmation ? nil : identityPin }
}

/// 一組連線方式記下的主機身分(可比較的值;只比同一組前後的值,不跨組)。
/// 「兩個身分是否相同」只有這一份規則:中繼公鑰是十六進位字串,比較與雜湊都不分大小寫(正規化只在這裡)。
public enum ConnectionIdentity: Sendable, Hashable {
    case hostService(HostKeyFingerprint)
    case hostKey(HostKeyFingerprint)
    case relayPublicKey(String)

    private var normalized: ConnectionIdentity {
        if case .relayPublicKey(let key) = self { return .relayPublicKey(key.lowercased()) }
        return self
    }

    public static func == (lhs: ConnectionIdentity, rhs: ConnectionIdentity) -> Bool {
        switch (lhs.normalized, rhs.normalized) {
        case (.hostService(let a), .hostService(let b)), (.hostKey(let a), .hostKey(let b)): a == b
        case (.relayPublicKey(let a), .relayPublicKey(let b)): a == b
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch normalized {
        case .hostService(let value): hasher.combine(0); hasher.combine(value)
        case .hostKey(let value): hasher.combine(1); hasher.combine(value)
        case .relayPublicKey(let key): hasher.combine(2); hasher.combine(key)
        }
    }
}

extension RelayAddress {
    /// 這個中繼位址釘住的主機身分。
    public var hostIdentity: ConnectionIdentity { .relayPublicKey(hostPublicKey) }
}

/// 一台已存的主機(GLOSSARY「主機」):怎麼連(有序的連線方式與它們自己的欄位)、主機的作業系統。
public struct HostConfiguration: Sendable, Hashable, Identifiable {
    /// GLOSSARY「連線方式」的種類(畫面選項、主機同步的 wire 值)。
    public enum ConnectionMethod: String, Sendable, Hashable, Codable {
        /// Tailscale SSH:依 tailnet 身分放行(`none` 認證)。
        case tailscaleSSH
        /// 主機自己的 sshd,用金鑰或密碼登入。
        case openSSH
        /// 經 Tailscale Serve 連到主機服務，用裝置權杖(ADR-0010)。登入 Shell 經主機服務的 `login_shell`。
        case https
        /// 中繼模式(#979):經 purrdr 的中繼服務連到主機服務,端對端加密(purrdr.host#ADR-0027)。只開放給已綁定自己 Cloudflare 帳號的會員(purrdr.server#95)。
        case relay

        /// 經主機服務連線(沒有 SSH 端點、herdr 設定與 host key pin)。只有種類、還沒有完整主機設定的地方(編輯器畫面、wire)用。
        public var usesHostService: Bool { self == .https || self == .relay }
    }

    /// OpenSSH 主機用什麼登入。祕密(密碼、匯入的私鑰與 passphrase)不在主機設定裡，另存 Keychain。
    public enum OpenSSHAuthentication: String, Sendable, Hashable, Codable, CaseIterable {
        /// 這支裝置在 Secure Enclave 產生的金鑰。私鑰不離開 Secure Enclave。
        case deviceKey
        /// 匯入的 ed25519／ECDSA 私鑰。
        case importedKey
        case password
    }

    /// SSH 連線方式共有的欄位：連到哪裡、herdr 在哪、信任哪把 host key。
    public struct SSHSettings: Sendable, Hashable {
        public var endpoint: SSHEndpoint
        public var herdr: HerdrInstallation
        /// 使用者確認過的 host key 指紋。空的指紋永遠不存(行為規格 §8.2)。
        public var hostKeyPin: HostKeyFingerprint?

        public init(endpoint: SSHEndpoint, herdr: HerdrInstallation = HerdrInstallation(), hostKeyPin: HostKeyFingerprint? = nil) {
            self.endpoint = endpoint
            self.herdr = herdr
            self.hostKeyPin = hostKeyPin
        }
    }

    /// 連線方式與只屬於它的欄位。
    public enum Connection: Sendable, Hashable {
        case tailscaleSSH(SSHSettings)
        case openSSH(SSHSettings, authentication: OpenSSHAuthentication)
        /// 主機服務位址;裝置權杖不在這裡，另存 Keychain。
        case https(HostServiceAddress)
        /// 中繼模式:配對雜湊與釘住的主機公鑰;裝置權杖另存 Keychain。
        case relay(RelayAddress)

        public var method: ConnectionMethod {
            switch self {
            case .tailscaleSSH: .tailscaleSSH
            case .openSSH: .openSSH
            case .https: .https
            case .relay: .relay
            }
        }

        /// SSH 連線方式的欄位;HTTPS 為 `nil`。
        public var ssh: SSHSettings? {
            switch self {
            case .tailscaleSSH(let settings), .openSSH(let settings, _): settings
            case .https, .relay: nil
            }
        }

        /// OpenSSH 的登入方式;其他連線方式為 `nil`。
        public var authentication: OpenSSHAuthentication? {
            if case .openSSH(_, let authentication) = self { return authentication }
            return nil
        }

        /// HTTPS 的主機服務位址;SSH 為 `nil`。
        public var hostService: HostServiceAddress? {
            if case .https(let address) = self { return address }
            return nil
        }

        /// 中繼模式的設定;其他連線方式為 `nil`。
        public var relay: RelayAddress? {
            if case .relay(let address) = self { return address }
            return nil
        }

        /// 換成 `self` 之後,是不是不再是 `old` 那個端點(種類、位址、SSH 端點或中繼房間不同):那一組記下的身分因此作廢。
        public func replaces(_ old: Connection) -> Bool {
            method != old.method || hostService != old.hostService || ssh?.endpoint != old.ssh?.endpoint || relay != old.relay
        }
    }

    public var id: UUID
    public var name: String
    /// 這台主機存的連線方式,**順序就是優先序**(ADR-0033、0034);至少一組。備援設定與順序只存這支裝置、不同步。
    public private(set) var connections: [HostConnectionEntry]
    /// 「目前使用」的那一組(一定在 `connections` 裡)。
    public private(set) var currentConnectionID: ConnectionID
    /// 自動備援開關(預設關;引擎在 P15):只存這支裝置。
    public var automaticFailover: Bool
    /// 使用者同意「自動備援可以換到中繼」(ADR-0033:中繼會用每日額度與裝置名額,所以要明確同意;預設關,只存這支裝置、不同步)。
    /// 只記同意狀態;備援引擎(P15)才讀它。
    public var allowsRelayFailover = false
    /// 目前使用那一組的連線設定。讀寫都只動那一組(識別不變),所以既有呼叫端照舊把它當單一連線用;
    /// 舊欄位(`connection` 巢狀物件與攤平欄位)寫出的也是它。
    public var connection: Connection {
        get { currentEntry.connection }
        set {
            guard let index = connections.firstIndex(where: { $0.id == currentConnectionID }) else { return }
            connections[index].replace(with: newValue)
        }
    }
    private var currentEntry: HostConnectionEntry { connections.first { $0.id == currentConnectionID } ?? connections[0] }
    /// 某一組自己記下的主機身分(J1:身分只屬於那一組)。
    public func identityPin(of id: ConnectionID) -> HostKeyFingerprint? { connections.first { $0.id == id }?.identityPin }
    /// 目前使用那一組的主機身分(連線建立時用:連線對的是目前使用那一組)。
    public var currentIdentityPin: HostKeyFingerprint? { currentEntry.identityPin }
    /// 目前使用那一組連線時要比對的身分(位址未確認時沒有)。
    public var currentPinToVerify: HostKeyFingerprint? { currentEntry.pinToVerify }
    /// 寫入某一組的主機身分;沒有這個識別就不動。
    public func settingIdentityPin(_ pin: HostKeyFingerprint?, for id: ConnectionID) -> HostConfiguration {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return self }
        var host = self
        host.connections[index].setIdentityPin(pin)
        return host
    }
    /// 某一組的位址是不是還沒重新確認(K2:狀態屬於那一組)。
    public func needsReconfirmation(of id: ConnectionID) -> Bool { connections.first { $0.id == id }?.needsReconfirmation ?? false }
    /// 目前使用那一組是不是還沒重新確認(實際連線的是它,所以畫面與連線閘門看這個)。
    public var needsReconfirmation: Bool { currentEntry.needsReconfirmation }
    public func settingNeedsReconfirmation(_ flag: Bool, for id: ConnectionID) -> HostConfiguration {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return self }
        var host = self
        host.connections[index].setNeedsReconfirmation(flag)
        return host
    }
    /// 把 `connection` 寫進某一組會不會取代它(K1 的判斷只有 `Connection.replaces` 一處)。
    public func replacing(_ id: ConnectionID, with connection: Connection) -> Bool {
        connections.first { $0.id == id }.map { connection.replaces($0.connection) } ?? false
    }
    /// 連線測試偵測到的作業系統。
    public var operatingSystem: HostOperatingSystem?
    /// 這台主機啟用的 Agent(#477,`HostAgentSettings`):只有啟用的才查用量、才出現在新增聊天。
    /// `nil` 是還沒設定過(舊版 app 存的主機);只存在這支裝置的 Keychain,不同步。
    public var enabledAgents: Set<AgentID>?
    /// 主機服務的主機 ID(`welcome.host_id`):用來認出同一台主機、挑「加為連線方式」的候選,不是憑證、不擋任何連線,
    /// 所以維持主機層級(K2:只有身分與待確認這類「會擋連線」的狀態才屬於每一組)。舊版主機沒有。不同步。
    public var hostServiceID: String?
    /// 先前使用的連線設定(#1208):改用中繼模式時把原本的連線記在這裡,選回其他連線方式時預填編輯器。
    /// **只記錄、不做備援連線**(2026-12-07 決定:連線方式由使用者主動設定,連不上就說明原因,不自動換路);
    /// 只存位址、Port、使用者、登入方式的選擇與 host key 指紋,不存密碼、私鑰或裝置權杖(祕密與權杖另存 Keychain)。
    /// 每一種連線方式最多一筆、不含中繼;不經主機同步(沒有 wire 欄位)。
    public var alternateConnections: [Connection]
    /// 使用者選擇「不合併」:不再被問，也不當合併候選。
    public var keepSeparate: Bool

    public init(
        id: UUID = UUID(), name: String, connection: Connection, operatingSystem: HostOperatingSystem? = nil,
        enabledAgents: Set<AgentID>? = nil, needsReconfirmation: Bool = false,
        hostServiceID: String? = nil, alternateConnections: [Connection] = [], keepSeparate: Bool = false,
        identityPin: HostKeyFingerprint? = nil
    ) {
        self.id = id
        self.name = name
        let entry = HostConnectionEntry(
            id: .legacy(for: id), connection: connection, identityPin: identityPin, needsReconfirmation: needsReconfirmation)
        self.connections = [entry]
        self.currentConnectionID = entry.id
        self.automaticFailover = false
        self.operatingSystem = operatingSystem
        self.enabledAgents = enabledAgents
        self.hostServiceID = hostServiceID
        self.alternateConnections = alternateConnections
        self.keepSeparate = keepSeparate
    }

    /// SSH 主機：`openSSH` 是 OpenSSH 的登入方式，`nil` 是 Tailscale SSH。
    public init(
        id: UUID = UUID(), name: String, endpoint: SSHEndpoint, openSSH authentication: OpenSSHAuthentication? = nil,
        herdr: HerdrInstallation = HerdrInstallation(), operatingSystem: HostOperatingSystem? = nil, hostKeyPin: HostKeyFingerprint? = nil
    ) {
        let settings = SSHSettings(endpoint: endpoint, herdr: herdr, hostKeyPin: hostKeyPin)
        let connection: Connection = authentication.map { .openSSH(settings, authentication: $0) } ?? .tailscaleSSH(settings)
        self.init(id: id, name: name, connection: connection, operatingSystem: operatingSystem)
    }

    /// HTTPS 主機。
    public init(id: UUID = UUID(), name: String, hostService: HostServiceAddress) {
        self.init(id: id, name: name, connection: .https(hostService))
    }

    public var connectionMethod: ConnectionMethod { connection.method }
    /// SSH 連線方式的欄位;HTTPS 為 `nil`。
    public var ssh: SSHSettings? { connection.ssh }
    /// OpenSSH 的登入方式;其他連線方式為 `nil`。
    public var authentication: OpenSSHAuthentication? { connection.authentication }
    /// HTTPS 的主機服務位址;SSH 為 `nil`。
    public var hostService: HostServiceAddress? { connection.hostService }
    /// 中繼模式的設定;其他連線方式為 `nil`。
    public var relay: RelayAddress? { connection.relay }

    /// 有沒有登入 Shell 與檔案(SSH 才有)。
    public var supportsLoginShell: Bool { connection.ssh != nil }
}

// MARK: - Keychain 儲存格式

/// 新格式把連線方式放在 `connection`;同時寫出 0.36 以前的攤平欄位，讓舊版 app 仍讀得懂(#149)。
/// 讀取時有 `connection` 就以它為準，沒有就從攤平欄位遷移。
extension HostConfiguration: Codable {
    fileprivate enum CodingKeys: String, CodingKey {
        case id, name, operatingSystem, connection, enabledAgents, needsReconfirmation
        case hostServiceID, alternateConnections, keepSeparate, hostIdentityPin
        case connections, currentConnectionID, automaticFailover, allowsRelayFailover
        case endpoint, connectionMethod, authentication, herdr, hostKeyPin, hostService
    }

    fileprivate enum ConnectionKeys: String, CodingKey {
        case method, endpoint, herdr, hostKeyPin, authentication, hostService, relay, id, identityPin, needsReconfirmation, tlsPin
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        operatingSystem = try container.decodeIfPresent(HostOperatingSystem.self, forKey: .operatingSystem)
        enabledAgents = try container.decodeIfPresent([String].self, forKey: .enabledAgents).map { Set($0.map(AgentID.init(herdrName:))) }
        // 舊格式的主機層級待確認旗標:見下方遷移(旗標現在屬於每一組)。
        let legacyUnconfirmed = try container.decodeIfPresent(Bool.self, forKey: .needsReconfirmation) ?? false
        hostServiceID = try container.decodeIfPresent(String.self, forKey: .hostServiceID)
        keepSeparate = try container.decodeIfPresent(Bool.self, forKey: .keepSeparate) ?? false
        // 舊格式的主機層級身分(0.59 以前)是主機服務(HTTPS)指紋:遷移給「能產生這種身分的那一組」(K3,`identityCarrier`),
        // 不是盲目給目前使用那組。新格式每組自己有 `identityPin`,以它為準。
        let legacyPin = try container.decodeIfPresent(HostKeyFingerprint.self, forKey: .hostIdentityPin)
        alternateConnections = try Self.decodeAlternates(from: container)
        automaticFailover = try container.decodeIfPresent(Bool.self, forKey: .automaticFailover) ?? false
        allowsRelayFailover = try container.decodeIfPresent(Bool.self, forKey: .allowsRelayFailover) ?? false
        if container.contains(.connections) {
            // 新格式:有序 connections 為準(舊欄位只是寫給舊版 app 讀的,內容是目前使用那一組)。
            var list = try container.nestedUnkeyedContainer(forKey: .connections)
            var entries: [HostConnectionEntry] = []
            var hasOwnState = false
            while !list.isAtEnd {
                let nested = try list.nestedContainer(keyedBy: ConnectionKeys.self)
                hasOwnState = hasOwnState || nested.contains(.identityPin) || nested.contains(.needsReconfirmation)
                entries.append(
                    HostConnectionEntry(
                        id: try nested.decode(ConnectionID.self, forKey: .id),
                        connection: try Self.connection(
                            method: nested.decode(ConnectionMethod.self, forKey: .method), fields: nested, defaultAuthentication: nil),
                        identityPin: try nested.decodeIfPresent(HostKeyFingerprint.self, forKey: .identityPin),
                        needsReconfirmation: try nested.decodeIfPresent(Bool.self, forKey: .needsReconfirmation) ?? false))
            }
            guard !entries.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .connections, in: container, debugDescription: "connections 是空的")
            }
            connections = entries
            let current = try container.decodeIfPresent(ConnectionID.self, forKey: .currentConnectionID)
            currentConnectionID = entries.contains { $0.id == current } ? current! : entries[0].id
            if !hasOwnState {
                if let legacyPin, let index = Self.identityCarrier(in: entries, legacyID: .legacy(for: id)) { connections[index].setIdentityPin(legacyPin) }
                // 舊旗標原本管「目前使用」那組;舊版 app 實際連的是舊式識別那組,兩組都標,寧可多確認一次。
                if legacyUnconfirmed {
                    for index in connections.indices where connections[index].id == currentConnectionID || connections[index].id == .legacy(for: id) {
                        connections[index].setNeedsReconfirmation(true)
                    }
                }
            }
        } else {
            let single: Connection
            if container.contains(.connection) {
                let nested = try container.nestedContainer(keyedBy: ConnectionKeys.self, forKey: .connection)
                single = try Self.connection(
                    method: nested.decode(ConnectionMethod.self, forKey: .method), fields: nested, defaultAuthentication: nil)
            } else {
                // 舊格式的欄位名稱與新格式相同，只是攤平在最外層;OpenSSH 可能沒有登入方式(當時預設這支裝置的金鑰)。
                single = try Self.connection(
                    method: container.decode(ConnectionMethod.self, forKey: .connectionMethod),
                    fields: decoder.container(keyedBy: ConnectionKeys.self), defaultAuthentication: .deviceKey)
            }
            // 舊資料遷移成一組:識別由主機 id 推出,每次讀都一樣(權杖的鍵因此不變)。
            let entry = HostConnectionEntry(id: .legacy(for: id), connection: single, identityPin: single.method == .https ? legacyPin : nil, needsReconfirmation: legacyUnconfirmed)
            connections = [entry]
            currentConnectionID = entry.id
        }
    }

    fileprivate static func connection(
        method: ConnectionMethod, fields: KeyedDecodingContainer<ConnectionKeys>, defaultAuthentication: OpenSSHAuthentication?
    ) throws -> Connection {
        if method == .https {
            var address = try fields.decode(HostServiceAddress.self, forKey: .hostService)
            address.tlsPin = try fields.decodeIfPresent(TLSKeyFingerprint.self, forKey: .tlsPin)
            return .https(address)
        }
        if method == .relay { return .relay(try fields.decode(RelayAddress.self, forKey: .relay)) }
        let settings = SSHSettings(
            endpoint: try fields.decode(SSHEndpoint.self, forKey: .endpoint),
            herdr: try fields.decodeIfPresent(HerdrInstallation.self, forKey: .herdr) ?? HerdrInstallation(),
            hostKeyPin: try fields.decodeIfPresent(HostKeyFingerprint.self, forKey: .hostKeyPin))
        guard method == .openSSH else { return .tailscaleSSH(settings) }
        let decoded = try fields.decodeIfPresent(OpenSSHAuthentication.self, forKey: .authentication)
        guard let authentication = decoded ?? defaultAuthentication else {
            throw DecodingError.keyNotFound(
                ConnectionKeys.authentication, .init(codingPath: fields.codingPath, debugDescription: "OpenSSH 沒有登入方式"))
        }
        return .openSSH(settings, authentication: authentication)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(operatingSystem, forKey: .operatingSystem)
        try container.encodeIfPresent(enabledAgents.map { $0.map(\.canonicalName).sorted() }, forKey: .enabledAgents)
        // 舊版 app 讀的主機層級欄位:寫它實際會連的那組(舊式識別那組)的待確認旗標。每組自己的在 `connections`。
        if legacyCompatibleEntry.needsReconfirmation { try container.encode(true, forKey: .needsReconfirmation) }
        try container.encodeIfPresent(hostServiceID, forKey: .hostServiceID)
        if keepSeparate { try container.encode(true, forKey: .keepSeparate) }
        // 舊版 app 讀的是主機層級欄位:寫它的身分承載組(`identityCarrier`,與讀取遷移同一條規則,讀寫對稱)。每組自己的在 `connections`。
        try container.encodeIfPresent(Self.identityCarrier(in: connections, legacyID: .legacy(for: id)).flatMap { connections[$0].identityPin }, forKey: .hostIdentityPin)
        try encodeAlternates(into: &container)
        var nested = container.nestedContainer(keyedBy: ConnectionKeys.self, forKey: .connection)
        try Self.encodeFields(of: legacyCompatibleConnection, into: &nested)
        try encodeLegacyFields(into: &container)
        // 只有一組、識別又是舊式時不多寫新欄位,與舊格式一致;否則寫出有序 connections 與目前使用。
        if connections.count > 1 || currentConnectionID != .legacy(for: id) {
            var list = container.nestedUnkeyedContainer(forKey: .connections)
            for entry in connections {
                var item = list.nestedContainer(keyedBy: ConnectionKeys.self)
                try item.encode(entry.id, forKey: .id)
                try item.encodeIfPresent(entry.identityPin, forKey: .identityPin)
                if entry.needsReconfirmation { try item.encode(true, forKey: .needsReconfirmation) }
                try Self.encodeFields(of: entry.connection, into: &item)
            }
            try container.encode(currentConnectionID, forKey: .currentConnectionID)
        }
        if automaticFailover { try container.encode(true, forKey: .automaticFailover) }
        if allowsRelayFailover { try container.encode(true, forKey: .allowsRelayFailover) }
    }

    /// 舊欄位(`connection` 與攤平欄位)描述的那一組。舊版 app 讀裝置權杖用主機 id(= 舊式識別那組的鍵),
    /// 所以只要舊式那組還在就寫它:目前使用換到別組時,舊版 app 也不會把舊式組的權杖送到別組的位址(#1269、ADR-0034 實作紀錄)。
    /// 舊式那組已刪除(它的權杖鍵也清掉了)就寫目前使用那組:舊版 app 讀不到權杖,只會顯示未配對。
    fileprivate var legacyCompatibleEntry: HostConnectionEntry {
        connections.first { $0.id == .legacy(for: id) } ?? connections.first { $0.id == currentConnectionID } ?? connections[0]
    }

    /// 主機層級身分欄位對應哪一組(K3):那是主機服務(HTTPS)指紋,所以是舊式識別那組(若它是 HTTPS),否則第一個 HTTPS 組;沒有 HTTPS 組就沒有。
    fileprivate static func identityCarrier(in entries: [HostConnectionEntry], legacyID: ConnectionID) -> Int? {
        if let index = entries.firstIndex(where: { $0.id == legacyID && $0.connection.method == .https }) { return index }
        return entries.firstIndex { $0.connection.method == .https }
    }

    fileprivate var legacyCompatibleConnection: Connection { legacyCompatibleEntry.connection }

    fileprivate static func encodeFields(of connection: Connection, into nested: inout KeyedEncodingContainer<ConnectionKeys>) throws {
        try nested.encode(connection.method, forKey: .method)
        if let settings = connection.ssh {
            try nested.encode(settings.endpoint, forKey: .endpoint)
            try nested.encode(settings.herdr, forKey: .herdr)
            try nested.encodeIfPresent(settings.hostKeyPin, forKey: .hostKeyPin)
        }
        try nested.encodeIfPresent(connection.authentication, forKey: .authentication)
        try nested.encodeIfPresent(connection.hostService, forKey: .hostService)
        try nested.encodeIfPresent(connection.hostService?.tlsPin, forKey: .tlsPin)
        try nested.encodeIfPresent(connection.relay, forKey: .relay)
    }

    /// 0.36 的攤平欄位(舊版 app 的 `endpoint`、`herdr` 是必填):HTTPS 的端點是主機服務的主機名稱與埠。
    private func encodeLegacyFields(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
        let connection = legacyCompatibleConnection
        try container.encodeIfPresent(connection.ssh?.endpoint ?? connection.hostService?.legacyEndpoint, forKey: .endpoint)
        try container.encode(connection.method, forKey: .connectionMethod)
        try container.encodeIfPresent(connection.authentication, forKey: .authentication)
        try container.encode(connection.ssh?.herdr ?? HerdrInstallation(), forKey: .herdr)
        try container.encodeIfPresent(connection.ssh?.hostKeyPin, forKey: .hostKeyPin)
        try container.encodeIfPresent(connection.hostService, forKey: .hostService)
    }
}

// MARK: - 合併進來的連線方式

extension HostConfiguration {
    /// 其他連線方式存成與 `connection` 相同的巢狀格式;舊版 app 不認得這個欄位，直接忽略。
    private func encodeAlternates(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
        guard !alternateConnections.isEmpty else { return }
        var list = container.nestedUnkeyedContainer(forKey: .alternateConnections)
        for alternate in alternateConnections {
            var nested = list.nestedContainer(keyedBy: ConnectionKeys.self)
            try Self.encodeFields(of: alternate, into: &nested)
        }
    }

    fileprivate static func decodeAlternates(from container: KeyedDecodingContainer<CodingKeys>) throws -> [Connection] {
        guard container.contains(.alternateConnections) else { return [] }
        var list = try container.nestedUnkeyedContainer(forKey: .alternateConnections)
        var alternates: [Connection] = []
        while !list.isAtEnd {
            let nested = try list.nestedContainer(keyedBy: ConnectionKeys.self)
            alternates.append(
                try connection(method: nested.decode(ConnectionMethod.self, forKey: .method), fields: nested, defaultAuthentication: nil))
        }
        return alternates
    }
}

extension HostConfiguration {
    /// 改用另一種連線方式(#1208 C):`connection` 換成新的;從非中繼換成中繼時,原本的連線記進先前連線(同種類只留最新一筆),
    /// 換成非中繼時,同種類的先前連線清掉(已經用上了,不堆疊)。只記設定、不備援。
    public func switchingConnection(to newConnection: Connection) -> HostConfiguration {
        var host = self
        if newConnection.method == .relay, connection.method != .relay {
            host = recordingPrevious(connection)
        }
        host.connection = newConnection
        if newConnection.method != .relay {
            host.alternateConnections.removeAll { $0.method == newConnection.method }
        }
        return host
    }

    /// 記下先前使用的連線設定(中繼不記;同種類取代)。
    func recordingPrevious(_ previous: Connection) -> HostConfiguration {
        guard previous.method != .relay else { return self }
        var host = self
        host.alternateConnections.removeAll { $0.method == previous.method }
        host.alternateConnections.append(previous)
        return host
    }

    /// 這種連線方式先前的設定;沒有紀錄是 `nil`。
    public func previousConnection(_ method: ConnectionMethod) -> Connection? {
        alternateConnections.first { $0.method == method }
    }

    /// 有先前設定的連線方式(依記錄順序)。
    public var previousConnectionMethods: [ConnectionMethod] { alternateConnections.map(\.method) }
}

// MARK: - 有序連線方式的操作

extension HostConfiguration {
    /// 加一組連線方式(附在最後,不改目前使用)。
    public func addingConnection(
        _ connection: Connection, id: ConnectionID = ConnectionID(UUID()), identityPin: HostKeyFingerprint? = nil,
        needsReconfirmation: Bool = false
    ) -> HostConfiguration {
        var host = self
        host.connections.append(
            HostConnectionEntry(id: id, connection: connection, identityPin: identityPin, needsReconfirmation: needsReconfirmation))
        return host
    }

    /// 取代某一組的連線設定(識別、順序與其他組不變);沒有這個識別就不動。
    public func replacingConnection(_ id: ConnectionID, with connection: Connection) -> HostConfiguration {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return self }
        var host = self
        host.connections[index].replace(with: connection)
        return host
    }

    /// 指定「目前使用」的那一組;沒有這個識別就不動。其他組的設定都保留(#1208)。
    public func selectingConnection(_ id: ConnectionID) -> HostConfiguration {
        guard connections.contains(where: { $0.id == id }) else { return self }
        var host = self
        host.currentConnectionID = id
        return host
    }

    /// 依給的識別順序重排(順序即優先序);必須剛好是現有識別的一個排列,否則 `nil`。目前使用不因排序改變。
    public func reorderingConnections(_ ids: [ConnectionID]) -> HostConfiguration? {
        guard ids.count == connections.count, Set(ids) == Set(connections.map(\.id)) else { return nil }
        var host = self
        host.connections = ids.compactMap { id in connections.first { $0.id == id } }
        return host
    }

    /// 刪一組;最後一組不能刪(`nil`)。刪掉目前使用那組時改為第一組。
    public func removingConnection(_ id: ConnectionID) -> HostConfiguration? {
        guard connections.count > 1, connections.contains(where: { $0.id == id }) else { return nil }
        var host = self
        host.connections.removeAll { $0.id == id }
        if host.currentConnectionID == id { host.currentConnectionID = host.connections[0].id }
        return host
    }
}

/// 同一台主機再加入一次(ADR-0034「加為連線方式」):由主機 ID 認出,使用者確認後把新的連線方式加進既有主機,不自動加、不丟棄任何一組。
public enum HostMerge {
    /// 加入的結果。`retiredID` 是加入後不再單獨存在的那筆主機設定;呼叫端要把它的祕密、裝置權杖搬到 `host`(權杖搬到 `addedConnectionID` 那組)再刪除它。
    public struct Result: Sendable, Equatable {
        public var host: HostConfiguration
        public var retiredID: UUID
        /// 被加進來的那組連線方式在 `host.connections` 裡的識別(由被加那筆的舊式識別承接,權杖鍵因此唯一)。
        public var addedConnectionID: ConnectionID
        /// 被加那筆的每組連線識別 → 在 `host` 裡的識別(權杖要依它從舊鍵複製到新鍵)。
        public var connectionIDMap: [ConnectionID: ConnectionID]
    }

    /// 新加的主機該問使用者要不要加成另一種連線方式的既有主機;沒有就 `nil`。
    /// 主機 ID 相同、既有主機還沒有這種連線方式、雙方都沒選過「不合併」才算。
    public static func candidate(for added: HostConfiguration, among hosts: [HostConfiguration]) -> HostConfiguration? {
        guard let hostServiceID = added.hostServiceID, !added.keepSeparate else { return nil }
        return hosts.first {
            $0.id != added.id && $0.hostServiceID == hostServiceID && !$0.keepSeparate
                && !$0.connections.contains { $0.connection.method == added.connectionMethod }
        }
    }

    /// 把 `added` 的連線方式加進 `existing`:保留既有主機的 id、名稱、Agent 設定與目前使用;被加的連線附在最後。
    /// 不比對任何身分(#1379、J4):每組連線方式的身分各自跟著那一組走,被加那組帶著自己記下的身分過來。
    public static func adding(_ added: HostConfiguration, to existing: HostConfiguration) -> Result {
        var host = existing
        host.hostServiceID = existing.hostServiceID ?? added.hostServiceID
        let addedID = ConnectionID.legacy(for: added.id)
        var idMap: [ConnectionID: ConnectionID] = [:]
        for entry in added.connections {
            if let same = host.connections.first(where: { $0.connection == entry.connection }) {
                idMap[entry.id] = same.id
                if same.identityPin == nil, let pin = entry.identityPin { host = host.settingIdentityPin(pin, for: same.id) }
                continue
            }
            // 第一組沿用被加那筆的舊式識別(它的權杖原本就在那把鍵下),其餘組換新識別。
            let id = entry.id == addedID ? addedID : ConnectionID(UUID())
            host = host.addingConnection(
                entry.connection, id: id, identityPin: entry.identityPin, needsReconfirmation: entry.needsReconfirmation)
            idMap[entry.id] = id
        }
        return Result(host: host, retiredID: added.id, addedConnectionID: addedID, connectionIDMap: idMap)
    }

    /// 使用者選擇不合併(例如複製的虛擬機):另存為獨立主機，之後不再問。
    public static func declined(_ added: HostConfiguration) -> HostConfiguration {
        var host = added
        host.keepSeparate = true
        return host
    }
}
