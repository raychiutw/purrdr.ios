import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 引導裡「在電腦上做一件事」的一步:一句話，可帶可拷貝的指令或連結。文字已依 app 語言翻譯。
public struct AddHostGuideInstruction: Equatable, Sendable {
    public var text: String
    /// 可拷貝與分享到電腦的指令。
    public var command: String?
    /// 可開啟與分享到電腦的網頁(例：Tailscale 下載頁)。
    public var link: URL?
    /// 連結按鈕上的字。
    public var linkTitle: String?
    /// 可收合的進階區子項目;非空時畫面把這一步呈現成以 `detailsTitle` 為標題的收合區。
    public var details: [AddHostGuideInstruction]
    public var detailsTitle: String?

    public init(
        text: String, command: String? = nil, link: URL? = nil, linkTitle: String? = nil,
        details: [AddHostGuideInstruction] = [], detailsTitle: String? = nil
    ) {
        self.text = text
        self.command = command
        self.link = link
        self.linkTitle = linkTitle
        self.details = details
        self.detailsTitle = detailsTitle
    }
}

/// 新增主機引導(#341,spec #332):一頁只問一件事的狀態機。
///
/// 只負責「問什麼、順序、文字」:連線測試、主機身分確認、儲存都交給共用的 `HostConnectionFlow`(#340)。
/// 步驟資料集中在這裡(依作業系統與連線方式組出步驟與指令),畫面只呈現;後續票(原生 SSH、HTTPS、失敗提醒)加步驟與答案即可。
/// 有 Tailscale SSH、原生 SSH 與 HTTPS 路徑,以及匯入與待配對的捷徑。
@MainActor
@Observable
public final class AddHostGuideModel {
    public enum Step: Hashable, Sendable {
        case kind
        case system
        /// HTTPS:在電腦上裝主機服務。
        case install
        /// HTTPS:配對(掃 QR code 或手動輸入)。
        case pair
        case networkScope
        case awayMethod
        case publicAddress
        case publicSetup
        case sshMethod
        /// 讓電腦接受連線。
        case enable
        /// 原生 SSH:在哪裡連(家裡、Tailscale、對外)。
        case location
        /// 主機名稱、Port、帳號。
        case details
        /// 原生 SSH:密碼或金鑰。
        case login
        /// 密碼,或匯入的私鑰。
        case credential
        /// 金鑰三步:打開終端機、貼上指令、測試連線。
        case keySetup
        /// 測試連線(含第一次連線的信任確認)。
        case test
        /// 存好 SSH 主機後:檢查主機服務,沒裝或太舊就徵求同意代裝(ADR-0018、#778)。
        case hostService
        /// 「還差一步」(#1580):主機連上了,herdr 還沒準備好。
        case herdrSetup
        case finished
    }

    /// 最後一頁的通知選項(#675):登入了給這台主機的開關,沒登入就一行登入提示。
    public enum NotificationOffer: Equatable, Sendable {
        case toggle
        case signIn
    }

    public enum NotificationNote: Equatable, Sendable {
        case turnOn
        case signInRequired
        case readOnly
        case needsPairing

        public var text: String {
            switch self {
            case .turnOn:
                String(localized: "Turn this on to get a notification on this phone when an Agent needs your reply or finishes. Afterwards, open this host in Settings and tap “Send Test Notification” to check it works.")
            case .signInRequired:
                String(localized: "Sign in to your account to get a notification on this phone when an Agent needs your reply or finishes.")
            case .readOnly:
                String(localized: "This device can only view this host, so it can’t turn on notifications.")
            case .needsPairing:
                String(localized: "Pair this device with the host first. Then you can turn on notifications.")
            }
        }
    }

    public func notificationNote(support: HostPushSupport, isReadOnly: Bool, isOn: Bool) -> NotificationNote? {
        guard let notificationOffer else { return nil }
        if notificationOffer == .signIn { return .signInRequired }
        switch support {
        case .needsPairing: return .needsPairing
        case .demoHost, .unsupported, .needsHostService: return nil
        case .supported: return isReadOnly ? .readOnly : (isOn ? nil : .turnOn)
        }
    }

    public enum Kind: Hashable, Sendable {
        case ssh
        case https
        /// 中繼模式:走現有的中繼設定流程,不疊引導步驟。
        case relay
    }

    public enum SSHMethod: Hashable, Sendable {
        case tailscale
        /// 一般 SSH(帳號加密碼或金鑰)。
        case native
    }

    /// 原生 SSH 從哪裡連到電腦。
    public enum Location: Hashable, Sendable {
        /// 只在家裡(同一個 Wi-Fi)。
        case home
        /// 透過 Tailscale(MagicDNS 名稱或 Tailscale IP)。
        case viaTailscale
        /// 對外 IP 或網域。
        case outside
    }

    /// 底部面板要不要顯示:欄位聚焦(鍵盤升起)時收起,不蓋住欄位(#812)。
    public nonisolated static func showsBottomPanel(editing field: Field?) -> Bool {
        field == nil
    }

    /// 焦點改變後要捲到哪裡(#832):欄位聚焦時捲到那個欄位(鍵盤與鍵盤上方的「完成／下一步」列不蓋住它);
    /// 收起鍵盤後底部面板回來,捲回剛才的欄位,配對頁展開手動輸入時捲到整組欄位的底部(三個欄位都在面板上方點得到)。
    public enum ScrollTarget: Hashable, Sendable {
        case field(Field)
        case pairBottom
    }

    public nonisolated static func scrollTarget(
        after previous: Field?, focus: Field?, step: Step, manualPairingExpanded: Bool
    ) -> ScrollTarget? {
        if let focus { return .field(focus) }
        if step == .pair, manualPairingExpanded { return .pairBottom }
        return previous.map { .field($0) }
    }

    /// 要填的欄位(附「怎麼查」)。
    public enum Field: Hashable, Sendable {
        case address
        case port
        case username
        /// HTTPS 配對:主機服務位址、Port、配對碼。
        case pairAddress
        case pairPort
        case pairingCode
        /// 原生 SSH 的密碼、匯入的私鑰(多行)。
        case password
        case privateKey
        case publicAddress
        /// 配對頁「自己的網域或 IP」。
        case ownAddress

