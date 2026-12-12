import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 主機的儲存。正式實作是 `KeychainHostStore`(主機設定與 pin 存 Keychain,僅本裝置、解鎖後)。
@MainActor
public protocol HostStore: AnyObject {
    func loadHosts() throws -> [HostConfiguration]
    /// 冷啟動用:不阻塞主執行緒的讀取(#590)。預設就在呼叫端讀;Keychain 實作改在背景讀。
    func loadHostsInBackground() async throws -> [HostConfiguration]
    func save(_ host: HostConfiguration) throws
    func delete(_ id: UUID) throws
}

extension HostStore {
    public func loadHostsInBackground() async throws -> [HostConfiguration] { try loadHosts() }
}

/// 新增／編輯主機畫面的 model(行為規格 F1.2、§8.1–8.3)。
///
/// 儲存前必須通過一次連線測試;測試後改了任何欄位都要重測。第一次連線先讓使用者確認 host key 指紋，
/// 確認後才登入;指紋改變時阻擋。測試用暫時連線，測完即拆。
///
/// OpenSSH 主機可用這支裝置的金鑰(Secure Enclave)、匯入的私鑰或密碼登入。祕密欄位在編輯既有主機時
/// 留空 = 保留原本的;祕密與主機設定分開存。
@MainActor
@Observable
public final class HostEditorModel {
    public typealias Phase = HostConnectionPhase
    public typealias HostServiceCheck = PurrdrFeatures.HostServiceCheck

    /// 匯入私鑰的檢查結果。
    public enum KeyCheck: Equatable, Sendable {
        /// 沒有貼上私鑰。
        case empty
        /// 還沒檢查目前的內容(或檢查中)。
        case unchecked
        case valid(SSHPublicKey)
        case invalid(SSHKeyImportError)
    }

    /// 連線方式之下出現的欄位(#250),依畫面順序。
    public enum ConnectionField: Sendable, Equatable {
        case address
        case port
        case username
        /// OpenSSH 的登入方式(這台裝置的金鑰／匯入私鑰／密碼)。
        case signIn
        case pairingCode
        /// herdr 路徑與 Session。
        case advanced
    }

    public var name = ""
    /// SSH 是主機名稱或 IP;HTTPS 是主機服務的主機名稱(埠在 `port`)。
    public var address = ""
    /// 主機服務位址的規則(#696):Release 只收 https。預設跟著 app 入口設的 `HostServiceAddress.Policy.current`。
    public var addressPolicy: HostServiceAddress.Policy = .current
    /// HTTPS 主機的位址是 http 或本機位址、被規則擋下:畫面提示「位址要是 https」。
    public var addressNeedsHTTPS: Bool {
        connectionMethod?.usesHostService == true && HostServiceAddress.isRejected(address.trimmingCharacters(in: .whitespaces), by: addressPolicy)
    }
    /// 使用者改過就不再跟著連線方式換預設值。
    public var port: String {
        get { portText }
        set {
            portText = newValue
            isPortEdited = true
        }
    }
    public var username = ""
    /// 空白為 `herdr`。
    public var herdrPath = ""
    /// 空白為預設 session。
    public var herdrSession = ""
    /// 「詳細資訊」(指紋、herdr Path、Session)一打開是否展開:預設收合，主機已有自訂 herdr 設定才展開(#359)。
    public var detailsExpandedInitially: Bool { !(herdrPath.isEmpty && herdrSession.isEmpty) }
    /// HTTPS 主機要使用者在電腦上執行的配對指令(畫面給拷貝鈕)。
    public static let hostServicePairCommand = "purrdr pair"
    /// 新主機還沒選是 `nil`,這時不出現連線欄位。換方式時，沒手動改過的 Port 換成新方式的預設。
    public var connectionMethod: HostConfiguration.ConnectionMethod? {
        get { chosenMethod }
        set {
            chosenMethod = newValue
            if let newValue, !isPortEdited { portText = String(newValue.defaultPort) }
            if let newValue { applyPreviousConnection(for: newValue) }
        }
    }

