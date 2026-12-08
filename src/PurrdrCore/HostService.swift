import Foundation
import Synchronization

/// HTTPS 連線方式的主機服務位址(ADR-0010):`https://<主機>.<tailnet>.ts.net`,只有 scheme、主機與埠。
///
/// 本機測試可用 `http://127.0.0.1:<埠>`(主機服務直接聽的位址，不經 `tailscale serve`);其他位址一律 https。
public struct HostServiceAddress: Sendable, Hashable, Codable, CustomStringConvertible {
    /// 正規化後的位址，例如 `https://studio.tail1234.ts.net`。
    public let url: URL

    /// 接受 `studio.tail1234.ts.net`、`https://studio.tail1234.ts.net:8443/`、`http://127.0.0.1:47820`;其他形式回傳 `nil`。
    public init?(_ text: String, policy: Policy = .current) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme), let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else { return nil }
        switch policy {
        case .allowsLocalTesting:
            guard scheme == "https" || (scheme == "http" && Self.isLoopback(host)) else { return nil }
        case .httpsOnly:
            guard scheme == "https", !Self.isLoopback(host) else { return nil }
        }
        components.scheme = scheme
        components.host = host
        components.path = ""
        // 寫明預設埠與不寫視為同一個位址(主機服務不用 443 時才帶埠,#218)。
        if components.port == (scheme == "https" ? 443 : 80) { components.port = nil }
        guard let url = components.url else { return nil }
        self.url = url
    }

    /// 以主機名稱與 Port 組成(編輯器、同步 wire 共用,#250)。loopback 是本機測試，用 http;其他一律 https。
    public init?(host: String, port: Int, policy: Policy = .current) {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, (1...65_535).contains(port), !host.contains(where: { "/:@?# ".contains($0) }) || host.hasPrefix("[")
        else { return nil }
        let scheme = Self.isLoopback(host.lowercased()) ? "http" : "https"
        self.init("\(scheme)://\(host):\(port)", policy: policy)
    }

    /// 編輯器的位址欄位與 Port 欄位。位址欄位自己寫了埠(舊習慣 `x:8443`、貼上完整網址)時以它為準。
    public init?(addressField: String, portField: String, policy: Policy = .current) {
        guard let typed = HostServiceAddress(addressField, policy: policy) else { return nil }
        if typed.url.port != nil {
            self = typed
            return
        }
        guard let port = Int(portField.trimmingCharacters(in: .whitespaces)) else { return nil }
        self.init(host: typed.hostName, port: port, policy: policy)
    }

    /// 位址的規則(#696)。本機測試用的 http 與 loopback 位址只在 Debug 與 UI 測試允許;Release 一律拒絕。
    public enum Policy: Sendable, Equatable {
        /// Debug 與 UI 測試:除了 https,也接受 loopback 的 http(`FakeHostService` 與本機主機服務)。
        case allowsLocalTesting
        /// Release:只接受 https,loopback(`localhost`、`127.0.0.1`、`::1`)也不行。
        case httpsOnly

        private static let storage = NSLock()
        nonisolated(unsafe) private static var stored = Policy.allowsLocalTesting

        /// 沒有明確指定時用的規則。app 入口依 build 設定設一次(`HostServiceAddressPolicy` 的 Info.plist 值),
        /// 預設是 Debug 的寬鬆規則,所以單元測試與 `FakeHostService` 不受影響。
        public static var current: Policy {
            get { storage.withLock { stored } }
            set { storage.withLock { stored = newValue } }
        }

        /// Info.plist 的 `PurrdrAllowLocalHostService`:只有明確的 YES(字串或布林)才允許本機測試位址;
        /// 沒寫、NO、沒被取代的 `$(…)` 與其他值一律只收 https,預設是安全的一邊。
        public init(infoValue: Any?) {
            switch infoValue {
            case let value as String where value.lowercased() == "yes" || value.lowercased() == "true":
                self = .allowsLocalTesting
            case let value as Bool where value:
                self = .allowsLocalTesting
            default:
                self = .httpsOnly
            }
        }
    }

    /// 這段文字本來是合法位址,但被規則擋下(Release 的 http 或 loopback)——畫面提示「位址要是 https」用。
    public static func isRejected(_ text: String, by policy: Policy) -> Bool {
        HostServiceAddress(text, policy: .allowsLocalTesting) != nil && HostServiceAddress(text, policy: policy) == nil
    }

    /// 主機名稱(顯示用)。
    public var hostName: String { url.host() ?? "" }

    /// 埠;沒寫時是 scheme 的預設埠。
    public var port: Int { url.port ?? (url.scheme == "http" ? 80 : 443) }

    /// 舊格式(0.36)、分享與同步 wire 必填的端點欄位：主機名稱與埠，沒有使用者名稱。
    public var legacyEndpoint: SSHEndpoint { SSHEndpoint(host: hostName, port: port, username: "") }

    /// WSS 連線的網址(`/v1/ws`);`http` 位址用 `ws`。
    public var webSocketURL: URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = url.scheme == "http" ? "ws" : "wss"
        components.path = "/v1/ws"
        return components.url!
    }

    /// 以配對碼換裝置權杖(`POST /v1/pair`)。
    public var pairURL: URL { url.appending(path: "v1/pair") }

    /// 裝置撤銷自己的權杖(`POST /v1/revoke`)。
    public var revokeURL: URL { url.appending(path: "v1/revoke") }

    /// 新裝置查自己的核准狀態(`GET /v1/pair/status`,0.58.0 起)。
    public var pairStatusURL: URL { url.appending(path: "v1/pair/status") }

    public var description: String { url.absoluteString }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let address = HostServiceAddress(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a host service address"))
        }
        self = address
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }

    private static func isLoopback(_ host: String) -> Bool {
        host == "127.0.0.1" || host == "localhost" || host == "[::1]" || host == "::1"
    }
}