        /// return 鍵移到的下一欄;最後一欄或沒有 return 的欄位是 `nil`(收鍵盤，#312)。
        public var next: Field? {
            switch self {
            case .address: .port
            case .port: .username
            case .pairAddress: .pairPort
            case .pairPort: .pairingCode
            case .username, .pairingCode, .password, .privateKey, .publicAddress, .ownAddress: nil
            }
        }
    }

    /// 從別處帶著資料進來的捷徑(#344):跳過前面的步驟。
    public enum Shortcut: Sendable {
        /// 配對 QR code 的連結。
        case importLink(URL)
        /// 同步來、這支裝置還沒配對的 HTTPS 主機。
        case needsPairing(HostConfiguration)
    }

    public enum ShortcutError: Error, Equatable, Sendable {
        /// 引導接不了(例如缺主機服務位址的 HTTPS 主機)。
        case needsEditor
    }

    public private(set) var step: Step = .system
    /// 預設推薦 SSH。
    public var kind: Kind = .ssh
    public private(set) var system: HostOperatingSystem?
    public private(set) var sshMethod: SSHMethod?
    public private(set) var location: Location?
    public private(set) var authentication: HostConfiguration.OpenSSHAuthentication?
    /// 密碼路徑填的密碼。
    public var password = ""
    /// 匯入私鑰路徑貼上的私鑰。
    public var privateKey = ""
    /// 這支裝置的公鑰(金鑰路徑;`loadDeviceKey()` 取得)。
    public private(set) var devicePublicKey: SSHPublicKey?
    /// 拿不到裝置金鑰時的說明。
    public private(set) var deviceKeyProblem: DisplayedError?
    public var address = ""
    public var port = "22"
    /// HTTPS:主機服務的位址(主機名稱)、Port 與配對碼。
    /// 手動配對的位址與 Port。使用者沒改過就跟著「自己的網域或 IP」那一欄走(同一個來源),改過的那一欄留著使用者的內容。
    public var pairAddress: String {
        get { addressSource.value(or: followedOwnAddress.map { Self.field($0.host) } ?? "") }
        set { addressSource.type(newValue, showing: pairAddress) }
    }
    public var pairPort: String {
        get { portSource.value(or: String(automaticPairPort)) }
        set { portSource.type(newValue, showing: pairPort) }
    }
    private var addressSource = PairingFieldSource.automatic
    private var portSource = PairingFieldSource.automatic
    /// 手動欄有使用者自己填的或掃到的位址(不含跟著上面那一欄帶入的)。
    public var hasManualAddress: Bool { !addressSource.value(or: "").isEmpty }
    private var followedOwnAddress: HostOwnAddress? {
        pairingRoute == .ownAddress ? try? HostOwnAddress(ownAddress) : nil
    }
    private var automaticPairPort: Int {
        if addressSource == .automatic, let port = followedOwnAddress?.port { return port }
        return PairingFieldSource.defaultHTTPSPort(host: Self.hostName(pairAddress, policy: addressPolicy), route: pairingRoute)
    }
    private static func field(_ host: String) -> String { host.contains(":") ? "[\(host)]" : host }
    private static func hostName(_ typed: String, policy: HostServiceAddress.Policy) -> String {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        return HostServiceAddress(typed, policy: policy)?.hostName ?? typed
    }
    /// 主機服務位址的規則(#696):Release 只收 https。預設跟著 app 入口設的 `HostServiceAddress.Policy.current`。
    public var addressPolicy: HostServiceAddress.Policy = .current
    /// 手動輸入的位址是 http 或本機位址、被規則擋下:畫面提示「位址要是 https」。
    public var pairAddressNeedsHTTPS: Bool {
        HostServiceAddress.isRejected(pairAddress.trimmingCharacters(in: .whitespaces), by: addressPolicy)
    }
    public var pairingCode = ""
    /// 配對頁的二選一;換來換去填過的內容都留著。
    public var pairingRoute = HostPairingRoute.tailscale {
        didSet { if pairingRoute != oldValue { resumeClearedFields() } }
    }
    /// 「自己的網域或 IP」那一欄。
    public var ownAddress = "" {
        didSet { if ownAddress != oldValue { resumeClearedFields() } }
    }
    public var username = ""
    public var publicAddress = ""
    @ObservationIgnored private var scannedListenPort: Int?
    /// 儲存完成的主機。
    public private(set) var savedHost: HostConfiguration?
    /// 主機服務那一頁的檢查、同意、代裝(存好 SSH 主機且有接上安裝器時才有)。
    public private(set) var hostServiceInstall: HostServiceInstallModel?
    /// 最後一頁的通知選項(`loadNotificationOffer()` 之後才有)。
    public private(set) var notificationOffer: NotificationOffer?
    @ObservationIgnored private var makeAgentIntegration: (@MainActor (HostConfiguration) -> (model: AgentIntegrationModel, enabled: () -> Set<AgentID>)?)?
    /// 引導結束時背景送出的啟用(測試等它做完)。
    @ObservationIgnored private(set) var activationTask: Task<Void, Never>?
    public var phase: HostConnectionPhase { flow.phase }
    public var canSave: Bool { flow.canSave(draft) }
    /// 從外部連結直接到測試頁:先顯示位址，使用者按下才測試(`testConnection()` 之後為 `false`)。
    public private(set) var awaitsTestConfirmation = false
    /// 測試頁顯示的完整連線目標(`主機:Port`，SSH 前面加帳號)。
    public var connectionTarget: String {
        if kind == .https { return "\(pairAddress):\(pairPort)" }
        return "\(username)@\(address):\(port)"
    }