    /// 已存的中繼主機改選其他連線方式(#1208 C):用改用中繼前記下的設定預填位址、Port、帳號與登入方式,
    /// 使用者只要確認並測試連線;沒有紀錄就維持空白。只預填一次(同一個畫面再切回去不覆蓋使用者改過的內容)。
    private func applyPreviousConnection(for method: HostConfiguration.ConnectionMethod) {
        guard let existing, existing.connectionMethod == .relay, method != .relay, !prefilled.contains(method),
              let previous = existing.previousConnection(method) else { return }
        prefilled.insert(method)
        if let settings = previous.ssh {
            address = settings.endpoint.host
            loadPort(settings.endpoint.port)
            username = settings.endpoint.username
            herdrPath = settings.herdr.path == "herdr" ? "" : settings.herdr.path
            herdrSession = settings.herdr.session ?? ""
            authentication = previous.authentication ?? .deviceKey
        } else if let hostService = previous.hostService {
            loadHostService(hostService)
        }
    }

    /// 已用先前連線預填過的連線方式。
    private var prefilled: Set<HostConfiguration.ConnectionMethod> = []

    /// 已存的中繼主機先前使用過的連線方式(#1208):編輯頁用白話提示「先前使用:…」,沒有紀錄是空的。
    public var previousConnectionMethods: [HostConfiguration.ConnectionMethod] {
        guard existing?.connectionMethod == .relay else { return [] }
        return existing?.previousConnectionMethods ?? []
    }
    /// OpenSSH 的登入方式。預設用這支裝置的金鑰。
    public var authentication: HostConfiguration.OpenSSHAuthentication = .deviceKey
    /// 編輯既有主機時留空 = 保留原本的密碼。
    public var password = ""
    /// 貼上的 OpenSSH 私鑰。編輯既有主機時留空 = 保留原本的金鑰。
    public var privateKeyText = ""
    /// HTTPS 主機的配對碼(主機配對指令顯示的)。編輯已配對的主機時留空 = 沿用存著的裝置權杖。
    public var pairingCode = ""
    /// 主機圖示(#239)。只改圖示時不必重新測試連線就能儲存。
    public var icon: HostIcon
    public private(set) var phase: Phase {
        get { flow.phase }
        set { flow.phase = newValue }
    }
    /// 這支裝置的公鑰(含註解),`loadDeviceKey()` 之後才有。
    public private(set) var devicePublicKey: SSHPublicKey?
    /// 拿不到裝置金鑰時的說明。
    public private(set) var deviceKeyProblem: DisplayedError?

    /// 是否是編輯既有主機。
    public var isEditing: Bool { existing != nil }

    /// 已存主機的作業系統(新增時還不知道是 `nil`);決定給使用者比對 host key 的指令。
    public var hostOperatingSystem: HostOperatingSystem? { existing?.operatingSystem }

    /// herdr 過舊時能不能由 Purrdr 更新(SSH 才能;HTTPS 請使用者在主機上更新)。
    public var canUpdateHerdr: Bool { connectionMethod?.usesHostService != true }

    /// HTTPS 主機要輸入配對碼：新主機，或這支裝置還沒有它的裝置權杖(例如主機同步帶來的),
    /// 或位址改了(#1269:舊權杖是那台主機發的,不能送到新位址,一定要重新配對)。
    public var needsPairingCode: Bool {
        connectionMethod?.usesHostService == true && (!hasStoredDeviceToken || addressChanged)
    }

    /// 編輯已存的 HTTPS 連線:位址與 Port 跟已存的不同。
    private var addressChanged: Bool {
        guard let saved = existing?.hostService, let entered = HostServiceAddress(addressField: address, portField: port, policy: addressPolicy) else {
            // 還沒填完整的位址:只要跟已存的欄位字面不同就算改了。
            return existing?.hostService.map { $0.hostName != address.trimmingCharacters(in: .whitespaces) } ?? false
        }
        return entered != saved
    }

    /// 這次編輯器作用的連線方式(#1269);沒有 = 新主機或編輯目前使用那一組。
    public let connectionTarget: HostConnectionTarget?

    /// 在已存主機上新增一組連線方式。
    public var isAddingConnection: Bool { if case .add? = connectionTarget { true } else { false } }

    /// 會員已綁定 Cloudflare 帳號(#979):才列出「中繼模式」。未登入、未綁定都不列。
    public var relayAvailable = false