/// 主機配對指令顯示的 QR code 內容:`purrdr://pair?address=<HTTPS 位址>&code=<配對碼>`。
public struct HostServicePairingLink: Sendable, Equatable {
    public var address: HostServiceAddress
    public var pairingCode: String

    public init(address: HostServiceAddress, pairingCode: String) {
        self.address = address
        self.pairingCode = pairingCode
    }

    public init(url: URL, policy: HostServiceAddress.Policy = .current) throws(HostServicePairingLinkError) {
        guard url.scheme?.lowercased() == "purrdr", url.host()?.lowercased() == "pair" else { throw .notAPairingLink }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let code = items.first { $0.name == "code" }?.value?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let address = items.first(where: { $0.name == "address" })?.value.flatMap({ HostServiceAddress($0, policy: policy) }), !code.isEmpty
        else { throw .malformed }
        self.init(address: address, pairingCode: code)
    }

    /// 是不是配對連結(不檢查內容)。
    public static func isPairingLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "purrdr" && url.host()?.lowercased() == "pair"
    }
}

public enum HostServicePairingLinkError: Error, Equatable, Sendable {
    /// 不是 `purrdr://pair?…` 連結。
    case notAPairingLink
    /// 缺位址或配對碼，或位址不合法。
    case malformed
}

/// 連線配對成功：主機服務發給這支裝置的裝置權杖(GLOSSARY「裝置權杖」)。
public struct PairedDevice: Sendable, Equatable {
    public var deviceID: String
    public var deviceToken: String
    /// 唯讀裝置的寫入類操作會被主機服務拒絕。
    public var readOnly: Bool
    /// 新裝置核准(#904):剛配對的權杖是否還在等已核准的裝置確認。第一台裝置、舊版主機服務與走 SSH 配對的是 `.approved`。
    public var approval: DeviceApproval

    public init(deviceID: String, deviceToken: String, readOnly: Bool, approval: DeviceApproval = .approved) {
        self.deviceID = deviceID
        self.deviceToken = deviceToken
        self.readOnly = readOnly
        self.approval = approval
    }
}

/// 這支裝置的權杖在主機上的核准狀態(purrdr.host#205;GLOSSARY「待核准裝置」)。
public enum DeviceApproval: Sendable, Equatable {
    /// 等已核准的裝置確認:`code` 是要顯示在這支裝置上的 6 位數驗證碼(核准的人在另一支裝置輸入它),`expiresAt` 是作廢時間(RFC 3339)。
    case pending(code: String?, expiresAt: String?)
    case approved
    /// 被已核准的裝置拒絕(猜錯驗證碼太多次也算):權杖已失效。
    case denied
    /// 10 分鐘內沒人核准:權杖已失效。
    case expired

    public var isPending: Bool { if case .pending = self { true } else { false } }
    /// 權杖已失效,要重新配對。
    public var isClosedWithoutApproval: Bool { self == .denied || self == .expired }

    public init(_ approval: HostServiceProtocol.PairApproval?) {
        guard let approval else { self = .approved; return }
        switch approval.status {
        // 不認得的新狀態當作還在等:不誤放行,主機的 10 分鐘作廢仍會讓它結束。
        case .pending, .unrecognized: self = .pending(code: approval.verificationCode, expiresAt: approval.expiresAt)
        case .approved: self = .approved
        case .denied: self = .denied
        case .expired: self = .expired
        }
    }
}