    @ObservationIgnored private let flow: HostConnectionFlow
    @ObservationIgnored private let credentials: HostCredentials
    @ObservationIgnored private let isSignedIn: @MainActor () async -> Bool
    /// 匯入或待配對時沿用的主機名稱。
    @ObservationIgnored private var presetName: String?
    /// 匯入的原生 SSH 連結:選完電腦種類直接到登入方式。
    @ObservationIgnored private var history: [Step] = []
    @ObservationIgnored private var makeHostServiceInstaller: (@MainActor (HostConfiguration) -> HostServiceInstaller?)?
    /// 儲存時 `history` 會清空,完成頁之前疊著的頁留在這裡給 `pages`。
    @ObservationIgnored private var archivedPages: [Step] = []

    public init(
        store: any HostStore, dependencies: HostConnectionDependencies,
        existing: HostConfiguration? = nil, isSignedIn: @escaping @MainActor () async -> Bool = { false }
    ) {
        let credentials = dependencies.sshCredentials
        self.credentials = credentials
        self.isSignedIn = isSignedIn
        flow = HostConnectionFlow(
            store: store, existing: existing, dependencies: dependencies)
    }

    /// 帶著資料進來:匯入配對 QR code(資料已齊直接到測試連線)或待配對(直接到配對)。
    public convenience init(
        store: any HostStore, dependencies: HostConnectionDependencies,
        isSignedIn: @escaping @MainActor () async -> Bool = { false },
        shortcut: Shortcut, addressPolicy: HostServiceAddress.Policy = .current
    ) throws {
        switch shortcut {
        case .needsPairing(let host):
            guard let address = host.hostService else { throw ShortcutError.needsEditor }
            self.init(
                store: store, dependencies: dependencies, existing: host, isSignedIn: isSignedIn)
            kind = .https
            presetName = host.name
            load(address)
            step = .pair
        case .importLink(let url):
            if HostServicePairingLink.isPairingLink(url) {
                let link = try HostServicePairingLink(url: url, policy: addressPolicy)
                self.init(
                    store: store, dependencies: dependencies, isSignedIn: isSignedIn)
                self.addressPolicy = addressPolicy
                kind = .https
                load(link)
                scannedListenPort = HostServiceInstallGuide.listenPort(of: link.address)
                if pairReach == .sameNetwork {
                    step = .networkScope
                } else {
                    step = .test
                    awaitsTestConfirmation = true
                }
                return
            }
            // 只認配對連結(QR code);主機分享連結已移除。
            throw ShortcutError.needsEditor
        }
    }

    /// 失敗說明的「詳細資訊」(原始錯誤內容;沒有時 `nil`,#359)。
    public var failureDetails: String? { flow.failureDetails }

    /// 連線失敗的分段診斷(#898);其他失敗沒有。
    package var failureDiagnosis: ConnectionDiagnosis? { flow.failureDiagnosis }
    package var herdrUpdate: HerdrRemoteUpdateModel? { flow.herdrUpdate(for: draft) }
    package func setReportUnknown(_ report: @escaping @MainActor (Set<InterpretationKind>) -> Void) { flow.reportUnknown = report }

    /// 接上數據用量計量(#353):連線測試與配對的流量記在這台新主機底下。
    package func attachTraffic(_ provider: @escaping (UUID) -> TrafficRecording) {
        flow.traffic = provider
    }


    /// 接上主機服務安裝器:存好 SSH 主機後多一頁檢查與徵求安裝同意。沒接(Demo、測試)就照舊直接完成。
    package func attachHostServiceInstaller(_ make: @escaping @MainActor (HostConfiguration) -> HostServiceInstaller?) {
        makeHostServiceInstaller = make
    }

    /// 中繼模式引導(#1330、purrdr.host#329):選中繼服務、設定碼、掃 QR、終端機核准的 model;沒接(Demo、測試、沒有中繼執行設定)就沒有入口。
    public private(set) var relaySetup: RelaySetupModel?
    /// 「中繼模式」要不要顯示:不需要登入或 Cloudflare 權杖,有引導 model 就顯示。
    public var offersRelaySetup: Bool { relaySetup != nil }

    package func attachRelaySetup(_ model: RelaySetupModel?) {
        relaySetup = model
        if let system { model?.system = system }
    }

    /// 接上 Agent 啟用(#1487):存好主機(且主機服務就緒)後,對已啟用(偵測到並預設啟用)的 Agent 在背景送啟用,不多一頁、沒有同意畫面。沒接(Demo、測試)就直接完成。
    package func attachAgentIntegration(
        _ make: @escaping @MainActor (HostConfiguration) -> (model: AgentIntegrationModel, enabled: () -> Set<AgentID>)?
    ) {
        makeAgentIntegration = make
    }

    private func load(_ link: HostServicePairingLink) {
        load(link.address)
        pairingCode = link.pairingCode
    }

    private func load(_ address: HostServiceAddress) {
        loadedAddress = address
        addressSource = .loaded(address.hostName)
        portSource = .loaded(String(address.port))
    }

    // MARK: - 還差一步(#1580)

    public private(set) var herdrSetup: HerdrSetupModel?
    /// 主機上一個 Agent 都沒有:完成頁建議下一步。
    public private(set) var suggestsAgent = false

    @ObservationIgnored private var makeHerdrSetup: (@MainActor (HostConfiguration) -> HerdrSetupModel?)?

    /// 接上協助準備 herdr。沒接(測試)就直接完成。
    package func attachHerdrSetup(_ make: @escaping @MainActor (HostConfiguration) -> HerdrSetupModel?) {
        makeHerdrSetup = make
    }

    /// 「還差一步」這一頁要做什麼;`nil` 是還沒讀到主機上的工具。
    public enum ToolPage: Equatable, Sendable {
        /// Purrdr 代為安裝或啟動。
        case purrdr
        /// 工具清單暫時讀不到:再試一次或之後再設定,不叫人安裝任何工具。
        case unreadable
        /// 使用者在主機上照步驟連接這個工具。
        case connect(HostADEs.Tool)
        /// 一個都沒有:請使用者選。
        case choose([HostADEs.Tool])
    }