    /// 已存主機改用中繼模式的啟用流程(#1045);沒有中繼執行設定的組合(UI 測試、沒登入後台)是 `nil`。
    public var relayActivation: RelayActivationModel?

    /// 可選的連線方式(依畫面順序)。已存的中繼主機一律列出,不因為會員狀態暫時改變而選不到自己的方式。
    /// 「中繼模式」只在編輯已存主機時列出(有啟用動作):新增主機走引導的「用中繼配對」(#1045)。
    public var selectableMethods: [HostConfiguration.ConnectionMethod] {
        let offersActivation = relayAvailable && isEditing && relayActivation != nil
        return RelayModeAvailability.selectableMethods(relayAvailable: offersActivation || existing?.connectionMethod == .relay)
    }

    /// 已存的(非中繼)主機選了「中繼模式」:下面顯示啟用說明與主要按鈕,不是位址欄位與連線測試。
    public var isChoosingRelayActivation: Bool {
        isEditing && connectionMethod == .relay && existing?.connectionMethod != .relay
    }

    /// 中繼啟用完成後(#1205):主機已在連線測試通過時存下,畫面上的名稱、圖示與連線方式再改不會套用,所以鎖住、不誤導。
    public var isIdentityLocked: Bool { isChoosingRelayActivation && relayActivation?.phase == .done }

    /// 已存的中繼主機:連線沒有可編輯的欄位,只能改名稱與圖示。
    private var isEditingRelayHost: Bool { existing?.connectionMethod == .relay && connectionMethod == .relay }

    /// 目前連線方式要填的欄位;還沒選連線方式時沒有。
    public var connectionFields: [ConnectionField] {
        switch connectionMethod {
        case nil: []
        case .tailscaleSSH?: [.address, .port, .username, .advanced]
        case .openSSH?: [.address, .port, .username, .signIn, .advanced]
        case .https?: [.address, .port, .pairingCode]
        // 中繼模式沒有位址與 Port:由「啟用中繼模式」的動作設定,不問使用者技術欄位(#979)。
        case .relay?: []
        }
    }

    /// 可以輸入文字的欄位(#312):鍵盤焦點與 return 的去向。
    public enum InputField: Hashable, Sendable {
        case name
        case address
        case port
        case username
        case pairingCode
        /// 密碼登入的密碼。
        case password
        /// 匯入的私鑰(多行，return 是換行)。
        case privateKey
        case herdrPath
        case herdrSession
    }

    /// 目前顯示中的輸入欄位，依畫面順序(#346):名稱 → 位址／Port／帳號 → 登入方式 → 進階(連線方式選了才出現這些);隱藏的欄位不在內。
    /// - Parameter showsAdvanced: 「進階」是否展開(展開狀態屬於畫面)。
    public func inputFields(showsAdvanced: Bool) -> [InputField] {
        var fields: [InputField] = [.name]
        for field in connectionFields {
            switch field {
            case .address: fields.append(.address)
            case .port: fields.append(.port)
            case .username: fields.append(.username)
            case .pairingCode: fields.append(.pairingCode)
            case .signIn:
                switch authentication {
                case .password: fields.append(.password)
                case .importedKey:
                    if !keyCheck.isValid { fields.append(.privateKey) }
                case .deviceKey: break
                }
            case .advanced:
                if showsAdvanced { fields += [.herdrPath, .herdrSession] }
            }
        }
        return fields
    }

    /// 單行欄位按 return 要移到的欄位;最後一個(或不在顯示中)是 `nil`,收起鍵盤。
    /// 不在 return 時執行寫入主機的動作(ADR-0002 的同意流程仍要按按鈕)。
    public func inputField(after field: InputField, showsAdvanced: Bool) -> InputField? {
        let fields = inputFields(showsAdvanced: showsAdvanced)
        guard let index = fields.firstIndex(of: field), index + 1 < fields.count else { return nil }
        return fields[index + 1]
    }

    private var chosenMethod: HostConfiguration.ConnectionMethod?
    private var portText = ""
    private var isPortEdited = false
    private let store: any HostStore
    private let existing: HostConfiguration?
    /// 連線測試、主機身分確認、herdr 版本檢查與儲存:與新增主機引導共用(#340)。
    private let flow: HostConnectionFlow

