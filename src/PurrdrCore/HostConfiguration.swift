import Foundation

/// 一台已存的主機(GLOSSARY「主機」):怎麼連(連線方式與它自己的欄位)、主機的作業系統。
public struct HostConfiguration: Sendable, Hashable, Identifiable {
    /// GLOSSARY「連線方式」的種類(畫面選項、主機同步與分享連結的 wire 值)。
    public enum ConnectionMethod: String, Sendable, Hashable, Codable {
        /// Tailscale SSH:依 tailnet 身分放行(`none` 認證)。
        case tailscaleSSH
        /// 主機自己的 sshd,用金鑰或密碼登入。
        case openSSH
        /// 經 Tailscale Serve 連到主機服務，用裝置權杖(ADR-0010)。登入 Shell 經主機服務的 `login_shell`。
        case https
        /// 中繼模式(#979):經 purrdr 的中繼服務連到主機服務,端對端加密(purrdr.host#ADR-0027)。只開放給營運者開通的會員。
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
    }

    public var id: UUID
    public var name: String
    public var connection: Connection
    /// 連線測試偵測到的作業系統。
    public var operatingSystem: HostOperatingSystem?
    /// 這台主機啟用的 Agent(#477,`HostAgentSettings`):只有啟用的才查用量、才出現在新增聊天。
    /// `nil` 是還沒設定過(舊版 app 存的主機);只存在這支裝置的 Keychain,不同步。
    public var enabledAgents: Set<AgentID>?
    /// 主機同步把位址、主機服務位址或 host key 改成不同的值後，要使用者重新確認才連線(#572)。
    /// 這支裝置存的密碼、私鑰與裝置權杖照舊保留，但確認前不會送到新位址。只存在這支裝置的 Keychain,不同步。
    public var needsReconfirmation: Bool
    /// 主機服務的主機 ID(`welcome.host_id`):用來認出同一台主機，不是憑證。舊版主機沒有。不同步。
    public var hostServiceID: String?
    /// 先前使用的連線設定(#1208):改用中繼模式時把原本的連線記在這裡,選回其他連線方式時預填編輯器。
    /// **只記錄、不做備援連線**(2026-12-07 決定:連線方式由使用者主動設定,連不上就說明原因,不自動換路);
    /// 只存位址、Port、使用者、登入方式的選擇與 host key 指紋,不存密碼、私鑰或裝置權杖(祕密與權杖另存 Keychain)。
    /// 每一種連線方式最多一筆、不含中繼;不經主機同步與分享連結(沒有 wire 欄位)。
    public var alternateConnections: [Connection]
    /// 使用者選擇「不合併」:不再被問，也不當合併候選。
    public var keepSeparate: Bool
    /// HTTPS 主機的身分釘選(purrdr.ios#903):第一次配對時記下的主機身分公鑰指紋,之後每次連線都要對得上。
    /// `nil` 是還沒記下(舊版主機服務不出示身分,或 0.58 之前存的主機:下次連上時記下)。只存在這支裝置,不同步。
    public var hostIdentityPin: HostKeyFingerprint?

    public init(
        id: UUID = UUID(), name: String, connection: Connection, operatingSystem: HostOperatingSystem? = nil,
        enabledAgents: Set<AgentID>? = nil, needsReconfirmation: Bool = false,
        hostServiceID: String? = nil, alternateConnections: [Connection] = [], keepSeparate: Bool = false,
        hostIdentityPin: HostKeyFingerprint? = nil
    ) {
        self.hostIdentityPin = hostIdentityPin
        self.id = id
        self.name = name
        self.connection = connection
        self.operatingSystem = operatingSystem
        self.enabledAgents = enabledAgents
        self.needsReconfirmation = needsReconfirmation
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
        case endpoint, connectionMethod, authentication, herdr, hostKeyPin, hostService
    }

    fileprivate enum ConnectionKeys: String, CodingKey {
        case method, endpoint, herdr, hostKeyPin, authentication, hostService, relay
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        operatingSystem = try container.decodeIfPresent(HostOperatingSystem.self, forKey: .operatingSystem)
        enabledAgents = try container.decodeIfPresent([String].self, forKey: .enabledAgents).map { Set($0.map(AgentID.init(herdrName:))) }
        needsReconfirmation = try container.decodeIfPresent(Bool.self, forKey: .needsReconfirmation) ?? false
        hostServiceID = try container.decodeIfPresent(String.self, forKey: .hostServiceID)
        keepSeparate = try container.decodeIfPresent(Bool.self, forKey: .keepSeparate) ?? false
        hostIdentityPin = try container.decodeIfPresent(HostKeyFingerprint.self, forKey: .hostIdentityPin)
        alternateConnections = try Self.decodeAlternates(from: container)
        if container.contains(.connection) {
            let nested = try container.nestedContainer(keyedBy: ConnectionKeys.self, forKey: .connection)
            connection = try Self.connection(
                method: nested.decode(ConnectionMethod.self, forKey: .method), fields: nested, defaultAuthentication: nil)
        } else {
            // 舊格式的欄位名稱與新格式相同，只是攤平在最外層;OpenSSH 可能沒有登入方式(當時預設這支裝置的金鑰)。
            connection = try Self.connection(
                method: container.decode(ConnectionMethod.self, forKey: .connectionMethod),
                fields: decoder.container(keyedBy: ConnectionKeys.self), defaultAuthentication: .deviceKey)
        }
    }