    public private(set) var toolPage: ToolPage?
    /// 使用者在「選一個」那一頁選的工具。
    public private(set) var chosenToolID: String?
    @ObservationIgnored private var toolChoices: [HostADEs.Tool] = []
    @ObservationIgnored private var makeADEStatus: (@MainActor (HostConfiguration) -> ADEStatusModel?)?
    @ObservationIgnored private var adeStatus: ADEStatusModel?
    @ObservationIgnored private var adeSleep: Sleep = Sleeping.task
    /// 主機作業系統(連接步驟的指令用)。
    public var toolSystem: HostOperatingSystem? { adeStatus?.system ?? savedHost?.operatingSystem }

    package func attachADEStatus(_ make: @escaping @MainActor (HostConfiguration) -> ADEStatusModel?, sleep: @escaping Sleep = Sleeping.task) {
        makeADEStatus = make
        adeSleep = sleep
    }

    /// 每按一次「再試一次」加一,讓畫面重跑這一頁。
    public private(set) var toolReadAttempt = 0
    public func retryToolRead() { toolReadAttempt += 1 }

    public func chooseTool(_ tool: HostADEs.Tool) {
        chosenToolID = tool.id
        toolPage = Self.page(for: tool)
    }

    public func chooseAnotherTool() {
        chosenToolID = nil
        toolPage = .choose(toolChoices)
    }

    private static func page(for tool: HostADEs.Tool) -> ToolPage {
        tool.startsChats ? .purrdr : .connect(tool)
    }

    /// 依主機上的工具決定這一頁做什麼。回傳 `true` 表示交給代為安裝(或主機不能查詢)。
    private func resolveTools(for host: HostConfiguration) async -> Bool {
        if adeStatus == nil { adeStatus = makeADEStatus?(host) }
        guard let adeStatus else { return true }
        while true {
            await adeStatus.refresh()
            guard !Task.isCancelled, step == .herdrSetup else { return false }
            guard case .loaded(let reported) = adeStatus.content else {
                // 舊版主機服務不能查:照原本代為安裝的流程。
                guard adeStatus.lastReadFailed else { return true }
                toolPage = .unreadable
                guard (try? await adeSleep(ADEStatusModel.interval)) != nil else { return false }
                continue
            }
            let ades = HostADEs(reported: reported, link: .init())
            // Purrdr 代管的工具能用時照原本的流程走(它還會建議啟動 Agent)。
            if ades.purrdrManaged?.isUsable == true { return true }
            let candidates: [HostADEs.Tool]
            switch ades.nextStep {
            case .none:
                if toolPage != nil { archivedPages.append(.herdrSetup) }
                completeWithAgents()
                return false
            case .setUp(let tool): candidates = [tool]
            case .choose(let tools): candidates = tools
            }
            toolChoices = candidates
            if let chosen = ades.tools.first(where: { $0.id == chosenToolID }) {
                toolPage = Self.page(for: chosen)
            } else if candidates.count == 1, let only = candidates.first {
                toolPage = Self.page(for: only)
            } else {
                toolPage = .choose(candidates)
            }
            if toolPage == .purrdr { return true }
            guard (try? await adeSleep(ADEStatusModel.interval)) != nil else { return false }
        }
    }

    /// 「還差一步」在前景且看得到時跑:herdr 本來就好就直接完成(不多一頁),裝好或啟動後自動往下。
    public func runHerdrSetup() async {
        guard step == .herdrSetup, let host = savedHost else { return }
        guard await resolveTools(for: host) else { return }
        toolPage = .purrdr
        if herdrSetup == nil {
            guard let model = makeHerdrSetup?(host) else { return completeWithAgents() }
            await model.refresh()
            guard step == .herdrSetup else { return }
            if case .ready(let suggests) = model.status {
                suggestsAgent = suggests
                return completeWithAgents()
            }
            herdrSetup = model
        }
        await herdrSetup?.run()
        guard step == .herdrSetup, case .ready(let suggests)? = herdrSetup?.status else { return }
        suggestsAgent = suggests
        archivedPages.append(.herdrSetup)
        completeWithAgents()
    }

    /// 「稍後再裝」:主機已經存好,直接完成;herdr 沒好時送啟用沒有用。
    public func postponeHerdrSetup() {
        guard step == .herdrSetup else { return }
        archivedPages.append(.herdrSetup)
        step = .finished
    }

    /// 中繼配對完成後:herdr 還沒好就留在引導(回傳 `true`)。
    package func adoptRelayHost(_ host: HostConfiguration) async -> Bool {
        guard let model = makeHerdrSetup?(host) else { return false }
        await model.refresh()
        guard case .notReady = model.status else { return false }
        savedHost = host
        archivedPages = history + [step]
        history.removeAll()
        herdrSetup = model
        step = .herdrSetup
        return true
    }

    // MARK: - 進度

    public var canGoBack: Bool { !history.isEmpty && step != .finished }

    /// 畫面上疊著的頁(#622:每一步是一頁 push,系統返回鈕對應 `back()`):從第一頁到目前這一步。
    /// 儲存後到完成頁時,前面的頁照舊留著(完成頁沒有上一步,返回鈕隱藏)。
    public var pages: [Step] {
        switch step {
        case .finished, .hostService, .herdrSetup: archivedPages + [step]
        default: history + [step]
        }
    }

    /// 目前第幾步、共幾步(VoiceOver 與進度點)。
    public var progress: (position: Int, total: Int) {
        let path: [Step]
        switch (kind, sshMethod) {
        case (.https, _): path = Self.httpsPath
        case (_, .native?): path = Self.nativePath
        default: path = Self.sshPath
        }
        let current: Step =
            switch step {
            case .keySetup: .credential
            case .networkScope, .awayMethod, .publicAddress, .publicSetup: .pair
            default: step
            }
        return ((path.firstIndex(of: current) ?? path.count - 1) + 1, path.count)
    }

    private static let sshPath: [Step] = [.system, .kind, .sshMethod, .enable, .details, .test]
    private static let nativePath: [Step] = [.system, .kind, .sshMethod, .enable, .location, .details, .login, .credential, .test]
    private static let httpsPath: [Step] = [.system, .kind, .install, .pair, .test]