    /// 失敗說明的「詳細資訊」(原始錯誤內容;沒有時 `nil`,#359)。
    public var failureDetails: String? { flow.failureDetails }

    /// 連線失敗的分段診斷(#898);其他失敗沒有。
    package var failureDiagnosis: ConnectionDiagnosis? { flow.failureDiagnosis }

    /// 接上數據用量計量(#353):連線測試與配對的流量記在這台主機底下。
    package func attachTraffic(_ provider: @escaping (UUID) -> TrafficRecording) {
        flow.traffic = provider
    }
    /// 接上舊組權杖的撤銷(spec #1260 收尾):替換連線方式時舊權杖請主機撤銷,失敗由 `HostsModel` 標出可能留有的裝置。
    package func attachTokenRetirement(_ retire: @escaping @MainActor (HostConfiguration, HostSecret?, String) -> Void) {
        flow.retireToken = retire
    }

    /// 測試用:是否已接上舊組權杖的撤銷。
    package var hasTokenRetirement: Bool { flow.retireToken != nil }
    private let originalIcon: HostIcon
    /// 儲存後套用圖示(主機 id 存好才知道)。
    private let saveIcon: @MainActor (HostIcon, UUID) -> Void
    /// 只改名稱時存下新名稱並讓主機清單換名稱(主機 id、新名稱;失敗就不儲存)。
    private let renameHost: @MainActor (UUID, String) throws -> Void
    private let credentials: HostCredentials
    /// 確認 host key 後要繼續的是加入公鑰，不是連線測試。
    private let hostService: HostServiceAccess
    /// 編輯的 HTTPS 主機在這支裝置已有裝置權杖。
    private let hasStoredDeviceToken: Bool
    /// 最近一次檢查的私鑰輸入與結果。
    private var checked: (input: HostSecret, result: KeyCheck)?

    public init(
        store: any HostStore, editing: HostConfiguration? = nil, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = HostServiceAccess(),
        icon: HostIcon = .default, saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        renameHost: @escaping @MainActor (UUID, String) throws -> Void = { _, _ in },
        connectionTarget: HostConnectionTarget? = nil,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        self.store = store
        self.renameHost = renameHost
        self.connectionTarget = connectionTarget
        // 編輯某一組連線方式:欄位照那一組讀(把它當成目前使用);新增一組:欄位是空的(名稱沿用主機)。
        let readable: HostConfiguration?
        switch connectionTarget {
        case .edit(let id)?: readable = editing?.selectingConnection(id)
        case .add?: readable = nil
        case nil: readable = editing
        }
        existing = readable
        flow = HostConnectionFlow(
            store: store, existing: editing, credentials: credentials, hostService: hostService, target: connectionTarget,
            makeChannel: makeChannel)
        self.icon = icon
        originalIcon = icon
        self.saveIcon = saveIcon
        self.credentials = credentials
        self.hostService = hostService
        hasStoredDeviceToken = readable.map {
            $0.connectionMethod.usesHostService && !$0.needsReconfirmation && (try? hostService.tokens.deviceToken(for: $0)) != nil
        } ?? false
        if case .add? = connectionTarget, let editing { name = editing.name }
        guard let editing = readable else { return }
        name = editing.name
        chosenMethod = editing.connectionMethod
        if let settings = editing.ssh {
            address = settings.endpoint.host
            loadPort(settings.endpoint.port)
            username = settings.endpoint.username
            herdrPath = settings.herdr.path == "herdr" ? "" : settings.herdr.path
            herdrSession = settings.herdr.session ?? ""
            authentication = editing.authentication ?? .deviceKey
        } else if let hostServiceAddress = editing.hostService {
            loadHostService(hostServiceAddress)
        }
    }