/// 存放每台 HTTPS 主機的裝置權杖。iOS 是 Keychain(`PurrdrFeatures.KeychainDeviceTokenStore`,僅此裝置、解鎖後、不同步)。
public protocol DeviceTokenStore: Sendable {
    func deviceToken(for host: UUID) throws -> String?
    /// `nil` 表示刪除。
    func setDeviceToken(_ token: String?, for host: UUID) throws
}

/// 只存在記憶體的裝置權杖：測試與 UI 測試模式(不碰 Keychain)使用。
public final class InMemoryDeviceTokenStore: DeviceTokenStore {
    private let tokens: Mutex<[UUID: String]>

    public init(tokens: [UUID: String] = [:]) {
        self.tokens = Mutex(tokens)
    }

    public func deviceToken(for host: UUID) throws -> String? {
        tokens.withLock { $0[host] }
    }

    public func setDeviceToken(_ token: String?, for host: UUID) throws {
        tokens.withLock { $0[host] = token }
    }
}

/// HTTPS 連線方式(主機服務)的錯誤。函式庫的錯誤字串不給使用者看，一律換成這裡的情況。
public enum HostServiceError: Error, Equatable, Sendable {
    /// 這支裝置沒有這台主機的裝置權杖(還沒配對，或權杖被刪了)。
    case notPaired
    /// 主機服務不認得這個裝置權杖(close code 4401)。
    case deviceTokenInvalid
    /// 這支裝置的權杖已在主機上撤銷(close code 4401)。
    case deviceTokenRevoked
    /// 配對碼不對或已用過。
    case pairingCodeInvalid
    /// 配對碼過期。
    case pairingCodeExpired
    /// 主機服務不支援這個 app 的協定版本。
    case protocolVersionUnsupported(supported: [Int])
    /// 主機服務連不到 herdr(herdr 沒在跑)。
    case herdrUnavailable
    /// herdr 伺服器太舊，沒有這個功能。
    case herdrCapabilityMissing
    /// 這支裝置在等主機上已連線的裝置核准(`device_pending_approval`)。
    case devicePendingApproval
    /// 這支裝置配對成唯讀，不能做寫入類操作。
    case readOnlyDevice
    /// 要撤銷的裝置不是這台主機配對過的(`device_unknown`)。
    case deviceUnknown
    /// HTTPS 連線方式還不提供這個操作(herdr method 或功能名稱)。
    case unsupported(String)
    /// 主機服務太舊，沒有這個功能;更新主機服務後就能用(`installedVersion` 是 `welcome` 回報的版本)。
    case hostServiceUpdateRequired(HostServiceFeature, installedVersion: String?)
    /// 找不到這個主機名稱(位址打錯)。
    case hostNotFound
    /// 這支裝置不在 tailnet(MagicDNS 名稱查不到，或沒有網路)。
    case notOnTailnet
    /// 名稱查得到但主機沒回應(主機離線或睡著)。
    case unreachable
    /// 連得到主機，但主機服務沒在跑(`tailscale serve` 回 502)。
    case hostServiceNotRunning
    /// 連線中途斷了。主機可能已經執行，不會自動重送。
    case connectionLost
    /// 主機服務的回應讀不懂。
    case unexpectedResponse
    /// 連得到這個位址，但對方不是 Purrdr 主機服務(例如別的網頁:回 404、HTML、不是協定的內容)。
    case notHostService
    /// 送出前比對(`expected_session`)不符：對象的對話已變更，什麼都沒送出(#304)。
    case paneChanged
    /// 這個 pane 的 Send When Done 佇列已滿(20 則)。
    case queueFull
    /// 要刪除或重排的訊息已不在佇列裡(已送出或被別支裝置刪掉)。
    case queueItemUnknown
    /// 啟動 Agent 的參數不在主機服務的允許清單(`agent_argument_not_allowed`);沒有啟動。
    case agentArgumentNotAllowed
    /// 主機關閉了 Claude 的略過權限(`bypass_permissions_disabled`);沒有啟動。只能在主機上重新開啟。
    case bypassPermissionsDisabled
    /// 主機出示的身分簽章驗不過(purrdr.ios#903):不是這台主機的服務,或簽章被竄改。
    case hostIdentityInvalid
    /// 主機的身分和第一次配對時記下的不一樣(purrdr.ios#903);不能一鍵略過。
    case hostIdentityChanged(presented: HostKeyFingerprint, pinned: HostKeyFingerprint)
    /// 已記下主機身分,但這次主機沒有出示(purrdr.ios#903)。
    case hostIdentityMissing(pinned: HostKeyFingerprint)

    /// 要重新配對才能再連(權杖無效或已撤銷);不自動重連。
    public var requiresPairing: Bool {
        switch self {
        case .notPaired, .deviceTokenInvalid, .deviceTokenRevoked: true
        default: false
        }
    }
}