    /// 目前這一頁的「下一步」按鈕能不能按(開啟 SSH 那頁一律可以)。
    public var canAdvance: Bool {
        switch step {
        case .enable, .install: true
        case .location: false
        case .details: sshDraft != nil
        case .pair: httpsDraft != nil
        case .publicAddress: (try? HostPublicAddress(publicAddress)) != nil
        case .credential:
            switch authentication {
            case .password?: !password.isEmpty
            case .importedKey?: (try? SSHPrivateKey(openSSH: privateKey)) != nil
            default: false
            }
        case .keySetup: devicePublicKey != nil
        default: false
        }
    }

    // MARK: - 選擇

    public func choose(_ kind: Kind) {
        self.kind = kind
        switch kind {
        case .ssh: push(.sshMethod)
        case .https: push(.install)
        case .relay: break
        }
    }

    public func choose(_ system: HostOperatingSystem) {
        correctSystem(system)
        push(.kind)
    }

    /// 改主機的系統但不換頁(安裝頁上的系統選擇)。
    public func correctSystem(_ system: HostOperatingSystem) {
        self.system = system
        relaySetup?.system = system
    }

    /// 連線方式頁的建議:Mac 是 HTTPS(Tailscale SSH 要另裝開源版本),其他系統是 SSH。
    public var recommendedKind: Kind { system == .macOS ? .https : .ssh }

    /// 第一層選項:HTTPS、SSH(建議的排前面)、中繼(有中繼設定才列)。
    public var availableKinds: [Kind] {
        var kinds: [Kind] = recommendedKind == .https ? [.https, .ssh] : [.ssh, .https]
        if offersRelaySetup { kinds.append(.relay) }
        return kinds
    }

    public func choose(_ method: SSHMethod) {
        sshMethod = method
        switch method {
        case .tailscale: push(.enable)
        case .native: push(.enable)
        }
    }

    public func choose(_ location: Location) {
        self.location = location
        push(.details)
    }

    /// 選登入方式:密碼、這支裝置的金鑰,或匯入現有私鑰(其他方式)。
    public func choose(authentication: HostConfiguration.OpenSSHAuthentication) {
        self.authentication = authentication
        push(authentication == .deviceKey ? .keySetup : .credential)
    }

    /// SSH 方式在選單上的標示。
    public enum MethodBadge: Equatable, Sendable {
        case recommended
        case advanced
    }

    /// Tailscale SSH:Mac 要另裝開源 tailscaled,標進階;其他系統是建議。原生 SSH 不標示。
    public func badge(for method: SSHMethod) -> MethodBadge? {
        switch method {
        case .tailscale: system == .macOS ? .advanced : .recommended
        case .native: nil
        }
    }

    /// 選了作業系統之後可選的 SSH 方式:Windows 沒有 Tailscale SSH,只有 SSH。
    public var availableSSHMethods: [SSHMethod] {
        system == .windows ? [.native] : [.tailscale, .native]
    }

    // MARK: - 步驟內容

    /// 「讓電腦接受連線」的步驟。
    public var enableInstructions: [AddHostGuideInstruction] {
        switch sshMethod {
        case .tailscale?:
            tailscaleSSHInstallInstructions + tailscaleSSHAccessInstructions
        case .native?:
            switch system {
            case .macOS?:
                [AddHostGuideInstruction(
                    text: String(localized: "On that host, open System Settings, go to General, then Sharing, and turn on Remote Login."))]
            case .linux?:
                [AddHostGuideInstruction(
                    text: String(localized: "On that host, open Terminal, paste this line, then press Enter."),
                    command: Self.linuxEnableSSH)]
            case .windows?:
                [
                    AddHostGuideInstruction(
                        text: String(localized: "On that host, open PowerShell as an administrator (right-click it and choose Run as administrator).")),
                    AddHostGuideInstruction(
                        text: String(localized: "Paste this line, then press Enter."), command: Self.windowsEnableSSH),
                ]
            case nil:
                []
            }
        case nil:
            []
        }
    }

    /// Tailscale SSH 的安裝步驟:macOS 要用開源 `tailscaled` 版本,其他(Linux)照官方方式安裝。
    private var tailscaleSSHInstallInstructions: [AddHostGuideInstruction] {
        guard system == .macOS else {
            return [AddHostGuideInstruction(
                text: String(localized: "Open a terminal on that host, then install Tailscale and sign in."),
                link: Self.tailscaleLinuxDownload, linkTitle: String(localized: "Linux Download Page"))]
        }
        return [
            AddHostGuideInstruction(
                text: String(localized: "On that Mac, use Tailscale’s open source tailscaled variant. The Standalone and Mac App Store versions can’t be a Tailscale SSH server."),
                link: Self.tailscaleMacOSVariants, linkTitle: String(localized: "About Tailscale on macOS")),
            AddHostGuideInstruction(
                text: String(localized: "Tailscale only recommends tailscaled on macOS for experienced macOS system administrators.")),
            AddHostGuideInstruction(
                text: String(localized: "Quit and remove the Tailscale app first if it’s installed on that Mac."),
                link: Self.tailscaledOnMacOSWiki, linkTitle: String(localized: "Install Steps")),
            AddHostGuideInstruction(
                text: String(localized: "Install Homebrew first if that Mac doesn’t have it."),
                link: Self.homebrewSite, linkTitle: String(localized: "Homebrew")),
            AddHostGuideInstruction(
                text: String(localized: "Open Terminal, paste these lines one at a time, then press Enter after each."),
                command: "brew install --formula tailscale"),
            AddHostGuideInstruction(text: String(localized: "Then start tailscaled."), command: "sudo brew services start tailscale"),
            AddHostGuideInstruction(text: String(localized: "Then sign in."), command: "sudo tailscale up"),
        ]
    }