    /// 從主機分享連結匯入：新主機，欄位帶入分享內容。分享內容附的 host key 指紋視為已確認，
    /// 所以連線測試只接受那一把 key(主機出示別的 key 時一樣阻擋);仍要測試通過才能儲存。
    public convenience init(
        store: any HostStore, importing shared: SharedHost, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = HostServiceAccess(),
        saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        self.init(
            store: store, editing: nil, credentials: credentials, hostService: hostService, saveIcon: saveIcon,
            makeChannel: makeChannel)
        name = shared.name
        chosenMethod = shared.connectionMethod
        if let hostService = shared.hostService {
            loadHostService(hostService)
        } else {
            address = shared.endpoint.host
            loadPort(shared.endpoint.port)
        }
        username = shared.endpoint.username
        herdrPath = shared.herdr.path == "herdr" ? "" : shared.herdr.path
        herdrSession = shared.herdr.session ?? ""
        flow.acceptSharedPin(of: shared)
    }

    /// 從主機配對指令的 QR code(`purrdr://pair?…`)新增 HTTPS 主機：帶入位址與配對碼，名稱預設是主機名稱的第一段。
    public convenience init(
        store: any HostStore, pairing link: HostServicePairingLink, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = HostServiceAccess(),
        saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        self.init(
            store: store, editing: nil, credentials: credentials, hostService: hostService, saveIcon: saveIcon,
            makeChannel: makeChannel)
        apply(link)
    }

    /// 掃到的 QR code 內容(#250):是配對連結就選 HTTPS 並填好位址、Port、配對碼(名稱空白時用主機名稱第一段);不是就不動。
    @discardableResult
    public func applyScannedCode(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let link = try? HostServicePairingLink(url: url, policy: addressPolicy) else { return false }
        apply(link)
        return true
    }