    fileprivate static func connection(
        method: ConnectionMethod, fields: KeyedDecodingContainer<ConnectionKeys>, defaultAuthentication: OpenSSHAuthentication?
    ) throws -> Connection {
        if method == .https { return .https(try fields.decode(HostServiceAddress.self, forKey: .hostService)) }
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
        if needsReconfirmation { try container.encode(true, forKey: .needsReconfirmation) }
        try container.encodeIfPresent(hostServiceID, forKey: .hostServiceID)
        if keepSeparate { try container.encode(true, forKey: .keepSeparate) }
        try container.encodeIfPresent(hostIdentityPin, forKey: .hostIdentityPin)
        try encodeAlternates(into: &container)
        var nested = container.nestedContainer(keyedBy: ConnectionKeys.self, forKey: .connection)
        try nested.encode(connection.method, forKey: .method)
        if let settings = connection.ssh {
            try nested.encode(settings.endpoint, forKey: .endpoint)
            try nested.encode(settings.herdr, forKey: .herdr)
            try nested.encodeIfPresent(settings.hostKeyPin, forKey: .hostKeyPin)
        }
        try nested.encodeIfPresent(connection.authentication, forKey: .authentication)
        try nested.encodeIfPresent(connection.hostService, forKey: .hostService)
        try nested.encodeIfPresent(connection.relay, forKey: .relay)
        try encodeLegacyFields(into: &container)
    }

    /// 0.36 的攤平欄位(舊版 app 的 `endpoint`、`herdr` 是必填):HTTPS 的端點是主機服務的主機名稱與埠。
    private func encodeLegacyFields(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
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
            try nested.encode(alternate.method, forKey: .method)
            if let settings = alternate.ssh {
                try nested.encode(settings.endpoint, forKey: .endpoint)
                try nested.encode(settings.herdr, forKey: .herdr)
                try nested.encodeIfPresent(settings.hostKeyPin, forKey: .hostKeyPin)
            }
            try nested.encodeIfPresent(alternate.authentication, forKey: .authentication)
            try nested.encodeIfPresent(alternate.hostService, forKey: .hostService)
            try nested.encodeIfPresent(alternate.relay, forKey: .relay)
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

/// 同一台主機用兩種連線方式各加一次(ADR-0018「主機 ID」):由主機 ID 認出，使用者確認後才合併，不自動合併。
public enum HostMerge {
    /// 合併的結果。`retiredID` 是併入後不再單獨存在的主機;呼叫端要把它的祕密與裝置權杖搬到 `host.id` 再刪除它。
    public struct Result: Sendable, Equatable {
        public var host: HostConfiguration
        public var retiredID: UUID
    }

    /// 新加的主機該問使用者要不要併入的既有主機;沒有就 `nil`。
    /// 主機 ID 相同、既有主機還沒有這種連線方式、雙方都沒選過「不合併」才算。
    public static func candidate(for added: HostConfiguration, among hosts: [HostConfiguration]) -> HostConfiguration? {
        guard let hostServiceID = added.hostServiceID, !added.keepSeparate else { return nil }
        return hosts.first {
            $0.id != added.id && $0.hostServiceID == hostServiceID && !$0.keepSeparate
                && $0.connectionMethod != added.connectionMethod
        }
    }

    /// 把 `added` 併進 `existing`:保留既有主機的 id、名稱、Agent 設定與連線方式(連線方式由使用者主動設定;只有既有的是中繼主機時,把併入的連線記成先前連線);
    /// 既有主機沒有主機身分釘選時沿用 `added` 的(#903),不丟掉已記下的身分。
    public static func merged(_ existing: HostConfiguration, with added: HostConfiguration) -> Result {
        var host = existing
        host.hostIdentityPin = existing.hostIdentityPin ?? added.hostIdentityPin
        host.hostServiceID = existing.hostServiceID ?? added.hostServiceID
        // 既有的是中繼主機:併入的連線設定記成先前連線,之後改回其他連線方式可以預填(#1208);只記錄、不備援。
        if existing.connectionMethod == .relay, added.connectionMethod != .relay {
            host = host.recordingPrevious(added.connection)
        }
        return Result(host: host, retiredID: added.id)
    }

    /// 使用者選擇不合併(例如複製的虛擬機):另存為獨立主機，之後不再問。
    public static func declined(_ added: HostConfiguration) -> HostConfiguration {
        var host = added
        host.keepSeparate = true
        return host
    }
}