    /// Tailscale SSH 的開啟、存取規則與 check mode(macOS 與 Linux 共通)。
    private var tailscaleSSHAccessInstructions: [AddHostGuideInstruction] {
        [
            AddHostGuideInstruction(
                text: String(localized: "Paste this line to have Tailscale manage SSH connections from your Tailscale network, then press Enter."),
                command: "sudo tailscale set --ssh"),
            AddHostGuideInstruction(
                text: String(localized: "If you haven’t changed your Tailscale access rules (policy file), the default rule already lets your own devices connect in check mode. If you have, they must allow both network access and SSH access."),
                link: Self.tailscaleSSHDoc, linkTitle: String(localized: "About Tailscale SSH")),
            AddHostGuideInstruction(
                text: String(localized: "In check mode you may need to sign in to Tailscale again in your browser before connecting. Purrdr takes you there.")),
        ]
    }

    static let linuxEnableSSH =
        "if command -v apt >/dev/null; then sudo apt install -y openssh-server && sudo systemctl enable --now ssh; "
        + "else sudo dnf install -y openssh-server && sudo systemctl enable --now sshd; fi"
    static let windowsEnableSSH =
        "Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0; Start-Service sshd; Set-Service -Name sshd -StartupType Automatic"

    /// 金鑰路徑:把這支裝置的公鑰加進電腦(三步裡的第二步)。公鑰還沒取得時是空的。
    public var keyInstructions: [AddHostGuideInstruction] {
        guard let key = devicePublicKey else { return [] }
        return DeviceKeyOnboarding.commands(for: key, system: system)
    }

    /// 取得這支裝置的公鑰(第一次會在 Secure Enclave 產生金鑰)。拿不到時 `deviceKeyProblem` 說明原因。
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

    /// 貼上的私鑰不能用時的說明(RSA、passphrase、不是 OpenSSH 格式…);沒貼或可用時 `nil`。
    public var privateKeyProblem: DisplayedError? {
        guard authentication == .importedKey, !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do {
            _ = try SSHPrivateKey(openSSH: privateKey)
            return nil
        } catch {
            return DisplayedError(HostErrorText.keyImportMessage(error), error: error)
        }
    }

    /// 這個私鑰問題可以改用這支裝置的金鑰解決(RSA 或不支援的種類)。
    public var privateKeyOffersDeviceKey: Bool {
        guard authentication == .importedKey, !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        do {
            _ = try SSHPrivateKey(openSSH: privateKey)
            return false
        } catch {
            return error == .rsaNotSupported || error.isUnsupportedKeyType
        }
    }

    /// 改用這支裝置的金鑰:清掉貼上的私鑰，到金鑰三步。
    public func useDeviceKeyInstead() {
        privateKey = ""
        choose(authentication: .deviceKey)
    }

    /// 密碼頁的提示。密碼路徑不提到金鑰;匯入私鑰才說。
    public var credentialPrompt: String {
        authentication == .importedKey
            ? String(localized: "Paste the private key you already use for that host.")
            : String(localized: "Type the password you use to sign in to that host.")
    }

    /// 填主機頁的提醒(對外連線要先設定路由器)。
    public var detailsNotice: String? {
        guard sshMethod == .native, location == .outside else { return nil }
        return String(localized: "Set up your router first so connections from outside can reach this host.")
    }

    static let windowsLocalIP =
        "(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress"

    static let tailscaleLinuxDownload = URL(string: "https://tailscale.com/download/linux")!
    static let tailscaleMacOSVariants = URL(string: "https://tailscale.com/kb/1065/macos-variants")!
    static let homebrewSite = URL(string: "https://brew.sh")!
    static let tailscaledOnMacOSWiki = URL(string: "https://github.com/tailscale/tailscale/wiki/Tailscaled-on-macOS")!
    static let tailscaleSSHDoc = URL(string: "https://tailscale.com/kb/1193/tailscale-ssh")!

    /// 配對:讓電腦顯示 QR code。步驟規則只在 `HostServiceInstallGuide.pairingSteps`。
    public var pairInstructions: [AddHostGuideInstruction] {
        if pairsWithPublicAddress { return HostServiceInstallGuide.qrCodeSteps(for: system) }
        if let knownAddress {
            return HostServiceInstallGuide.pairingSteps(for: system, address: knownAddress, loaded: knownAddress)
        }
        // 指令跟著實際要配對的位址(手動欄;沒改過時就是上面那一欄)。
        return HostServiceInstallGuide.pairingSteps(
            for: system, address: enteredHostServiceAddress, loaded: loadedAddress, route: pairingRoute)
    }

    /// 只有位址還不知道時才問用哪一種;掃到或存著的位址、走完外部位址那條路都不問。
    public var showsPairingRoute: Bool { !pairsWithPublicAddress && knownAddress == nil }

    /// 掃到或存著、還沒被改掉的位址。
    private var knownAddress: HostServiceAddress? {
        loadedAddress.flatMap { $0.url == enteredHostServiceAddress?.url ? $0 : nil }
    }

    /// 沒有步驟可列時,放在步驟位置的說明。
    public var stepsHint: String? {
        guard pairInstructions.isEmpty else { return nil }
        if addressSource == .typed("") { return String(localized: "Enter the IP or URL under Enter It Manually to see the steps.") }
        return portSource == .typed("") && !pairAddress.isEmpty
            ? String(localized: "Enter the port under Enter It Manually to see the steps.")
            : String(localized: "Enter the address to see the steps.")
    }

    private func resumeClearedFields() {
        addressSource.resumeIfCleared()
        portSource.resumeIfCleared()
    }

    public var ownAddressProblem: HostOwnAddress.Problem? {
        guard !ownAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do {
            _ = try HostOwnAddress(ownAddress)
            return nil
        } catch {
            return error
        }
    }

    /// 使用者填的位址只在同一個網路用:「你會在哪裡用」已經回答了。
    private var answeredSameNetwork: Bool {
        guard pairingRoute == .ownAddress, let own = try? HostOwnAddress(ownAddress) else { return false }
        return !own.needsRouter
    }

    /// 掃到的 QR code:是配對連結就帶入位址與配對碼並直接測試連線;不是就不動。
    @discardableResult
    public func applyScannedCode(_ text: String) -> Bool {
        guard step == .pair || step == .publicSetup, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            let link = try? HostServicePairingLink(url: url, policy: addressPolicy)
        else { return false }
        load(link)
        scannedListenPort = HostServiceInstallGuide.listenPort(of: link.address)
        pushTest()
        return true
    }