    private func apply(_ link: HostServicePairingLink) {
        chosenMethod = .https
        loadHostService(link.address)
        pairingCode = link.pairingCode
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = link.address.hostName.split(separator: ".").first.map(String.init) ?? link.address.hostName
        }
    }

    /// HTTPS 位址拆成位址欄位與 Port 欄位(舊資料 `https://x:8443` 也一樣)。
    private func loadHostService(_ hostService: HostServiceAddress) {
        address = hostService.hostName
        loadPort(hostService.port)
    }

    /// 帶入已有的 Port;與連線方式的預設不同時視為使用者指定，換方式不覆蓋。
    private func loadPort(_ value: Int) {
        portText = String(value)
        isPortEdited = value != chosenMethod?.defaultPort
    }

    // MARK: - 狀態

    public var canTest: Bool { draft != nil && phase != .testing && phase != .updating && !phase.isAwaitingApproval }

    /// 最近一次測試成功，而且之後沒有改過任何欄位。
    public var canSave: Bool {
        // 啟用中繼模式有自己的主要按鈕;已存的中繼主機沒有連線測試,只能改名稱與圖示。
        if isChoosingRelayActivation || isEditingRelayHost { return changesOnlyAppearance }
        return changesOnlyAppearance || flow.canSave(draft)
    }

    /// 有沒有未儲存的變更(按取消時要確認放棄)。
    public var hasChanges: Bool {
        if isChoosingRelayActivation || isEditingRelayHost, let existing {
            return icon != originalIcon || trimmedName != existing.name
        }
        return settingsChanged || icon != originalIcon
    }

    /// 編輯既有主機時只改了圖示：不必測試連線，儲存也不動主機設定與連線。
    public var changesOnlyIcon: Bool { existing != nil && icon != originalIcon && !settingsChanged }

    /// 編輯既有主機時只改了名稱與(或)圖示(#392):不必測試連線,儲存也不動連線設定。名稱不能是空白。
    public var changesOnlyAppearance: Bool {
        guard let existing, !trimmedName.isEmpty else { return false }
        if isEditingRelayHost { return icon != originalIcon || trimmedName != existing.name }
        guard !connectionChanged, !isChoosingRelayActivation else { return false }
        return icon != originalIcon || trimmedName != existing.name
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var secretsEntered: Bool { !(password.isEmpty && privateKeyText.isEmpty && pairingCode.isEmpty) }

    /// 連線設定(位址、帳號、登入方式、祕密…)有沒有改;名稱與圖示不算。
    private var connectionChanged: Bool {
        guard let existing else { return true }
        guard let draft else { return true }
        return secretsEntered || !draft.connection.sameSettings(as: existing.connection)
    }

    private var settingsChanged: Bool {
        guard let existing else {
            // 新增一組連線方式:名稱是沿用主機的,不算使用者輸入。
            if isAddingConnection { return secretsEntered || !(address.isEmpty && username.isEmpty && herdrPath.isEmpty && herdrSession.isEmpty) }
            return secretsEntered || !(name.isEmpty && address.isEmpty && username.isEmpty && herdrPath.isEmpty && herdrSession.isEmpty)
        }
        guard let draft else { return true }
        return secretsEntered || draft.name != existing.name || !draft.connection.sameSettings(as: existing.connection)
    }

    /// 匯入私鑰的檢查結果(只看目前的內容)。
    public var keyCheck: KeyCheck {
        guard authentication == .importedKey, let entered = enteredSecret else { return .empty }
        guard let checked, checked.input == entered else { return .unchecked }
        return checked.result
    }

    /// 編輯既有主機、登入方式沒變時，可以不重新輸入祕密。
    public var hasStoredSecret: Bool {
        guard authentication != .deviceKey else { return false }
        if existing?.connectionMethod == .openSSH { return existing?.authentication == authentication }
        // 改用中繼前是 OpenSSH(#1208):祕密還在,登入方式沒變就沿用。
        return existing?.connectionMethod == .relay && existing?.previousConnection(.openSSH)?.authentication == authentication
    }

    /// 目前信任的指紋(已存或剛確認)。顯示用。
    public var hostKeyFingerprint: HostKeyFingerprint? {
        guard case .ssh(let ssh) = draft?.connection else { return nil }
        return ssh.settings.hostKeyPin
    }

    // MARK: - 動作

    /// 連線測試：主機 OS、herdr 版本、snapshot、agent 整合。
    public func test() async {
        guard let draft else { return }
        await flow.test(draft)
    }

    /// 配對拿到的權杖沒存下來(取消、離開編輯器):請主機撤銷，主機不留沒用的權杖。
    public func discardUnsavedPairing() { flow.discardUnsavedPairing() }

    /// 檢查貼上的私鑰(格式、種類、有沒有 passphrase)。在背景做，不卡住打字。
    public func checkKey() async {
        guard authentication == .importedKey, let entered = enteredSecret, case .privateKey(let text, _) = entered,
              checked?.input != entered else { return }
        let result = await Task.detached { () -> KeyCheck in
            do throws(SSHKeyImportError) {
                return KeyCheck.valid(try SSHPrivateKey(openSSH: text).publicKey)
            } catch {
                return KeyCheck.invalid(error)
            }
        }.value
        checked = (entered, result)
    }

    /// 匯入的金鑰不能用(例如 RSA):改用這支裝置的金鑰，並清掉貼上的私鑰。
    public func useDeviceKeyInstead() {
        authentication = .deviceKey
        privateKeyText = ""
    }

    /// 取得這支裝置的公鑰(第一次會在 Secure Enclave 產生金鑰)。
    public func loadDeviceKey() async {
        guard devicePublicKey == nil else { return }
        switch await DeviceKeyOnboarding.load(from: credentials) {
        case .success(let key):
            devicePublicKey = key
            deviceKeyProblem = nil
        case .failure(let error):
            deviceKeyProblem = DisplayedError(error: error)
        }
    }

    // MARK: - 這支裝置的金鑰三步(#346)

    /// 金鑰登入的三步，全在編輯頁同一頁:打開終端機、貼上把公鑰加進電腦的指令、回來測試連線。
    /// 公鑰還沒取得時是空的。不需要密碼。
    public var deviceKeySteps: [AddHostGuideInstruction] {
        guard let key = devicePublicKey else { return [] }
        return [AddHostGuideInstruction(text: String(localized: "On that host, open Terminal. On Windows, open PowerShell."))]
            + DeviceKeyOnboarding.commands(for: key, system: nil)
            + [AddHostGuideInstruction(text: String(localized: "Come back here and tap Test Connection."))]
    }

    /// 取消進行中的測試。
    public func cancelTest() { flow.cancelTest() }

    /// 信任主機剛剛出示的那一把 key,再重新測試。永遠不清空 pin 然後信任下一個回應者(行為規格 §8.2)。
    public func trustPresentedHostKey() async {
        guard let draft, flow.trustPresentedHostKey(for: draft) else { return }
        await test()
    }

    /// 不信任、不更新、不加入公鑰：回到編輯。
    public func dismissPrompt() {
        phase = .editing
    }

    /// 使用者確認後在主機上更新 herdr(macOS／Linux 是 `herdr update --handoff`),再重新測試。
    /// Windows 的伺服器不會交接到新版：先請使用者在主機上重啟伺服器，不馬上重測(重測只會再看到舊版)。
    public func updateHerdr() async {
        guard let draft, await flow.updateHerdr(draft) else { return }
        await test()
    }

    /// 儲存。測試沒通過或之後改過欄位就不存;寫入失敗時留在編輯器並說明原因。
    @discardableResult
    public func save() -> HostConfiguration? {
        if changesOnlyAppearance, let existing {
            var renamed = existing
            if trimmedName != existing.name {
                renamed.name = trimmedName
                do { try renameHost(existing.id, trimmedName) } catch { return nil }
            }
            if icon != originalIcon { saveIcon(icon, existing.id) }
            return renamed
        }
        guard let host = flow.save(draft) else { return nil }
        if icon != originalIcon { saveIcon(icon, host.id) }
        return host
    }

    // MARK: - 內部

    private typealias Draft = HostConnectionDraft
    private typealias SSHDraft = SSHConnectionDraft

    /// OpenSSH 時的登入方式;Tailscale SSH 為 `nil`。
    private var selectedAuthentication: HostConfiguration.OpenSSHAuthentication? {
        connectionMethod == .openSSH ? authentication : nil
    }

    /// 這次輸入的祕密(沒輸入為 `nil`)。
    private var enteredSecret: HostSecret? {
        switch selectedAuthentication {
        case .password?:
            password.isEmpty ? nil : .password(password)
        case .importedKey?:
            privateKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : .privateKey(privateKeyText, passphrase: nil)
        case .deviceKey?, nil:
            nil
        }
    }

    /// 祕密是否齊全：需要祕密的方式要有輸入(匯入的私鑰要檢查通過)或沿用已存的。
    private var hasUsableSecret: Bool {
        switch selectedAuthentication {
        case .password?:
            enteredSecret != nil || hasStoredSecret
        case .importedKey?:
            enteredSecret == nil ? hasStoredSecret : keyCheck.isValid
        case .deviceKey?, nil:
            true
        }
    }

    private var draft: Draft? {
        guard let connectionMethod else { return nil }
        if connectionMethod.usesHostService { return hostServiceDraft }
        let name = name.trimmingCharacters(in: .whitespaces)
        let address = address.trimmingCharacters(in: .whitespaces)
        let username = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !address.isEmpty, !username.isEmpty, hasUsableSecret,
              let port = Int(port.trimmingCharacters(in: .whitespaces)), (1...65_535).contains(port) else { return nil }
        let endpoint = SSHEndpoint(host: address, port: port, username: username)
        let settings = HostConfiguration.SSHSettings(
            endpoint: endpoint, herdr: HerdrInstallation(path: herdrPath, session: herdrSession), hostKeyPin: flow.pin(for: endpoint))
        return Draft(name: name, connection: .ssh(SSHDraft(settings: settings, authentication: selectedAuthentication, secret: enteredSecret)))
    }

    /// HTTPS 主機：名稱、https 位址，以及配對碼(已存的 HTTPS 主機可以不填，沿用存著的權杖)。
    private var hostServiceDraft: Draft? {
        let name = name.trimmingCharacters(in: .whitespaces)
        // 配對碼是大寫字母：硬體鍵盤與貼上打的小寫也算(#236)。
        let code = pairingCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard !name.isEmpty, let address = HostServiceAddress(addressField: address, portField: port, policy: addressPolicy) else { return nil }
        guard !code.isEmpty || !needsPairingCode else { return nil }
        return Draft(name: name, connection: .https(address, pairingCode: code.isEmpty ? nil : code))
    }
}

private extension HostConfiguration.ConnectionMethod {
    /// 加入主機頁的 Port 預設(#250)。
    var defaultPort: Int { usesHostService ? 443 : 22 }
}

extension HostEditorModel.KeyCheck {
    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}