    // MARK: - 在外面也要用

    public enum PublicAddressProblem: Equatable, Sendable {
        case invalid
        case sameNetwork
        case tailscale

        public var text: String {
            switch self {
            case .invalid:
                String(localized: "Enter only an IP address or a domain name, like 203.0.113.5 or home.example.com.")
            case .sameNetwork:
                String(localized: "This address only works at home. Enter the public IP or domain name instead.")
            case .tailscale:
                String(localized: "This is a Tailscale address. Enter the public IP or domain name instead.")
            }
        }
    }

    public var publicAddressProblem: PublicAddressProblem? {
        guard !publicAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do {
            _ = try HostPublicAddress(publicAddress)
            return nil
        } catch {
            switch error {
            case .invalid: return .invalid
            case .sameNetwork: return .sameNetwork
            case .tailscale: return .tailscale
            }
        }
    }

    public var publicSetupInstructions: [AddHostGuideInstruction] {
        guard let address = try? HostPublicAddress(publicAddress) else { return [] }
        return HostServiceInstallGuide.publicAddressSteps(for: system, address: address, listenPort: listenPort)
    }

    public func stayOnSameNetwork() { push(.test) }

    private struct EnteredPairing {
        var address: PairingFieldSource
        var port: PairingFieldSource
        var code: String
        var loaded: HostServiceAddress?
        var listenPort: Int?
    }

    @ObservationIgnored private var homePairing: EnteredPairing?

    public func connectFromAnywhere() {
        homePairing = EnteredPairing(
            address: addressSource, port: portSource, code: pairingCode, loaded: loadedAddress, listenPort: scannedListenPort)
        push(.awayMethod)
    }

    private func restoreHomePairing() {
        guard let homePairing else { return }
        addressSource = homePairing.address
        portSource = homePairing.port
        pairingCode = homePairing.code
        loadedAddress = homePairing.loaded
        scannedListenPort = homePairing.listenPort
    }

    public func usePublicAddress() {
        // 前一頁填的已經是對外位址就帶過來,不再打一次。
        if publicAddress.isEmpty, (try? HostPublicAddress(ownAddress)) != nil { publicAddress = ownAddress }
        push(.publicAddress)
    }

    public func enterPublicPairing() {
        guard let address = try? HostPublicAddress(publicAddress) else { return }
        let port = address.port ?? listenPort
        addressSource = .loaded(Self.field(address.host))
        portSource = .loaded(String(port))
        pairingCode = ""
        push(.pair)
    }

    private var pairReach: HostReach? { enteredHostServiceAddress.flatMap { HostReach(host: $0.hostName) } }

    private var pairsWithPublicAddress: Bool {
        guard let address = try? HostPublicAddress(publicAddress), let target = enteredHostServiceAddress else { return false }
        return target.hostName.trimmingCharacters(in: ["[", "]"]) == address.host
    }

    private var listenPort: Int {
        if let scannedListenPort { return scannedListenPort }
        guard let port = enteredHostServiceAddress?.port, port != 443 else { return HostServiceCommand.defaultListenPort }
        return port
    }

    private func pushTest() { push(pairReach == .sameNetwork && !answeredSameNetwork ? .networkScope : .test) }

    /// 欄位旁「怎麼查」:在電腦上做的一步與可拷貝的指令。
    public func help(for field: Field) -> AddHostGuideInstruction? {
        let isWindows = system == .windows
        switch field {
        case .address:
            let command: String
            switch (sshMethod, location) {
            case (.tailscale?, _), (_, .viaTailscale?): command = "tailscale ip -4"
            case (_, .home?):
                switch system {
                case .windows?: command = Self.windowsLocalIP
                case .linux?: command = "hostname -I"
                default: command = "ipconfig getifaddr en0"
                }
            default: return nil
            }
            return AddHostGuideInstruction(
                text: isWindows
                    ? String(localized: "On that host, open PowerShell, paste this line, press Enter, and type the numbers that appear here.")
                    : String(localized: "On that host, open Terminal, paste this line, press Enter, and type the numbers that appear here."),
                command: command)
        case .username:
            return AddHostGuideInstruction(
                text: isWindows
                    ? String(localized: "On that host, open PowerShell, paste this line, press Enter, and type the name that appears here.")
                    : String(localized: "On that host, open Terminal, paste this line, press Enter, and type the name that appears here."),
                command: isWindows ? "$env:USERNAME" : "whoami")
        case .port, .pairAddress, .pairPort, .pairingCode, .password, .privateKey, .publicAddress, .ownAddress:
            return nil
        }
    }

    // MARK: - 前進與返回

    /// 「我已經開好了」與填完主機後的「下一步」。
    public func advance() {
        guard canAdvance else { return }
        switch step {
        case .install: push(.pair)
        case .pair:
            scannedListenPort = nil
            pushTest()
        case .publicAddress: push(.publicSetup)
        case .enable: push(sshMethod == .native ? .location : .details)
        case .details: push(sshMethod == .native ? .login : .test)
        case .credential, .keySetup: push(.test)
        default: break
        }
    }

    public func back() {
        if history.isEmpty, step == .test {
            flow.cancelTest()
            flow.phase = .editing
            awaitsTestConfirmation = true
            return
        }
        guard canGoBack, let previous = history.popLast() else { return }
        if step == .test { flow.cancelTest() }
        flow.phase = .editing
        step = previous
        if previous == .publicSetup { restoreHomePairing() }
    }

    package var failureNeedsNewCode: Bool { flow.failureNeedsNewCode }

    public func returnToPairing() {
        flow.phase = .editing
        while step != .pair, let previous = history.popLast() { step = previous }
        step = .pair
    }

    /// 使用者已經在引導裡做了事(超過第一頁,或填了位址、配對碼、帳號、密碼、私鑰),還沒存好:
    /// 外部連結要取代引導前先問(F10、#1163)。第一頁什麼都沒填、或已存好主機不算。
    public var hasProgress: Bool {
        guard savedHost == nil else { return false }
        if pages.count > 1 { return true }
        let typed = [address, pairAddress, pairingCode, username, password, privateKey, publicAddress, ownAddress]
        return typed.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 取消整個引導:停掉進行中的測試。不留下沒存的主機。
    public func cancel() {
        flow.cancelTest()
        flow.discardUnsavedPairing()
    }

    private func push(_ next: Step) {
        history.append(step)
        step = next
    }

    // MARK: - 連線測試與儲存

    /// 測試連線:第一次連線會停在主機身分確認(`phase == .confirmHostKey`)。
    public func testConnection() async {
        guard let draft else { return }
        awaitsTestConfirmation = false
        if step != .test { push(.test) }
        await flow.test(draft)
    }

    /// 信任這台電腦(主機剛出示的那一把 key),接著重新測試。
    public func trustHostKey() async {
        guard let draft, flow.trustPresentedHostKey(for: draft), let trusted = self.draft else { return }
        // 信任後的草稿帶著那把 key 當 pin:要用它重測，儲存時才對得上。
        await flow.test(trusted)
    }

    /// 確認主機出示的 TLS 指紋(手動配對,purrdr.ios#1569),接著重新測試;之後配對與連線都釘那把指紋。
    public func trustTLSFingerprint() async {
        guard let draft, flow.trustPresentedTLSFingerprint(for: draft) else { return }
        await flow.test(draft)
    }

    /// 不信任主機出示的 TLS 指紋:不配對、不儲存。
    public func declineTLSFingerprint() { flow.declinePresentedTLSFingerprint() }

    /// 儲存。測試沒通過或之後改過欄位就不存。
    @discardableResult
    public func save() -> HostConfiguration? {
        guard let host = flow.save(draft) else { return nil }
        savedHost = host
        archivedPages = history + [step]
        history.removeAll()
        if host.ssh != nil, let installer = makeHostServiceInstaller?(host) {
            hostServiceInstall = HostServiceInstallModel(installer: installer)
            step = .hostService
        } else {
            finishOrOfferIntegration()
        }
        return host
    }

    /// 存好、主機服務就緒之後:有接協助準備 herdr 就先看「還差一步」,否則直接完成。
    private func finishOrOfferIntegration() {
        if makeHerdrSetup != nil {
            step = .herdrSetup
        } else {
            completeWithAgents()
        }
    }

    /// 有接 Agent 啟用就對已啟用的 Agent 背景送啟用(唯讀與失敗靜默,之後可在 Agent 頁或聊天「再試一次」),然後完成。
    private func completeWithAgents() {
        if let host = savedHost, let offer = makeAgentIntegration?(host) {
            let agents = AgentIntegrationCatalog.installable.filter { offer.enabled().contains($0) }
            activationTask = Task {
                for agent in agents { await offer.model.enable(agent) }
            }
        }
        step = .finished
    }

    /// 主機服務那一頁完成(本來就有夠新的,或剛裝好):到完成頁。還沒可用就不動。
    public func completeHostService() {
        guard step == .hostService, hostServiceInstall?.isReady == true else { return }
        archivedPages.append(.hostService)
        finishOrOfferIntegration()
    }

    // MARK: - 失敗提醒與最後一頁

    /// 最後一頁:登入了就給這台主機的開啟通知開關,沒登入就一行登入提示(不需要 Purrdr Plus)。儲存完成前不提供。
    public func loadNotificationOffer() async {
        guard step == .finished else { return }
        notificationOffer = await isSignedIn() ? .toggle : .signIn
    }

    /// 最後一頁:用 SSH 連的主機,提示可以再裝主機服務(卡住提醒)。
    public var suggestsHostService: Bool {
        step == .finished && savedHost?.ssh != nil && hostServiceInstall == nil
    }

    // MARK: - 內部

    private var draft: HostConnectionDraft? { kind == .https ? httpsDraft : sshDraft }

    /// 帶入欄位的位址(掃到的 QR 或已存的連線);位址與 Port 沒改時,組出的位址沿用它的 TLS 指紋。
    private var loadedAddress: HostServiceAddress?

    /// 欄位目前組成的 HTTPS 位址,帶著釘住的 TLS 指紋(位址改了就不再適用)。
    package var enteredHostServiceAddress: HostServiceAddress? {
        HostServiceAddress(
            addressField: pairAddress.trimmingCharacters(in: .whitespaces), portField: pairPort, policy: addressPolicy)?
            .carryingTLSPin(of: loadedAddress)
    }

    private var httpsDraft: HostConnectionDraft? {
        let code = pairingCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard !code.isEmpty, let address = enteredHostServiceAddress else { return nil }
        return HostConnectionDraft(
            name: presetName ?? Self.defaultName(for: address.hostName), connection: .https(address, pairingCode: code))
    }

    private var sshDraft: HostConnectionDraft? {
        let host = address.trimmingCharacters(in: .whitespaces)
        let user = username.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !user.isEmpty, let port = Int(port.trimmingCharacters(in: .whitespaces)), (1...65_535).contains(port)
        else { return nil }
        let endpoint = SSHEndpoint(host: host, port: port, username: user)
        let settings = HostConfiguration.SSHSettings(endpoint: endpoint, herdr: HerdrInstallation(), hostKeyPin: flow.pin(for: endpoint))
        var ssh = SSHConnectionDraft(settings: settings)
        if sshMethod == .native {
            ssh.authentication = authentication ?? .password
            switch authentication {
            case .password?: ssh.secret = .password(password)
            case .importedKey?: ssh.secret = .privateKey(privateKey, passphrase: nil)
            default: break
            }
        }
        return HostConnectionDraft(name: presetName ?? Self.defaultName(for: host), connection: .ssh(ssh))
    }

    /// 主機名稱的第一段(`studio.tail1234.ts.net` → `studio`);IP 位址整串當名稱。
    static func defaultName(for host: String) -> String {
        let isNumeric = host.allSatisfy { $0.isNumber || $0 == "." || $0 == ":" }
        guard !isNumeric, let first = host.split(separator: ".").first else { return host }
        return String(first)
    }
}
